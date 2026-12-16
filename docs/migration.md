# Migration Guide

## Upgrading from `mongory` v0.x / v1.x to v2.0.0

`mongory-rb v2.0.0` removes the Pure-Ruby built-in matcher engine and unifies on the C99 `mongory-core` native extension as the sole engine.

| v0.x / v1.x | v2.0.0 |
|---|---|
| `Mongory::CMatcher` / `Mongory::QueryMatcher` | `Mongory::Matcher` |
| `Mongory::CQueryBuilder` | `Mongory::QueryBuilder` (now backed by `Mongory::Matcher` directly) |
| `records.mongory.c.where(...)` | `records.mongory.where(...)` |
| `Mongory.enable_c_extension_by_default!` / `disable_c_extension_by_default!` / `c_extension_by_default?` | Removed (C engine is always active) |
| `Mongory.debugger` / `Mongory::Utils::Debugger` | Removed (use `#explain`, `#explain_tree`, `#trace`, `#trace_tree`) |
| Pure-Ruby fallback when `mongory_ext` is missing | Removed (`require 'mongory'` raises `LoadError` if native extension is missing) |

Custom Ruby matchers subclassing `Mongory::Matchers::AbstractMatcher`, `Mongory::Matchers.register`, `Mongory.enable_symbol_snippets!`, and all `Converters` remain supported without changes.

### Recent v2.x API Additions & Alignment

- **Unified `explain_tree` / `trace_tree` schema**: Nodes now use `snake_case` Symbol keys matching `mongory-spec` (`:kind`, `:label`, `:priority`, `:status => 'pass' | 'fail' | 'skip'`, `:value`, `:children`) instead of the legacy `:name` / `:condition` / `:result => :pass` keys.
- **String formatters**: Use `#explain_str` and `#trace_str` (on both `Matcher` and `QueryBuilder`) to capture formatted strings without writing to `STDOUT`. `#explain` and `#trace` continue to print to `STDOUT`.
- **Lazy `#limit` & pure `#explain_tree`**: `QueryBuilder#limit` now applies lazily during iteration instead of eagerly calling `take(count)`, and `QueryBuilder#explain_tree` no longer touches `@records.first`.
- **Constant spelling**: `Mongory::ClassExtention` was renamed to `Mongory::ClassExtension` (`ClassExtention` remains defined as a backward-compatible alias).

---

## From Array#select
```ruby
# Before
records.select { |r| r['age'] >= 18 && r['status'] == 'active' }

# After
records.mongory.where(:age.gte => 18, status: 'active')
```

## From ActiveRecord
```ruby
# Before
indexed_query.where("age >= ? AND status = ?", 18, 'active')

# After
indexed_query.mongory.where(:age.gte => 18, status: 'active')
```

## From MongoDB
```ruby
# Before (MongoDB)
users.where(:age.gte => 18, status: 'active')

# After (Mongory)
users.mongory.where(:age.gte => 18, status: 'active')

# Just the same.
```
