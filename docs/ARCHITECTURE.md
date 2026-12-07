# `moon-cel` Architecture

## Package Dependency DAG

```text
  ast        chrono       regex        (leaf packages, zero internal deps)
   │           │            │
   ▼           │            │
 lexer         │            │
   │           │            │
   ▼           │            │
 parser        │            │
   │           │            │
   ├───────────┼────────────┼──────► checker  (ast, regex)
   ├───────────┼────────────┼──────► optimize (ast)
   └───────────┴────────────┴──────► runtime  (ast, chrono, regex)
                                        │
                                        ▼
                                    moon_cel  (single-import root facade)
                                     │     │
                                     ▼     ▼
                              cmd/main   examples/agent_guardrail
```

All library packages depend exclusively on `moonbitlang/core` — zero external packages, zero C/JS FFI, and clean root `pkg.generated.mbti` with no demo glue.

## Compilation & Evaluation Pipeline

1. **Lex (`lexer/`)**: Exact byte offsets and `line:col` spans; `IntMinMagnitude` for `-9223372036854775808`; CEP-348 backtick-escaped field identifiers (`` .`/api/v1` ``); CEL reserved-word rejection.
2. **Parse & Macro Expansion (`parser/`)**: Depth-guarded parser expands all v1 macros (`has`, `all`, `exists`, `exists_one`, `map`, `filter`), **`macros2`** two-variable comprehensions (`all`/`exists`/`existsOne`/`transformList`/`transformMap`), **`cel.bind`**, and complete **`optionals`** syntax (`.?`, `[?]`, `[?e]`, `{?k: v}`, `T{?f: v}`). `ast/ast.mbt` decompiles every v1/v2 comprehension back into 100% re-parseable CEL source (`Expr::pretty()`).
3. **Static Check & Cost Budgeting (`checker/`)**: Validates `TypeEnv`, `ObjectSchema`, all 14 `google.protobuf.*` well-known wrapper/value/timestamp/duration types, longest-prefix qualified identifiers, namespace variable shadowing hygiene, `Optional<T>` chaining + `optional_type`, regex syntax via `@regex.Regex::compile`, and computes static `min_cost` / `max_cost` / `max_comprehension_depth` (keeping `cel.bind` at loop depth 0 unless its init/body loops).
4. **Sound Optimization (`optimize/`)**: Constant-folds pure literal subtrees while preserving division-by-zero and integer overflow; guards Kleene dead-branch elimination with `is_definitely_bool` so non-bool type errors are never swallowed.
5. **Metered Kleene Execution, Extensions & $O(N)$ Partial Evaluation (`runtime/`, `chrono/`, `regex/`)**:
   - Non-absorbable `CostLimitExceeded` / `DepthLimitExceeded` limits + cost metering across concatenation, recursive container equality, `sets_ext`, `lists_ext` (`distinct`, `sort`, `sortBy`, `flatten`, `slice`, `reverse`), `string.format` ($O(1)$ incremental 1 MiB cap), Base64, quoting, `replace()`, and `cel.bind` DAG-amplification bombs.
   - Standard extensions (`runtime/format.mbt`, `runtime/ext.mbt`, `chrono/tz.mbt` with ~100+ IANA POSIX DST zones), compiled Thompson NFA regex cache per `EvalState`, and zero-allocation non-partial `Select` / container fast paths.
   - Single-pass $O(N)$ `prune_from_memo` residual AST pruner powered by memoized `node_vals` with element-level container unknowns (`[0, u].all(x, x > 0) == false`) and 100% re-parseable macro residuals.
6. **Zero-Import WasmGC / Wasm 1.0 String & Handle FFI (`scripts/build_web_demo.py` & `npm/`)**:
   - Compiles dynamic CEL expressions into an in-Wasm `Array[Program]` handle table via a bounds-checked 2 MiB byte staging buffer with **0 host imports**, powering both [docs/index.html](index.html) and the standalone zero-dependency `npm/` SDK.

## Measured Performance (`v0.2.0`)

### Native Release (`moon bench --release --target native`, Apple M4)

| Benchmark | Mean Latency | Throughput |
| :--- | ---: | ---: |
| Full compile (`lex + parse + check + cost + fold`) | `11.22 µs` | ~89,100 ops/s |
| AI Agent MCP guardrail (pre-parsed `Activation`) | `11.14 µs` | ~89,800 ops/s |
| AI Agent MCP guardrail (end-to-end `eval_json` incl. JSON parse) | `17.02 µs` | ~58,800 ops/s |
| K8s admission comprehension + `.?` optional (N=3 containers) | `15.90 µs` | ~62,900 ops/s |
| Comprehension scale (`N=200` paths + cached Thompson NFA regex) | `538.57 µs` | `2.69 µs/item` |
| Partial eval + $O(N)$ memoized residual pruning | **`5.17 µs`** | **~193,400 ops/s** |
| Thompson NFA ReDoS match (`^(a+)+b$` on 30 `'a'`s + `'!'`) | `8.82 µs` | ~113,400 ops/s |
| Kleene 3-valued comprehension error absorption | `3.05 µs` | ~327,900 ops/s |

### 3-Backend WasmGC vs Wasm 1.0 vs JS (Node.js v24 V8, `v0.2.0`, `BIT_EXACT` Parity)

| Backend | Artifact | Size | Host Imports | W0 Compile | W1 Guardrail | W2 K8s | W3 Partial | W4 NFA+Ext |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `wasm-gc` | `docs/moon_cel_arena_gc.wasm` | **405.1 KiB** | **0** | **`25.9 µs`** | **`15.2 µs`** | **`26.3 µs`** | **`12.1 µs`** | **`20.2 µs`** |
| `wasm` | `docs/moon_cel_arena_wasm.wasm` | **539.0 KiB** | **0** | `79.4 µs` | `50.4 µs` | `69.0 µs` | `35.6 µs` | `58.1 µs` |
| `js` | `docs/moon_cel_web.js` | **1,880.9 KiB** | — | `92.2 µs` | `59.0 µs` | `59.0 µs` | `22.1 µs` | `35.1 µs` |
