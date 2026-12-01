/**
 * @file rb_mongory_value.c
 * @brief Ruby <-> mongory_value conversion, lazy wrappers, and key caches.
 */
#include "mongory_ext_internal.h"
#include "mongory-core/src/foundations/memory_pool_private.h"

typedef struct {
  mongory_table *table;
  mongory_memory_pool *pool;
} hash_conv_ctx;

static char *rb_mongory_value_to_cstr(mongory_value *value, mongory_memory_pool *pool) {
  if (!pool) return NULL;
  if (!value || !value->origin) {
    return rb_mongory_pool_strdup(pool, "null");
  }
  VALUE rb_value = (VALUE)value->origin;
  VALUE rb_str = rb_funcall(rb_value, rb_intern("inspect"), 0);
  const char *cstr = StringValueCStr(rb_str);
  char *copy = rb_mongory_pool_strdup(pool, cstr);
  RB_GC_GUARD(rb_str);
  return copy;
}

static mongory_value *rb_wrap_unsupported(mongory_memory_pool *pool, VALUE rb_value) {
  mongory_value *mg_value = mongory_value_wrap_u(pool, (void *)rb_value);
  if (mg_value) {
    mg_value->origin = (void *)rb_value;
    mg_value->to_str = rb_mongory_value_to_cstr;
  }
  return mg_value;
}

static mongory_value *rb_to_mongory_value_primitive(mongory_memory_pool *pool, VALUE rb_value) {
  mongory_value *mg_value = NULL;
  switch (TYPE(rb_value)) {
  case T_NIL:
    mg_value = mongory_value_wrap_n(pool, NULL);
    break;

  case T_TRUE:
    mg_value = mongory_value_wrap_b(pool, true);
    break;

  case T_FALSE:
    mg_value = mongory_value_wrap_b(pool, false);
    break;

  case T_FIXNUM:
    mg_value = mongory_value_wrap_i(pool, FIX2LONG(rb_value));
    break;

  case T_BIGNUM:
    mg_value = mongory_value_wrap_i(pool, NUM2LL(rb_value));
    break;

  case T_FLOAT:
    mg_value = mongory_value_wrap_d(pool, rb_num2dbl(rb_value));
    break;

  case T_STRING:
    mg_value = mongory_value_wrap_s(pool, StringValueCStr(rb_value));
    break;

  case T_SYMBOL:
    mg_value = mongory_value_wrap_s(pool, (char *)rb_id2name(rb_sym2id(rb_value)));
    break;

  case T_REGEXP:
    mg_value = mongory_value_wrap_regex(pool, (void *)rb_value);
    break;
  }
  return mg_value;
}

static mongory_value *rb_to_mongory_value_shallow_rec(mongory_memory_pool *pool, VALUE rb_value, bool converted) {
  mongory_value *mg_value = rb_to_mongory_value_primitive(pool, rb_value);
  if (mg_value) {
    mg_value->origin = (void *)rb_value;
    return mg_value;
  }

  switch (TYPE(rb_value)) {
  case T_ARRAY:
    mg_value = rb_mongory_array_wrap(pool, rb_value);
    break;

  case T_HASH:
    mg_value = rb_mongory_table_wrap(pool, rb_value);
    break;

  default:
    if (converted) {
      return rb_wrap_unsupported(pool, rb_value);
    } else {
      VALUE converted_value = rb_funcall(rb_mongory_data_converter, rb_intern("convert"), 1, rb_value);
      if (converted_value != rb_value) {
        rb_mongory_memory_pool_t *rb_pool = (rb_mongory_memory_pool_t *)pool;
        if (rb_pool && rb_pool->scratch_refs_ptr) {
          if (NIL_P(*rb_pool->scratch_refs_ptr)) {
            *rb_pool->scratch_refs_ptr = rb_ary_new();
          }
          rb_ary_push(*rb_pool->scratch_refs_ptr, converted_value);
        }
      }
      mongory_value *res = rb_to_mongory_value_shallow_rec(pool, converted_value, true);
      RB_GC_GUARD(converted_value);
      return res;
    }
  }
  if (mg_value) {
    mg_value->origin = (void *)rb_value;
  }
  return mg_value;
}

