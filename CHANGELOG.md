# Changelog

## [2.3.0] - 2026-12-18

### Added
- **Unified `explain_tree` / `trace_tree` schema** aligned with `mongory-spec` and other Mongory engines, plus string formatters (`explain_str`, `trace_str`).
- **Lazy `limit`** on `QueryBuilder` and **per-compile options** (`max_depth:`, `max_nodes:`) wired through `mongory-core`.
- **Complete RBS type definitions** in `sig/mongory.rbs` and API reference in `docs/api.md`.

### Changed
- **Synced `ext/mongory_ext/mongory-core` submodule to `v0.6.0`** (per-compile options, unified tree schema, `const char *` header signatures).

### Removed
- Removed the misspelled `ClassExtention` alias (use `ClassExtension`).

## [2.2.1] - 2026-12-12

### Performance & Memory
- **Synced `ext/mongory_ext/mongory-core` submodule to `v0.5.0`**: smaller initial arena chunks (512 B), independent large nodes for oversized allocations, flat `composite->children` arrays, and staticized builtin operator mapping (no `mongory_init` call needed).
- **Oversized scratch pool eviction**: drop per-thread scratch pools above 1 MiB on release instead of retaining peak spike memory across matches.

### Development & CI
- Untracked `Gemfile.lock` so gem development and CI do not pin an outdated Bundler version.
- Added `benchmark` to the `:test` group for Ruby 4.0 and pinned `rubocop-ast` (`~> 1.30.0`) for Ruby 2.7 compatibility.

## [2.2.0] - 2026-12-04

### Added
- **`$nor` operator** through `mongory-core`, plus `QueryBuilder#nor(*conditions)`.
- **Memory accounting**: native matchers report their pool memory to the Ruby GC (`TypedData` `dsize`).

### Changed
- **`null` means explicit null or a missing key (`mongory-spec v0.5.0`)**: `'$eq' => nil` and a `nil` item in `$in` now match a missing key, like literal `nil`. `'$ne' => nil` and `$nin` with `nil` exclude missing keys and, on a path through an array, fail when any element lacks the key.
- **Missing parents**: a nested field whose parent is missing or not an object now counts as missing for every operator (before, only `$exists: false` and literal `nil` did). For example `{ 'a.b' => { '$ne' => 7 } }` matches `{}` and `{ 'a' => 1 }`.
- **Dotted-key expansion moved into `mongory-core`**: `KeyConverter` no longer splits keys in Ruby. `\.` escapes are handled the same way as in every other Mongory implementation.
- **Operator priority weights** are tuned (via `mongory-core`) so cheap checks run before array scans. Results do not change, but `explain` / `trace` ordering may.
- Synced the `ext/mongory_ext/mongory-core` submodule to `v0.4.0`.

### Removed
- `Mongory::Converters::Converted::Hash#deep_merge` (use `#deep_merge!` on a `dup`). With ActiveSupport loaded, `deep_merge` now falls back to the ActiveSupport implementation.
- `Mongory::Utils::Context#to_hash`.
- Unused converter hooks in the C extension.

### Fixed

- **Empty `$elemMatch` on array fields**: `{ 'tags' => { '$elemMatch' => {} } }` matched `{ 'tags' => [] }`. An explicit `$elemMatch` now always needs an element, even when its condition is empty, as the top-level form already did.
- Hardened GC/trace safety, custom matcher `NULL` values, and converter edge cases.

### Packaging
- Release builds true per-arch native gems and smoke-tests a clean-room install on all 8 platforms.

