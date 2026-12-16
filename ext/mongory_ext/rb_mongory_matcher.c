/**
 * @file rb_mongory_matcher.c
 * @brief Mongory::Matcher Ruby class lifecycle, matching, and trace methods.
 */
#include "mongory_ext_internal.h"
#include <stdio.h>
#include <string.h>

static void rb_mongory_matcher_mark(void *ptr);
static void rb_mongory_matcher_free(void *ptr);
static size_t rb_mongory_matcher_memsize(const void *ptr);
static bool rb_mongory_matcher_parse_argv(rb_mongory_matcher_t *self, int argc, VALUE *argv,
                                          mongory_matcher_options *opts_out);

static const rb_data_type_t rb_mongory_matcher_type = {
  .wrap_struct_name = "mongory_matcher",
  .function = {
    .dmark = rb_mongory_matcher_mark,
    .dfree = rb_mongory_matcher_free,
    .dsize = rb_mongory_matcher_memsize,
  },
  .flags = RUBY_TYPED_FREE_IMMEDIATELY,
};

static size_t rb_mongory_matcher_native_bytes(const rb_mongory_matcher_t *wrapper) {
  if (!wrapper) return 0;
  size_t total = sizeof(rb_mongory_matcher_t);
  if (wrapper->pool) {
    total += sizeof(rb_mongory_memory_pool_t) + mongory_memory_pool_total_bytes(wrapper->pool);
  }
  for (rb_mongory_memory_pool_t *s = wrapper->scratch_free_list; s != NULL; s = s->next_scratch) {
    total += sizeof(rb_mongory_memory_pool_t) + mongory_memory_pool_total_bytes(&s->base);
  }
  return total;
}

static size_t rb_mongory_matcher_memsize(const void *ptr) {
  return ptr ? rb_mongory_matcher_native_bytes((const rb_mongory_matcher_t *)ptr) : 0;
}

static inline void rb_mongory_pool_sync_gc_memory(rb_mongory_memory_pool_t *pool) {
  if (!pool) return;
  size_t current = mongory_memory_pool_total_bytes(&pool->base);
  if (current != pool->reported_bytes) {
    if (current > pool->reported_bytes) {
      size_t diff = current - pool->reported_bytes;
      pool->reported_bytes = current;
      rb_gc_adjust_memory_usage((ssize_t)diff);
    } else {
      size_t diff = pool->reported_bytes - current;
      pool->reported_bytes = current;
      rb_gc_adjust_memory_usage(-(ssize_t)diff);
    }
  }
}

static void rb_mongory_matcher_release_pools(rb_mongory_matcher_t *wrapper) {
  if (wrapper->pool) {
    rb_mongory_memory_pool_free((rb_mongory_memory_pool_t *)wrapper->pool);
    wrapper->pool = NULL;
  }
  while (wrapper->scratch_free_list) {
    rb_mongory_memory_pool_t *scratch = wrapper->scratch_free_list;
    wrapper->scratch_free_list = scratch->next_scratch;
    scratch->next_scratch = NULL;
    rb_mongory_memory_pool_free(scratch);
  }
  wrapper->matcher = NULL;
  wrapper->condition = NULL;
  wrapper->string_map = NULL;
  wrapper->symbol_map = NULL;
  wrapper->mark_list = NULL;
  wrapper->ctx = 0;
}

static rb_mongory_matcher_t *get_initialized_matcher(VALUE self) {
  rb_mongory_matcher_t *wrapper;
  TypedData_Get_Struct(self, rb_mongory_matcher_t, &rb_mongory_matcher_type, wrapper);
  if (!wrapper || !wrapper->matcher || !wrapper->condition || !wrapper->pool) {
    rb_raise(rb_mongory_e_error, "uninitialized %s", rb_obj_classname(self));
  }
  return wrapper;
}

static void rb_mongory_matcher_free(void *ptr) {
  rb_mongory_matcher_t *wrapper = (rb_mongory_matcher_t *)ptr;
  if (!wrapper) return;
  rb_mongory_matcher_release_pools(wrapper);
  xfree(wrapper);
}

