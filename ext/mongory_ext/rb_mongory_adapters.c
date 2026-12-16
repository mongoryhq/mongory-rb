/**
 * @file rb_mongory_adapters.c
 * @brief Bridges mongory-core regex, value converter, and custom matcher hooks to Ruby.
 */
#include "mongory_ext_internal.h"
#include "mongory-core/src/foundations/memory_pool_private.h"

// Replaces a string pattern with its compiled Regexp so later matches reuse it,
// keeping `pattern->origin` unchanged while marking the cached Regexp in `owner->mark_list`.
static VALUE rb_mongory_regex_cache(mongory_memory_pool *pool, mongory_value *pattern, VALUE rb_re) {
  rb_mongory_memory_pool_t *rb_pool = (rb_mongory_memory_pool_t *)pool;
  rb_mongory_matcher_t *owner = rb_pool ? rb_pool->owner : NULL;
  if (owner && owner->pool) {
    mongory_memory_pool_lock(owner->pool);
  }
  if (pattern->type == MONGORY_TYPE_REGEX && pattern->data.regex) {
    VALUE cached = (VALUE)pattern->data.regex;
    if (owner && owner->pool) {
      mongory_memory_pool_unlock(owner->pool);
    }
    return cached;
  }
  mongory_memory_pool *pattern_pool = pattern->pool;
  void *orig_origin = pattern->origin;
  mongory_value *temp_value = mongory_value_wrap_regex(pool, (void *)rb_re);
  if (temp_value) {
    memcpy(pattern, temp_value, sizeof(mongory_value));
    pattern->pool = pattern_pool;
    pattern->origin = orig_origin;
    if (owner && owner->pool && owner->mark_list) {
      mongory_value *mark_entry = mongory_value_wrap_u(owner->pool, NULL);
      if (mark_entry) {
        mark_entry->origin = (void *)rb_re;
        owner->mark_list->push(owner->mark_list, mark_entry);
      }
    }
  }
  if (owner && owner->pool) {
    mongory_memory_pool_unlock(owner->pool);
  }
  RB_GC_GUARD(rb_re);
  return rb_re;
}

static bool rb_mongory_regex_match_adapter(mongory_memory_pool *pool, mongory_value *pattern, mongory_value *value) {
  if (!pattern || !value || value->type != MONGORY_TYPE_STRING) {
    return false;
  }

  VALUE rb_str = (VALUE)value->origin;
  VALUE rb_re = Qnil;

  if (pattern->type == MONGORY_TYPE_REGEX && pattern->data.regex) {
    rb_re = (VALUE)pattern->data.regex;
  } else if (pattern->type == MONGORY_TYPE_STRING && pattern->origin && RB_TYPE_P((VALUE)pattern->origin, T_STRING)) {
    rb_re = rb_mongory_regex_cache(pool, pattern, rb_funcall(rb_cRegexp, rb_intern("new"), 1, (VALUE)pattern->origin));
  } else {
    return false;
  }

  VALUE matched = rb_funcall(rb_re, rb_intern("match?"), 1, rb_str);
  return RTEST(matched);
}

// Regex adapter for `$options` (validated by core to i, m, s). Ruby's `^`/`$`
// already match at line boundaries, so only i and s need flags; Ruby's
// MULTILINE is MongoDB's `s`. Core rejects `$options` on a compiled regex, so
// pattern is a string until the first match caches it.
static bool rb_mongory_regex_options_match_adapter(mongory_memory_pool *pool, mongory_value *pattern,
                                                   const char *options, mongory_value *value) {
  if (!pattern || !value || value->type != MONGORY_TYPE_STRING) {
    return false;
  }
  if (pattern->type == MONGORY_TYPE_STRING && pattern->origin && RB_TYPE_P((VALUE)pattern->origin, T_STRING)) {
    int flags = 0;
    for (const char *flag = options; *flag; flag++) {
      if (*flag == 'i') {
        flags |= NUM2INT(rb_const_get(rb_cRegexp, rb_intern("IGNORECASE")));
      } else if (*flag == 's') {
        flags |= NUM2INT(rb_const_get(rb_cRegexp, rb_intern("MULTILINE")));
      }
    }
    rb_mongory_regex_cache(pool, pattern,
                           rb_funcall(rb_cRegexp, rb_intern("new"), 2, (VALUE)pattern->origin, INT2FIX(flags)));
  }
  return rb_mongory_regex_match_adapter(pool, pattern, value);
}

