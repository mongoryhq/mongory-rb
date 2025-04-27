#include "ruby.h"

static VALUE mongory_ext_hello(VALUE self) {
  printf("Hello world!\n");
  return Qnil;
}

static VALUE mongory_ext_hello_with_arg(VALUE self, VALUE arg) {
  printf("Hello world with arg: %s\n", rb_string_value_cstr(&arg));
  return Qnil;
}

static VALUE mongory_equal(VALUE self, VALUE a, VALUE b) {
  if (a == b) return Qtrue;

  if (FIXNUM_P(a) && FIXNUM_P(b)) {
    return (NUM2LONG(a) == NUM2LONG(b)) ? Qtrue : Qfalse;
  }

  return rb_funcall(a, rb_intern("=="), 1, b);
}

void Init_mongory_ext(void) {
  VALUE mongory = rb_const_get(rb_cObject, rb_intern("Mongory"));

  rb_define_singleton_method(mongory, "hello", mongory_ext_hello, 0);
  rb_define_singleton_method(mongory, "hello_with_arg", mongory_ext_hello_with_arg, 1);
  rb_define_module_function(mongory, "eq", mongory_equal, 2);
}
