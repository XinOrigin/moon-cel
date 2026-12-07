# Changelog

All notable changes to `XinOrigin/moon_cel` are documented in this file.

## [0.1.0] - 2026-12-07

### Added
- **Core AST & Frontend (`ast/`, `lexer/`, `parser/`)**:
  - Complete `cel-spec` tokenizer supporting single/triple/raw/bytes strings, hex/octal/Unicode escapes, `Int64::MIN` magnitude handling, `#` comments, and CEL reserved-word rejection.
  - Recursive-descent parser with `max_depth` protection and canonical expansion of all 6 standard CEL macros (`has`, `all`, `exists`, `exists_one`, 2/3-arg `map`, `filter`).
- **Static Type Checker, Cost Estimator & AST Optimizer (`checker/`, `optimize/`)**:
  - `TypeEnv` with typed `ObjectSchema` field checks, custom function overload resolution, compile-time regex syntax validation, cross-type `int`/`uint` map key compatibility, and Kubernetes-style static `CostEstimate` (`min_cost`, `max_cost`, `max_comprehension_depth`).
  - Semantically sound constant folding (strictly preserving division-by-zero and integer overflow errors) + Kleene dead-branch elimination.
- **Runtime Evaluator, Partial Evaluation & Extensions (`runtime/`, `regex/`, `chrono/`)**:
  - Kleene 3-valued `&&` / `||` evaluator and `__not_strictly_false__` comprehension error absorption.
  - Exact cross-type `Int64`/`UInt64`/`Double` comparison without 53-bit precision loss, checked 64-bit arithmetic, and non-absorbable runtime `EvalLimits` (`max_cost`, `max_depth`).
  - Partial evaluation with `UnknownSet` attribute paths and `prune_residual` AST simplification.
  - Pure-MoonBit ReDoS-proof linear-time Thompson NFA regex engine (`max_states = 4096`).
  - Pure-MoonBit RFC 3339 `Timestamp` & Google Protobuf `Duration` engine (Hinnant Gregorian calendar, timezone offsets, full CEL date/time accessors).
  - Standard `strings`, `math`, and strict RFC 4648 `base64` extensions.
- **Root Facade, CLI, AI Agent Guardrail Example, Differential Oracle & 3-Backend Web Arena**:
  - `Program` compilation pipeline, built-in `agent_guardrail_env()` & `sample_guardrail_policies()`, CLI showcase (`cmd/main`), AI Agent MCP + K8s guardrail example (`examples/agent_guardrail`), 6 `@bench.T` benchmarks, 4 executable `README.mbt.md` doc-tests, 49-vector Python differential oracle, 3-OS GitHub Actions CI, and 3-backend (`WasmGC` 274.7 KiB / `Wasm 1.0` 351.8 KiB / `JS` 1,305.3 KiB) interactive playground & performance arena.
