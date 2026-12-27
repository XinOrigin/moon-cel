# moon-cel (`XinOrigin/moon_cel`)

[![CI](https://github.com/XinOrigin/moon-cel/actions/workflows/ci.yml/badge.svg)](https://github.com/XinOrigin/moon-cel/actions/workflows/ci.yml)
[![mooncakes.io](https://img.shields.io/badge/mooncakes.io-XinOrigin%2Fmoon__cel-f59e0b.svg)](https://mooncakes.io/docs/XinOrigin/moon_cel)
[![Targets](https://img.shields.io/badge/targets-wasm%20%7C%20wasm--gc%20%7C%20js%20%7C%20native-6366f1.svg)](moon.mod)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Playground](https://img.shields.io/badge/playground-WasmGC%20demo-10b981.svg)](https://xinorigin.github.io/moon-cel/)

A pure-MoonBit implementation of Google's Common Expression Language (`cel-spec` v0.26.0) with no external runtime dependencies, targeting `wasm-gc`, `wasm`, `js`, and `native`. It supports `cel.bind`, optionals, two-variable comprehensions, six standard extensions, and $O(N)$ partial evaluation with re-parseable CEL residuals.

> **Route B release status.** This is a `v0.2.7` release draft from snapshot `243f453`. The `mooncakes.io` package is still awaiting publication. Final `CEL_CONF` / `CEL_CORE` gate results are not recorded here, so conformance, test, and artifact figures below remain snapshot references.

**`cel-spec v0.26.0` All-32-File Conformance (`0` Skipped Protobuf Cases) + Full Message Semantics + RE2 Unicode + `IANA TZDB 2026f`:** The current snapshot records **2,698 / 2,702 (99.9%)** across all **30** implemented runnable suites (`29/30` at 100%, including `proto2` `118/118`, `proto2_ext` `18/18`, `proto3` `85/85`, `enums` `39/39`, `dynamic` `226/226`, `wrappers` `51/51`, `block_ext` `37/37`, `type_deductions` `66/66`, `0` excluded `.textproto` files, `0` skipped protobuf cases, and exact IEEE-754 float equality). Implements full CEL v0.26.0 message semantics (`MessageSchema` with `Proto2`/`Proto3` syntax, field defaults, proto2/proto3 presence in `has()` and `.?`, `oneof`, `EnumSchema`, `ExtensionSchema`/`proto.hasExt`/`proto.getExt`, pure-MoonBit `google.protobuf.Any` wire codec). Targets full Google RE2 syntax (`cel-spec`) with Unicode 17.0.0 `SimpleFold` case folding (`(?i)é` matching `É`, `Σ`/`σ`/`ς`, `[é]`, `[^é]`), `\p{...}`/`\P{...}` (categories, scripts, `Assigned`, `ASCII`, `\p{^...}`, aliases), `\Q...\E`, RE2 octals (`\0`..`\777`), `\x{...}`, `\a`, all 14 POSIX classes, `(?P<name>...)`/`(?<name>...)`, and `(?U)` ([compatibility ledger](docs/COMPATIBILITY.md#regular-expression-dialect-cel-02); `98/98` matched against Go 1.27.4 `regexp`). Also embeds **IANA TZDB 2026f** (`598` zones, POSIX main data + backward links) for historical named-zone offsets without consulting the host timezone database ([TZDB verification](docs/TZDB-2026f-VERIFICATION.md)). Historical benchmark tables below predate both the TZDB and RE2 Unicode tables (`v0.2.1` M4 timings).

Built for embedded policy evaluation in offline MCP tool-call guardrails ([npm/mcp_stdio_guardrail.mjs](npm/mcp_stdio_guardrail.mjs)), deploy-time `CompiledWasm` edge workers ([example](examples/cf_worker_guardrail/README.md)), Kubernetes admission checks, and feature flags.

[Historical timezone verification](docs/TZDB-2026f-VERIFICATION.md) · [Online playground](https://xinorigin.github.io/moon-cel/) · [Project proposal](PROJECT_PROPOSAL.md) · [Historical benchmarks](docs/BENCHMARKS.md) · [Conformance report](docs/CONFORMANCE_REPORT.md) · [中文评审导览](docs/JUDGING_DOSSIER.md)

## Quickstart

### MoonBit

```bash
moon add XinOrigin/moon_cel
```

```moonbit
let prog = @moon_cel.compile(
  "env == 'prod' && user.?clearance.orValue(0) >= 3 && user.mfa_verified",
).unwrap()
let rep = prog.eval_json_partial(
  "{\"env\":\"prod\",\"user\":{\"clearance\":4}}",
  ["user.mfa_verified"],
).unwrap()
// rep.residual.unwrap().pretty() == "(true && user.mfa_verified)"
```

See [README.mbt.md](README.mbt.md) for additional executable doc-tests.

### Node.js & MCP Guardrail

From a local clone of this repository (no `npm install` required):

```js
import { createCelEngine } from './npm/index.mjs';

const cel = await createCelEngine();
const policy = cel.compile(
  "cel.bind(cost, tool.?estimated_cost_usd.orValue(0.0), tool.name in agent.allowed_tools && cost >= 0.0 && (cost <= 2.5 || agent.human_approved))",
);
const res = policy.evalPartial(
  {
    tool: { name: 'deploy_prod', estimated_cost_usd: 15.0 },
    agent: { allowed_tools: ['deploy_prod'] },
  },
  ['agent.human_approved'],
);
// res.residual === "(false || agent.human_approved)"
```

Run the included MCP stdio guardrail server ([npm/mcp_stdio_guardrail.mjs](npm/mcp_stdio_guardrail.mjs)) or its end-to-end test:

```bash
node npm/mcp_stdio_guardrail.mjs --verbose
node npm/test_mcp_stdio.mjs
```

For Cloudflare Workers deployment, see [examples/cf_worker_guardrail/](examples/cf_worker_guardrail/README.md).

## Key Capabilities

- **Zero external dependencies**: Depends only on `moonbitlang/core`, compiling to standalone WasmGC or Wasm 1.0 modules designed to run without host imports.
- **Broad `cel-spec` v0.26.0 coverage**: Supports CEP-348 backtick selectors (`` .`/api/v1` ``), longest-prefix qualified names, v1 and two-variable (`macros2`) comprehensions, `cel.bind`, compiled-plan `cel.block` / `cel.index` (`37/37`), polymorphic `type_deductions` HM type inference (`66/66`), full `optionals` (`100/100`), full `Proto2`/`Proto3` message semantics (`MessageSchema`, field default values, proto2 explicit vs. proto3 implicit presence, `oneof` mutual exclusion, `EnumSchema`, `ExtensionSchema`/`proto.hasExt`/`proto.getExt`, pure-MoonBit `google.protobuf.Any` protobuf wire codec), and all `google.protobuf.*` well-known types (incl. `FieldMask` and `Empty`).
- **Static typing and cost limits**: Type-checks expressions against `MessageSchema`, JSON/`ObjectSchema` / `OptStruct` in `TypeEnv`, supports custom host functions, respects variable shadowing over extension namespaces, validates regex syntax at compile time, and enforces static cost bounds.
- **Metered Kleene evaluation and partial evaluation**: Evaluates expressions under Kleene 3-valued logic while propagating `EvalLimits` traps unmasked, tracks element-level container unknowns, caches compiled regexes, and prunes residual ASTs in linear `O(N)` time (4096-node cap) with re-parseable macro `pretty()` output.
- **Linear-time regex, chrono, and standard extensions**: Pure-MoonBit Thompson NFA regex engine implementing Google RE2 (`(?i)` Unicode `SimpleFold`, `\p{...}`/`\P{...}`, `\Q...\E`, octals `\0`..`\777`, all 14 POSIX classes, `(?P<name>...)`, quantifier overflow caps; immune to exponential backtracking), RFC 3339 timestamps and CEL/Protobuf unit durations with embedded IANA TZDB 2026f transitions for historical offsets (alongside fixed UTC offsets), and all six standard extensions (`bindings_ext`, `strings` incl. `string.format` and Unicode `trim`, `sets_ext`, `lists_ext`, `math_ext`, and `encoders_ext` / `base64`).

## External Benchmarks & Ecosystem Comparison

![External Benchmark](docs/assets/bench_external.svg)

Historical benchmark results below predate the TZDB update. Measurements were captured in a single run (`scripts/bench_external.py --write-svg`, `2026-12-07T19:37:11Z`) on Apple M4 (`arm64`), Node.js v26.13.1, Go `1.27.4` (`cel.dev/cel-go v0.33.4`, `-ldflags="-s -w"`, `cel.OptOptimize`), and `@marcbachmann/cel-js v8.0.0`. Cold start measures an equivalent 1-env, 1-policy, 1-JSON-parse, 1-eval subprocess boot across 5 fresh Node.js processes (median). Full methodology and raw logs are in [docs/BENCHMARKS.md](docs/BENCHMARKS.md).

### 1. CEL Ecosystem Capability Matrix

*Related MoonBit policy engines*: `aloyscc/moon_cel` (`0.1.0`) targets a bounded v0.1 CEL subset; `jaredzhou/mooncedar` (`0.1.5`) implements AWS Cedar (`permit`/`forbid`) rather than Google CEL and is omitted from the CEL matrix below.

| Capability | `XinOrigin/moon_cel` (`v0.2.7` draft; M4 timings at pre-TZDB `v0.2.1`) | `aloyscc/moon_cel` (`0.1.0`) | `cel.dev/cel-go` (`v0.33.4`) | `@marcbachmann/cel-js` (`v8.0.0`) |
| :--- | :--- | :--- | :--- | :--- |
| Language / Model | Google CEL (`cel-spec v0.26.0`) | Google CEL (`v0.25.3`, bounded v0.1 subset) | Google CEL (official reference) | Google CEL (pure JS) |
| Deps & Targets | 0 deps; `wasm-gc`, `wasm`, `js`, `native` | 0 deps; core all, CLI `native`-only | Go + Protobuf + ANTLR4; Native & Go Wasm | 0 npm deps; JS / Edge |
| Official `cel-spec` | 2,698 / 2,702 (99.9% across all 30 Core + Std + `proto2`/`proto3`/`enums`/`block_ext`/`type_deductions` suites; 29/30 at 100%; `0` skipped) | Not claimed (bounded v0.1 subset) | Reference implementation; not scored here | Partial (rejects RE2 `(?i)`) |
| Wasm Size & Imports | `1,155.2 KiB` (`1,182,941 B`) post-RE2/TZDB WasmGC (`0` imports; pre-TZDB M4 baseline: `473.4 KiB` / `177.2 KiB` gz) | — (no Wasm SDK) | 25.26 MiB (4.81 MiB gz), 24 imports + 16.6 KiB `wasm_exec.js` | — (JS-only, ~222 KiB unpacked) |
| Macros, Chrono & Extensions | v1 + `macros2`, `cel.bind`, `optionals` (89/89), IANA TZDB 2026f (`598` zones, historical + modern DST), all 6 std exts | v1 macros + core strings (no `optionals` or chrono) | Full + K8s `network_ext` | v1, `cel.bind`, opt-in subset |
| Regex ReDoS Safety | Linear Thompson NFA + full RE2 (`SimpleFold`, `\p{...}`, `\Q...\E`, octal, 14 POSIX) | Bounded subset (no groups/classes/alternation) | Linear Go RE2 | JS `RegExp` backtracking on nested quantifiers |
| Partial Eval & Cost | `O(N)`-node residual pruning + re-parseable `pretty()`; static + runtime `EvalLimits` | No partial eval; runtime `EvalLimits` only | `OptTrackState` + `ResidualAst`; static + runtime cost | No partial eval; parse-time limits only |
| Proto / Message Semantics | Full `Proto2`/`Proto3` `MessageSchema` (defaults, presence, `oneof`, enums, extensions, `Any` wire codec) + JSON/`ObjectSchema` + all WKTs | Unsupported in v0.1 | Full `.proto` descriptors | JSON / JS objects |

### 2. Node.js v26 WasmGC vs `cel-go` Go Wasm & `@marcbachmann/cel-js`

| Workload / Metric | `moon-cel` WasmGC | `cel-go` Go Wasm (`-s -w`) | `@marcbachmann/cel-js` | Notes |
| :--- | ---: | ---: | :--- | :--- |
| Raw / Gzip Binary | 473.4 KiB / 177.2 KiB | 25.26 MiB / 4.81 MiB | — | 0 host imports vs. 24 `gojs.*` + `wasm_exec.js` |
| Node v26 Subprocess Boot (5 runs, median / min) | 35.5 ms (34.1 ms min) | 184.1 ms (149.2 ms min) | — | Full process spawn + Wasm boot + 1 eval |
| W0: Full Compile Pipeline | 53.5 µs | 2,363.8 µs (2.36 ms) | 7.36 µs (parse only) | Full check/compile vs. JS parse only |
| W1: AI Agent MCP Guardrail | 11.6 µs (FFI: 30.9 µs) | 31.4 µs (FFI: 97.9 µs) | 1.83 µs (JS object) | In-Wasm / JSON FFI vs. direct JS object |
| W2: K8s Admission + `.?` | 13.1 µs (FFI: 31.8 µs) | 42.4 µs (FFI: 123.3 µs) | 3.96 µs (JS object) | In-Wasm / JSON FFI vs. direct JS object |
| W3: Partial Eval + Residual | 7.29 µs (FFI: 16.7 µs) | 450.6 µs (FFI: 368.2 µs) | Unsupported | Single-pass pruning vs. `ResidualAst` |
| ReDoS `^(a+)+b$` (24 / 28 `'a'`s + `'!'`) | 7.99 µs / 8.69 µs | 19.0 µs / 17.9 µs | 136.1 ms / >2.1 s | Linear NFA / Go RE2 vs. V8 backtracking |

In W0–W2, `@marcbachmann/cel-js` runs faster in-process on plain JS objects because it avoids Wasm FFI serialization and static type checking (though it rejects RE2 `(?i)` and is exposed to exponential regex backtracking on `^(a+)+b$`).

On native `arm64`, `moon-cel` compiles in 33.4 µs (vs. 251.8 µs for native `cel-go`), runs partial evaluation in 5.74 µs (vs. 50.2 µs), and evaluates end-to-end JSON guardrails in 9.64 µs (vs. 11.6 µs), while native `cel-go` leads steady-state evaluation over pre-parsed Go maps (2.29 µs vs. 8.82 µs). In the baseline, all three MoonBit web backends (`wasm-gc`, `wasm`, `js`) produced identical (`BIT_EXACT`) 32-bit checksums.

## Verification & Scope

- **`google/cel-spec` v0.26.0 conformance (`0` excluded files, `0` skipped protobuf cases)**: **2,698 / 2,702 (99.9%)** across all **30** implemented runnable suites (`29/30` suites at 100%, including `proto2` `118/118`, `proto2_ext` `18/18`, `proto3` `85/85`, `enums` `39/39`, `dynamic` `226/226`, `wrappers` `51/51`, `block_ext` `37/37`, `type_deductions` `66/66`, `container` resolution `14/14` in `namespace` & `8/8` in `bindings_ext`, `parse 219/219`), not an official Google/K8s certification. Re-run with `python3 scripts/conformance/run_conformance.py`.
  - **Known divergences & normalizations**: 4 intentional exact-arithmetic comparisons against legacy `comparisons` `big_lossy_double` expectations; **0** type-display normalizations; exact IEEE-754 double equality (`gd == ed`).
  - **Remaining unimplemented roadmap items**: Optional K8s `network_ext` (0 / 69, not yet implemented), plus the empty upstream `unknowns.textproto` stub (0 cases). Details in [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md).
- **Test Suites & CI**: **187** MoonBit tests across all 4 targets (`wasm`, `wasm-gc`, `js`, `native` = 748 runs under `--warn-list '@a'`), reproducible **98 / 98** Go 1.27.4 `regexp` RE2 differential oracle (`scripts/verify_re2_oracle.py`: 79 positive + 19 syntax rejections across `@regex`, CEL `matches()`, and WasmGC SDK, pinned by fixture SHA-256), **80 / 80** Python differential oracle vectors (4/4 residual re-evaluation equivalences), **13** WasmGC SDK + **6** Pages TZDB/RE2 vectors + **598-zone `TZif`** verification ([docs/TZDB-2026f-VERIFICATION.md](docs/TZDB-2026f-VERIFICATION.md)), `44` `cel-go v0.33.4` reference vectors (`42` matched, `2` exact-arithmetic/getter divergences), `node npm/test.mjs` + `node npm/test_worker.mjs` + `node npm/test_mcp_stdio.mjs` + packed npm tarball smoke test, verified across `ubuntu-latest`, `macos-latest`, and `windows-latest`.

## Documentation

- [Project proposal](PROJECT_PROPOSAL.md) & [Architecture & Evaluator Design](docs/ARCHITECTURE.md)
- [Conformance Report](docs/CONFORMANCE_REPORT.md) & [External Benchmarks](docs/BENCHMARKS.md)
- [Judging Dossier (中文评审导览)](docs/JUDGING_DOSSIER.md) & [AI Usage Disclosure](AI_USAGE.md)

## License

Apache-2.0 — see [LICENSE](LICENSE) and [NOTICE](NOTICE) (including retained upstream `moonbitlang/core` / IDEA / Orson Peters Zlib attributions and Unicode-3.0 / Go BSD-3-Clause notices for redistributed compiled bundles in [docs/NOTICE](docs/NOTICE) and [npm/NOTICE](npm/NOTICE)).
