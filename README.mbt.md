# moon-cel (`XinOrigin/moon_cel`)

[![CI](https://github.com/XinOrigin/moon-cel/actions/workflows/ci.yml/badge.svg)](https://github.com/XinOrigin/moon-cel/actions/workflows/ci.yml)
[![mooncakes.io](https://img.shields.io/badge/mooncakes.io-XinOrigin%2Fmoon__cel-f59e0b.svg)](https://mooncakes.io/docs/XinOrigin/moon_cel)
[![Targets](https://img.shields.io/badge/targets-wasm%20%7C%20wasm--gc%20%7C%20js%20%7C%20native-6366f1.svg)](moon.mod)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![Live WasmGC Playground](https://img.shields.io/badge/Live%20Demo-WasmGC%20Playground%20%26%20ReDoS%20Duel-10b981.svg)](https://xinorigin.github.io/moon-cel/)

**v0.2.7 release draft (All-32-File `cel-spec v0.26.0` incl. `block_ext` & `type_deductions` + MessageSchema / Proto presence / oneof / Any + RE2 Unicode + `IANA TZDB 2026f`):** [Compatibility & RE2 ledger](https://github.com/XinOrigin/moon-cel/blob/main/docs/COMPATIBILITY.md#regular-expression-dialect-cel-02) · [Historical timezone verification](https://github.com/XinOrigin/moon-cel/blob/main/docs/TZDB-2026f-VERIFICATION.md#reproducible-rejection-cases) · [Online playground](https://xinorigin.github.io/moon-cel/) · [Project proposal](https://github.com/XinOrigin/moon-cel/blob/main/PROJECT_PROPOSAL.md) · [中文评审导览](https://github.com/XinOrigin/moon-cel/blob/main/docs/JUDGING_DOSSIER.md)

> **Route B release status.** This is a `v0.2.7` draft from snapshot `243f453`. The `mooncakes.io` package is still awaiting publication. Final `CEL_CONF` / `CEL_CORE` gate results are not recorded here, so the figures below remain snapshot references.

**Pure-MoonBit Google CEL (Common Expression Language) engine** targeting WasmGC, Wasm 1.0, JavaScript, and native. It resolves CEL `container` namespaces, implements full `cel-spec v0.26.0` message semantics (`MessageSchema` with `Proto2`/`Proto3` syntax, field default values, proto2 explicit vs. proto3 implicit presence, `oneof`, `EnumSchema`, `ExtensionSchema` / `proto.hasExt` / `proto.getExt`, and pure-MoonBit `google.protobuf.Any` wire encoding/decoding), passes **2,698 / 2,702 (99.9%)** across all **30** implemented runnable suites (`29/30` at 100%, `0` excluded `.textproto` files, `0` skipped protobuf cases), completes Go 1.27.4 `regexp` RE2 edge-case conformance (`98/98`, incl. `SimpleFold` Unicode case folding, categories/scripts/aliases `\p{...}`/`\P{...}`/`\p{^...}`, `\Q...\E`, RE2 octals `\0`..`\777`, `\x{...}`, `\a`, all 14 POSIX classes, `(?P<name>...)`/`(?<name>...)`, `(?U)`), and embeds **IANA TZDB 2026f** (POSIX main data and backward links, `598` zones) for historical named-zone offsets without consulting the host timezone database. Non-Joda `backzone` overrides follow POSIX main data (matching `tzdb` standard POSIX zone rules), and future legal changes require regenerating the snapshot.

Built for embedded CEL evaluation in **AI Agent MCP tool-call guardrails** (offline stdio policy server [npm/mcp_stdio_guardrail.mjs](https://github.com/XinOrigin/moon-cel/blob/main/npm/mcp_stdio_guardrail.mjs) & deploy-time `CompiledWasm` worker example [examples/cf_worker_guardrail/](https://github.com/XinOrigin/moon-cel/blob/main/examples/cf_worker_guardrail/README.md)), **Kubernetes admission policy**, **feature flags**, and **edge WasmGC sandboxes** — extending the MoonBit ecosystem beyond `aloyscc/moon_cel@0.1.0` (*"bounded v0.1 subset"* without `optionals`/chrono/partial eval/Wasm SDK) and AWS Cedar (`jaredzhou/mooncedar@0.1.5`). See the comparison matrix below.

![Historical external benchmark from before the TZDB update](https://github.com/XinOrigin/moon-cel/blob/main/docs/assets/bench_external.svg?raw=true)

- **Zero external dependencies** (`moonbitlang/core` only; WasmGC and Wasm 1.0 are designed to run without host imports).
- **CEL language features**: Full frontend (single/triple/raw/bytes literals, CEP-348 backtick selectors `` .`/api/v1` ``, longest-prefix qualified identifiers), all v1 & **v2 two-variable comprehension macros (`macros2`)**, **`cel.bind`**, **`cel.block`**, complete **`optionals`** (`.?`, `[?]`, `optMap`, `optFlatMap`, optional chaining, `{?k: v}`, `[?e]`, `optional_type`), full **`Proto2`/`Proto3` message, enum, extension, `oneof`, and `google.protobuf.Any` wire semantics**, and all `google.protobuf.*` well-known wrapper/value/timestamp/duration/`FieldMask`/`Empty` types ([docs/COMPATIBILITY.md](https://github.com/XinOrigin/moon-cel/blob/main/docs/COMPATIBILITY.md), [docs/CONFORMANCE_REPORT.md](https://github.com/XinOrigin/moon-cel/blob/main/docs/CONFORMANCE_REPORT.md)).
- **Static Type Checker & Cost Budgeting**: `TypeEnv` with `MessageSchema` (`Proto2`/`Proto3` defaults, presence, `oneof`, `EnumSchema`, `ExtensionSchema`), JSON/`ObjectSchema` / `OptStruct` field checks, Hindley-Milner `RichType` inference, custom function overloads, compile-time regex validation, namespace variable shadowing hygiene, and static `min_cost` / `max_cost` / `max_comprehension_depth` limits.
- **Sound AST Optimizer & Metered Kleene 3-Valued Evaluator**: Error-preserving constant folding (`1 MiB` string cap), Kleene `&&`/`||` & `__not_strictly_false__` comprehension error absorption, exact 64-bit `Int64`/`UInt64`/`Double` comparisons, checked 64-bit arithmetic, non-absorbable runtime `EvalLimits` + KMP / bounded `display`/`to_json`, compiled regex caching, and **$O(N)$ memoized partial evaluation (`UnknownSet` + local-scope isolation + element-level container unknowns + 100% re-parseable residual macro pretty-printing)**.
- **Batteries-Included Standard Extensions**: ReDoS-proof linear-time Thompson NFA regex implementing Google RE2 (`regex/` with Unicode 17.0.0 `SimpleFold` `(?i)`, `\p{...}`/`\P{...}` Categories & Scripts, `\Q...\E`, octals `\0`..`\777`, all 14 POSIX classes, `(?P<name>...)`, `(?U)` & quantifier overflow protection), RFC 3339 `Timestamp` & Protobuf `Duration` with embedded IANA TZDB 2026f transitions for historical offsets (`chrono/`), full `strings` (incl. `string.format` with IEEE round-half-to-even & Unicode `trim`), `sets_ext`, `lists_ext`, `math_ext`, and `base64`.
- **Two First-Class Ways to Use It**: Pure MoonBit library (`moon add XinOrigin/moon_cel` — single import!) **and** standalone zero-dependency in-repo JS/TS/MCP/Edge WasmGC SDK ([npm/](https://github.com/XinOrigin/moon-cel/tree/main/npm), [npm/mcp_stdio_guardrail.mjs](https://github.com/XinOrigin/moon-cel/blob/main/npm/mcp_stdio_guardrail.mjs), [examples/cf_worker_guardrail/](https://github.com/XinOrigin/moon-cel/blob/main/examples/cf_worker_guardrail/README.md)).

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
  // The residual keeps the `&&` bool guard: a bare `user.mfa_verified` would accept a
  // non-bool value that the original expression rejects.
  assert_eq(rep.residual.unwrap().pretty(), "(true && user.mfa_verified)")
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

## Quickstart — Node.js / MCP Guardrail / Cloudflare Workers (`npm/`, 0 deps)

```js
import { createCelEngine } from './npm/index.mjs';

const cel = await createCelEngine();
const policy = cel.compile(
  "cel.bind(cost, tool.?estimated_cost_usd.orValue(0.0), tool.name in agent.allowed_tools && cost >= 0.0 && (cost <= 2.5 || agent.human_approved))",
);
const res = policy.evalPartial(
  { tool: { name: 'deploy_prod', estimated_cost_usd: 15.0 }, agent: { allowed_tools: ['deploy_prod'] } },
  ['agent.human_approved'],
);
// res.residual === "(false || agent.human_approved)"
```

- **MCP JSON-RPC 2.0 Stdio Guardrail Server (Mock Policy Evaluation)**: [npm/mcp_stdio_guardrail.mjs](https://github.com/XinOrigin/moon-cel/blob/main/npm/mcp_stdio_guardrail.mjs) (`node npm/test_mcp_stdio.mjs`).
- **Cloudflare Worker Edge Gateway**: [examples/cf_worker_guardrail/worker.mjs](https://github.com/XinOrigin/moon-cel/blob/main/examples/cf_worker_guardrail/worker.mjs) (deploy-time `CompiledWasm`, zero fetch/runtime `.wasm` compile).

## External Benchmarks & Ecosystem Comparison ([docs/BENCHMARKS.md](https://github.com/XinOrigin/moon-cel/blob/main/docs/BENCHMARKS.md))

> Note: M4 benchmark timings below (`v0.2.1`) and `473.4 KiB` / `632.2 KiB` Wasm sizes predate both the `v0.2.3` TZDB 2026f table (`977.9 KiB`) and the RE2 Unicode 17.0.0 tables from the existing `v0.2.6` Linux CI artifact baseline: `1,155.2 KiB` / `1,182,941 B` WasmGC, `1,474.6 KiB` / `1,509,940 B` Wasm 1.0, still `0` host imports).

| Capability | `XinOrigin/moon_cel` (`v0.2.7` draft; M4 timings at pre-TZDB `v0.2.1`) | `aloyscc/moon_cel` (`0.1.0`) | `jaredzhou/mooncedar` (`0.1.5`) | Google `cel.dev/cel-go` (`v0.33.4`) | `@marcbachmann/cel-js` (`v8.0.0`) |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Model & Deps** | Google CEL (`cel-spec v0.26.0`), `0` deps, IANA TZDB 2026f, RE2 Unicode | Google CEL (`v0.25.3` bounded `v0.1` subset), `0` deps | AWS Cedar (`permit`/`forbid`), `moonbitlang/x` | Go CEL (+ Protobuf + ANTLR4) | Pure-JS CEL (`0` npm deps) |
| **Official `cel-spec`** | **2,698 / 2,702 (99.9% across 30 Core + Std + `proto2`/`proto3`/`enums`/`block_ext`/`type_deductions` suites; `0` skipped)**, 29/30 suites at 100% | Not claimed ("intentionally bounded v0.1 subset") | N/A (Cedar, 494 tests) | Reference implementation; not scored here | Partial (rejects `(?i)`) |
| **Wasm Size & Cold Start** | **`1,155.2 KiB`** (`1,182,941 B`, `0` imports) post-RE2/TZDB; pre-TZDB M4 baseline **`473.4 KiB`** (`177.2 KiB` gz9, **`35.5 ms`**) | No Wasm SDK | No Wasm SDK | `25.26 MiB` (`4.81 MiB` gz9), `24` imports + `16.6 KiB` glue, `184.1 ms` | N/A (~`222 KiB` JS) |
| **Wasm Compile / Partial FFI** | Pre-TZDB M4: **`53.5 µs`** / **`16.7 µs`** | No partial eval | `evaluate` + `reauthorize` | `2.36 ms` / `368.2 µs` | `7.36 µs` parse only (no partial) |
| **ReDoS (`^(a+)+b$`, 24`'a'`)** | Linear Thompson NFA (pre-TZDB **`7.99 µs`** WasmGC) | Bounded subset (no groups/classes/alternation) | Cedar `like` | Linear Go RE2 (`19.0 µs` Wasm) | V8 backtracking (**`136.1 ms`**) |

- **Historical Native Release (`arm64`) benchmarks (`v0.2.1` pre-TZDB)**: `moon-cel` compiles in **`33.4 µs`** (vs. `251.8 µs` for native `cel-go`; `11.22 µs` idle P-core), partial-evaluates in **`5.74 µs`** (vs. `50.2 µs`; `5.17 µs` idle P-core), and evaluates end-to-end JSON guardrails in **`9.64 µs`** (vs. `11.6 µs`), while native `cel-go` leads steady-state pre-parsed Go-map eval (`2.29 µs` vs. `8.82 µs`).

## Scope, Verification & Reproduction

- **`google/cel-spec` all-32-file conformance (`python3 scripts/conformance/run_conformance.py`)**: **2,698 / 2,702 (99.9%)** across all **30** implemented runnable suites (**29/30 suites at 100.0%**, incl. `proto2` `118/118`, `proto2_ext` `18/18`, `proto3` `85/85`, `enums` `39/39`, `dynamic` `226/226`, `wrappers` `51/51`, `block_ext` `37/37`, `type_deductions` `66/66`, `254` expected-error cases verified at stage `parse`/`check`/`eval` without per-code string matching, `0` excluded `.textproto` files, `0` skipped protobuf cases, `0` type-display normalizations, exact IEEE-754 double comparison), `4` documented exact-arithmetic `big_lossy_double` divergences; remaining roadmap item `network_ext` **`0 / 69`** (not yet implemented) plus `unknowns.textproto` (`0`-case empty stub) ([docs/CONFORMANCE_REPORT.md](https://github.com/XinOrigin/moon-cel/blob/main/docs/CONFORMANCE_REPORT.md)). Not an official Google/K8s certification.
- **Verification Gates**: **187** MoonBit tests across all 4 targets (`wasm`, `wasm-gc`, `js`, `native` = `748` runs under `--warn-list '@a'`), reproducible **98 / 98** Go 1.27.4 `regexp` RE2 differential cases (`scripts/verify_re2_oracle.py`, `0` mismatches, pinned fixture SHA-256), **80 / 80** Python differential oracle vectors (4/4 residual re-evaluation equivalences), **13** WasmGC SDK + **6** Pages TZDB/RE2 controls & **123,927 / 123,927** 598-zone `TZif` Linux CI vectors ([docs/TZDB-2026f-VERIFICATION.md](https://github.com/XinOrigin/moon-cel/blob/main/docs/TZDB-2026f-VERIFICATION.md)), `44` `cel-go v0.33.4` reference vectors (`42` matched, `2` documented exact-arithmetic/getter divergences), `npm/test.mjs` + `npm/test_worker.mjs` + `npm/test_mcp_stdio.mjs` + packed npm tarball smoke test, verbatim `core/NOTICE` SHA-256 + Unicode-3.0 + Go BSD-3-Clause & 0-import Wasm check, and 3-OS CI across `ubuntu-latest` / `macos-latest` / `windows-latest`.

See [docs/JUDGING_DOSSIER.md](https://github.com/XinOrigin/moon-cel/blob/main/docs/JUDGING_DOSSIER.md), [docs/BENCHMARKS.md](https://github.com/XinOrigin/moon-cel/blob/main/docs/BENCHMARKS.md), [docs/CONFORMANCE_REPORT.md](https://github.com/XinOrigin/moon-cel/blob/main/docs/CONFORMANCE_REPORT.md), [docs/ARCHITECTURE.md](https://github.com/XinOrigin/moon-cel/blob/main/docs/ARCHITECTURE.md), [AI_USAGE.md](https://github.com/XinOrigin/moon-cel/blob/main/AI_USAGE.md), and [NOTICE](NOTICE).

## Run CLI, Examples, Benchmarks & Full Verification

```bash
moon run cmd/main --target native
moon run examples/agent_guardrail --target native
node npm/mcp_guardrail_example.mjs
node npm/test_mcp_stdio.mjs
python3 scripts/conformance/run_conformance.py
python3 scripts/bench_external.py --write-svg
moon test --warn-list '@a' --target all
bash scripts/verify_all.sh
```

## License

Apache-2.0 — see [LICENSE](LICENSE) and [NOTICE](NOTICE) (including retained upstream `moonbitlang/core` / IDEA & Go/V8/fdlibm/musl/SunPro/FreeBSD attributions for redistributed compiled bundles in [docs/NOTICE](https://github.com/XinOrigin/moon-cel/blob/main/docs/NOTICE) and [npm/NOTICE](https://github.com/XinOrigin/moon-cel/blob/main/npm/NOTICE)).