static bool gc_mark_array_cb(mongory_value *value, void *acc) {
  (void)acc;
  if (value && value->origin) rb_gc_mark((VALUE)value->origin);
  return true;
}

static void rb_mongory_matcher_mark(void *ptr) {
  rb_mongory_matcher_t *self = (rb_mongory_matcher_t *)ptr;
  if (!self) return;
  if (self->ctx) rb_gc_mark(self->ctx);
  if (self->mark_list) {
    self->mark_list->each(self->mark_list, NULL, gc_mark_array_cb);
  }
}

static VALUE rb_mongory_matcher_alloc(VALUE klass) {
  rb_mongory_matcher_t *wrapper;
  VALUE obj = TypedData_Make_Struct(klass, rb_mongory_matcher_t, &rb_mongory_matcher_type, wrapper);
  memset(wrapper, 0, sizeof(rb_mongory_matcher_t));
  return obj;
}

// Mongory::Matcher#initialize(condition, context: ...)
static VALUE rb_mongory_matcher_initialize(int argc, VALUE *argv, VALUE self) {
  rb_mongory_matcher_t *wrapper;
  TypedData_Get_Struct(self, rb_mongory_matcher_t, &rb_mongory_matcher_type, wrapper);
  rb_mongory_matcher_release_pools(wrapper);

  rb_mongory_memory_pool_t *matcher_pool = rb_mongory_memory_pool_new();
  rb_mongory_memory_pool_t *scratch_pool = rb_mongory_memory_pool_new();
  if (!matcher_pool || !scratch_pool) {
    if (matcher_pool) rb_mongory_memory_pool_free(matcher_pool);
    if (scratch_pool) rb_mongory_memory_pool_free(scratch_pool);
    rb_raise(rb_mongory_e_error, "Failed to allocate matcher memory pools");
  }
  mongory_memory_pool *matcher_pool_base = &matcher_pool->base;
  wrapper->pool = matcher_pool_base;
  wrapper->scratch_free_list = scratch_pool;
  wrapper->string_map = mongory_table_new(matcher_pool_base);
  wrapper->symbol_map = mongory_table_new(matcher_pool_base);
  wrapper->mark_list = mongory_array_new(matcher_pool_base);
  if (!wrapper->string_map || !wrapper->symbol_map || !wrapper->mark_list) {
    rb_mongory_matcher_release_pools(wrapper);
    rb_raise(rb_mongory_e_error, "Failed to allocate matcher tables");
  }
  matcher_pool->owner = wrapper;
  scratch_pool->owner = wrapper;
  mongory_matcher_options opts;
  bool has_opts = rb_mongory_matcher_parse_argv(wrapper, argc, argv, &opts);

  mongory_matcher *matcher = mongory_matcher_new_with_options(matcher_pool_base, wrapper->condition,
                                                              (void *)wrapper->ctx, has_opts ? &opts : NULL);
  if (matcher_pool_base->error || !matcher) {
    char err_msg[256];
    snprintf(err_msg, sizeof(err_msg), "%s",
             (matcher_pool_base->error && matcher_pool_base->error->message)
                 ? matcher_pool_base->error->message
                 : "Unknown error");
    rb_mongory_matcher_release_pools(wrapper);
    rb_raise(rb_mongory_e_type_error, "Failed to create matcher: %s", err_msg);
  }

  wrapper->matcher = matcher;
  rb_mongory_pool_sync_gc_memory(matcher_pool);
  rb_mongory_pool_sync_gc_memory(scratch_pool);
  RB_GC_GUARD(self);
  return self;
}

// Disallow dup/clone so C memory pools are never shared across instances
static VALUE rb_mongory_matcher_initialize_copy(VALUE self, VALUE orig) {
  (void)orig;
  rb_raise(rb_eTypeError, "can't copy %s", rb_obj_classname(self));
}

