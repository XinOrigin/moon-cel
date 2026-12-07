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

## Executable Quickstart (`moon test` verified)

### 1. One-shot JSON Evaluation & Kleene 3-Valued Error Absorption

```moonbit check
///|
test "readme: quickstart eval and kleene logic" {
  let ctx = "{\"user\":{\"role\":\"sre\",\"level\":4},\"env\":\"prod\"}"
  let ok = @moon_cel.eval_json(
    "env == 'prod' && user.role == 'sre' && user.level >= 3", ctx,
  ).unwrap()
  assert_eq(ok, @runtime.Value::Bool(true))
  // Kleene 3-valued logic absorbs division-by-zero in both operators and comprehensions:
  assert_eq(
    @moon_cel.eval_expr("(1 / 0 == 0) && false").unwrap(),
    @runtime.Value::Bool(false),
  )
  assert_eq(
    @moon_cel.eval_expr("[0, 1].exists(x, 10 / x == 10)").unwrap(),
    @runtime.Value::Bool(true),
  )
}
```

### 2. Static Schema Type-Checking, Cost Budgeting & Constant Folding

```moonbit check
///|
test "readme: typed schema, cost budget, and constant folding" {
  let env = @moon_cel.agent_guardrail_env()
  let opts : @moon_cel.CompileOptions = {
    optimize: true,
    max_static_cost: Some(5000L),
    max_parse_depth: 64,
  }
  let prog = @moon_cel.compile(
    "(2 + 3 == 5) && tool.name in agent.allowed_tools && tool.estimated_cost_usd <= 2.5",
    env~,
    options=opts,
  ).unwrap()
  assert_eq(prog.result_type(), @ast.CelType::Bool)
  assert_true(prog.opt_stats.folded_nodes >= 2)
  // Static checker rejects unknown fields before runtime:
  assert_true(
    @moon_cel.compile("tool.typo_field == 'x'", env~)
    is Err(@moon_cel.TypeErrors(_)),
  )
}
```

### 3. Partial Evaluation with `Unknown` Paths & Residual AST Pruning

```moonbit check
///|
test "readme: partial evaluation with residual policy" {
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
  assert_eq(rep.value, @runtime.Value::Unknown(["user.mfa_verified"]))
  assert_eq(rep.residual.unwrap().pretty(), "user.mfa_verified")
}
```

### 4. ReDoS-Proof Thompson NFA Regex, RFC 3339 Timestamps & Standard Extensions

```moonbit check
///|
test "readme: redos-proof regex, chrono, strings, math, base64" {
  let res = @moon_cel.eval_expr(
    "!'aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'.matches('^(a+)+b$') && string(base64.decode(base64.encode(b'cel'))).upperAscii() == 'CEL' && math.greatest(3, 9, 5) == 9 && (timestamp('2026-12-07T14:00:00Z') + duration('1h30m')).getHours() == 15",
  ).unwrap()
  assert_eq(res, @runtime.Value::Bool(true))
}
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

## Measured Benchmarks & 3-Backend Footprint

Measured on Apple M4 (`moon bench --release --target native`):

| Benchmark | Mean Latency | Throughput |
| :--- | ---: | ---: |
| Full compile (`lex + parse + check + cost + fold`) | `31.21 µs` | ~32,000 ops/s |
| AI Agent MCP tool-call guardrail eval | `12.00 µs` | ~83,300 ops/s |
| K8s ValidatingAdmissionPolicy comprehension | `22.03 µs` | ~45,400 ops/s |
| Partial eval + residual AST pruning | `21.64 µs` | ~46,200 ops/s |
| Thompson NFA ReDoS match (`^(a+)+b$` on 30 `'a'`s + `'!'`) | `9.12 µs` | ~109,600 ops/s |
| Kleene 3-valued comprehension error absorption | `2.43 µs` | ~411,500 ops/s |

Browser 3-Backend Release Artifacts (`python3 scripts/build_web_demo.py`, verified `BIT_EXACT` across 5 workloads):

| Backend | Artifact | Size | Host Imports |
| :--- | :--- | ---: | ---: |
| `wasm-gc` | `docs/moon_cel_arena_gc.wasm` | **274.7 KiB** | **0** |
| `wasm` | `docs/moon_cel_arena_wasm.wasm` | **351.8 KiB** | **0** |
| `js` | `docs/moon_cel_web.js` | **1,305.3 KiB** | — |

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and the live browser playground & 3-backend arena in [docs/index.html](docs/index.html).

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
