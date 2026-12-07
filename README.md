# moon-cel (`XinOrigin/moon_cel`)

[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Live WasmGC Playground](https://img.shields.io/badge/Live%20Demo-WasmGC%20Playground%20%26%20ReDoS%20Duel-10b981.svg)](https://xinorigin.github.io/moon-cel/)

**Live Interactive WasmGC Playground, AI Agent Guardrail Sandbox & 3-Backend Arena**: https://xinorigin.github.io/moon-cel/

**Zero-dependency, pure-MoonBit Google CEL (Common Expression Language) engine** — passing **1,771 / 1,775 (99.8%) official `google/cel-spec` v0.26.0 conformance tests across all 22 core & standard extension suites (21/22 suites at 100.0%)**, compiling to a **396.8 KiB zero-import WasmGC sandbox** (1.39×–2.07× faster and 4.61× smaller than JS on V8), **Wasm 1.0**, **JS**, and **Native** (`14.5 µs` pre-parsed / `30.2 µs` end-to-end JSON guardrail eval, `6.1 µs` $O(N)$ partial eval).

Built for **AI Agent MCP tool-call guardrails**, **Kubernetes `ValidatingAdmissionPolicy`**, **feature flags**, and **edge WasmGC policy enforcement**.

## Why `moon-cel`?

- **Zero external dependencies** (`moonbitlang/core` only; **0 host imports** in WasmGC & Wasm 1.0).
- **99.8% Official `google/cel-spec` v0.26.0 Conformance**: Full frontend (CEP-348 backtick selectors `` .`/api/v1` ``, longest-prefix qualified idents), v1 & **v2 two-variable comprehension macros (`macros2`)**, **`cel.bind`**, complete **`optionals`** (`.?`, `[?]`, `optMap`, `optFlatMap`, chaining, `{?k: v}`, `[?e]`, `optional_type`), and all 14 `google.protobuf.*` well-known wrapper/value/timestamp/duration types ([docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md)).
- **Static Type Checker & Cost Budgeting**: `TypeEnv` with `ObjectSchema` field validation, custom host functions, namespace shadowing hygiene, compile-time regex checks, and Kubernetes-style static cost bounds.
- **Metered Kleene 3-Valued Evaluator & $O(N)$ Partial Evaluation**: Error absorption across `&&`/`||` and comprehensions, non-absorbable `EvalLimits`, element-level container unknowns, compiled regex caching, and single-pass memoized residual AST pruning with 100% re-parseable macro pretty-printing.
- **ReDoS-Proof Thompson NFA Regex, IANA Chrono & Standard Extensions**: Linear-time NFA (`10.4 µs` on `^(a+)+b$`), RFC 3339 `Timestamp`/`Duration` + ~100+ pure-MoonBit IANA DST zones, full `strings` (incl. `string.format` & Unicode `trim`), `sets_ext`, `lists_ext`, `math_ext`, and `base64`.

## Quickstart

### MoonBit (Single Import — executable doc-tests in [README.mbt.md](README.mbt.md))

```bash
moon add XinOrigin/moon_cel
```

```moonbit
let prog = @moon_cel.compile(
  "cel.bind(lvl, user.?clearance.orValue(0), env == 'prod' && lvl >= 3 && user.mfa_verified)",
).unwrap()
let rep = prog.eval_json_partial(
  "{\"env\":\"prod\",\"user\":{\"clearance\":4}}",
  ["user.mfa_verified"],
).unwrap()
// rep.residual.unwrap().pretty() == "user.mfa_verified"
```

### Node.js / Browser / Edge WasmGC SDK (`npm/`, zero npm dependencies)

```js
import { createCelEngine } from './npm/index.mjs';

const cel = await createCelEngine(); // 396.8 KiB WasmGC, 0 host imports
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
| Full compile (`lex + parse + check + cost + fold`) | `38.77 µs` | ~25,800 ops/s |
| AI Agent MCP guardrail (pre-parsed `Activation`) | `14.52 µs` | ~68,900 ops/s |
| AI Agent MCP guardrail (end-to-end `eval_json` incl. JSON parse) | `30.24 µs` | ~33,100 ops/s |
| K8s admission comprehension + `.?` optional (N=3 containers) | `26.23 µs` | ~38,100 ops/s |
| Comprehension scale (`N=200` paths + cached Thompson NFA regex) | `830.55 µs` | `4.15 µs/item` |
| Partial eval + $O(N)$ memoized residual pruning | **`6.12 µs`** | **~163,400 ops/s** |
| Thompson NFA ReDoS match (`^(a+)+b$` on 30 `'a'`s + `'!'`) | `10.39 µs` | ~96,200 ops/s |
| Kleene 3-valued comprehension error absorption | `5.12 µs` | ~195,300 ops/s |

### 3-Backend WasmGC vs Wasm 1.0 vs JS (Node.js v24 V8, `v0.2.0`, `BIT_EXACT` Parity)

| Workload | WasmGC (**396.8 KiB**, 0 imports) | Wasm 1.0 (**524.4 KiB**, 0 imports) | MoonBit JS (**1,830.5 KiB**) | WasmGC Speedup vs JS |
| :--- | ---: | ---: | ---: | ---: |
| W0: Full Compile Pipeline | **`74.5 µs`** | `159.8 µs` | `127.6 µs` | **1.71×** |
| W1: AI Agent MCP Guardrail (`cel.bind` + Regex + Chrono) | **`50.8 µs`** | `89.9 µs` | `75.5 µs` | **1.49×** |
| W2: K8s Admission Comprehensions + `.?` Optional | **`46.9 µs`** | `133.1 µs` | `65.3 µs` | **1.39×** |
| W3: Partial Eval + $O(N)$ Residual Pruning | **`20.2 µs`** | `66.0 µs` | `41.8 µs` | **2.07×** |
| W4: ReDoS NFA + Base64 / Strings / Math | **`39.7 µs`** | `62.6 µs` | `67.7 µs` | **1.70×** |

## Scope, Positioning & Verification

- **Positioning vs `Cedar` / `cel-go`**: `Cedar` focuses on RBAC/ABAC authorization hierarchies (`permit`/`forbid`); **Google CEL** is a general-purpose, non-Turing-complete expression & validation language used in K8s `ValidatingAdmissionPolicy`, Envoy/Istio, Firebase, and AI Agent tool-call guardrails. Unlike `cel-go` (multi-MB Go Wasm + Protobuf reflection), `moon-cel` ships a **396.8 KiB zero-import WasmGC sandbox** for JSON/`ObjectSchema` rules.
- **Verification**: **1,771 / 1,775 (99.8%) official `google/cel-spec` v0.26.0 conformance** across 22 core & standard extension suites (**21/22 suites at 100.0%** — see [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md)), **110 cross-target tests passing across all 4 targets** (`wasm`, `wasm-gc`, `js`, `native` = 440 runs with `--deny-warn`), **80-vector Python differential oracle** (incl. macro residual re-evaluation equivalence), fresh external single-import consumer test across all 4 targets, standalone `npm/test.mjs` WasmGC SDK checks, and interactive browser Playground & Live ReDoS Duel ([docs/index.html](docs/index.html)).

See [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md) and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for conformance audit results, package DAG, and internal invariants.

## License

Apache-2.0 — see [LICENSE](LICENSE).
