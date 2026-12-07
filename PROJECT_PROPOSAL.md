# Project Proposal: `moon-cel` (`XinOrigin/moon_cel`)

> **MoonBit 2026 Open-Source Hackathon (December Track)**  
> **Repository**: `https://github.com/XinOrigin/moon-cel` | **License**: Apache-2.0 | **Dependencies**: Zero (`moonbitlang/core` only)

## 1. Ecosystem Gap & Motivation

Google **CEL (Common Expression Language, `cel-spec`)** is the standard non-Turing-complete expression and validation language across Kubernetes (`ValidatingAdmissionPolicy`), Envoy/Istio, Firebase, Google Cloud IAM, and **AI Agent MCP tool-call guardrails**. While `mooncakes.io` has a Cedar authorization package (RBAC/ABAC `permit`/`forbid`), it has **zero Google CEL packages**.

`moon-cel` delivers a **zero-dependency, pure-MoonBit Google CEL engine** across all 4 MoonBit backends (`wasm-gc`, `wasm`, `js`, `native`), compiling into a **315.9 KiB zero-import WasmGC sandbox** with pre-compiled handles that runs **1.2×–5.2× faster and 4.5× smaller than JS** on V8 (compared to multi-MB Go Wasm builds for `cel-go`).

## 2. Target Use Cases

1. **AI Agent MCP Tool-Call Guardrails & Human-in-the-Loop Workflows**: Evaluate typed tool-call rules in **14.5 µs** (pre-parsed) / **30.2 µs** (end-to-end JSON), using **$O(N)$ memoized Partial Evaluation (`UnknownSet`)** (`6.1 µs`) to immediately hard-block policy violations while simplifying pending approvals into minimal residual policies (`agent.human_approved`). Paired with a ready-to-use zero-dependency JS/TS WasmGC SDK (`npm/`).
2. **Kubernetes `ValidatingAdmissionPolicy` & Sparse JSON Validation**: Statically type-check object schemas (`ObjectSchema`), reject comprehension DoS bombs via static cost budgeting, and write clean sparse-JSON rules using **`cel.bind`** and **`optional`** chaining (`.?`, `[?]`, `.orValue()`).
3. **Zero-Import Browser & Edge WasmGC Policy Sandboxes**: Run dynamic user CEL policies directly inside a **315.9 KiB WasmGC** or **414.1 KiB Wasm 1.0** module with **0 host imports** and **ReDoS-proof linear-time Thompson NFA regex** (`10.4 µs` on `^(a+)+b$`).

## 3. Technical Scope & Scope Boundaries

- **Frontend (`ast/`, `lexer/`, `parser/`)**: `cel-spec` lexer (raw/triple/bytes literals, escapes, `Int64::MIN`, reserved words), depth-guarded parser, all 6 standard macros (`has`, `all`, `exists`, `exists_one`, `map`, `filter`), plus `cel.bind` and `optional` (`.?` / `[?]`).
- **Static Analysis & Sound Optimization (`checker/`, `optimize/`)**: `TypeEnv`, `ObjectSchema` validation, cross-type equality/conversion soundness checks, compile-time regex check, static `CostEstimate`, error-preserving constant folding, and type-safe Kleene dead-branch elimination.
- **Runtime & Extensions (`runtime/`, `regex/`, `chrono/`)**: Kleene 3-valued logic & `__not_strictly_false__` comprehension error absorption, exact 64-bit `Int64`/`UInt64`/`Double` comparisons, checked 64-bit arithmetic, non-absorbable runtime `EvalLimits`, regex compilation cache, $O(N)$ memoized residual pruning, Thompson NFA regex (with nesting & compile-step caps), RFC 3339 `Timestamp`/`Duration`, and `strings`/`math`/`base64`.
- **Honest Boundaries**: Targets JSON/`ObjectSchema` activations (no Protobuf reflection wire descriptors) and fixed-offset/UTC RFC 3339 timestamps (no full IANA DST database).

## 4. Verification & Measured Results

- **All 4 MoonBit Targets (`wasm`, `wasm-gc`, `js`, `native`)**: **104/104 tests passing** (416 test runs with `--deny-warn`), including multi-byte UTF-8/Emoji, `cel.bind`, `optional`, red-team security regressions, residual equivalence, and 4 executable `README.mbt.md` doc-tests.
- **Independent Python Differential Oracle**: Byte-identical `native == js` CLI/guardrail parity + **68/68 differential vectors** (including residual re-evaluation equivalence).
- **Live 0-Import WasmGC Playground, ReDoS Duel & npm SDK**: Verified `0 host imports`, pre-compiled handle cache, `BIT_EXACT` 3-backend parity across 5 workloads, and WasmGC outperforming both Wasm 1.0 (**1.4×–8.1×**) and JS (**1.2×–5.2×**) on Node.js v24 V8.