mongory_value *rb_to_mongory_value_shallow(mongory_memory_pool *pool, VALUE rb_value) {
  return rb_to_mongory_value_shallow_rec(pool, rb_value, false);
}

static int hash_foreach_deep_convert_cb(VALUE key, VALUE val, VALUE ptr) {
  hash_conv_ctx *ctx = (hash_conv_ctx *)ptr;
  rb_mongory_memory_pool_t *rb_pool = (rb_mongory_memory_pool_t *)ctx->pool;
  rb_mongory_matcher_t *owner = rb_pool->owner;
  mongory_table *store_map;
  char *key_str;
  if (SYMBOL_P(key)) {
    key_str = (char *)rb_id2name(SYM2ID(key));
    store_map = owner->symbol_map;
  } else {
    if (!RB_TYPE_P(key, T_STRING)) {
      key = rb_obj_as_string(key);
    }
    key_str = StringValueCStr(key);
    store_map = owner->string_map;
  }
  mongory_value *store = mongory_value_wrap_u(ctx->pool, NULL);
  if (!store) {
    return ST_STOP;
  }
  store->origin = (void *)key;
  store_map->set(store_map, key_str, store);
  owner->mark_list->push(owner->mark_list, store);
  mongory_value *cval = rb_to_mongory_value_deep(ctx->pool, val);
  if (!cval) {
    return ST_STOP;
  }
  ctx->table->set(ctx->table, key_str, cval);
  RB_GC_GUARD(key);
  return ST_CONTINUE;
}

static mongory_value *rb_to_mongory_value_deep_rec(mongory_memory_pool *pool, VALUE rb_value, bool converted) {
  mongory_value *mg_value = rb_to_mongory_value_primitive(pool, rb_value);
  if (mg_value) {
    mg_value->origin = (void *)rb_value;
    return mg_value;
  }
  switch (TYPE(rb_value)) {
  case T_ARRAY: {
    mongory_array *array = mongory_array_new(pool);
    if (!array) return NULL;

    for (long i = 0; i < RARRAY_LEN(rb_value); i++) {
      mongory_value *elem = rb_to_mongory_value_deep(pool, RARRAY_AREF(rb_value, i));
      if (!elem || !array->push(array, elem)) {
        return NULL;
      }
    }
    mg_value = mongory_value_wrap_a(pool, array);
    break;
  }

  case T_HASH: {
    mongory_table *table = mongory_table_new(pool);
    if (!table) return NULL;

    hash_conv_ctx ctx = {table, pool};
    rb_hash_foreach(rb_value, hash_foreach_deep_convert_cb, (VALUE)&ctx);

    mg_value = mongory_value_wrap_t(pool, table);
    break;
  }

  default:
    if (converted) {
      return rb_wrap_unsupported(pool, rb_value);
    } else {
      VALUE converted_value = rb_funcall(rb_mongory_data_converter, rb_intern("convert"), 1, rb_value);
      if (converted_value != rb_value) {
        rb_mongory_memory_pool_t *rb_pool = (rb_mongory_memory_pool_t *)pool;
        rb_mongory_matcher_t *owner = rb_pool ? rb_pool->owner : NULL;
        if (owner && owner->mark_list) {
          mongory_value *mark_entry = mongory_value_wrap_u(pool, NULL);
          if (mark_entry) {
            mark_entry->origin = (void *)converted_value;
            owner->mark_list->push(owner->mark_list, mark_entry);
          }
        }
      }
      mongory_value *res = rb_to_mongory_value_deep_rec(pool, converted_value, true);
      if (res) {
        res->origin = (void *)rb_value;
      }
      RB_GC_GUARD(converted_value);
      return res;
    }
  }
  if (mg_value) {
    mg_value->origin = (void *)rb_value;
  }
  return mg_value;
}

