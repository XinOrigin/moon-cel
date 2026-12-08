# moon-cel (`XinOrigin/moon_cel`)

[![CI](https://github.com/XinOrigin/moon-cel/actions/workflows/ci.yml/badge.svg)](https://github.com/XinOrigin/moon-cel/actions/workflows/ci.yml)
[![mooncakes.io](https://img.shields.io/badge/mooncakes.io-XinOrigin%2Fmoon__cel-f59e0b.svg)](https://mooncakes.io/docs/XinOrigin/moon_cel)
[![Targets](https://img.shields.io/badge/targets-wasm%20%7C%20wasm--gc%20%7C%20js%20%7C%20native-6366f1.svg)](moon.mod)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Live WasmGC Playground](https://img.shields.io/badge/Live%20Demo-WasmGC%20Playground%20%26%20ReDoS%20Duel-10b981.svg)](https://xinorigin.github.io/moon-cel/)

**Live Interactive WasmGC Playground, AI Agent Guardrail Sandbox & 3-Backend Arena**: https://xinorigin.github.io/moon-cel/
**中文评审导览 / Judging Dossier**: [docs/JUDGING_DOSSIER.md](docs/JUDGING_DOSSIER.md)

**Zero-dependency, pure-MoonBit Google CEL (Common Expression Language) engine (`v0.2.1`)** — passing **1,771 / 1,775 (99.8%) official `google/cel-spec` v0.26.0 conformance tests across all 22 core & standard extension suites (21/22 suites at 100.0%)**, compiling to a **473.4 KiB zero-import WasmGC sandbox** (**54.6× smaller raw / 27.8× smaller gzip**, **5.2× faster symmetric cold start**, **44.2× faster Wasm compile**, and **22.1× faster Wasm FFI partial eval** than Google `cel.dev/cel-go` Go Wasm), plus **Wasm 1.0**, **JS**, and **Native** (`8.82 µs` pre-parsed / `9.64 µs` end-to-end JSON guardrail eval, `5.74 µs` $O(N)$ partial eval).

Built for **AI Agent MCP tool-call guardrails** ([npm/mcp_stdio_guardrail.mjs](npm/mcp_stdio_guardrail.mjs) & [examples/cf_worker_guardrail/](examples/cf_worker_guardrail/README.md)), **Kubernetes `ValidatingAdmissionPolicy`**, **feature flags**, and **edge WasmGC policy enforcement**.

![External Benchmark](docs/assets/bench_external.svg)

## Why `moon-cel`?

- **Zero external dependencies** (`moonbitlang/core` only; **0 host imports** in WasmGC & Wasm 1.0).
- **99.8% Official `google/cel-spec` v0.26.0 Conformance**: Full frontend (CEP-348 backtick selectors `` .`/api/v1` ``, longest-prefix qualified idents), v1 & **v2 two-variable comprehension macros (`macros2`)**, **`cel.bind`**, complete **`optionals`** (`.?`, `[?]`, `optMap`, `optFlatMap`, chaining, `{?k: v}`, `[?e]`, `optional_type`), and all 14 `google.protobuf.*` well-known wrapper/value/timestamp/duration types ([docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md)).
- **Static Type Checker & Cost Budgeting**: `TypeEnv` with `ObjectSchema` / `OptStruct` field validation, custom host functions, namespace shadowing hygiene, compile-time regex checks, and Kubernetes-style static cost bounds.
- **Metered Kleene 3-Valued Evaluator & $O(N)$ Partial Evaluation**: Error absorption across `&&`/`||` and comprehensions, non-absorbable `EvalLimits`, local-scope unknown isolation, element-level container unknowns, compiled regex caching, and single-pass memoized residual AST pruning (`4096`-node cap) with 100% re-parseable macro pretty-printing.
- **ReDoS-Proof Thompson NFA Regex, IANA Chrono & Standard Extensions**: Linear-time NFA (**`7.99 µs`** WasmGC vs **`136.1 ms`** `@marcbachmann/cel-js` on 24 `'a'`s = **17,024× faster**), POSIX character classes, RFC 3339 `Timestamp`/`Duration` + ~100+ pure-MoonBit 2024–2026 IANA DST zones, full `strings` (incl. `string.format` & Unicode `trim`), `sets_ext`, `lists_ext`, `math_ext`, and `base64`.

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

### Node.js / MCP Stdio Guardrail / Cloudflare Workers (`npm/`, zero npm dependencies)

```js
import { createCelEngine } from './npm/index.mjs';

const cel = await createCelEngine(); // 473.4 KiB WasmGC, 0 host imports (npm/index.mjs 2.4 KiB + npm/edge.mjs 6.5 KiB)
const policy = cel.compile(
  "cel.bind(cost, tool.?estimated_cost_usd.orValue(0.0), tool.name in agent.allowed_tools && (cost <= 2.5 || agent.human_approved))",
);
const res = policy.evalPartial(
  { tool: { name: 'deploy_prod', estimated_cost_usd: 15.0 }, agent: { allowed_tools: ['deploy_prod'] } },
  ['agent.human_approved'],
);
// res.residual === "agent.human_approved"
```

Run the real JSON-RPC 2.0 MCP stdio guardrail server ([npm/mcp_stdio_guardrail.mjs](npm/mcp_stdio_guardrail.mjs)):

```bash
node npm/mcp_stdio_guardrail.mjs --verbose
node npm/test_mcp_stdio.mjs   # End-to-end JSON-RPC 2.0 test (-32001 BLOCKED / -32002 REQUIRE_HUMAN_APPROVAL -> APPROVED)
```

## External Benchmarks & Ecosystem Comparison ([docs/BENCHMARKS.md](docs/BENCHMARKS.md))

All external numbers below were captured in a single atomic run (`scripts/bench_external.py --write-svg`, `2026-12-07T19:37:11Z`) on Apple M4 (`arm64`) / Node.js v26.13.1 / Go `1.27.4` (`cel.dev/cel-go v0.33.4`, `-ldflags="-s -w"`, `cel.OptOptimize`, symmetric lazy 1-policy cold start) / `@marcbachmann/cel-js v8.0.0`.

### 1. Honest Ecosystem Capability Matrix

| Capability | `XinOrigin/moon_cel` (`v0.2.1`) | `aloyscc/moon_cel` (`0.1.0`) | `jaredzhou/mooncedar` (`0.1.5`) | Google `cel.dev/cel-go` (`v0.33.4`) | `@marcbachmann/cel-js` (`v8.0.0`) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Language / Policy Model** | Google CEL (`cel-spec v0.26.0`) | Google CEL (`v0.25.3` bounded `v0.1` subset) | AWS Cedar RBAC/ABAC (`permit`/`forbid`) | Google CEL (official reference) | Google CEL (pure JS) |
| **Deps & Targets** | `0` deps; `wasm-gc`, `wasm`, `js`, `native` | `0` deps; core all, CLI `native`-only | `moonbitlang/x`; `preferred_target: "native"` | Go + Protobuf + ANTLR4; Native & Go Wasm | `0` npm deps; JS / Edge |
| **Official `cel-spec`** | **1,771 / 1,775 (99.8%)**, 21/22 suites 100% | Not claimed ("intentionally bounded v0.1 subset") | N/A (Cedar, 494 tests) | Reference ~100% (incl. `.proto`) | Partial (rejects `(?i)`) |
| **Wasm Size & Imports** | **`473.4 KiB`** (`177.2 KiB` gz), **`0` imports** | No Wasm SDK | No Wasm SDK | `25.26 MiB` (`4.81 MiB` gz), `24` imports + `wasm_exec.js` | N/A (~`222 KiB` JS) |
| **Macros, `optionals`, Chrono, 6 Ext** | Full v1 + `macros2` + `cel.bind` + `optionals` (89/89) + ~100+ IANA DST + all 6 ext | v1 macros + core strings (`optionals` & chrono unsupported) | Cedar entity/record/set ops | Full + K8s `network_ext` | v1 + `cel.bind` + opt-in subset |
| **Regex ReDoS Safety** | Linear Thompson NFA + RE2 `(?i)`/POSIX | Bounded subset (no groups/classes/alternation) | Cedar `like` wildcard | Linear Go RE2 | **Vulnerable** (JS `RegExp`) |
| **Partial Eval & Cost** | $O(N)$ memoized + re-parseable macro `pretty()`; static + runtime `EvalLimits` | Runtime `EvalLimits` only | `evaluate` + `reauthorize` | `OptTrackState` + `ResidualAst`; static + runtime cost | Parse-time limits only |
| **`.proto` Wire-Reflection** | 14 `google.protobuf.*` WKT + JSON/`ObjectSchema` | Unsupported in v0.1 | N/A | **Full** `.proto` descriptors | JSON / JS objects |

### 2. Node.js v26 WasmGC vs `cel-go` Go Wasm & `@marcbachmann/cel-js`

| Workload / Metric | `moon-cel` WasmGC | `cel-go` Go Wasm (`-s -w`) | `@marcbachmann/cel-js` | `moon-cel` WasmGC Advantage |
| :--- | ---: | ---: | :--- | :--- |
| **Raw / Gzip Binary** | **`473.4 KiB`** / **`177.2 KiB`** | `25.26 MiB` / `4.81 MiB` | — | **54.6× / 27.8× smaller** |
| **Node v26 Cold Start (5 runs, 1 env + 1 policy)** | **`35.5 ms`** *(min `34.1 ms`)* | `184.1 ms` *(min `149.2 ms`)* | — | **5.2× faster** |
| **W0: Full Compile Pipeline** | **`53.5 µs`** | `2,363.8 µs` *(2.36 ms)* | `7.36 µs` *(parse only, no `(?i)`)* | **44.2× faster vs `cel-go` Wasm** |
| **W1: AI Agent MCP Guardrail** | **`11.6 µs`** *(FFI: `30.9 µs`)* | `31.4 µs` *(FFI: `97.9 µs`)* | `1.83 µs` *(native obj, rejects `(?i)`)* | **2.70×** in-Wasm / **3.17×** FFI vs `cel-go` |
| **W2: K8s Admission + `.?`** | **`13.1 µs`** *(FFI: `31.8 µs`)* | `42.4 µs` *(FFI: `123.3 µs`)* | `3.96 µs` *(native obj, no sandbox)* | **3.24×** in-Wasm / **3.88×** FFI vs `cel-go` |
| **W3: Partial Eval + Residual** | **`7.29 µs`** *(FFI: `16.7 µs`)* | `450.6 µs` *(FFI: `368.2 µs`)* | *Unsupported* | **61.8×** in-Wasm / **22.1×** FFI vs `cel-go` |
| **ReDoS `^(a+)+b$` (`24 'a's + '!'`)** | **`7.99 µs`** *(28`'a'`: **`8.69 µs`**)* | `19.0 µs` *(28`'a'`: `17.9 µs`)* | **`136.1 ms`** *(28`'a'`: `>2.1 s`)* | **17,024× faster vs `cel-js`** |

On native `arm64`, `moon-cel` compiles **7.5× faster** (`33.4 µs` vs `251.8 µs`; `11.22 µs` on idle P-core), partial-evaluates **8.7× faster** (`5.74 µs` vs `50.2 µs`; `5.17 µs` on idle P-core), and evaluates end-to-end JSON guardrails **1.2× faster** (`9.64 µs` vs `11.6 µs`) than native `cel-go`, while native `cel-go` leads steady-state evaluation over pre-parsed Go maps (`2.29 µs` vs `8.82 µs`). All 3 MoonBit web backends (`wasm-gc`, `wasm`, `js`) pass `BIT_EXACT` checksum parity.

## Scope, Verification & Reproduction

- **Official `google/cel-spec` v0.26.0 Conformance (`python3 scripts/conformance/run_conformance.py`)**: **1,771 / 1,775 (99.8%)** across 22 Core + Standard Extension suites (**21/22 suites at 100.0%**), with 4 documented exact-arithmetic `big_lossy_double` divergences and 5 disclosed `list<*>`/`map<*>` type-display normalizations; `network_ext` is honestly marked **`0 / 69` (Out of Scope)**, and 8 binary `.proto` descriptor files (`808` cases) + `119` skipped cases (`106` proto2/proto3 `TestAllTypes` + `13` non-proto CEL `container` namespace) + `unknowns.textproto` (`0`-case empty stub) are transparently accounted for ([docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md)).
- **Full Automated Gates**: **153** MoonBit tests (incl. 4 `README.mbt.md` doc-tests) under `--warn-list '@a'`, **80 / 80** Python differential oracle vectors (4/4 residual re-evaluation equivalences), `node npm/test.mjs` + `node npm/test_mcp_stdio.mjs`, and 3-OS CI green across `ubuntu-latest` / `macos-latest` / `windows-latest` (`v0.2.1` [PR #2 Run `#47992955558`](https://github.com/XinOrigin/moon-cel/actions/runs/47992955558)).

See [docs/JUDGING_DOSSIER.md](docs/JUDGING_DOSSIER.md), [docs/BENCHMARKS.md](docs/BENCHMARKS.md), [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [AI_USAGE.md](AI_USAGE.md), and [NOTICE](NOTICE).

## License

Apache-2.0 — see [LICENSE](LICENSE) and [NOTICE](NOTICE).