static bool rb_mongory_parse_limit_kwarg(VALUE val, const char *name, size_t *out) {
  if (val == Qundef || NIL_P(val)) {
    return false;
  }
  if (!RB_INTEGER_TYPE_P(val)) {
    rb_raise(rb_mongory_e_type_error, "%s must be a non-negative Integer", name);
  }
  long long v = NUM2LL(val);
  if (v < 0) {
    rb_raise(rb_mongory_e_type_error, "%s must be a non-negative Integer", name);
  }
  *out = (size_t)v;
  return true;
}

static bool rb_mongory_matcher_parse_argv(rb_mongory_matcher_t *self, int argc, VALUE *argv,
                                          mongory_matcher_options *opts_out) {
  VALUE condition, kw_hash;
  if (argc == 1) {
    // In Ruby 3.0+, a single bare hash like `Matcher.new(name: 'John')` is marked
    // as keywords, which would fail `rb_scan_args(..., "1:", ...)` with 0 positional args.
    rb_scan_args(argc, argv, "1", &condition);
    kw_hash = Qnil;
  } else {
    rb_scan_args(argc, argv, "1:", &condition, &kw_hash);
  }
  const ID kw_ids[3] = { rb_intern("context"), rb_intern("max_depth"), rb_intern("max_nodes") };
  VALUE kw_vals[3] = { Qundef, Qundef, Qundef };
  if (kw_hash != Qnil) {
    rb_get_kwargs(kw_hash, kw_ids, 0, 3, kw_vals);
  }
  if (kw_vals[0] != Qundef) {
    self->ctx = kw_vals[0];
  } else {
    self->ctx = rb_funcall(rb_mongory_c_matcher_context, rb_intern("new"), 0);
  }
  *opts_out = mongory_matcher_options_default();
  bool has_opts = false;
  if (rb_mongory_parse_limit_kwarg(kw_vals[1], "max_depth", &opts_out->max_depth)) {
    has_opts = true;
  }
  if (rb_mongory_parse_limit_kwarg(kw_vals[2], "max_nodes", &opts_out->max_nodes)) {
    has_opts = true;
  }
  VALUE converted_condition = rb_funcall(rb_mongory_condition_converter, rb_intern("convert"), 1, condition);
  self->condition = rb_to_mongory_value_deep(self->pool, converted_condition);
  if (!self->condition) {
    RB_GC_GUARD(converted_condition);
    rb_raise(rb_mongory_e_error, "Failed to convert condition");
  }
  self->mark_list->push(self->mark_list, self->condition);
  RB_GC_GUARD(converted_condition);
  return has_opts;
}

typedef struct {
  rb_mongory_matcher_t *wrapper;
  mongory_memory_pool *owner_pool;
  rb_mongory_memory_pool_t *scratch;
} rb_mongory_scratch_lease_t;

typedef struct {
  rb_mongory_matcher_t *wrapper;
  mongory_memory_pool *scratch_pool;
  VALUE data;
  VALUE *refs_ptr;
} rb_mongory_match_call_t;

typedef struct {
  rb_mongory_matcher_t *wrapper;
  mongory_memory_pool *scratch_pool;
} rb_mongory_explain_call_t;

typedef struct {
  rb_mongory_scratch_lease_t lease;
  rb_mongory_matcher_t *wrapper;
  VALUE data;
  VALUE *refs_ptr;
  bool trace_enabled;
} rb_mongory_trace_call_t;

// Pops an idle scratch pool from wrapper->scratch_free_list, or allocates a new
// reusable pool when re-entered concurrently; release resets and pushes it back.
static rb_mongory_scratch_lease_t rb_mongory_scratch_acquire(rb_mongory_matcher_t *wrapper) {
  rb_mongory_memory_pool_t *scratch = wrapper->scratch_free_list;
  if (scratch) {
    wrapper->scratch_free_list = scratch->next_scratch;
    scratch->next_scratch = NULL;
    scratch->base.error = NULL;
  } else {
    scratch = rb_mongory_memory_pool_new();
    if (!scratch) {
      rb_raise(rb_mongory_e_error, "Failed to allocate scratch pool");
    }
    scratch->owner = wrapper;
  }
  rb_mongory_scratch_lease_t lease = {
    .wrapper = wrapper,
    .owner_pool = wrapper->pool,
    .scratch = scratch,
  };
  return lease;
}