static char *rb_mongory_regex_stringify_adapter(mongory_memory_pool *pool, mongory_value *pattern) {
  if (!pool || !pattern || pattern->type != MONGORY_TYPE_REGEX || !pattern->data.regex) {
    return NULL;
  }
  if (pattern->origin && RB_TYPE_P((VALUE)pattern->origin, T_STRING)) {
    VALUE rb_origin = (VALUE)pattern->origin;
    const char *raw = StringValueCStr(rb_origin);
    size_t len = strlen(raw);
    char *quoted = (char *)MG_ALLOC(pool, len + 3);
    if (!quoted) {
      return NULL;
    }
    quoted[0] = '"';
    memcpy(quoted + 1, raw, len);
    quoted[len + 1] = '"';
    quoted[len + 2] = '\0';
    RB_GC_GUARD(rb_origin);
    return quoted;
  }
  VALUE rb_re = (VALUE)pattern->data.regex;
  VALUE rb_str = rb_funcall(rb_re, rb_intern("inspect"), 0);
  const char *cstr = StringValueCStr(rb_str);
  char *copy = rb_mongory_pool_strdup(pool, cstr);
  RB_GC_GUARD(rb_str);
  return copy;
}

static mongory_matcher_custom_context *rb_mongory_custom_matcher_build(const char *key, mongory_value *condition, void *ctx) {
  mongory_memory_pool *pool = condition->pool;
  rb_mongory_memory_pool_t *rb_pool = (rb_mongory_memory_pool_t *)pool;
  rb_mongory_matcher_t *owner = rb_pool->owner;
  VALUE matcher_class = rb_funcall(rb_mongory_m_matchers, rb_intern("lookup"), 1,
                                   rb_mongory_cache_fetch_string(owner, key));
  if (matcher_class == Qnil) {
    return NULL;
  }
  VALUE kw_hash = rb_hash_new();
  rb_hash_aset(kw_hash, ID2SYM(rb_intern("context")), (VALUE)ctx);

#ifdef RB_PASS_KEYWORDS
  VALUE argv_new[2] = { (VALUE)condition->origin, kw_hash };
  VALUE matcher = rb_funcallv_kw(matcher_class, rb_intern("new"), 2, argv_new, RB_PASS_KEYWORDS);
#else
  VALUE matcher = rb_funcall(matcher_class, rb_intern("new"), 2, (VALUE)condition->origin, kw_hash);
#endif

  if (matcher == Qnil) {
    return NULL;
  }
  mongory_value *matcher_value = mongory_value_wrap_u(pool, NULL);
  if (!matcher_value) {
    return NULL;
  }
  matcher_value->origin = (void *)matcher;
  owner->mark_list->push(owner->mark_list, matcher_value);
  RB_GC_GUARD(matcher);

  char *copied_name = rb_mongory_pool_strdup(pool, key);

  mongory_matcher_custom_context *return_ctx = MG_ALLOC_PTR(pool, mongory_matcher_custom_context);
  if (return_ctx == NULL) {
    return NULL;
  }
  return_ctx->name = copied_name ? copied_name : key;
  return_ctx->external_matcher = (void *)matcher;
  return return_ctx;
}

static bool rb_mongory_custom_matcher_match(void *ruby_matcher, mongory_value *value) {
  VALUE matcher = (VALUE)ruby_matcher;
  VALUE arg = Qnil;
  if (value != NULL) {
    if (value->origin) {
      arg = (VALUE)value->origin;
    } else if (value->type == MONGORY_TYPE_INT) {
      arg = LL2NUM(value->data.i);
    }
  }
  VALUE match_result = rb_funcall(matcher, rb_intern("match?"), 1, arg);
  return RTEST(match_result);
}

static bool rb_mongory_custom_matcher_lookup(const char *key, void *extern_ctx) {
  (void)extern_ctx;
  VALUE matcher_class = rb_funcall(rb_mongory_m_matchers, rb_intern("lookup"), 1, rb_str_new_cstr(key));
  return RTEST(matcher_class);
}

void rb_mongory_register_adapters(void) {
  mongory_regex_func_set(rb_mongory_regex_match_adapter);
  mongory_regex_options_func_set(rb_mongory_regex_options_match_adapter);
  mongory_regex_stringify_func_set(rb_mongory_regex_stringify_adapter);

  mongory_custom_matcher_match_func_set(rb_mongory_custom_matcher_match);
  mongory_custom_matcher_build_func_set(rb_mongory_custom_matcher_build);
  mongory_custom_matcher_lookup_func_set(rb_mongory_custom_matcher_lookup);
}
