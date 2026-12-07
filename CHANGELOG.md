# Changelog

All notable changes to `XinOrigin/moon_cel` are documented in this file.

## [0.2.0] - 2026-12-07

### Official `google/cel-spec` v0.26.0 Conformance Sprint (**1,771 / 1,775 = 99.8%** across all 22 core & standard extension suites; **21/22 suites at 100.0%**)
- **Added Standard CEL Extensions & Language Features**:
  - `string.format(list)` (`runtime/format.mbt`): full `%s`, `%d`, `%f` (IEEE round-half-to-even), `%e`, `%b`, `%o`, `%x`/`%X`, `%%`, `NaN`/`Infinity`/`-Infinity`, lists, and sorted maps (`string_ext`: **216/216 = 100.0%**).
  - Complete `optionals` extension: `optMap`, `optFlatMap`, optional-receiver `.field`/`[idx]`/`has(opt.field)` chaining, optional literal entries `[?e]` / `{?k: v}` / `T{?f: v}`, and `optional_type` (`optionals`: **89/89 = 100.0%**).
  - `sets_ext` (`sets.contains`, `sets.equivalent`, `sets.intersects`: **97/97 = 100.0%**).
  - `lists_ext` (`lists.range`, `slice`, `flatten`, `distinct`, `list.reverse`, `sort`, `sortBy`: **52/52 = 100.0%**).
  - `macros2` two-variable comprehensions (`all(i, v, p)`, `exists(i, v, p)`, `existsOne(i, v, p)`, `transformList`, `transformMap`: **46/46 = 100.0%**).
  - All 14 `google.protobuf.*` well-known wrapper/value/strict `Timestamp` & `Duration` constructors (`wrappers`: **15/15 = 100.0%**), CEP-348 backtick-escaped field selectors (`` .`/api/v1` ``), and longest-prefix qualified identifier resolution (`fields`: **60/60 = 100.0%**, `namespace`: **3/3 = 100.0%**).
  - Zero-dependency pure-MoonBit IANA timezone + POSIX DST rule engine (`chrono/tz.mbt`, ~100+ zones + unsigned `HH:MM` offsets: `timestamps`: **94/94 = 100.0%**).
- **Fixed Spec & Reliability Bugs Caught by Black-Box Conformance**:
  - Fixed `duration.getMilliseconds()` (sub-second ms component per `cel-spec`), `math.round(-1.5)` (round half away from zero), `int(-9223372036854775808.0)` strict lower bound, unpadded RFC 4648 `base64.decode`, Unicode `White_Space` `string.trim()`, Kleene non-bool absorption (`'horses' && false == false`), whole-number `double` list/map indexing and `-0.0` map membership, and declared variable shadowing over extension namespaces.
  - **Partial Evaluation Reliability**: `Expr::pretty()` now decompiles all v1/v2 comprehensions into 100% valid, re-parseable CEL source (never emitting `__comprehension__(...)`), and lists/maps preserve concrete sibling elements alongside `Unknown` elements during `eval_partial`.
  - **Runtime Cost-Metering & DAG-Bomb Hardening**: Metered `sets.*`, `list.distinct`, `list.sort`/`sortBy`, `list.flatten` (1M element cap + depth guard), `list.slice`/`reverse`, recursive container `==`, `collect_unknowns_checked` (fast-path skipped when non-partial), and $O(1)$ incremental 1 MiB output tracking in `string.format` to stop quadratic and `cel.bind` DAG-amplification DoS inputs immediately with `CostLimitExceeded`.
- **Verification**: 111/111 cross-target tests (444 runs `--deny-warn`), 80/80 Python differential oracle vectors (4/4 residual re-evaluation equivalences), fresh external single-import consumer verified across all 4 targets, and 0-import WasmGC (`405.1 KiB`, 1.73×–3.88× faster and 4.64× smaller than JS on Node v24 V8). See [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md).

## [0.1.0] - 2026-12-07

### Added
- **Core AST & Frontend (`ast/`, `lexer/`, `parser/`)**:
  - `cel-spec` tokenizer supporting single/triple/raw/bytes strings, hex/octal/Unicode escapes, `Int64::MIN` magnitude handling, `#` comments, and CEL reserved-word rejection.
  - Depth-guarded recursive-descent parser expanding all 6 standard macros (`has`, `all`, `exists`, `exists_one`, 2/3-arg `map`, `filter`), **`cel.bind`** local bindings, and **`optional`** syntax (`.?`, `[?]`).
- **Static Type Checker, Cost Estimator & Sound Optimizer (`checker/`, `optimize/`)**:
  - `TypeEnv` with `ObjectSchema` field checks, custom host function overloads, strict equality/conversion argument typing, `Optional<T>`, compile-time regex validation, and Kubernetes-style static `CostEstimate`.
  - Error-preserving constant folding and type-safe Kleene dead-branch elimination.
- **Runtime Evaluator, $O(N)$ Partial Evaluation & Extensions (`runtime/`, `regex/`, `chrono/`)**:
  - Kleene 3-valued `&&`/`||` and `__not_strictly_false__` comprehension error absorption with strict operand type checks and non-absorbable `EvalLimits` (`max_cost`, `max_depth`).
  - Exact 64-bit `Int64`/`UInt64`/`Double` comparisons, checked 64-bit arithmetic, compiled NFA regex cache, and single-pass $O(N)$ memoized `prune_from_memo` residual AST pruner (supporting `cel.bind` & `Map` literals).
  - ReDoS-proof Thompson NFA regex engine (with nesting depth cap, compile-step cap, and exact `(?i)` class-range semantics), strict RFC 3339 `Timestamp`/`Duration` engine, `strings`, `math`, strict RFC 4648 `base64`, and `optional` (`optional.of`, `optional.ofNonZeroValue`, `optional.none`, `.hasValue()`, `.value()`, lazy `.or()`, lazy `.orValue()`).
- **Clean Single-Import Root API, Zero-Import WasmGC SDK & Verification**:
  - Clean single-import `XinOrigin/moon_cel` API (unified `CelError`, `RuntimeError::display()`, ergonomic constructors, zero demo glue in `pkg.generated.mbti`).
  - 104 cross-target tests (`wasm`, `wasm-gc`, `js`, `native` = 416 test runs, `--deny-warn`), 68-vector Python differential oracle (incl. residual re-evaluation equivalence & multi-byte UTF-8/Emoji), 3-OS CI, standalone zero-dependency `npm/` WasmGC SDK (`315.9 KiB`, `0 host imports`, pre-compiled handle cache), and interactive browser Playground with Live JS RegExp vs Thompson NFA ReDoS Duel & 3-Backend Arena.
