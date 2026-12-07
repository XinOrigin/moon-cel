# Changelog

All notable changes to `XinOrigin/moon_cel` are documented in this file.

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
