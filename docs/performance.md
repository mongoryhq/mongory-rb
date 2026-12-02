# Performance & Benchmarks

## Reproducible Benchmarks

Run the included benchmark script in `mongory-rb` to measure `Mongory::Matcher` on your local Ruby runtime:

```bash
ruby script/bench.rb
```

To include the `Mongoid::Matcher` comparison (optional, keeps `mongory` zero-dependency), install `mongoid` in a separate `GEM_PATH`:

```bash
gem install --install-dir /tmp/rb-bench-gems --no-document mongoid
GEM_PATH=/tmp/rb-bench-gems ruby script/bench.rb
```

### Measured Results (Apple M3, macOS arm64, Ruby `4.0.5`, 100,000 records x 5 rounds)

| Case | Plain Ruby `Array#count` | `Mongory::Matcher` (`mongory-core` C99) | `Mongoid::Matcher` (`mongoid 9.1.2`) | `Mongory` vs `Mongoid` |
|---|---:|---:|---:|---:|
| `simple` (`age >= 18`) | `6.31 ms` (`63.1 ns/rec`) | `7.79 ms` (`77.9 ns/rec`) | `322.45 ms` (`3,224.5 ns/rec`) | **41.4x faster** |
| `$or` (`age >= 18` or `status == "active"`) | `7.18 ms` (`71.8 ns/rec`) | `12.74 ms` (`127.4 ns/rec`) | `396.79 ms` (`3,967.9 ns/rec`) | **31.1x faster** |
| `in_array_field` (`tags $in ["ruby", "rust"]`) | `8.53 ms` (`85.3 ns/rec`) | `13.64 ms` (`136.4 ns/rec`) | `430.21 ms` (`4,302.1 ns/rec`) | **31.5x faster** |
| `large_in_500` (`name $in [500 items]`, O(1) hash) | `6.29 ms` (`62.9 ns/rec`) | `11.58 ms` (`115.8 ns/rec`) | `9,735.19 ms` (`97,351.9 ns/rec`) | **840.7x faster** |

## Code Footprint & Runtime Memory

Measured on Apple M3 (`macOS arm64`, Ruby `4.0.5`) using `GC.stat` alongside macOS `malloc_zone_statistics` and `ru_maxrss` so native C heap allocations in `mongory-core` are captured alongside Ruby object allocations:

### 1. Code Size & `require` Overhead (Median of 3 Subprocesses)

| Library | Production Source | Native Binary / Deps | `require` RSS Delta | `malloc` / Ruby Live Slots |
|---|---|---|---:|---:|
| **`mongory`** (`2.1.1`) | `2,392` LOC binding (26 files) + `7,277` LOC embedded `mongory-core` C99 | `mongory_ext.bundle` **`141.7 KB`**, **0 runtime deps** | **`+0.8 MiB`** | `+277.3 KiB` / **`+1,403` slots** |
| `mongoid` (`9.1.3`) | `1,743` matcher / `40,890` gem / **`244,692` LOC** across 19 gems | Pure Ruby + `bson`/`json`/`bigdecimal` (**19 gems**) | `+47.3 MiB` | `+23.3 MiB` / `+91,286` slots |

### 2. Dataset & Compiled Matcher Retained Memory

- **Dataset Wrapper Overhead (`10,000` records)**: `Mongory::Matcher` evaluates plain Ruby `Hash`es directly (`40,007` live slots for 10k records). `Mongoid::Matcher` requires wrapping records in `Mongoid::Document` instances, adding **`+120,338` Ruby slots** and **`+2,361.6 KiB` malloc (`+241.8 B/rec`)**.
- **Compiled Matcher Retained Memory (`1,000` retained)**: Each `Mongory::Matcher` keeps a C99 arena + scratch pool (`4,687 B` + 5 slots for `simple`, `8,811 B` + 5 slots for `nested_and`, `137,372 B` + 6 slots for `large_in_500` O(1) hash table). `Mongoid::Matcher` interprets the query `Hash` on every call (`0 B` compiled AST).

### 3. Match-Time Allocations (`10,000` records, GC disabled during single pass)

| Case | `Mongory::Matcher` | `Mongoid::Matcher` (`mongoid 9.1.3`) |
|---|---:|---:|
| `simple` (`age >= 18`) | **`7` Ruby objs** (`0.00/rec`), C `0.1 KiB` | `113,202` Ruby objs (`11.32/rec`) |
| `or` | **`2` Ruby objs** (`0.00/rec`), C `0.0 KiB` | `166,534` Ruby objs (`16.65/rec`) |
| `nested_and` | **`2` Ruby objs** (`0.00/rec`), C `0.0 KiB` | `179,672` Ruby objs (`17.97/rec`) |
| `in_array_field` | **`2` Ruby objs** (`0.00/rec`), C `0.0 KiB` | `172,502` Ruby objs (`17.25/rec`) |
| `large_in_500` | **`2` Ruby objs** (`0.00/rec`), C `0.0 KiB` | **`4,796,168` Ruby objs** (`479.62/rec`), `+5.6 MiB` malloc |
| `regex` | **`2` Ruby objs** (`0.00/rec`), C `0.0 KiB` | `310,002` Ruby objs (`31.00/rec`), `+10.2 MiB` malloc |

> For cross-language benchmarks (`mongory-go`, `mongory-js`, `mongory-py`), see [Mongory Central](https://mongoryhq.github.io/mongory-central/?ref=mongory-rb-perf#benchmarks).

## Optimization Tips

- **Reuse `Mongory::Matcher` Instances**: Compile once with `Mongory::Matcher.new(condition)` (or `Mongory.compile(condition)`) and call `#match?` across records to avoid recompiling the condition tree.
- **Priority Ordering & Dynamic Re-Sorting**: Mongory automatically orders cheaper equality/existence checks before regex or array scans, and re-sorts siblings if a lazy array matcher is constructed.
- **Inspect Plans**: Use `.explain` / `.trace` to verify cheap fields short-circuit early.
