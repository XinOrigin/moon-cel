# moon-cel (`XinOrigin/moon_cel`)

[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Live WasmGC Playground](https://img.shields.io/badge/Live%20Demo-WasmGC%20Playground%20%26%20ReDoS%20Duel-10b981.svg)](https://xinorigin.github.io/moon-cel/)

**Live Interactive WasmGC Playground, AI Agent Guardrail Sandbox & 3-Backend Arena**: https://xinorigin.github.io/moon-cel/

**Zero-dependency, pure-MoonBit Google CEL (Common Expression Language) engine** — passing **1,771 / 1,775 (99.8%) official `google/cel-spec` v0.26.0 conformance tests across all 22 core & standard extension suites (21/22 suites at 100.0%)**, and compiling to a **405.1 KiB zero-import WasmGC sandbox** (1.73×–3.88× faster and 4.64× smaller than JS on V8), **Wasm 1.0**, **JS**, and **Native** (`11.1 µs` pre-parsed / `17.0 µs` end-to-end JSON guardrail eval, `5.2 µs` $O(N)$ partial eval).

Built for **AI Agent MCP tool-call guardrails**, **Kubernetes `ValidatingAdmissionPolicy`**, **feature flags**, and **edge WasmGC policy enforcement**.

- **Zero external dependencies** (`moonbitlang/core` only; **0 host imports** in WasmGC & Wasm 1.0).
- **Official `cel-spec` v0.26.0 Conformance (99.8%)**: Full frontend (single/triple/raw/bytes literals, CEP-348 backtick selectors `` .`/api/v1` ``, longest-prefix qualified identifiers), all v1 & **v2 two-variable comprehension macros (`macros2`)**, **`cel.bind`**, complete **`optionals`** (`.?`, `[?]`, `optMap`, `optFlatMap`, optional chaining, `{?k: v}`, `[?e]`, `optional_type`), and all 14 `google.protobuf.*` well-known wrapper/value/timestamp/duration types ([docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md)).
- **Static Type Checker & Cost Budgeting**: `TypeEnv` with typed `ObjectSchema` field checks, custom function overloads, compile-time regex validation, namespace variable shadowing hygiene, and static `min_cost` / `max_cost` / `max_comprehension_depth` limits.
- **Sound AST Optimizer & Metered Kleene 3-Valued Evaluator**: Error-preserving constant folding, Kleene `&&`/`||` & `__not_strictly_false__` comprehension error absorption, exact 64-bit `Int64`/`UInt64`/`Double` comparisons, checked 64-bit arithmetic, non-absorbable runtime `EvalLimits`, compiled regex caching, and **$O(N)$ memoized partial evaluation (`UnknownSet` + element-level container unknowns + 100% re-parseable residual macro pretty-printing)**.
- **Batteries-Included Standard Extensions**: ReDoS-proof linear-time Thompson NFA regex (`regex/`), RFC 3339 `Timestamp` & Protobuf `Duration` with pure-MoonBit IANA DST rules (`chrono/`), full `strings` (incl. `string.format` with IEEE round-half-to-even & Unicode `trim`), `sets_ext`, `lists_ext`, `math_ext`, and `base64`.
- **Two First-Class Ways to Use It**: Pure MoonBit library (`moon add XinOrigin/moon_cel` — single import!) **and** standalone zero-dependency JS/TS/Edge WasmGC SDK ([npm/](npm/) with pre-compiled handles).

## Quickstart — MoonBit (Single Import)

```bash
moon add XinOrigin/moon_cel
```

```text
import {
  "XinOrigin/moon_cel",
}
```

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

## Quickstart — Node.js / Browser / Edge WasmGC SDK (`npm/`, 0 dependencies)

```js
import { createCelEngine } from './npm/index.mjs';

const cel = await createCelEngine(); // loads 405.1 KiB WasmGC, 0 host imports
const policy = cel.compile(
  "cel.bind(cost, tool.?estimated_cost_usd.orValue(0.0), tool.name in agent.allowed_tools && (cost <= 2.5 || agent.human_approved))",
);
const res = policy.evalPartial(
  { tool: { name: 'deploy_prod', estimated_cost_usd: 15.0 }, agent: { allowed_tools: ['deploy_prod'] } },
  ['agent.human_approved'],
);
// res.residual === "agent.human_approved"
```

## Measured Benchmarks (Native M4 + Node v24 WasmGC vs Wasm 1.0 vs JS)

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

| Workload | WasmGC (**405.1 KiB**, 0 imports) | Wasm 1.0 (**539.0 KiB**, 0 imports) | MoonBit JS (**1,880.9 KiB**) | WasmGC Speedup vs JS |
| :--- | ---: | ---: | ---: | ---: |
| W0: Full Compile Pipeline | **`25.9 µs`** | `79.4 µs` | `92.2 µs` | **3.56×** |
| W1: AI Agent MCP Guardrail (`cel.bind` + Regex + Chrono) | **`15.2 µs`** | `50.4 µs` | `59.0 µs` | **3.88×** |
| W2: K8s Admission Comprehensions + `.?` Optional | **`26.3 µs`** | `69.0 µs` | `59.0 µs` | **2.24×** |
| W3: Partial Eval + $O(N)$ Residual Pruning | **`12.1 µs`** | `35.6 µs` | `22.1 µs` | **1.82×** |
| W4: ReDoS NFA + Base64 / Strings / Math | **`20.2 µs`** | `58.1 µs` | `35.1 µs` | **1.73×** |

## Scope, Positioning & Verification Honesty

- **Positioning vs `Cedar` / `cel-go`**: `Cedar` targets RBAC/ABAC authorization hierarchies (`permit`/`forbid`); **Google CEL** is a general-purpose, non-Turing-complete expression & validation language powering Kubernetes `ValidatingAdmissionPolicy`, Envoy/Istio, Firebase, and AI Agent guardrails. Unlike `cel-go` (Go runtime + Protobuf reflection -> multi-MB Wasm), `moon-cel` uses lightweight `ObjectSchema` + JSON activations to ship a **405.1 KiB zero-import WasmGC sandbox**.
- **Scope Boundaries**: `moon-cel` targets JSON/`ObjectSchema` activations plus all 14 standard `google.protobuf.*` well-known types (no binary Protobuf descriptor reflection; optional Kubernetes `network_ext` IP/CIDR library out of core scope; ~100+ IANA zones use modern POSIX DST rules rather than shipping pre-2007 historical TZDB tables). See [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md) for every detail.
- **Verification**: **1,771 / 1,775 (99.8%) official `google/cel-spec` v0.26.0 conformance** across 22 core & standard extension suites (**21/22 suites at 100.0%**), **111 tests passing across all 4 targets** (`wasm`, `wasm-gc`, `js`, `native` = 444 runs with `--deny-warn`), **80-vector Python differential oracle** (incl. macro residual re-evaluation equivalence), fresh external single-import consumer test across all 4 targets, standalone `npm/test.mjs` WasmGC SDK checks, and `docs/index.html` browser Playground & Live ReDoS Duel.

See [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), and the live browser playground & ReDoS duel in [docs/index.html](docs/index.html).

## Run CLI, Examples, Benchmarks & Full Verification

```bash
moon run cmd/main --target native
moon run examples/agent_guardrail --target native
node npm/mcp_guardrail_example.mjs
moon test --deny-warn --target all
moon bench --release --target native
bash scripts/verify_all.sh
```

## License

Apache-2.0 — see [LICENSE](LICENSE).
