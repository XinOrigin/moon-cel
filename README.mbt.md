# moon-cel (`XinOrigin/moon_cel`)

[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

**Zero-dependency, pure-MoonBit Google CEL (Common Expression Language) engine** — engineered for **AI Agent MCP tool-call guardrails**, **Kubernetes `ValidatingAdmissionPolicy`**, **feature flags**, and **zero-import WasmGC browser/edge sandboxes** across all 4 MoonBit targets (`wasm`, `wasm-gc`, `js`, `native`).

- **Zero external dependencies** (`moonbitlang/core` only; no C FFI, no host imports in WasmGC / Wasm 1.0).
- **Rich `cel-spec` frontend**: UTF-8 lexer (single/triple/raw/bytes literals, escapes, `Int64::MIN`, reserved words), depth-guarded parser, all 6 standard macros (`has`, `all`, `exists`, `exists_one`, `map` 2/3-arg, `filter`), plus **`cel.bind`** local bindings and **`optional`** chaining (`.?`, `[?]`, `optional.of`, `optional.ofNonZeroValue`, `optional.none`, `.hasValue()`, `.value()`, `.or()`, `.orValue()`).
- **Static Type Checker & Kubernetes-Style Cost Budgeting**: `TypeEnv` with typed `ObjectSchema` field checks, custom function overloads, compile-time regex validation, and static `min_cost` / `max_cost` / `max_comprehension_depth` limits.
- **Sound AST Optimizer & Metered Kleene 3-Valued Evaluator**: Error-preserving constant folding, Kleene `&&`/`||` & `__not_strictly_false__` comprehension error absorption, exact 64-bit `Int64`/`UInt64`/`Double` comparisons, checked 64-bit arithmetic, non-absorbable runtime `EvalLimits`, compiled regex caching, and **$O(N)$ memoized partial evaluation (`UnknownSet` + residual AST pruning)**.
- **Batteries-Included Extensions**: ReDoS-proof linear-time Thompson NFA regex (`regex/`), RFC 3339 `Timestamp` & Protobuf `Duration` (`chrono/`), `strings`, `math`, and strict RFC 4648 `base64`.

## Installation (`moon.pkg` — single import!)

```bash
moon add XinOrigin/moon_cel
```

```text
import {
  "XinOrigin/moon_cel",
}
```

## Executable Quickstart (`moon test` verified)

### 1. One-shot JSON Evaluation, `cel.bind`, `optional` (`.?`) & Kleene Logic

```moonbit check
///|
test "readme: quickstart eval, cel.bind, optional, and kleene logic" {
  let ctx = "{\"user\":{\"role\":\"sre\",\"level\":4},\"env\":\"prod\"}"
  let ok = @moon_cel.eval_json(
    "cel.bind(lvl, user.?level.orValue(0), env == 'prod' && user.role == 'sre' && lvl >= 3)",
    ctx,
  ).unwrap()
  assert_eq(ok, @moon_cel.val_bool(true))
  // Optional chaining safely handles missing nested JSON fields:
  let fallback = @moon_cel.eval_json(
    "user.?profile.?email.orValue('anonymous@local')", ctx,
  ).unwrap()
  assert_eq(fallback, @moon_cel.val_string("anonymous@local"))
  // Kleene 3-valued logic absorbs division-by-zero in both operators and comprehensions:
  assert_eq(
    @moon_cel.eval_expr("(1 / 0 == 0) && false").unwrap(),
    @moon_cel.val_bool(false),
  )
  assert_eq(
    @moon_cel.eval_expr("[0, 1].exists(x, 10 / x == 10)").unwrap(),
    @moon_cel.val_bool(true),
  )
}
```

### 2. Custom Typed Schema (`ObjectSchema`), Host Function & Cost Budget

```moonbit check
///|
test "readme: typed schema, custom host function, and static cost budget" {
  let env = @moon_cel.type_env()
    .with_schema("ToolCall", [
      ("name", @moon_cel.t_string()),
      ("cost_usd", @moon_cel.t_double()),
    ])
    .with_var("tool", @moon_cel.t_object("ToolCall"))
    .with_function("is_allowed", [@moon_cel.t_string()], @moon_cel.t_bool())
  let opts : @moon_cel.CompileOptions = {
    optimize: true,
    max_static_cost: Some(1000L),
    max_parse_depth: 64,
  }
  let prog = @moon_cel.compile(
    "(2 + 3 == 5) && is_allowed(tool.name) && tool.cost_usd <= 2.5",
    env~,
    options=opts,
  ).unwrap()
  assert_eq(prog.result_type(), @moon_cel.t_bool())
  assert_true(prog.optimize_stats().folded_nodes >= 2)
  let act = @moon_cel.activation_from_json(
      "{\"tool\":{\"name\":\"git_diff\",\"cost_usd\":0.10}}",
    )
    .unwrap()
    .with_function("is_allowed", fn(args) {
      Ok(@moon_cel.val_bool(args == [@moon_cel.val_string("git_diff")]))
    })
  assert_eq(prog.eval(act).unwrap().value, @moon_cel.val_bool(true))
  // Undeclared fields and cross-type comparisons are caught statically:
  assert_true(
    @moon_cel.compile("tool.typo_field == 'x'", env~)
    is Err(@moon_cel.TypeErrors(_)),
  )
}
```

### 3. Partial Evaluation with `Unknown` Paths & $O(N)$ Residual Policy Pruning

```moonbit check
///|
test "readme: partial evaluation with residual policy" {
  let prog = @moon_cel.compile(
    "request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && user.mfa_verified))",
  ).unwrap()
  let rep = prog
    .eval_json_partial(
      "{\"request\":{\"env\":\"prod\"},\"user\":{\"role\":\"sre\",\"clearance\":4}}",
      ["user.mfa_verified"],
    )
    .unwrap()
  assert_eq(rep.residual.unwrap().pretty(), "user.mfa_verified")
}
```

### 4. ReDoS-Proof Thompson NFA Regex, RFC 3339 Timestamps & Extensions

```moonbit check
///|
test "readme: redos-proof regex, chrono, strings, math, base64" {
  let res = @moon_cel.eval_expr(
    "!'aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'.matches('^(a+)+b$') && string(base64.decode(base64.encode(b'cel'))).upperAscii() == 'CEL' && math.greatest(3, 9, 5) == 9 && (timestamp('2026-12-07T14:00:00Z') + duration('1h30m')).getHours() == 15",
  ).unwrap()
  assert_eq(res, @moon_cel.val_bool(true))
}
```

## Architecture & Scope Notes

- **Positioning vs `Cedar` / `cel-go`**: `Cedar` focuses on RBAC/ABAC authorization hierarchies (`permit`/`forbid` over principals/actions/resources); **Google CEL** is a general-purpose, non-Turing-complete expression & validation language used across Kubernetes `ValidatingAdmissionPolicy`, Envoy/Istio, Firebase, and AI Agent tool-call guardrails. Unlike `cel-go` (which depends on Go runtime + Protobuf reflection and compiles to multi-MB Wasm), `moon-cel` uses lightweight `ObjectSchema` + JSON activations to compile into a **~280 KiB zero-import WasmGC sandbox**.
- **Scope Honesty**: `moon-cel` targets JSON/ObjectSchema policy evaluation (no Protobuf reflection wire descriptors) and fixed-offset/UTC RFC 3339 timezones (no full IANA DST database). Stateless CEL rules should be paired with host-side argument canonicalization and session spend counters for production AI Agent gateways.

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
