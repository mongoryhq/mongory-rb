# mongory-rb API Guide

This guide covers the public Ruby API of `mongory`: top-level entrypoints, `Mongory::Matcher`, `Mongory::QueryBuilder`, string and structured `explain`/`trace` APIs, compile limits, and extension hooks.

## Top-Level Entrypoints

```ruby
require 'mongory'

# Compile a reusable, thread-safe Matcher
matcher = Mongory.compile({ age: { '$gte' => 18 } }, max_depth: 32, max_nodes: 1024)
matcher = Mongory.compile(:age.gte => 18, active: true) # bare hash form

# One-shot check
Mongory.match?({ 'age' => { '$gte' => 18 } }, { 'age' => 21 }) # => true

# Build a chainable QueryBuilder over any Enumerable
query = Mongory.query(records, context: ctx, max_depth: 32, max_nodes: 1024)
```

`Mongory.build_matcher` and `Mongory.build_query` remain aliases for `compile` and `query`.

To add `#mongory` directly onto collection classes (for example `Array` or `ActiveRecord::Relation`):

```ruby
Mongory.register(Array)
# Or include Mongory::ClassExtension directly (`Mongory::ClassExtention` is kept as an alias)
```

## `Mongory::Matcher`

`Matcher` compiles a condition once into a C99 `mongory-core` matcher tree and can be shared across Ruby threads for `match?`.

```ruby
matcher = Mongory::Matcher.new(
  { 'age' => { '$gte' => 18 }, 'tags' => 'ruby' },
  context: Mongory::Utils::Context.new, # optional context for custom matchers
  max_depth: 32,                        # default: 64 (0 = unlimited)
  max_nodes: 1024                       # default: 4096 (0 = unlimited)
)

matcher.match?('age' => 25, 'tags' => %w(ruby go)) # => true
records.select(&matcher)                           # Matcher#to_proc
matcher.condition                                  # normalized condition Hash
matcher.context                                    # Mongory::Utils::Context
```

> Note: `Matcher` forbids `dup` and `clone` because it owns a native C arena memory pool.

### Explain & Trace on `Matcher`

| Method | Behavior |
|---|---|
| `matcher.explain_tree` | Returns structured `Hash` following the unified `snake_case` schema (Symbol keys) |
| `matcher.explain_str` | Returns formatted plan tree `String` without writing to `STDOUT` |
| `matcher.explain` | Prints `explain_str` to `STDOUT` |
| `matcher.trace_tree(record)` | Evaluates `record` and returns structured trace `Hash` |
| `matcher.trace_str(record, colorful: true)` | Returns formatted trace `String` (`colorful: false` omits ANSI escapes) |
| `matcher.trace(record)` | Prints `trace_str(record)` to `STDOUT` and returns `Boolean` match result |

## `Mongory::QueryBuilder`

`QueryBuilder` includes `Enumerable` and returns a new builder on every chaining call without mutating the original builder.

### Chaining Methods

- `where(condition)` / `and(*conditions)` — adds `$and` conditions
- `or(*conditions)` — combines with top-level `$or`
- `any_of(*conditions)` — nests an `$or` branch inside `$and`
- `nor(*conditions)` — nests a `$nor` branch inside `$and`
- `not(condition)` — negates via `$not`
- `in(field_map)` / `nin(field_map)` — shorthand for `$in` / `$nin`
- `limit(count)` — **lazy** cap enforced during `#each`, `#trace`, and `#trace_tree` (does not eagerly materialize `Enumerator`s or break `.limit(5).where(...)` chaining)
- `pluck(field, *fields)` — extracts single values or arrays of values from matching records; handles symbol/string key normalization on `Hash`es and dot paths such as `'profile.city'` or `'tags.0'`
- `with_context(hash)` — merges key/value pairs into the custom matcher `context.config`
- `raw_condition` — returns the compiled condition `Hash`

```ruby
names = records.mongory
  .where(:active => true)
  .nor({ role: 'banned' }, { role: 'bot' })
  .limit(10)
  .pluck('profile.name')
```

### Explain & Trace on `QueryBuilder`

- `query.explain_tree` — pure inspection of the compiled matcher tree (does **not** touch `@records` or call `#first`)
- `query.explain_str` / `query.explain` — formatted plan string / print to `STDOUT`
- `query.trace_tree` (optional block) — returns `Array<Hash>` of trace trees up to `@limit` matches; yields matched records if a block is given
- `query.trace_str(colorful: true)` — returns joined formatted trace strings without printing to `STDOUT`
- `query.trace { |record| ... }` — prints each evaluated record's trace and yields matching records (returns an `Enumerator` when no block is given)

## Unified Explain & Trace Tree Schema

`explain_tree` and `trace_tree` return Symbol-keyed Ruby `Hash`es conforming to the cross-language [`mongory-spec` schema](https://github.com/mongoryhq/mongory-spec/blob/main/docs/explain-trace-schema.md) in `snake_case`:

```ruby
{
  kind: 'field',          # 'and' | 'or' | 'nor' | 'not' | 'field' | 'elem_match' | 'every' | 'array_record' | 'operator' | 'custom' | 'literal'
  label: 'Field("age")',
  priority: 1.0,
  order: 0,               # optional
  operator: '$gte',       # optional (operator / custom nodes)
  field: 'age',           # optional (field nodes)
  status: 'pass',         # trace_tree only: 'pass' | 'fail' | 'skip'
  exists: true,           # optional (trace_tree)
  value: 25,              # optional (trace_tree)
  value_text: '25',       # optional (trace_tree)
  detail: '...',          # optional (trace_tree)
  children: [...]
}
```

## Configuration, Converters & Custom Matchers

Configure converters, symbol snippets, and class extensions in `Mongory.configure` (for Rails apps, run `rails g mongory:install`):

```ruby
Mongory.configure do |mc|
  mc.enable_symbol_snippets!
  mc.register(Array)

  mc.data_converter.configure do |dc|
    dc.register(Money) { |m| m.cents }
  end

  mc.key_converter.configure do |kc|
    kc.register(MyKey) { |k| k.to_s }
  end
end
```

`DataConverter` automatically handles `Time` and `DateTime` via `#iso8601`, `Symbol` and `Date` via `#to_s`, and objects responding to `#as_json`. For custom matchers, subclass `Mongory::Matchers::AbstractMatcher` and register with `Mongory::Matchers.register(:method_name, '$operatorName', MyMatcher)`.
