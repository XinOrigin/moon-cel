# moon-cel (`XinOrigin/moon_cel`)

[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Live WasmGC Playground](https://img.shields.io/badge/Live%20Demo-WasmGC%20Playground%20%26%20ReDoS%20Duel-10b981.svg)](https://xinorigin.github.io/moon-cel/)

**Live Interactive WasmGC Playground, AI Agent Guardrail Sandbox & 3-Backend Arena**: https://xinorigin.github.io/moon-cel/

**Zero-dependency, pure-MoonBit Google CEL (Common Expression Language) engine** — compiling to a **315.9 KiB zero-import WasmGC sandbox** (1.2×–5.2× faster and 4.5× smaller than JS on V8), **Wasm 1.0**, **JS**, and **Native** (`14.5 µs` pre-parsed / `30.2 µs` end-to-end JSON guardrail eval, `6.1 µs` $O(N)$ partial eval).

Built for **AI Agent MCP tool-call guardrails**, **Kubernetes `ValidatingAdmissionPolicy`**, **feature flags**, and **edge WasmGC policy enforcement**.

## Why `moon-cel`?

- **Zero external dependencies** (`moonbitlang/core` only; **0 host imports** in WasmGC & Wasm 1.0).
- **Rich `cel-spec` frontend**: UTF-8 lexer, depth-guarded parser, all 6 standard macros (`has`, `all`, `exists`, `exists_one`, `map`, `filter`), plus **`cel.bind`** and **`optional`** (`.?`, `[?]`, `optional.of`, `optional.ofNonZeroValue`, `optional.none`, `.hasValue()`, `.value()`, lazy `.or()`, lazy `.orValue()`).
- **Static Type Checker & Cost Budgeting**: `TypeEnv` with `ObjectSchema` field validation, custom host functions, compile-time regex checks, and Kubernetes-style static cost bounds.
- **Metered Kleene 3-Valued Evaluator & $O(N)$ Partial Evaluation**: Error absorption across `&&`/`||` and comprehensions, non-absorbable `EvalLimits`, compiled regex caching, and single-pass memoized residual AST pruning.
- **ReDoS-Proof Thompson NFA Regex & RFC 3339 Chrono**: Linear-time NFA with nesting & compile-step caps (`10.4 µs` on `^(a+)+b$`), RFC 3339 `Timestamp`/`Duration`, `strings`, `math`, and strict RFC 4648 `base64`.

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

const cel = await createCelEngine(); // 315.9 KiB WasmGC, 0 host imports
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

### 3-Backend WasmGC vs Wasm 1.0 vs JS (Node.js v24 V8, `BIT_EXACT` Parity)

| Workload | WasmGC (**315.9 KiB**, 0 imports) | Wasm 1.0 (**414.1 KiB**, 0 imports) | MoonBit JS (**1,430.6 KiB**) | WasmGC Speedup vs JS |
| :--- | ---: | ---: | ---: | ---: |
| W0: Full Compile Pipeline | **`536.6 µs`** | `1,110.6 µs` | `639.8 µs` | **1.19×** |
| W1: AI Agent MCP Guardrail (`cel.bind` + Regex + Chrono) | **`393.1 µs`** | `939.2 µs` | `915.2 µs` | **2.33×** |
| W2: K8s Admission Comprehensions + `.?` Optional | **`91.2 µs`** | `266.9 µs` | `215.4 µs` | **2.36×** |
| W3: Partial Eval + $O(N)$ Residual Pruning | **`56.1 µs`** | `79.2 µs` | `100.2 µs` | **1.79×** |
| W4: ReDoS NFA + Base64 / Strings / Math | **`40.5 µs`** | `329.1 µs` | `210.7 µs` | **5.20×** |

## Scope, Positioning & Verification

- **Positioning vs `Cedar` / `cel-go`**: `Cedar` focuses on RBAC/ABAC authorization hierarchies (`permit`/`forbid`); **Google CEL** is a general-purpose, non-Turing-complete expression & validation language used in K8s `ValidatingAdmissionPolicy`, Envoy/Istio, Firebase, and AI Agent tool-call guardrails. Unlike `cel-go` (multi-MB Go Wasm + Protobuf reflection), `moon-cel` ships a **315.9 KiB zero-import WasmGC sandbox** for JSON/`ObjectSchema` rules.
- **Verification**: **104 cross-target tests passing across all 4 targets** (`wasm`, `wasm-gc`, `js`, `native` = 416 test executions with `--deny-warn`), **68-vector Python differential oracle** (incl. residual re-evaluation equivalence & multi-byte UTF-8/Emoji), standalone `npm/test.mjs` WasmGC SDK checks, and interactive browser Playground & Live ReDoS Duel ([docs/index.html](docs/index.html)).

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for package DAG and internal invariants.

## License

Apache-2.0 — see [LICENSE](LICENSE).
