# Project Proposal: `moon-cel` (`XinOrigin/moon_cel`)

> **MoonBit 2026 Open-Source Hackathon (December Track)**  
> **Repository**: `https://github.com/XinOrigin/moon-cel` | **License**: Apache-2.0 | **Dependencies**: Zero (`moonbitlang/core` only)

## 1. Ecosystem Gap & Motivation

Google **CEL (Common Expression Language, `cel-spec`)** is the industry standard for fast, non-Turing-complete, statically type-checked policy evaluation across Kubernetes (`ValidatingAdmissionPolicy`), Envoy/Istio, Firebase, Google Cloud IAM, and modern **AI Agent MCP tool-call guardrails**. Yet as of December 2026, **`mooncakes.io` has zero CEL packages**.

`moon-cel` delivers a **zero-dependency, pure-MoonBit Google CEL compiler, static analyzer, optimizer, and evaluator** targeting all 4 MoonBit backends (`wasm-gc`, `wasm`, `js`, `native`) — letting edge workers, browsers, and native services evaluate policies in microseconds with **0 JS imports** in WasmGC (**274.7 KiB**).

## 2. Target Use Cases

1. **AI Agent MCP Tool-Call Guardrails & Human-in-the-Loop Workflows**: Evaluate typed tool-call policies (shell safety regexes, secret path exfiltration blocks, USD spend caps, UTC business-hour windows) in **12.0 µs**, using **Partial Evaluation (`UnknownSet`)** to emit minimal residual policies (e.g. `agent.human_approved`) when human sign-off is required.
2. **Kubernetes `ValidatingAdmissionPolicy` & Infrastructure Policy-as-Code**: Statically validate object schemas (`ObjectSchema`), reject comprehension DoS bombs via **Kubernetes-style static cost budgeting**, and evaluate `all`/`exists`/`exists_one`/`map`/`filter` pod admission rules in **22.0 µs**.
3. **Zero-Import Browser & Edge WasmGC Policy Sandboxes**: Compile once into a **274.7 KiB WasmGC** or **351.8 KiB Wasm 1.0** module with zero host imports for client-side rule validation, feature flags, and multi-tenant SaaS rulesets without ReDoS or infinite-loop risk.

## 3. Technical Scope & Architecture

- **Frontend (`ast/`, `lexer/`, `parser/`)**: Complete `cel-spec` lexer (raw/triple/bytes literals, escapes, `Int64::MIN`, reserved words), depth-guarded recursive-descent parser, and canonical expansion of all 6 standard macros (`has`, `all`, `exists`, `exists_one`, `map`, `filter`).
- **Static Analysis & Optimization (`checker/`, `optimize/`)**: `TypeEnv` with `ObjectSchema` field verification, custom overloads, compile-time regex validation, Kubernetes-style static cost bounds (`min_cost`/`max_cost`/`max_comprehension_depth`), plus error-preserving constant folding and Kleene dead-branch elimination.
- **Runtime & Extensions (`runtime/`, `regex/`, `chrono/`)**: Exact Kleene 3-valued `&&`/`||` & `__not_strictly_false__` comprehension error absorption, exact 64-bit `Int64`/`UInt64`/`Double` comparisons, checked 64-bit arithmetic, metered non-absorbable runtime cost/depth limits, `UnknownSet` partial evaluation with residual AST pruning, linear-time **ReDoS-proof Thompson NFA** regex (**9.1 µs** on `^(a+)+b$`), RFC 3339 `Timestamp`/`Duration`, and `strings`/`math`/`base64` extensions.

## 4. Verification & Measured Results

- **All 4 MoonBit Targets (`wasm`, `wasm-gc`, `js`, `native`)**: **28/28 tests** (unit + hardening + 4 executable `README.mbt.md` doc-tests) passing with `--deny-warn`.
- **Independent Python Differential Oracle**: Byte-identical CLI & guardrail parity (`native == js`) + **49/49 `cel-spec` conformance vectors** cross-checked against Python `datetime`, `re`, `base64`, and exact integer arithmetic.
- **3-Backend Browser Demo & Arena**: Verified **BIT_EXACT** parity across `WasmGC` (274.7 KiB, 0 imports), `Wasm 1.0` (351.8 KiB, 0 imports), and `JS` (1,305.3 KiB).