#define RB_MONGORY_SCRATCH_MAX_RETAIN_BYTES (1024u * 1024u)

static VALUE rb_mongory_scratch_release(VALUE arg) {
  rb_mongory_scratch_lease_t *lease = (rb_mongory_scratch_lease_t *)arg;
  rb_mongory_memory_pool_t *scratch = lease->scratch;
  if (!scratch) {
    return Qnil;
  }
  lease->scratch = NULL;
  scratch->scratch_refs_ptr = NULL;
  if (lease->wrapper && lease->wrapper->pool == lease->owner_pool) {
    if (mongory_memory_pool_total_bytes(&scratch->base) > RB_MONGORY_SCRATCH_MAX_RETAIN_BYTES) {
      // Drop oversized outlier scratch pools rather than pinning megabytes on a long-lived Matcher.
      rb_mongory_memory_pool_free(scratch);
    } else {
      scratch->base.error = NULL;
      scratch->base.reset(&scratch->base);
      scratch->next_scratch = lease->wrapper->scratch_free_list;
      lease->wrapper->scratch_free_list = scratch;
      rb_mongory_pool_sync_gc_memory(scratch);
    }
    rb_mongory_pool_sync_gc_memory((rb_mongory_memory_pool_t *)lease->wrapper->pool);
  } else {
    rb_mongory_memory_pool_free(scratch);
  }
  return Qnil;
}

static VALUE rb_mongory_matcher_match_body(VALUE arg) {
  rb_mongory_match_call_t *call = (rb_mongory_match_call_t *)arg;
  rb_mongory_matcher_t *self_wrapper = call->wrapper;
  mongory_matcher *matcher = self_wrapper->matcher;
  mongory_memory_pool *scratch_pool = call->scratch_pool;
  ((rb_mongory_memory_pool_t *)scratch_pool)->scratch_refs_ptr = call->refs_ptr;
  mongory_value *data_value = rb_to_mongory_value_shallow(scratch_pool, call->data);

  rb_mongory_error_handling(scratch_pool, "Match failed");

  bool result = mongory_matcher_match(matcher, data_value);
  return result ? Qtrue : Qfalse;
}

// Mongory::Matcher#match?(data)
static VALUE rb_mongory_matcher_match(VALUE self, VALUE data) {
  rb_mongory_matcher_t *self_wrapper = get_initialized_matcher(self);
  if (self_wrapper->tracing) {
    rb_raise(rb_mongory_e_error, "Cannot call match? re-entrantly while trace_tree is active on the same Matcher");
  }
  rb_mongory_scratch_lease_t lease = rb_mongory_scratch_acquire(self_wrapper);
  VALUE refs = Qnil;
  rb_mongory_match_call_t call = {
    .wrapper = self_wrapper,
    .scratch_pool = &lease.scratch->base,
    .data = data,
    .refs_ptr = &refs,
  };
  VALUE result = rb_ensure(rb_mongory_matcher_match_body, (VALUE)&call, rb_mongory_scratch_release, (VALUE)&lease);
  RB_GC_GUARD(refs);
  RB_GC_GUARD(self);
  return result;
}

static VALUE rb_mongory_value_to_rb(mongory_value *val);

static bool rb_mongory_table_entry_to_rb_hash(const char *key, mongory_value *val, void *acc) {
  VALUE hash = (VALUE)acc;
  VALUE rb_key = rb_utf8_str_new_cstr(key ? key : "");
  VALUE rb_val = rb_mongory_value_to_rb(val);
  rb_hash_aset(hash, rb_key, rb_val);
  return true;
}