mongory_value *rb_to_mongory_value_deep(mongory_memory_pool *pool, VALUE rb_value) {
  return rb_to_mongory_value_deep_rec(pool, rb_value, false);
}

static mongory_value *rb_mongory_table_get(mongory_table *self, char *key) {
  rb_mongory_table_t *table = (rb_mongory_table_t *)self;
  VALUE rb_hash = table->rb_hash;
  VALUE rb_value = Qundef;

  VALUE key_str = rb_mongory_cache_fetch_string(table->owner, key);
  rb_value = rb_hash_lookup2(rb_hash, key_str, Qundef);

  if (rb_value == Qundef) {
    VALUE key_sym = rb_mongory_cache_fetch_symbol(table->owner, key);
    rb_value = rb_hash_lookup2(rb_hash, key_sym, Qundef);
  }

  if (rb_value == Qundef) {
    return NULL;
  }
  return rb_to_mongory_value_shallow(table->base.pool, rb_value);
}

typedef struct {
  mongory_memory_pool *pool;
  void *acc;
  mongory_table_each_pair_callback_func callback;
  bool completed;
} rb_table_each_ctx_t;

static int rb_mongory_table_each_cb(VALUE key, VALUE val, VALUE arg) {
  rb_table_each_ctx_t *ctx = (rb_table_each_ctx_t *)arg;
  VALUE key_str = Qnil;
  const char *key_cstr;
  if (RB_TYPE_P(key, T_SYMBOL)) {
    key_cstr = rb_id2name(rb_sym2id(key));
  } else if (RB_TYPE_P(key, T_STRING)) {
    key_cstr = StringValueCStr(key);
  } else {
    key_str = rb_funcall(key, rb_intern("to_s"), 0);
    key_cstr = StringValueCStr(key_str);
  }
  mongory_value *mg_val = rb_to_mongory_value_shallow(ctx->pool, val);
  bool cont = mg_val && ctx->callback((char *)key_cstr, mg_val, ctx->acc);
  RB_GC_GUARD(key_str);
  if (!cont) {
    ctx->completed = false;
    return ST_STOP;
  }
  return ST_CONTINUE;
}

static bool rb_mongory_table_each(mongory_table *self, void *acc, mongory_table_each_pair_callback_func callback) {
  rb_mongory_table_t *table = (rb_mongory_table_t *)self;
  rb_table_each_ctx_t ctx = {
    .pool = self->pool,
    .acc = acc,
    .callback = callback,
    .completed = true,
  };
  rb_hash_foreach(table->rb_hash, rb_mongory_table_each_cb, (VALUE)&ctx);
  return ctx.completed;
}

mongory_value *rb_mongory_table_wrap(mongory_memory_pool *pool, VALUE rb_hash) {
  rb_mongory_table_t *table = MG_ALLOC_PTR(pool, rb_mongory_table_t);
  if (!table) {
    return NULL;
  }
  memset(table, 0, sizeof(rb_mongory_table_t));
  rb_mongory_memory_pool_t *rb_pool = (rb_mongory_memory_pool_t *)pool;
  table->base.pool = pool;
  table->base.get = rb_mongory_table_get;
  table->base.each = rb_mongory_table_each;
  table->rb_hash = rb_hash;
  table->base.count = RHASH_SIZE(rb_hash);
  table->owner = rb_pool->owner;
  mongory_value *mg_value = mongory_value_wrap_t(pool, &table->base);
  if (!mg_value) {
    return NULL;
  }
  mg_value->origin = (void *)rb_hash;
  mg_value->to_str = rb_mongory_value_to_cstr;
  return mg_value;
}

