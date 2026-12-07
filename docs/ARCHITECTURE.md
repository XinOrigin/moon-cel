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
                                    moon_cel  (root facade)
                                     │     │
                                     ▼     ▼
                              cmd/main   examples/agent_guardrail
```

All packages depend exclusively on `moonbitlang/core` — zero external packages, zero C/JS FFI.

## Compilation & Evaluation Pipeline

1. **Lex (`lexer/`)**: Produces token stream with exact byte offsets and `line:col` spans; tracks `IntMinMagnitude` for `-9223372036854775808` and rejects CEL reserved words.
2. **Parse & Macro Expansion (`parser/`)**: Recursive-descent parser with `max_depth` stack guard expands `has(e.f)` to `Select(e, f, test_only=true)` and `all`/`exists`/`exists_one`/`map`/`filter` to canonical `ComprehensionExpr` nodes using `__not_strictly_false__`.
3. **Static Check & Cost Budgeting (`checker/`)**: Infers node types across `TypeEnv` variables, `ObjectSchema` fields, custom overloads, and extension namespaces (`math`, `base64`, `strings`); validates regex literals via `@regex.Regex::compile`; computes static Kubernetes-style `min_cost` / `max_cost` / `max_comprehension_depth` so quadratic comprehension bombs can be rejected before execution.
4. **Sound Optimization (`optimize/`)**: Constant-folds pure literal subtrees **only when evaluation cannot fail** (division-by-zero and integer overflow are preserved untouched) and applies Kleene dead-branch elimination (`false && X => false`, `true || X => true`).
5. **Metered Kleene Execution & Partial Evaluation (`runtime/`)**:
   - Evaluates expressions with non-absorbable `CostLimitExceeded` / `DepthLimitExceeded` guards.
   - Implements full 4-state (`true`, `false`, `Error`, `Unknown`) Kleene absorption for `&&`, `||`, and comprehension accumulators (`Result[Value, RuntimeError]` + `__not_strictly_false__`).
   - In `eval_partial`, unknown attribute paths (e.g. `agent.human_approved`) short-circuit when absorbed by concrete operands, or invoke `prune_residual` to simplify the AST into a minimal residual CEL expression.

## Measured Performance (`--release --target native`, Apple M4)

| Benchmark | Mean Latency | Throughput |
| :--- | ---: | ---: |
| Full compile (`lex + parse + check + cost + fold`) | `31.21 µs` | ~32,000 ops/s |
| AI Agent MCP tool-call guardrail eval | `12.00 µs` | ~83,300 ops/s |
| K8s ValidatingAdmissionPolicy comprehension | `22.03 µs` | ~45,400 ops/s |
| Partial eval + residual AST pruning | `21.64 µs` | ~46,200 ops/s |
| Thompson NFA ReDoS match (`^(a+)+b$` on 30 `'a'`s + `'!'`) | `9.12 µs` | ~109,600 ops/s |
| Kleene 3-valued comprehension error absorption | `2.43 µs` | ~411,500 ops/s |

## 3-Backend Browser Artifact Footprint (Zero JS Imports in Wasm)

| Backend | Artifact | Size | Imports | Parity |
| :--- | :--- | ---: | ---: | :---: |
| `wasm-gc` | `docs/moon_cel_arena_gc.wasm` | **274.7 KiB** (`281,314 B`) | **0** | `BIT_EXACT` |
| `wasm` | `docs/moon_cel_arena_wasm.wasm` | **351.8 KiB** (`360,225 B`) | **0** | `BIT_EXACT` |
| `js` | `docs/moon_cel_web.js` | **1,305.3 KiB** (`1,336,642 B`) | — | `BIT_EXACT` |