static VALUE rb_mongory_value_to_rb(mongory_value *val) {
  if (!val) {
    return Qnil;
  }
  if (val->origin != NULL) {
    return (VALUE)val->origin;
  }
  switch (val->type) {
    case MONGORY_TYPE_NULL:
      return Qnil;
    case MONGORY_TYPE_BOOL:
      return val->data.b ? Qtrue : Qfalse;
    case MONGORY_TYPE_INT:
      return LL2NUM(val->data.i);
    case MONGORY_TYPE_DOUBLE:
      return DBL2NUM(val->data.d);
    case MONGORY_TYPE_STRING:
      return rb_utf8_str_new_cstr(val->data.s ? val->data.s : "");
    case MONGORY_TYPE_ARRAY: {
      mongory_array *arr = val->data.a;
      size_t count = arr ? arr->count : 0;
      VALUE rb_arr = rb_ary_new_capa((long)count);
      for (size_t i = 0; i < count; i++) {
        rb_ary_push(rb_arr, rb_mongory_value_to_rb(arr->get(arr, i)));
      }
      return rb_arr;
    }
    case MONGORY_TYPE_TABLE: {
      VALUE rb_hash = rb_hash_new();
      if (val->data.t && val->data.t->each) {
        val->data.t->each(val->data.t, (void *)rb_hash, rb_mongory_table_entry_to_rb_hash);
      }
      return rb_hash;
    }
    default:
      return Qnil;
  }
}

static VALUE rb_mongory_tree_node_to_rb(mongory_value *node_val) {
  if (!node_val || node_val->type != MONGORY_TYPE_TABLE || !node_val->data.t) {
    return Qnil;
  }
  mongory_table *node = node_val->data.t;
  VALUE hash = rb_hash_new();

  mongory_value *kind_val = node->get(node, "kind");
  if (kind_val && kind_val->type == MONGORY_TYPE_STRING) {
    rb_hash_aset(hash, ID2SYM(rb_intern("kind")), rb_utf8_str_new_cstr(kind_val->data.s ? kind_val->data.s : ""));
  }

  mongory_value *label_val = node->get(node, "label");
  if (label_val && label_val->type == MONGORY_TYPE_STRING) {
    rb_hash_aset(hash, ID2SYM(rb_intern("label")), rb_utf8_str_new_cstr(label_val->data.s ? label_val->data.s : ""));
  }

  mongory_value *priority_val = node->get(node, "priority");
  if (priority_val && priority_val->type == MONGORY_TYPE_DOUBLE) {
    rb_hash_aset(hash, ID2SYM(rb_intern("priority")), DBL2NUM(priority_val->data.d));
  }

  mongory_value *order_val = node->get(node, "order");
  if (order_val && order_val->type == MONGORY_TYPE_INT) {
    rb_hash_aset(hash, ID2SYM(rb_intern("order")), LL2NUM((long long)order_val->data.i));
  }

  mongory_value *op_val = node->get(node, "operator");
  if (op_val && op_val->type == MONGORY_TYPE_STRING && op_val->data.s) {
    rb_hash_aset(hash, ID2SYM(rb_intern("operator")), rb_utf8_str_new_cstr(op_val->data.s));
  }

  mongory_value *field_val = node->get(node, "field");
  if (field_val && field_val->type == MONGORY_TYPE_STRING && field_val->data.s) {
    rb_hash_aset(hash, ID2SYM(rb_intern("field")), rb_utf8_str_new_cstr(field_val->data.s));
  }

  mongory_value *status_val = node->get(node, "status");
  if (status_val && status_val->type == MONGORY_TYPE_STRING && status_val->data.s) {
    rb_hash_aset(hash, ID2SYM(rb_intern("status")), rb_utf8_str_new_cstr(status_val->data.s));
  }

  mongory_value *exists_val = node->get(node, "exists");
  if (exists_val && exists_val->type == MONGORY_TYPE_BOOL) {
    rb_hash_aset(hash, ID2SYM(rb_intern("exists")), exists_val->data.b ? Qtrue : Qfalse);
  }

  mongory_value *val = node->get(node, "value");
  if (val) {
    rb_hash_aset(hash, ID2SYM(rb_intern("value")), rb_mongory_value_to_rb(val));
  }

  mongory_value *vtxt_val = node->get(node, "value_text");
  if (vtxt_val && vtxt_val->type == MONGORY_TYPE_STRING && vtxt_val->data.s) {
    rb_hash_aset(hash, ID2SYM(rb_intern("value_text")), rb_utf8_str_new_cstr(vtxt_val->data.s));
  }

  mongory_value *detail_val = node->get(node, "detail");
  if (detail_val && detail_val->type == MONGORY_TYPE_STRING && detail_val->data.s) {
    rb_hash_aset(hash, ID2SYM(rb_intern("detail")), rb_utf8_str_new_cstr(detail_val->data.s));
  }

  mongory_value *children_val = node->get(node, "children");
  VALUE rb_children = rb_ary_new();
  if (children_val && children_val->type == MONGORY_TYPE_ARRAY && children_val->data.a) {
    mongory_array *arr = children_val->data.a;
    for (size_t i = 0; i < arr->count; i++) {
      rb_ary_push(rb_children, rb_mongory_tree_node_to_rb(arr->get(arr, i)));
    }
  }
  rb_hash_aset(hash, ID2SYM(rb_intern("children")), rb_children);

  return hash;
}

