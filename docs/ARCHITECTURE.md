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

1. **Lex (`lexer/`)**: Exact byte offsets and `line:col` spans; `IntMinMagnitude` for `-9223372036854775808`; CEL reserved-word rejection.
2. **Parse & Macro Expansion (`parser/`)**: Depth-guarded parser expands `has`, `all`, `exists`, `exists_one`, `map`, `filter`, and **`cel.bind`** (canonical 0-iteration comprehension) plus **`optional`** syntax (`e.?field` -> `SelectOpt`, `e[?idx]` -> `IndexOpt`).
3. **Static Check & Cost Budgeting (`checker/`)**: Validates `TypeEnv`, `ObjectSchema`, cross-type equality/conversions, `Optional<T>`, regex syntax via `@regex.Regex::compile`, and computes static `min_cost` / `max_cost` / `max_comprehension_depth` (keeping `cel.bind` at loop depth 0 unless its init/body loops).
4. **Sound Optimization (`optimize/`)**: Constant-folds pure literal subtrees while preserving division-by-zero and integer overflow; guards Kleene dead-branch elimination with `is_definitely_bool` so non-bool type errors are never swallowed.
5. **Metered Kleene Execution & $O(N)$ Partial Evaluation (`runtime/`)**:
   - Non-absorbable `CostLimitExceeded` / `DepthLimitExceeded` limits + length-proportional cost metering for concatenation, equality, Base64, quoting, and `replace()` (1 MiB output safety cap).
   - Compiled Thompson NFA regex cache per `EvalState` + zero-allocation non-partial `Select` hot path.
   - Single-pass $O(N)$ `prune_from_memo` residual AST pruner powered by memoized `node_vals` (never creates fresh `EvalState`, never resets budgets, supports `Map` literals and `cel.bind` 0-iteration comprehensions).
6. **Zero-Import WasmGC / Wasm 1.0 String & Handle FFI (`scripts/build_web_demo.py` & `npm/`)**:
   - Compiles dynamic CEL expressions into an in-Wasm `Array[Program]` handle table via a bounds-checked 2 MiB byte staging buffer with **0 host imports**, powering both [docs/index.html](index.html) and the standalone zero-dependency `npm/` SDK.

## Measured Performance

### Native Release (`moon bench --release --target native`, Apple M4)

| Benchmark | Mean Latency | Throughput |
| :--- | ---: | ---: |
| Full compile (`lex + parse + check + cost + fold`) | `38.77 µs` | ~25,800 ops/s |
| AI Agent MCP guardrail (pre-parsed `Activation`) | `14.52 µs` | ~68,900 ops/s |
| AI Agent MCP guardrail (end-to-end `eval_json` incl. JSON parse) | `30.24 µs` | ~33,100 ops/s |
| K8s admission comprehension + `.?` optional (N=3 containers) | `26.23 µs` | ~38,100 ops/s |
| Comprehension scale (`N=200` paths + cached Thompson NFA regex) | `830.55 µs` | `4.15 µs/item` |
| Partial eval + $O(N)$ memoized residual pruning | **`6.12 µs`** | **~163,400 ops/s** |
| Thompson NFA ReDoS match (`^(a+)+b$` on 30 `'a'`s + `'!'`) | `10.39 µs` | ~96,200 ops/s |
| Kleene 3-valued comprehension error absorption | `5.12 µs` | ~195,300 ops/s |

### 3-Backend WasmGC vs Wasm 1.0 vs JS (Node.js v24 V8, `BIT_EXACT` Parity)

| Backend | Artifact | Size | Host Imports | W0 Compile | W1 Guardrail | W2 K8s | W3 Partial | W4 NFA+Ext |
| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `wasm-gc` | `docs/moon_cel_arena_gc.wasm` | **315.9 KiB** | **0** | **`536.6 µs`** | **`393.1 µs`** | **`91.2 µs`** | **`56.1 µs`** | **`40.5 µs`** |
| `wasm` | `docs/moon_cel_arena_wasm.wasm` | **414.1 KiB** | **0** | `1,110.6 µs` | `939.2 µs` | `266.9 µs` | `79.2 µs` | `329.1 µs` |
| `js` | `docs/moon_cel_web.js` | **1,430.6 KiB** | — | `639.8 µs` | `915.2 µs` | `215.4 µs` | `100.2 µs` | `210.7 µs` |