static mongory_value *rb_mongory_array_get(mongory_array *self, size_t index) {
  rb_mongory_array_t *array = (rb_mongory_array_t *)self;
  VALUE rb_array = array->rb_array;
  if (index >= (size_t)RARRAY_LEN(rb_array)) {
    return NULL;
  }
  VALUE rb_value = rb_ary_entry(rb_array, index);
  return rb_to_mongory_value_shallow(self->pool, rb_value);
}

static bool rb_mongory_array_each(mongory_array *self, void *acc, mongory_array_callback_func callback) {
  rb_mongory_array_t *array = (rb_mongory_array_t *)self;
  VALUE rb_array = array->rb_array;
  long len = RARRAY_LEN(rb_array);
  for (long i = 0; i < len; i++) {
    mongory_value *mg_val = rb_to_mongory_value_shallow(self->pool, rb_ary_entry(rb_array, i));
    if (!callback(mg_val, acc)) {
      return false;
    }
  }
  return true;
}

mongory_value *rb_mongory_array_wrap(mongory_memory_pool *pool, VALUE rb_array) {
  rb_mongory_array_t *array = MG_ALLOC_PTR(pool, rb_mongory_array_t);
  if (!array) {
    return NULL;
  }
  memset(array, 0, sizeof(rb_mongory_array_t));
  array->base.pool = pool;
  array->base.get = rb_mongory_array_get;
  array->base.each = rb_mongory_array_each;
  array->rb_array = rb_array;
  array->base.count = RARRAY_LEN(rb_array);
  mongory_value *mg_value = mongory_value_wrap_a(pool, &array->base);
  if (!mg_value) {
    return NULL;
  }
  mg_value->origin = (void *)rb_array;
  mg_value->to_str = rb_mongory_value_to_cstr;
  return mg_value;
}

static VALUE rb_mongory_build_string_key(const char *key) {
  return rb_utf8_str_new_cstr(key);
}

static VALUE rb_mongory_build_symbol_key(const char *key) {
  rb_encoding *enc = rb_utf8_encoding();
  long len = (long)strlen(key);
  ID id = rb_check_id_cstr(key, len, enc);
  if (!id) id = rb_intern3(key, len, enc);
  return ID2SYM(id);
}

static VALUE rb_mongory_cache_fetch_key(rb_mongory_matcher_t *owner, mongory_table *map, const char *key,
                                        VALUE (*build_fn)(const char *)) {
  if (!owner || !map) {
    return build_fn(key);
  }
  mongory_memory_pool_lock(owner->pool);
  mongory_value *v = map->get(map, (char *)key);
  if (v && v->origin) {
    VALUE cached = (VALUE)v->origin;
    mongory_memory_pool_unlock(owner->pool);
    return cached;
  }
  mongory_memory_pool_unlock(owner->pool);

  VALUE built = build_fn(key);

  mongory_memory_pool_lock(owner->pool);
  v = map->get(map, (char *)key);
  if (v && v->origin) {
    VALUE cached = (VALUE)v->origin;
    mongory_memory_pool_unlock(owner->pool);
    RB_GC_GUARD(built);
    return cached;
  }
  mongory_value *store = mongory_value_wrap_u(owner->pool, NULL);
  if (store) {
    store->origin = (void *)built;
    map->set(map, (char *)key, store);
    if (owner->mark_list) {
      owner->mark_list->push(owner->mark_list, store);
    }
  }
  mongory_memory_pool_unlock(owner->pool);
  RB_GC_GUARD(built);
  return built;
}

VALUE rb_mongory_cache_fetch_string(rb_mongory_matcher_t *owner, const char *key) {
  return rb_mongory_cache_fetch_key(owner, owner ? owner->string_map : NULL, key, rb_mongory_build_string_key);
}

VALUE rb_mongory_cache_fetch_symbol(rb_mongory_matcher_t *owner, const char *key) {
  return rb_mongory_cache_fetch_key(owner, owner ? owner->symbol_map : NULL, key, rb_mongory_build_symbol_key);
}