static VALUE rb_mongory_tree_renderer_module(void) {
  VALUE m_utils = rb_const_get(rb_mongory_m_mongory, rb_intern("Utils"));
  return rb_const_get(m_utils, rb_intern("TreeRenderer"));
}

static VALUE rb_mongory_matcher_explain_tree_body(VALUE arg) {
  rb_mongory_explain_call_t *call = (rb_mongory_explain_call_t *)arg;
  mongory_value *tree = mongory_matcher_explain_tree(call->wrapper->matcher, call->scratch_pool);
  rb_mongory_error_handling(call->scratch_pool, "Explain failed");
  return rb_mongory_tree_node_to_rb(tree);
}

// Mongory::Matcher#explain_tree
static VALUE rb_mongory_matcher_explain_tree(VALUE self) {
  rb_mongory_matcher_t *wrapper = get_initialized_matcher(self);
  rb_mongory_scratch_lease_t lease = rb_mongory_scratch_acquire(wrapper);
  rb_mongory_explain_call_t call = {
    .wrapper = wrapper,
    .scratch_pool = &lease.scratch->base,
  };
  VALUE result = rb_ensure(rb_mongory_matcher_explain_tree_body, (VALUE)&call, rb_mongory_scratch_release, (VALUE)&lease);
  RB_GC_GUARD(self);
  return result;
}

// Mongory::Matcher#explain
static VALUE rb_mongory_matcher_explain(VALUE self) {
  VALUE tree = rb_mongory_matcher_explain_tree(self);
  if (!NIL_P(tree)) {
    rb_funcall(rb_mongory_tree_renderer_module(), rb_intern("print_explain"), 1, tree);
  }
  RB_GC_GUARD(tree);
  return Qnil;
}

static VALUE rb_mongory_matcher_trace_tree_body(VALUE arg) {
  rb_mongory_trace_call_t *call = (rb_mongory_trace_call_t *)arg;
  mongory_memory_pool *trace_pool = &call->lease.scratch->base;
  call->lease.scratch->scratch_refs_ptr = call->refs_ptr;
  mongory_value *data_value = rb_to_mongory_value_shallow(trace_pool, call->data);
  rb_mongory_error_handling(trace_pool, "Trace failed");

  call->wrapper->tracing = true;
  call->trace_enabled = true;
  mongory_value *tree = mongory_matcher_trace_tree(call->wrapper->matcher, data_value);
  call->trace_enabled = false;
  call->wrapper->tracing = false;
  rb_mongory_error_handling(trace_pool, "Trace failed");

  return rb_mongory_tree_node_to_rb(tree);
}

