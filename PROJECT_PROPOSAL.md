# Project Proposal: `moon-cel` (`XinOrigin/moon_cel`)

*MoonBit 2026 Open-Source Hackathon (December Track · `v0.2.7` release draft)*

**Try it live:** [WasmGC Playground](https://xinorigin.github.io/moon-cel/) · [Judging Dossier (中文)](docs/JUDGING_DOSSIER.md) · [Compatibility Ledger](docs/COMPATIBILITY.md) · [TZDB 2026f Verification](docs/TZDB-2026f-VERIFICATION.md) · [GitHub](https://github.com/XinOrigin/moon-cel) · [mooncakes.io (`XinOrigin/moon_cel`)](https://mooncakes.io/docs/XinOrigin/moon_cel)  
*Apache-2.0 · Zero third-party deps (`moonbitlang/core` only)*

> **路线 B 发布状态。** 这是基于快照 `243f453` 的 `v0.2.7` 发布草稿。当前 `mooncakes.io` 尚待发布该版本，`CEL_CONF` / `CEL_CORE` 最终门禁结果也尚未收录。下文数字沿用当前快照参考，未新增最终测试结论。

`moon-cel` is a pure-MoonBit implementation of Google's Common Expression Language (`cel-spec` `21ec6f4e52e8`, v0.26.0) targeting `wasm-gc`, `wasm`, `js`, and `native`. Exported across all 32 upstream `.textproto` files (`0` excluded files, `0` skipped protobuf cases), it passes 2,698 / 2,702 (99.9%) runnable conformance tests across all 30 implemented suites (`29/30` at 100%, incl. `proto2` `118/118`, `proto2_ext` `18/18`, `proto3` `85/85`, `enums` `39/39`, `dynamic` `226/226`, `wrappers` `51/51`, `block_ext` `37/37`, and `type_deductions` `66/66`; not an official certification), implements full CEL v0.26.0 message semantics (`MessageSchema` with `Proto2`/`Proto3` syntax, field default values, proto2 explicit vs. proto3 implicit field presence, `oneof` mutual exclusion, `EnumSchema`, `ExtensionSchema` / `proto.hasExt` / `proto.getExt`, `google.protobuf.Any` protobuf wire codec, and all well-known types), implements full Google RE2 regex semantics (`98/98` Go 1.27.4 `regexp` oracle; Unicode 17.0.0 `SimpleFold` case folding, General Categories & Scripts `\p{...}`/`\P{...}`, `\Q...\E`, octals `\0`..`\777`, all 14 POSIX classes, `(?P<name>...)`/`(?<name>...)`, `(?U)`), embeds **IANA TZDB 2026f** historical and modern timezone transitions (`598` zones derived from `tzdata2026f`, verified against `zic`/`TZif` reference data), compiles (`moonc v1.0.0-rc2+ca74ebe6d` on Linux CI `v0.2.6` baseline) to a standalone `1,155.2 KiB` (`1,182,941 B`) `wasm-gc` module with `0` host imports (pre-TZDB `v0.2.1` M4 baseline: `473.4 KiB` / `177.2 KiB` gz), and ships with memoized partial evaluation and single-pass AST pruning.

## 1. Motivation & Ecosystem Context

Kubernetes (`ValidatingAdmissionPolicy`), Envoy/Istio, Firebase, and Google Cloud IAM use Google CEL for deterministic, non-Turing-complete policy checks. The same execution model applies to browser/edge policy sandboxes and AI agent tool-call guardrails, where existing runtimes involve distinct scope and footprint trade-offs:

- **In MoonBit**: `aloyscc/moon_cel@0.1.0` intentionally focuses on a bounded v0.1 core subset without `optionals`, chrono types, standard extensions, partial evaluation, or a Wasm SDK. `jaredzhou/mooncedar@0.1.5` targets a neighboring policy language (AWS Cedar) rather than CEL.
- **Outside MoonBit**: Google's reference `cel-go` (`v0.33.4`) is built for server-side Go with full binary `.proto` reflection and fast native map evaluation; compiling it to Wasm (`GOOS=js GOARCH=wasm`) bundles Go's runtime, Protobuf, and ANTLR4 into the `.wasm` binary and requires external `wasm_exec.js` glue (16.6 KiB, 24 `gojs.*` host imports). Pure-JS `@marcbachmann/cel-js` (`v8.0.0`) avoids Wasm boundary overhead on plain JS objects, while omitting partial evaluation and runtime cost limits and relying on V8 `RegExp` (which backtracks exponentially on pathological patterns).

Because MoonBit compiles algebraic data types directly to WasmGC structs with no heavyweight language runtime, `moon-cel` can run a near-complete CEL engine in WasmGC without Go's Wasm footprint or JS's event-loop ReDoS exposure:

| Metric | `XinOrigin/moon_cel` (`v0.2.7` draft, M4 timings at pre-TZDB `v0.2.1`) | `aloyscc/moon_cel` (`0.1.0`) | `cel.dev/cel-go` (`v0.33.4`) | `@marcbachmann/cel-js` (`v8.0.0`) |
| :--- | :--- | :--- | :--- | :--- |
| `cel-spec` conformance | 99.9% (2,698/2,702 across all 30 Core + Std + `proto2`/`proto3`/`enums`/`block_ext`/`type_deductions` suites; `0` skipped proto cases) | v0.1 core subset | ~100% (reference, incl. proto & `network_ext`) | Partial (no RE2 `(?i)`) |
| Wasm size (raw / gzip) | `1,155.2 KiB` (`1,182,941 B`) post-RE2/TZDB WasmGC (`0` imports; pre-TZDB `v0.2.1` baseline `473.4 / 177.2 KiB`) | — (no Wasm SDK) | 25.26 / 4.81 MiB (24 imports + 16.6 KiB `wasm_exec.js`, `-s -w`) | — (JS-only, ~222 KiB unpacked) |
| Node v26 subprocess boot | 35.5 ms *(pre-TZDB M4 baseline)* | — | 184.1 ms | — (JS-native) |
| Compile / partial eval (in-Wasm / JS) | 53.5 µs / 7.29 µs *(pre-TZDB WasmGC M4 baseline)* | — / None | 2.36 ms / 450.6 µs (Go Wasm) | 7.36 µs (JS parse only) / None |
| Macros, `optionals`, chrono & exts | v1/v2 macros, `optionals`, 6 std exts, IANA TZDB 2026f (`598` zones, historical + modern DST) | v1 macros, core strings | Full + K8s `network_ext` | v1, `cel.bind`, opt-in subset |
| Regex worst-case (`^(a+)+b$`, 24 `'a'`s + `'!'`) | Linear NFA (7.99 µs WasmGC) | — (bounded subset, no groups) | Linear Go RE2 (19.0 µs Wasm) | Backtracking ReDoS (136.1 ms) |
| Partial eval & cost bounds | `O(N)`-node residual pruning + static/runtime limits | No partial eval; runtime limits | `ResidualAst` + static/runtime | No partial eval; parse limits |

> Measured on Apple M4 (`arm64`), Node.js v26.13.1, and Go 1.27.4 (`-ldflags="-s -w"`). Subprocess boot is the median across 5 fresh Node.js processes—covering process spawn, Wasm instantiation, 1 env setup, 1 compile, 1 JSON parse, and 1 eval—where Node startup accounts for most of the 35.5 ms floor.
>
> On native targets, `cel-go` leads steady-state evaluation over pre-parsed activations (2.29 µs vs. 8.82 µs), while `moon-cel` leads compile (33.4 µs vs. 251.8 µs), partial eval (5.74 µs vs. 50.2 µs), and end-to-end JSON guardrails (9.64 µs vs. 11.6 µs for native `cel-go`). On plain in-memory JS objects without Wasm JSON/FFI boundary overhead or RE2 `(?i)`, `cel-js` avoids serialization cost altogether. Full methodology: [docs/BENCHMARKS.md](docs/BENCHMARKS.md).

## 2. Target Use Cases

1. **AI Agent Tool-Call Guardrails (Human-in-the-Loop)**: Tool-call policies often combine static allowlists with values not yet known at call time, such as human sign-off. For the guardrail rule in [npm/mcp_stdio_guardrail.mjs](npm/mcp_stdio_guardrail.mjs):

   ```cel
   cel.bind(cost, tool.?estimated_cost_usd.orValue(0.0),
     tool.name in agent.?allowed_tools.orValue([]) && cost >= 0.0 &&
       (cost <= 2.50 || (agent.?trust_tier.orValue(0) >= 3 && agent.human_approved)))
   ```

   Marking `agent.human_approved` unknown splits evaluation into two paths: disallowed calls return `false` immediately without prompting, whereas an allowed high-cost call (`agent.trust_tier: 3`, `tool.estimated_cost_usd: 15.0`) simplifies to the re-parseable residual `(true && agent.human_approved)` so the caller can pause for approval and re-evaluate that residual later.

   End-to-end JSON guardrail evaluation takes 9.64 µs on native (vs. 11.6 µs for native `cel-go`), and in-Wasm evaluation takes 11.6 µs on WasmGC (vs. 31.4 µs for `cel-go` Wasm, excluding JS↔Wasm JSON FFI). The repository includes an in-repo zero-dependency JS/TS WasmGC SDK ([npm/](npm/), packaged locally via `npm pack`, not yet published on `npmjs.org`), an offline MCP JSON-RPC 2.0 stdio policy server ([npm/mcp_stdio_guardrail.mjs](npm/mcp_stdio_guardrail.mjs)), and a Cloudflare Worker example ([examples/cf_worker_guardrail/README.md](examples/cf_worker_guardrail/README.md)) using deploy-time `CompiledWasm` (instantiation and CEL compile still run at worker startup).

2. **Kubernetes Admission & Sparse JSON Validation**: Policy expressions are type-checked against `ObjectSchema` at compile time, static cost budgeting rejects quadratic comprehensions before execution, and sparse-JSON rules stay concise via `cel.bind` and chained `optionals` (for example, `object.?spec.?securityContext.?runAsNonRoot.orValue(false)`).

3. **Sandboxes for Untrusted Browser & Edge Policies**: Tenant-submitted filters and routing rules execute inside a standalone WasmGC (`1,155.2 KiB` / `1,182,941 B`) or Wasm 1.0 (`1,474.6 KiB` / `1,509,940 B`) module with `0` host imports and linear-time Thompson NFA regex matching, isolating host capabilities and avoiding event-loop ReDoS stalls.

## 3. Architecture & Scope

- **Frontend (`ast/`, `lexer/`, `parser/`)**: Parses `cel-spec` v0.26.0 syntax (CEP-348 backtick selectors, `cel.bind`, v1/v2 comprehension macros, and `optionals`) under explicit recursion and operator/selector chain depth caps that return parse errors instead of overflowing the stack.

- **Static Checker & Optimizer (`checker/`, `optimize/`)**: Type-checks expressions against `MessageSchema` (`Proto2`/`Proto3` syntax, defaults, presence, `oneof`s, `EnumSchema`, `ExtensionSchema`), JSON/`ObjectSchema`, and all `google.protobuf.*` well-known types (incl. `Any` and `FieldMask`), resolving longest-prefix qualified names without colliding with extension namespaces (such as user variables named `math` or `lists`). It also validates regex syntax at compile time, enforces static cost bounds, and runs error-preserving constant folding (1 MiB folded-string cap) plus Kleene dead-branch elimination.

- **Metered Evaluator & Partial Eval (`runtime/`)**: Evaluates expressions under Kleene 3-valued logic (absorbing non-fatal operand errors such as `1 / 0 == 0 && false -> false`), while propagating `EvalLimits` step-budget exhaustion unmasked so error absorption cannot swallow budget traps. Implements full CEL v0.26.0 message semantics—typed field default values (including proto2 custom defaults and nested empty message traversal), proto2 explicit vs. proto3 implicit scalar/enum/collection/optional/oneof presence in `has()` and `.?`, `oneof` mutual exclusion, `null` clearing vs. repeated/map null pruning, `proto.hasExt`/`proto.getExt`, and pure-MoonBit protobuf wire-format packing/unpacking for `google.protobuf.Any`. Single-pass `O(N)`-node memoized residual pruning preserves concrete sibling elements inside containers and prints macros back as surface CEL syntax via `pretty()`, verified to round-trip through the parser (4/4 differential residual checks).

- **Built-in Extensions (`regex/`, `chrono/`, `runtime/`)**: Ships a pure-MoonBit linear-time Thompson NFA regex engine targeting full Google RE2 semantics (`(?i)` Unicode 17.0.0 `SimpleFold`, all 38 General Categories & 174 Scripts `\p{...}`/`\P{...}`, `\Q...\E`, RE2 octals `\0`..`\777`, `\x{...}`, `\a`, all 14 POSIX classes, `(?P<name>...)`, `(?U)`, and quantifier/state limits). Time support covers RFC 3339 timestamps and CEL/Protobuf unit durations with embedded **IANA TZDB 2026f** historical and modern transition tables (`598` canonical zones and backward links generated from `tzdata2026f`, alongside fixed `±HH:MM` and `Etc/GMT±N` offsets; unsupported names return `InvalidTimezone`), alongside all six standard extensions: `bindings_ext` (`cel.bind`), `strings` (incl. `string.format`), `sets_ext`, `lists_ext`, `math_ext`, and `encoders_ext` (`base64`).

- **Scope & Remaining Roadmap**: `moon-cel` covers **full CEL v0.26.0 message, enum, extension, and well-known type semantics** (using explicit `MessageSchema`/`EnumSchema`/`ExtensionSchema` definitions plus pure-MoonBit protobuf wire encoding/decoding for `google.protobuf.Any`) alongside JSON/`ObjectSchema` activations, passing 100% of the `proto2`, `proto2_ext`, `proto3`, `enums`, `dynamic`, `wrappers`, and `type_deductions` conformance suites. Only the optional Kubernetes `network_ext` (IP/CIDR, 0/69) remains unimplemented on the follow-on roadmap. Historical timezone lookups follow IANA TZDB 2026f POSIX main data and backward links without consulting the host OS timezone database (optional `backzone` non-Joda overrides are not included, and future legal changes require regenerating the TZDB snapshot). See [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) for RE2 resource caps and `matches()` bool-only capture notes.

## 4. Verification & Measured Results

- **Official `cel-spec` Conformance**: Passes 2,698 / 2,702 (99.9%) runnable tests across all 30 implemented suites (`29/30` at 100%, incl. `proto2` `118/118`, `proto2_ext` `18/18`, `proto3` `85/85`, `enums` `39/39`, `dynamic` `226/226`, `wrappers` `51/51`, `block_ext` `37/37`, `type_deductions` `66/66`, `0` excluded `.textproto` files, `0` skipped protobuf cases, `0` type-display normalizations, exact IEEE-754 float comparison, and 254 expected-error vectors verified by stage) via [scripts/conformance/run_conformance.py](scripts/conformance/run_conformance.py). The 4 remaining cases are intentional exact-arithmetic comparisons against legacy lossy-double expectations (`big_lossy_double`); unimplemented optional `network_ext` (0/69) and the 0-case upstream `unknowns.textproto` stub are itemized in [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md).

- **Cross-Target Test Suite**: 187 MoonBit tests across `wasm-gc`, `wasm`, `js`, and `native` (`748` runs, `--warn-list '@a'`) pass alongside 13 WasmGC SDK + 6 Pages vectors and 598-zone `TZif` CI verification ([docs/TZDB-2026f-VERIFICATION.md](docs/TZDB-2026f-VERIFICATION.md)).

- **Differential, Parity & Integration Checks**: CLI outputs match byte-for-byte between `native` and `js`, 98/98 RE2 syntax & Unicode cases match Go 1.27.4 `regexp` (`scripts/verify_re2_oracle.py`), 80/80 differential checks pass against an independent Python oracle (including 4/4 residual re-evaluation equivalences), 44 `cel-go v0.33.4` reference vectors verify core + RE2 parity (42 matched, 2 documented exact-arithmetic/getter divergences), and integration suites cover the JS SDK ([npm/test.mjs](npm/test.mjs)), CF Worker handler ([npm/test_worker.mjs](npm/test_worker.mjs)), packed npm tarball smoke tests, and the MCP stdio server ([npm/test_mcp_stdio.mjs](npm/test_mcp_stdio.mjs)).

## 5. Originality, Upstream References & Licenses

- **Originality**: Independent, clean-room, zero-dependency pure-MoonBit implementation authored from scratch across all 11 packages (`ast/`, `lexer/`, `parser/`, `checker/`, `optimize/`, `runtime/`, `regex/`, `chrono/`, root `moon_cel`, `cmd/main/`, and `examples/agent_guardrail/`), with 57+ commits on `main`.
- **Redistributed Compiled Component Notice (Apache-2.0 §4(d)) & Unicode Tables**: Prebuilt browser/edge JS and Wasm artifacts (`docs/moon_cel_web.js`, `docs/moon_cel_arena_gc.wasm`, `docs/moon_cel_arena_wasm.wasm`, `npm/moon_cel_gc.wasm`) link compiled `moonbitlang/core` code (`Apache-2.0`, https://github.com/moonbitlang/core) and embed Unicode 17.0.0 character tables derived from Go stdlib `unicode` (`BSD-3-Clause` / `UNICODE LICENSE V3`). Full verbatim upstream notices—including IDEA, `Orson Peters` Zlib, `The Go Authors`, `V8`, `fdlibm`, `musl`, `SunPro`, `FreeBSD`, and `Unicode, Inc.`—are preserved in [NOTICE](NOTICE), [docs/NOTICE](docs/NOTICE), [npm/NOTICE](npm/NOTICE), and the header of [docs/moon_cel_web.js](docs/moon_cel_web.js).
- **Upstream References & Licenses**:
  - `google/cel-spec` & `cel.dev/expr` (https://github.com/google/cel-spec, `Apache-2.0`): language spec and exported conformance suite ([scripts/conformance/cases.json.gz](scripts/conformance/cases.json.gz)).
  - `cel.dev/cel-go` & Kubernetes CEL (https://github.com/google/cel-go, `Apache-2.0`): cost estimation design reference and external benchmark baseline.
  - Google RE2 / Thompson NFA (https://github.com/google/re2, `BSD-3-Clause`): linear-time NFA regex semantics reference.
  - Howard Hinnant Civil Calendar & IANA TZDB (https://howardhinnant.github.io/date_algorithms.html, https://www.iana.org/time-zones, `Public Domain`).

- **Benchmarks, Live Demo & AI Disclosure**: External comparison scripts ([scripts/bench_external.py](scripts/bench_external.py)) and raw logs live in [docs/BENCHMARKS.md](docs/BENCHMARKS.md), the interactive WasmGC playground runs at [xinorigin.github.io/moon-cel](https://xinorigin.github.io/moon-cel/) (source: [docs/index.html](docs/index.html)), and AI-assisted development details are documented in [AI_USAGE.md](AI_USAGE.md).
