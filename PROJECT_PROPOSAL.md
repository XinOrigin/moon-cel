# Project Proposal: `moon-cel` (`XinOrigin/moon_cel`)

> **MoonBit 2026 Open-Source Hackathon (December Track)**  
> **Repository**: `https://github.com/XinOrigin/moon-cel` | **License**: Apache-2.0 | **Dependencies**: Zero (`moonbitlang/core` only)

## 1. Ecosystem Gap & Motivation

Google **CEL (Common Expression Language, `cel-spec`)** is the standard non-Turing-complete expression and validation language across Kubernetes (`ValidatingAdmissionPolicy`), Envoy/Istio, Firebase, Google Cloud IAM, and **AI Agent MCP tool-call guardrails**. While `mooncakes.io` has a Cedar authorization package (RBAC/ABAC `permit`/`forbid`), it has **zero Google CEL packages**.

`moon-cel` delivers a **zero-dependency, pure-MoonBit Google CEL engine** passing **1,771 / 1,775 (99.8%) official `google/cel-spec` v0.26.0 conformance tests across all 22 core & standard extension suites (21/22 suites at 100.0%)**, compiling across all 4 MoonBit backends (`wasm-gc`, `wasm`, `js`, `native`) into a **396.8 KiB zero-import WasmGC sandbox** with pre-compiled handles that runs **1.39×–2.07× faster and 4.61× smaller than JS** on V8 (compared to multi-MB Go Wasm builds for `cel-go`).

## 2. Target Use Cases

1. **AI Agent MCP Tool-Call Guardrails & Human-in-the-Loop Workflows**: Evaluate typed tool-call rules in **14.5 µs** (pre-parsed) / **30.2 µs** (end-to-end JSON), using **$O(N)$ memoized Partial Evaluation (`UnknownSet` + element-level container unknowns + 100% re-parseable macro residuals)** (`6.1 µs`) to immediately hard-block policy violations while simplifying pending approvals into minimal residual policies (`agent.human_approved`). Paired with a ready-to-use zero-dependency JS/TS WasmGC SDK (`npm/`).
2. **Kubernetes `ValidatingAdmissionPolicy` & Sparse JSON Validation**: Statically type-check object schemas (`ObjectSchema`), reject comprehension DoS bombs via static cost budgeting, and write clean sparse-JSON rules using **`cel.bind`**, complete **`optionals`** (`.?`, `[?]`, `optMap`, `optFlatMap`, `{?k: v}`, `[?e]`), **`sets_ext`**, **`lists_ext`**, **`macros2`**, and **`string.format`**.
3. **Zero-Import Browser & Edge WasmGC Policy Sandboxes**: Run dynamic user CEL policies directly inside a **396.8 KiB WasmGC** or **524.4 KiB Wasm 1.0** module with **0 host imports** and **ReDoS-proof linear-time Thompson NFA regex** (`10.4 µs` on `^(a+)+b$`).

## 3. Technical Scope & Scope Boundaries

- **Frontend (`ast/`, `lexer/`, `parser/`)**: `cel-spec` v0.26.0 lexer (raw/triple/bytes literals, escapes, CEP-348 backtick selectors `` .`/api/v1` ``, `Int64::MIN`, reserved words), depth-guarded parser, all v1 & v2 comprehension macros (`has`, `all`, `exists`, `exists_one`, `existsOne`, `map`, `filter`, `transformList`, `transformMap`), `cel.bind`, and full `optionals` syntax.
- **Static Analysis & Sound Optimization (`checker/`, `optimize/`)**: `TypeEnv`, `ObjectSchema` validation, well-known `google.protobuf.*` wrapper typing, longest-prefix qualified identifier resolution, namespace variable shadowing hygiene, compile-time regex check, static `CostEstimate`, error-preserving constant folding, and type-safe Kleene dead-branch elimination.
- **Runtime & Extensions (`runtime/`, `regex/`, `chrono/`)**: Kleene 3-valued logic & `__not_strictly_false__` comprehension error absorption, exact 64-bit `Int64`/`UInt64`/`Double` comparisons, checked 64-bit arithmetic, non-absorbable runtime `EvalLimits`, regex compilation cache, $O(N)$ memoized residual pruning with 100% re-parseable macro pretty-printing, Thompson NFA regex, RFC 3339 `Timestamp`/`Duration` + ~100+ pure-MoonBit IANA DST zones, and full `strings` (incl. `string.format`), `sets_ext`, `lists_ext`, `math_ext`, and `base64`.
- **Honest Boundaries**: Targets JSON/`ObjectSchema` activations plus all 14 standard `google.protobuf.*` well-known types (no binary Protobuf descriptor reflection; optional K8s `network_ext` IP/CIDR out of core scope; IANA DST uses modern POSIX rules rather than pre-2007 historical tables). Full disclosure in [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md).

## 4. Verification & Measured Results

- **Official `google/cel-spec` v0.26.0 Conformance**: **1,771 / 1,775 (99.8%) passed** across all 22 core & standard extension suites (**21/22 suites at 100.0%**), with the sole 4 remaining cases documented as intentional mathematically-exact `2^63 - 1 < 2^63` comparisons ([docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md)).
- **All 4 MoonBit Targets (`wasm`, `wasm-gc`, `js`, `native`)**: **110/110 tests passing** (440 test runs with `--deny-warn`), plus a fresh external single-import consumer test passing on all 4 targets.
- **Independent Python Differential Oracle**: Byte-identical `native == js` CLI/guardrail parity + **80/80 differential vectors** (including 4/4 macro & policy residual re-evaluation equivalences).
- **Live 0-Import WasmGC Playground, ReDoS Duel & npm SDK**: Verified `0 host imports`, pre-compiled handle cache, `BIT_EXACT` 3-backend parity across 5 workloads, and WasmGC (`396.8 KiB`) outperforming both Wasm 1.0 (**1.58×–3.27×**) and JS (**1.39×–2.07×**) on Node.js v24 V8.