static VALUE rb_mongory_matcher_trace_tree_ensure(VALUE arg) {
  rb_mongory_trace_call_t *call = (rb_mongory_trace_call_t *)arg;
  if (call->wrapper) {
    if (call->trace_enabled && call->wrapper->matcher) {
      mongory_matcher_disable_trace(call->wrapper->matcher);
      call->trace_enabled = false;
    }
    call->wrapper->tracing = false;
  }
  return rb_mongory_scratch_release((VALUE)&call->lease);
}

// Mongory::Matcher#trace_tree(data)
static VALUE rb_mongory_matcher_trace_tree(VALUE self, VALUE data) {
  rb_mongory_matcher_t *wrapper = get_initialized_matcher(self);
  if (wrapper->tracing) {
    rb_raise(rb_mongory_e_error, "Cannot call trace_tree re-entrantly on the same Matcher");
  }
  VALUE refs = Qnil;
  rb_mongory_trace_call_t call = {
    .lease = rb_mongory_scratch_acquire(wrapper),
    .wrapper = wrapper,
    .data = data,
    .refs_ptr = &refs,
    .trace_enabled = false,
  };
  VALUE result = rb_ensure(rb_mongory_matcher_trace_tree_body, (VALUE)&call, rb_mongory_matcher_trace_tree_ensure,
                           (VALUE)&call);
  RB_GC_GUARD(refs);
  RB_GC_GUARD(self);
  return result;
}

// Mongory::Matcher#trace(data)
static VALUE rb_mongory_matcher_trace(VALUE self, VALUE data) {
  VALUE tree = rb_mongory_matcher_trace_tree(self, data);
  if (NIL_P(tree)) {
    return Qfalse;
  }
  rb_funcall(rb_mongory_tree_renderer_module(), rb_intern("print_trace"), 1, tree);
  VALUE status = rb_hash_aref(tree, ID2SYM(rb_intern("status")));
  bool passed = RB_TYPE_P(status, T_STRING) && RSTRING_LEN(status) == 4 && memcmp(RSTRING_PTR(status), "pass", 4) == 0;
  RB_GC_GUARD(tree);
  return passed ? Qtrue : Qfalse;
}

// Mongory::Matcher#condition
static VALUE rb_mongory_matcher_condition(VALUE self) {
  rb_mongory_matcher_t *wrapper = get_initialized_matcher(self);

  return (VALUE)wrapper->condition->origin;
}

// Mongory::Matcher#context
static VALUE rb_mongory_matcher_context(VALUE self) {
  rb_mongory_matcher_t *wrapper = get_initialized_matcher(self);

  return wrapper->ctx ? wrapper->ctx : Qnil;
}

void rb_mongory_init_matcher(void) {
  rb_mongory_c_matcher = rb_define_class_under(rb_mongory_m_mongory, "Matcher", rb_cObject);
  rb_define_alloc_func(rb_mongory_c_matcher, rb_mongory_matcher_alloc);

  rb_define_method(rb_mongory_c_matcher, "initialize", rb_mongory_matcher_initialize, -1);
  rb_define_method(rb_mongory_c_matcher, "initialize_copy", rb_mongory_matcher_initialize_copy, 1);
  rb_define_method(rb_mongory_c_matcher, "match?", rb_mongory_matcher_match, 1);
  rb_define_method(rb_mongory_c_matcher, "explain_tree", rb_mongory_matcher_explain_tree, 0);
  rb_define_method(rb_mongory_c_matcher, "explain", rb_mongory_matcher_explain, 0);
  rb_define_method(rb_mongory_c_matcher, "condition", rb_mongory_matcher_condition, 0);
  rb_define_method(rb_mongory_c_matcher, "context", rb_mongory_matcher_context, 0);
  rb_define_method(rb_mongory_c_matcher, "trace_tree", rb_mongory_matcher_trace_tree, 1);
  rb_define_method(rb_mongory_c_matcher, "trace", rb_mongory_matcher_trace, 1);
}
