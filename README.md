# moon-cel (`XinOrigin/moon_cel`)

[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

**Zero-dependency, pure-MoonBit Google CEL (Common Expression Language) engine** — designed for **AI Agent MCP tool-call guardrails**, **Kubernetes ValidatingAdmissionPolicy**, **feature flags**, and **edge WasmGC policy enforcement** across all 4 MoonBit targets (`wasm`, `wasm-gc`, `js`, `native`).

- **Zero external dependencies** (`moonbitlang/core` only; no C FFI, no JS glue).
- **Full `cel-spec` frontend**: UTF-8 lexer (raw/triple/bytes literals, escapes, `Int64::MIN`), recursive-descent parser with depth guard, and all 6 standard macros (`has`, `all`, `exists`, `exists_one`, `map` 2/3-arg, `filter`).
- **Static Type Checker & Kubernetes-Style Cost Estimator**: `TypeEnv` with typed object schemas (`ObjectSchema`), custom function overloads, compile-time regex syntax validation, and static `min_cost` / `max_cost` / `max_comprehension_depth` rejection.
- **Semantically Sound AST Optimizer**: Constant folding (preserving overflow and division-by-zero errors) + Kleene dead-branch elimination.
- **Kleene 3-Valued Evaluator & Partial Evaluation**: Exact `&&`/`||` error absorption (including inside `all()` / `exists()` comprehensions via `__not_strictly_false__`), exact cross-type `Int64`/`UInt64`/`Double` comparisons, checked 64-bit arithmetic, metered runtime cost/depth budgets (never absorbed by Kleene logic), and `UnknownSet` partial evaluation with residual AST pruning.
- **Batteries-Included Extensions**: ReDoS-proof linear-time Thompson NFA regex (`regex/`), RFC 3339 `Timestamp` & Google Protobuf `Duration` (`chrono/`), `strings`, `math`, and `base64` CEL extensions.

## Installation

```bash
moon add XinOrigin/moon_cel
```

## Quickstart

See executable doc-tests in [README.mbt.md](README.mbt.md) (executed automatically by `moon test --target all`).

```moonbit
let prog = @moon_cel.compile(
  "request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && user.mfa_verified))",
).unwrap()
let act = @runtime.Activation::new()
  .with_json_object(
    "{\"request\":{\"env\":\"prod\"},\"user\":{\"role\":\"sre\",\"clearance\":4}}",
  )
  .unwrap()
  .with_unknown("user.mfa_verified")
let rep = prog.eval_partial(act).unwrap()
// rep.value == Unknown(["user.mfa_verified"])
// rep.residual.unwrap().pretty() == "user.mfa_verified"
```

## Architecture

| Package | Responsibility |
| :--- | :--- |
| `ast/` | Source `Span`, `Diagnostic`, `CelType`, canonical `Expr` / `ComprehensionExpr` AST & pretty-printer |
| `chrono/` | Pure-MoonBit RFC 3339 `Timestamp`, Google Protobuf `Duration`, Hinnant Gregorian calendar & timezones |
| `regex/` | Pure-MoonBit linear-time ReDoS-proof Thompson NFA RE2 regex engine (`max_states` cap) |
| `lexer/` | Full `cel-spec` tokenizer (single/triple/raw/bytes strings, escapes, hex/uint/float, `Int64::MIN`) |
| `parser/` | Recursive-descent parser + all 6 standard macros (`has`, `all`, `exists`, `exists_one`, `map`, `filter`) |
| `checker/` | Static type checker (`TypeEnv`, `ObjectSchema`, overloads, regex check) + Kubernetes-style cost estimator |
| `optimize/` | Semantically sound constant folding (error-preserving) + Kleene dead-branch elimination |
| `runtime/` | Kleene 3-valued evaluator, metered budgets, partial eval (`UnknownSet` + residual pruner), `strings`/`math`/`base64` |
| `moon_cel` (root) | Ergonomic `Program` facade, AI Agent guardrail schemas/policies, JSON playground bridge & arena runner |

## Run CLI, Examples, Benchmarks & Full Verification

```bash
moon run cmd/main --target native
moon run examples/agent_guardrail --target native
moon test --deny-warn --target all
moon bench --release --target native
bash scripts/verify_all.sh
```

## License

Apache-2.0 — see [LICENSE](LICENSE).