### Docs
- README links the full [Differences from MongoDB](https://github.com/mongoryhq/mongory-spec/blob/main/docs/mongodb-differences.md) page.

### Internal
- Custom matcher lookup uses `mongory-core`'s `extern_ctx` ABI, and a redundant GC mark was dropped.
- Stdlib `Coverage` gate at 95%, plus `diff-cover` on new code.

## [2.1.1] - 2026-11-25

### Performance
- **O(1) `$in` / `$nin` Hash Lookup (`mongory-core v0.3.1`)**: Bumped `mongory-core` submodule to `v0.3.1`, adding an immutable, arena-allocated, type-bucketed O(1) hash set for `$in` / `$nin` arrays with 16+ items (~15x speedup on 500-item `$in`, ~840x faster than `Mongoid::Matcher` in local benchmarks).

### Docs & Benchmarks
- Added optional `Mongoid::Matcher` comparison to `script/bench.rb` and updated `docs/performance.md`.

## [2.1.0] - 2026-11-23

### Added
- **`Mongory.compile` & `Mongory.query`**: Added `Mongory.compile(condition)` (alias `build_matcher`) and `Mongory.query(records)` (alias `build_query`) as primary entry points aligned across the Mongory ecosystem.

### Fixes
- **C Extension Load Verification & Source-Gem Fallback (`lib/mongory.rb`)**: Fall back to `require 'mongory_ext'` when precompiled `core/<abi>/mongory_ext` is absent (supporting source-gem installs), and verify that `Mongory::Matcher#match?` is defined before reopening `Mongory::Matcher` so stale or incompatible C extensions fail fast with a clear `LoadError`.

## [2.0.1] - 2026-11-22

Aligns with `mongory-core` `v0.3.0` and finishes v2.0.0 cleanup.

### Fixes
- **C Extension (`rb_mongory_value.c`)**: Zero-initialize `rb_mongory_table_t` and `rb_mongory_array_t` lazy wrappers with OOM `NULL` guards and implement `.each` vtable methods (`rb_hash_foreach` / `RARRAY`) so every `mongory-core` container traversal contract is satisfied.

### Cleanup
- Removed stateful `Matcher#enable_trace`, `#disable_trace`, `#print_trace`, and no-op `Matcher.trace_result_colorful=` (all tracing uses stateless, thread-safe `#trace` / `#trace_tree`).
- Removed remaining legacy Pure-Ruby dead code (`TreeRenderer.mark_skipped`, `Utils::Context#need_convert`, `QueryBuilder#fast`, and stale `cJSON` comments).
- Synced `ext/mongory_ext/mongory-core` submodule to `v0.3.0`.

## [2.0.0] - 2026-11-22

Unifies `mongory-rb` on the `mongory-core` C99 native extension as the sole matching engine, eliminating Pure-Ruby dual-engine maintenance.

### Breaking Changes
- **C Extension Only (No Pure-Ruby Fallback)**: Removed the 22 built-in Pure-Ruby matchers, `Mongory::QueryMatcher`, `Mongory::CQueryBuilder`, and `Mongory::Utils::Debugger` (`Mongory.debugger`). Loading `mongory` now requires the compiled `mongory_ext` native extension directly.
- **Renamed `Mongory::CMatcher` → `Mongory::Matcher`**: `Mongory.build_matcher(condition)` now always returns `Mongory::Matcher`, and `Mongory.build_query(records)` / `.mongory` always return `Mongory::QueryBuilder` backed by `Mongory::Matcher`.
- **Removed C-Extension Toggle APIs**: Removed `Mongory.enable_c_extension_by_default!`, `Mongory.use_c_extension_by_default!`, `Mongory.disable_c_extension_by_default!`, `Mongory.c_extension_by_default?`, and `QueryBuilder#c`.
- **Custom Matchers Preserved**: `Mongory::Matchers::AbstractMatcher`, `Mongory::Matchers.register`, `Mongory.enable_symbol_snippets!`, and all `Converters` remain supported and bridge directly into `mongory-core`.

### Core & Maintenance
- Updated `ext/mongory_ext/mongory-core` submodule to latest `main` (`ac678b3`: OOM hardening, `MaxDepth`/`MaxNodes` safety limits, sanitizer/fuzzing CI, and macOS Universal Binary CI).

## [0.9.1] - 2026-11-18

Aligns with `mongory-core` `v0.2.1`.

### Fixes
- **`QueryMatcher` (`LiteralMatcher` & `AbstractMultiMatcher`)**:
  - Reflect lazily built `array_record_matcher` priority in `LiteralMatcher#priority` and `render_tree`.
  - Propagate priority increases up enclosing matchers (`FieldMatcher`, `NotMatcher`, `SizeMatcher`, `ElemMatchMatcher`, `EveryMatcher`, `HashConditionMatcher`, `AndMatcher`, `OrMatcher`, `ArrayRecordMatcher`, `QueryMatcher`), stably re-sort child `@matchers`, and invalidate memoized `@cached_proc` / `@debug_proc` closures so subsequent evaluations short-circuit on cheaper conditions first.
- **Core (`mongory-core` submodule `v0.2.1`)**:
  - Propagate lazy `array_record_matcher` priority delta up ancestor matchers and copy-on-write re-sort enclosing composite matchers (`mongory_matcher_resort_composite`) with atomic acquire/release publication.
- **CI**:
  - Auto-create GitHub Release after gem push in `.github/workflows/build.yml`.

## [0.9.0] - 2026-11-17

Aligns with mongory-spec `0.2.0` and `mongory-core` `v0.2.0`.

### Breaking Changes
- **Unknown operators raise `Mongory::TypeError`**: a condition key that starts with `$` and is not a registered operator (e.g. `{ age: { '$foo' => 1 } }`) is now rejected, as MongoDB does. It was previously matched as a field named `$foo`, which silently never matched.

### Features
- **`$options` for `$regex`**: `{ '$regex' => '^ab', '$options' => 'i' }` accepts the MongoDB flags `i`, `m` and `s`. Other flags, a non-string value, `$options` without `$regex`, or `$options` with a `Regexp` pattern raise `Mongory::TypeError`. On array fields, `$options` follows `$regex` into the implicit `$elemMatch`.
- **C Extension (`CMatcher`) `$options` Adapter**: registers a `$options` regex adapter with `mongory-core` so `QueryMatcher` and `CMatcher` enforce identical regex option rules.
- **Configuration & Helpers**:
  - Add `Mongory.enable_c_extension_by_default!` configuration option and Rails initializer template update.
  - Add `Mongory.build_matcher` helper returning `CMatcher` or `QueryMatcher` according to `c_extension_by_default?`.
- **MongoDB Array & Equality Alignment**:
  - Route element-level comparison operators (`$gt`, `$gte`, `$lt`, `$lte`, `$regex`, scalar `$eq`) on array records into implicit `$elemMatch`.
  - Support array element inclusion semantics in `$eq` / `$ne`, and enforce non-Hash `$elemMatch` validation.

### Fixes
- **`QueryMatcher` & Config**:
  - Expand integer/whole-float numeric equivalents in `$in` / `$nin` and guard `$elemMatch` against non-`Array` records.
  - Unify freeze behavior across converters and matchers in `Mongory.configure`.
- **C Extension (`mongory_ext`)**:
  - Refactor `mongory_ext.c` into focused modules (`rb_mongory_cmatcher.c`, `rb_mongory_value.c`, `rb_mongory_adapters.c`), switch `CMatcher` to standard `TypedData` `alloc_func` / `initialize`, forbid `initialize_copy`, and handle single bare keyword-style hash arguments on Ruby 3.0+.
  - Make per-matcher scratch pools re-entrant, thread-safe, and exception-safe using `scratch_free_list` and `rb_ensure` in `CMatcher#match?` and `CMatcher#explain`, and preserve `pattern->pool` in `rb_mongory_regex_cache`.
  - Link `-lpthread` directly in `extconf.rb` without the `mkmf` executable link probe to avoid prebuilt Linux Ruby 3.2 build failures.
  - Switch `mongory-core` submodule URL in `.gitmodules` to HTTPS and update `mongory-core` to `v0.2.0` (thread safety, `mongory_table` equality, LLP64 `ERANGE` check, and empty `$elemMatch`/`$every` array handling).

## [0.8.2] - 2026-11-14

### Features & Platform Support
- **Ruby 3.4 & 4.0 Support**: Added precompiled native gems and CI test coverage for Ruby `3.4` and `4.0` across Linux (`x86_64-linux`, `aarch64-linux`, `x86_64-linux-musl`, `aarch64-linux-musl`), macOS (`x86_64-darwin`, `arm64-darwin`), and Windows (`x64-mingw32`, `x64-mingw-ucrt`).

### Fixes
- **Key & Array Index Matching (`QueryMatcher` & `CMatcher`)**:
  - Normalize `Integer` condition keys to `String` in `KeyConverter` (consistent with `Symbol` keys), preventing `TypeError` in `CMatcher` and `NoMethodError` in `FieldMatcher`.
  - Enforce strict integer index format (`\A(?:0|-?[1-9]\d*)\z`) when matching against arrays so keys with leading zeros (e.g., `"01"`, `"-0"`) or multiline strings are treated as document field keys rather than array indices.
  - Treat valid numeric keys on `Array` records strictly as array indices in both `FieldMatcher` and `mongory-core`.
- **C Extension (`mongory_ext`)**:
  - Fix GC use-after-free crash when `$regex` condition is given as a `String` pattern by registering the compiled `Regexp` in the matcher's GC `mark_list`.
  - Fix NULL pointer dereference crash when calling `CMatcher#disable_trace` or `CMatcher#print_trace` before `enable_trace`.
  - Fix memory pool type mismatch and out-of-bounds `owner` read in `CMatcher#trace` and uninitialized `owner` pointer in `CMatcher#enable_trace`.
  - Prevent memory leaks when `CMatcher.new`, `trace`, `enable_trace`, or `disable_trace` raises `Mongory::TypeError`.
  - Coerce non-string/non-symbol hash keys in `DataConverter`-converted condition values and register them in `mark_list`.
  - Undefine default allocator (`rb_undef_alloc_func`) on `Mongory::CMatcher` to eliminate `T_DATA` allocator warnings on Ruby 3.2+.
- **Core (`mongory-core` submodule)**:
  - Fix off-by-one capacity growth condition in `mongory_array` and `mongory_table`.
  - Propagate `extern_ctx` in `mongory_matcher_field_new` so nested custom matchers receive the Ruby matcher context.
  - Sync trace state across `literal_matcher`'s `delegate_matcher` and `array_record_matcher`.
  - Return `mongory_value_compare_fail` when comparing `NaN` float/double values instead of treating `NaN` as equal.

## [0.8.1] - 2025-08-30

### Fixes
- Use `require_relative` instead of `require` for internal file loading.

### Docs & Chores
- Deprecate `QueryBuilder#fast` and update YARD documentation and README.

## [0.8.0] - 2025-08-30

### Features
- Add trace mode support to `QueryBuilder` and `CQueryBuilder`, printing trace output and resetting trace pool on each match.
- Expose `CMatcher.trace_result_colorful=` configuration option.
- Support cross-platform precompiled native gems for Linux (`x86_64`, `aarch64`, musl/glibc), macOS (`x86_64-darwin`, `arm64-darwin`), and Windows (`x64-mingw32`, `x64-mingw-ucrt`).

## [0.7.1] - 2025-08-17
### Fixes
- Linter error
- CMatcher get crash if print trace when not enable trace yet 

## [0.7.0] - 2025-08-17

### Major Changes
- Introduced Clang bridge for the C extension, wiring Ruby DSL to `mongory-core` via `Mongory::CMatcher` and `CQueryBuilder`.

### Features
- New `Mongory::CMatcher` with `match?`, `explain`, `trace`, `enable_trace`, `disable_trace`, and `print_trace`.
- New `QueryBuilder#c` to switch a Ruby query into the C fast path seamlessly.
- Regex bridging uses Ruby's `Regexp` under the hood for compatibility.
- Custom matcher bridge: core can delegate to Ruby matchers (build/match/lookup) when needed.
- Context bridge: shares `Utils::Context` between Ruby and C during matching.

### Performance
- Significant speedups for large datasets when using `CMatcher`/`CQueryBuilder`.

### Build & Tooling
- `ext/mongory_ext/extconf.rb` compiles `mongory-core` sources directly and normalizes GCC/Clang flags.
- Added explicit submodule build rules to avoid copying/linking extra artifacts.

### Docs
- Updated README to document Clang bridge usage, availability checks, and examples.

## [0.6.3] - 2025-05-27

### Major Changes
- Introduced `AbstractMultiMatcher` to unify logic for compound matchers (`$and`, `$or`, `$nor`)
- Matchers are now sorted by `priority` to improve performance (early exit in `$and`, etc.)

### Features
- Each matcher can define its own `priority` to participate in execution optimization
- `$in` and `$nin` matchers now normalize `Range` conditions into consistent matcher structures

### Fixes
- Explicitly use `::Hash` and `::Array` in `converted.rb` to avoid namespace conflicts

### Tests
- Added edge case specs for `$in` and `$nin` with `nil` and empty values

### Chores
- Ignore `.vscode/` in `.gitignore`

## [0.6.1] - 2025-04-24

### Major Changes
- Add size matcher
- $in and $nin supports range condition
- Query matcher inherits from Hash condition matcher to accept hash condition only
- Introduced Converted to mark converted data and prevent double convert

## [0.6.0] - 2025-04-23

### Major Changes
- Refactored matcher system to use Proc-based implementation
- Introduced Context system for better state management
- Optimized empty condition handling with TRUE_PROC and FALSE_PROC

### Breaking Changes
- Removed `match` method in favor of `raw_proc`
- Changed converter behavior to be executed within Proc
- Modified fallback behavior in converters

### Features
- Added Context system for better configuration management
- Improved performance with Proc caching
- Enhanced error handling in matchers
- Better support for complex query conditions

### Performance
- Optimized empty condition handling
- Reduced memory usage with Proc caching
- Improved execution speed with Proc-based implementation

### Internal
- Refactored matcher system architecture
- Improved code organization and maintainability
- Enhanced test coverage

## [0.5.0] - 2025-04-22

### Added
- Added fast mode implementation for optimized query performance
- Added Proc-based matching for efficient record filtering
- Added error handling in fast mode execution

### Changed
- Optimized query execution with compiled Proc objects
- Improved memory efficiency in record matching
- Enhanced error handling in query execution

### Fixed
- Fixed potential performance bottlenecks in record matching
- Fixed error handling in query execution

## [0.4.0] - 2025-04-20

### ✨ Added
- Support regex matching in array fields via `ArrayRecordMatcher`.
  - Example: `tags: /vip/` will now match any element inside an array.
- Publicize `MatcherGenerator#update_initializer` to allow external CLI or test usage.

### 🧹 Changed
- Refactored `ValueConverter` to use direct method reference instead of dynamic caching logic.

### 📝 Documentation
- Improved matcher generator template documentation.
  - Added usage examples and matcher tree explanation.
  - Fixed `Mongory::Debugger` references to `Mongory.debugger`.

### 💥 Breaking
- Renamed gem from `mongory-rb` to `mongory`, affecting gemspec and file references.
  - `mongory.gemspec` now used in place of `mongory-rb.gemspec`.

# Changelog

## v0.3.0

### New Features
- Added matcher generator (`rails g mongory:matcher`)
  - Automatically generates matcher class
  - Automatically generates test files
  - Automatically updates initializer
- Added performance test suite
  - Provides performance data for different data sizes
  - Includes both simple and complex query tests

### Improvements
- Improved code style configuration
- Updated documentation structure
- Optimized matcher-related code
- Enhanced key converter functionality
  - Added support for escaped dots in string keys (e.g., `"user\\.name"` or `'user\.name'`)
  - Fixed key converter registry method error
- Enhanced error handling
  - Modified error class structure
- Improved documentation generation
  - Fixed yardoc issues
  - Expanded README content

### Performance Data
- Simple queries:
  - 1000 records: ~2.5ms
  - 10000 records: ~24.5ms
  - 100000 records: ~242.5ms
- Complex queries:
  - 1000 records: ~3.2ms
  - 10000 records: ~31.5ms
  - 100000 records: ~323.0ms

### Bug Fixes
- Fixed require insertion position in matcher generator
- Fixed key converter registry method error in Mongoid patch
- Fixed support for escaped dots in key converter

## [0.2.0] 2025-04-17

### ✨ Added
- `Matchers.register(method_sym, operator, klass)` API for registering custom operator matchers
- `Matchers.enable_symbol_snippets!` opt-in method to enable query snippets like `:age.gt`
- `Matchers::Validator` module for safe matcher registration validation
- `Matchers::Registry` struct to encapsulate method/operator mapping with Symbol patching
- All built-in matchers (`$regex`, `$or`, `$present`, etc.) now use declarative self-registration via `register(...)`

### 🛠️ Changed
- Matcher lookup is now routed through `Matchers.lookup(operator)` instead of hardcoded branches
- Symbol snippet patching is now explicitly opt-in and will never override existing methods

### 💥 Breaking (if applies)
- If any external code relies on internal matcher instantiation logic, it should switch to using `Matchers.register`

### 🔒 Security / Safety
- All Symbol patching is guarded via `method_defined?` check to prevent conflict with Mongoid or user extensions

## [0.1.0] 2025-04-17
- Rename Mongory to Mongory-rb and reset version to v0.1.0

## [2.0.0-beta.2] - 2025-04-16

### Changed
- Refactored all converter classes (`DataConverter`, `KeyConverter`, `ValueConverter`, `ConditionConverter`) into singleton classes inheriting from `AbstractConverter`
- Introduced `default_registrations` hook method to encapsulate converter setup logic internally
- Migrated fallback logic into `initialize`, removed reliance on `instance_eval`
- Renamed `converter_builder.rb` to `abstract_converter.rb`
- Refactored `Debugger` into a singleton class with `include Singleton`
- Moved `Debugger`'s setup logic into `initialize`
- All references to converters and debugger updated to use `.instance`

### Breaking Changes
- Removed support for direct `.convert(...)` calls on converter constants (e.g., `KeyConverter.convert`); use `.instance.convert(...)` instead
- Removed `.configure` DSL on `ConditionConverter`; use `default_registrations` override instead
- Replaced `Debugger.method` access with `Debugger.instance.method`

## [2.0.0-beta.1] - Unreleased - 2025-4-16

### ⚠️ Breaking Changes
- Renamed `DefaultMatcher` to `LiteralMatcher`
- Renamed `ConditionMatcher` to `HashConditionMatcher`
- Renamed `CollectionMatcher` to `ArrayRecordMatcher`
- Matcher behavior now enforces diggable structure for field access
- Query no longer matches `nil` as a valid document; field conditions (like `a: nil`) require diggable structure

### ✨ Features
- Support for `$in` and `$nin` operators in query conditions
- Delegated `nil` conditions to `OrMatcher` to improve MongoDB compatibility

### 🧠 Debugger & Trace
- Introduced structured matcher trace logging for better debugging
- Tree-based trace visualization implemented
- Removed dependency on Ruby's PrettyPrint module

### 🛠 Refactors
- Unified matcher dispatch logic in `dispatched_matcher`
- Simplified `render_tree` logic
- Improved fallback handling for symbol/string keys in field matchers
- Improved trace indent level calculation logic
- Removed all internal sort helpers: `#asc`, `#desc`, and `#sort_by_key`
- Sorting is no longer supported in Mongory query builder
- If needed, use `query.sort_by { |record| ... }` instead

### ✅ Fixes
- `$every => []` now correctly returns `false` instead of `true`

### 🧪 Test & Docs
- Refined RSpec matcher test coverage
- Updated YARD documentation across matchers
- Matcher converter display now includes full namespace

### 📄 Planning
- Added draft design notes for the upcoming `aggregate` system

## [1.8.0] - 2025-04-14

### Changed

- **Refactored Matcher Architecture**
  - `DigValueMatcher` has been renamed to `FieldMatcher` to better reflect its behavior.
  - All matchers now use `enable_unwrap!` to explicitly control matcher flattening logic in multi-match contexts.
  - `ConditionMatcher`, `CollectionMatcher`, and `DefaultMatcher` routing logic now reflects the new matcher structure.

- **Improved Matcher Trace & Tree Introspection**
  - All matchers now support `.render_tree` and `.tree_title` to integrate with `QueryBuilder#explain`.
  - `FieldMatcher`, `RegexMatcher`, `InMatcher`, and `NinMatcher` now display accurate introspection trees.
  - Enhanced `uniq_key` implementations across matchers to prevent duplication and support correct tree merging.

- **Operator Behavior Refinement**
  - `InMatcher` and `NinMatcher` now clearly distinguish between single value vs. array inputs.
  - `RegexMatcher` now accepts both literal `/regex/` and `"$regex"` formats; fallback from `DefaultMatcher` is supported.

### Documentation

- Added or improved YARD documentation across all matchers.
- All public APIs, including `render_tree`, `match`, `uniq_key`, and `tree_title` are now documented with examples and usage notes.
- `matchers/README.md` updated to reflect renames and structural clarity.

## [1.7.0] - 2025-04-13

### Added

- `QueryBuilder#explain` prints a tree-structured matcher breakdown using `PP`, useful for debugging.
- Matchers now support `#render_tree` and `#tree_title`, enabling structured introspection.
- `QueryBuilder#any_of` added as a semantic alias for `.and('$or' => [...])`.

### Changed

- Filter logic restructured to use immediately-parsed matchers (`set_matcher`) instead of building on `result`.
- `.each` now directly filters via matcher tree evaluation, removing dependency on an internal condition hash.
- Removed legacy `.result` method.
- `.or(...)` now wraps existing conditions intelligently when merging mixed operator states.
- `.pluck` and `.sort_by_keys` no longer convert keys to strings, fixing inconsistency with native Mongoid behavior.

### Deprecated

- `.asc` and `.desc` now emit deprecation warnings; they will be removed in v2.0.0.

## [1.6.4] - 2025-04-11

### Fixed

- `MongoidPatch` now references `Mongory::Converters::KeyConverter` directly instead of lazily accessing it through `.condition_converter`.
- Restored missing `Mongory.configure` method accidentally removed in earlier documentation refactor.
- Ensured all `.configure` entrypoints are consistently available for all converters.

## [1.6.1] - 2025-04-11

### Added

- **Rails Integration via Railtie**  
  Mongory now auto-integrates with Rails if present, using a new `Mongory::Railtie` and `RailsPatch` module.

- **Mongoid Integration Module**  
  Added `mongory/mongoid` which registers `Mongoid::Criteria::Queryable::Key` for symbolic query operators (e.g. `:age.gt`).

- **Conditional Auto-Require**  
  `mongory.rb` now conditionally requires `rails` and `mongoid` integration modules when Rails or Mongoid is detected.

- **YARD Documentation**  
  Improved YARD docstrings for all public APIs, including `QueryOperator`, `InstallGenerator`, and matchers.

### Changed

- **Generator Initializer Cleanup**  
  Removed direct Mongoid-specific converter registration from generator output. This logic is now encapsulated in `mongory/mongoid.rb`.

- **Improved Symbol DSL Activation**  
  Symbol snippets (`:age.gt => 30`) are now opt-in, via `Mongory.enable_symbol_snippets!`, and properly isolated from default runtime.

- **Safer Core Patch for present?/blank?**  
  When in Rails, Mongory will use `Object#present?` and `Object#blank?` instead of internal implementations, for better semantic consistency.

## [1.6.0] - 2025-04-11

### Added
- **Custom Operator: `$every`**
  Added support for `$every`, a new matcher that succeeds only if *all* elements in an array satisfy the condition.
- **Custom Error Class: `Mongory::TypeError`**
  Replaces Ruby's `TypeError` for internal validation, enabling cleaner and safer error handling.
- **Internal API: `SingletonBuilder`**
  Introduced a unified abstraction for building singleton converters and utilities (used by `Debugger`, all Converters, etc.).

### Changed
- **Unified Matcher Construction**
  All matchers now use `.build(...)` instead of `.new(...)` for consistent instantiation.
- **Simplified Matcher Dispatch**
  Multi-matchers (`$and`, `$or`, etc.) now unwrap themselves when only one submatcher is present.
- **Centralized Matcher Responsibility**
  `ConditionMatcher` replaces `DefaultMatcher` as the default dispatcher for query conditions.
- **Consistent Data Conversion**
  All nested matchers (e.g. `FieldMatcher`, `ElemMatchMatcher`) now apply `data_converter` at match-time.

### Fixed
- **Validation Improvements**
  Introduced `deep_check_validity!` to ensure all nested matchers are properly verified.
- **Edge Case Consistency**
  Cleaner fallback handling and key traversal behavior under complex or mixed-type query structures.

---

## [1.5.0] - 2025-04-09

### Added
- **YARD Documentation**: Added `.yardopts` configuration file for generating documentation.
- **Converters Module**: Introduced `Mongory::Converters` module with `DataConverter` and `ConditionConverter` classes for better data and condition normalization.
- **Debugger**: Exposed `Utils::Debugger` for better debug control and query tracing.

### Changed
- **QueryBuilder Refactor**: Simplified `build_query` method to use `QueryBuilder` directly without namespace.
- **Data and Condition Converters**: Directly exposed `data_converter` and `condition_converter` via `Mongory` module for easier access and configuration.
- **Removed Config Class**: Removed `Config` class and replaced with direct configuration in `Mongory`.

### Fixed
- **Bug Fixes**: Corrected issues with array comparisons and query operator behaviors.

---

## [Prior Versions Summary]

- `1.0.1`: Initial release
- `1.1.0 ~ 1.3.3`: Refactored matcher architecture, added class inheritance structure, separated key/value matcher logic.
- `1.4.x`: Skipped
