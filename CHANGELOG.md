# Changelog

All notable changes to `XinOrigin/moon_cel` are documented in this file.

## [Unreleased]

## [0.2.7] - 2026-12-28

### CEL v0.26.0 Message Semantics (`Proto2`/`Proto3` Defaults, Presence, `oneof`, Enums, Extensions & `Any` Wire Codec)
- **Shared Schema Model (`ast/schema.mbt`, `moon_cel.mbt`)**: Added `MessageSyntax` (`Proto2` | `Proto3`), `FieldPresence` (`Explicit` | `Implicit` | `Collection`), `ScalarKind`, `FieldKind`, `FieldDefault`, `FieldSchema`, `MessageSchema`, `EnumSchema`, `ExtensionSchema`, and `SchemaRegistry` while preserving full backward compatibility with `ObjectSchema` (`TypeEnv::with_schema`).
- **Static Checking & `Program` Propagation (`checker/checker.mbt`, `moon_cel.mbt`)**: Added `TypeEnv::with_message_schema`, `with_enum`, `with_extension`, `with_schema_registry`, `IWrapper` / `RichType::Wrapper` inference, `google.protobuf.Any` and `FieldMask` WKT checking, `proto.hasExt`/`proto.getExt` checking, and automatic `Program` schema/container propagation into runtime evaluation.
- **Runtime Message Semantics (`runtime/message.mbt`, `runtime/eval.mbt`, `runtime/ext.mbt`)**: Implemented typed field default values (incl. proto2 custom defaults and nested empty message traversal), proto2 explicit vs. proto3 implicit scalar/enum/collection/`optional`/`oneof` presence distinction in `has()` and `.?`, `oneof` mutual exclusion, `set_null` clearing & repeated/map null pruning, `Int32`/`Uint32`/`Float32` range/narrowing checks, `google.protobuf.Value` JSON conversion, and pure-MoonBit protobuf wire encoding/decoding for `google.protobuf.Any`.
- **All-32-File `cel-spec v0.26.0` Conformance (`2,698 / 2,702` = `99.9%`, `0` skipped protobuf cases)**: Updated `scripts/conformance/export_cases.go` and `scripts/conformance/run_conformance.py` to export `proto_schemas.json` and execute all 579 previously skipped protobuf cases (`proto2` `118/118`, `proto2_ext` `18/18`, `proto3` `85/85`, `enums` `39/39`, `dynamic` `226/226`, `wrappers` `51/51`, `type_deductions` `66/66`, `block_ext` `37/37`, `optionals` `100/100`, `parse` `219/219`, `sets_ext` `112/112`, `comparisons` `520/524`), reaching `29/30` suites at `100.0%` alongside 3 new cross-target test suites (`187` total tests).
- **Scope and distribution** — The four known integer–double comparison differences remain. The runner reports `network_ext` (0/69) separately. The WasmGC module is 1,245,881 bytes (1,216.7 KiB) with zero host imports.

## [0.2.6] - 2026-12-17

### Compiled-Plan `block_ext`, Polymorphic `type_deductions` & Security Hardening
- **`block_ext` (`25 / 25`, 100.0%)**: Implemented `cel.block([...], body)`, `cel.index(N)` (`@indexN`), `cel.iterVar(N, M)`, and `cel.accuVar(N, M)` across parser macro expansion, AST pretty-printing, static type checking, lazy memoized runtime slot resolution with lexical scope restoration, and single-charge cost estimation.
- **`type_deductions` (`45 / 45`, 100.0%)**: Extended `scripts/conformance/export_cases.go` and `scripts/conformance/run_conformance.py` to export and verify `SimpleTest_TypedResult` (`deduced_type` + `result`, `check_only`, polymorphic `function` `overloads`, `type_param`, `type(T)`, `abstract_type`), backed by Hindley-Milner `RichType` / `IType` inference (`@checker.check_rich`, `TypeEnv::with_rich_var`, `TypeEnv::with_rich_function`, `rich_type_to_json`) and best-specificity custom overload resolution. Raises conformance to **2,119 / 2,123 (99.8%) across 27 suites (`26/27` at 100.0%, exact `gd == ed` double comparison, `0` `unsupported_matcher` skips)**.
- **Engine & Regex Security Fixes (`regex/`, `checker/`, `runtime/`)**:
  - Blocked top-level dotted JSON keys (`a.b`) in `Activation::with_json_object` from hijacking field selection, short-circuited unknown receivers on `.or()` / `.orValue()`, added `google.protobuf.Empty` WKT identity, fixed `'in'` left-operand static type mismatches, guarded `OptStruct` `google.protobuf.Value` oneof & non-zero `null_value`, preserved `dyn`-typed ternary residuals in `eval_partial`, enforced UTF-16 output cap arithmetic for surrogate-pair `replace()`, metered `timestamp()` / `duration()` parse costs, and capped regex AST node allocation (`max_states * 8`).
- **Gateway, MCP, Packaging & Verification Gates (`examples/cf_worker_guardrail/`, `npm/`, `scripts/`)**:
  - Changed Cloudflare Worker & MCP stdio `DEFAULT_AGENT` to least-privilege fail-closed (`trust_tier: 0`, `allowed_tools: []`); stripped unauthenticated Worker `body.agent` / `_meta.agent` / `unknowns` unless authenticated with `env.GATEWAY_AUTH_TOKEN` via constant-time comparison; capped policy-file `maxCost` with CLI `--max-cost`; retired exhausted handle slots rather than wrapping generations to `1`; fixed `CelWasmUrl` handling in `npm/index.mjs` & `npm/edge.mjs`; included `test.mjs`/`test_mcp_stdio.mjs` in `npm/package.json`; embedded full verbatim `UNICODE LICENSE V3` + Go `BSD-3-Clause` notices in `scripts/generate_re2_unicode.py` & `regex/re2_unicode_generated.mbt`; tightened `verify_re2_oracle.py`, `verify_oracle.py`, `verify_pages_assets.py`, `verify_package.py` (`--target all`), and `verify_all.sh`.
  - Linux `moonc v1.0.0-rc2+ca74ebe6d` release artifacts: `docs/index.html` (`57,085 B`, `sha256:b779a72f...04e8cf5`), `docs/moon_cel_web.js` (`4,461,137 B`, `sha256:6f7cf245...e8d5631`), `docs/moon_cel_arena_gc.wasm` & `npm/moon_cel_gc.wasm` (`1,182,941 B` / `1,155.2 KiB`, `sha256:120a32d3...d7db7a36`), `docs/moon_cel_arena_wasm.wasm` (`1,509,940 B` / `1,474.6 KiB`, `sha256:a98f9320...0c488d7`).

## [0.2.5] - 2026-12-14

### Spec Conformance, Audit Hardening & License Attributions
- **All-32-File `cel-spec v0.26.0` Conformance (`2,049 / 2,053 = 99.8%` across all 25 Core + Standard Extension suites; `24/25` at 100%)**:
  - Updated `scripts/conformance/export_cases.go` to register `proto2` & `proto3` descriptors so all 32 `.textproto` files export cleanly (`0` excluded files, `2,771` parsed = `2,147` runnable + `579` protobuf skips + `45` `type_deductions` matchers; `block_ext` `0/25` & `network_ext` `0/69` reported honestly as unimplemented).
  - Implemented `container` namespace resolution (`TypeEnv::with_container`, `Activation::with_container`, leading-dot `.ident` disambiguation -> `namespace 14/14`, `bindings_ext 8/8`).
  - Added `CelType::runtime_display()` (`"list"`, `"map"`, `"optional_type"`) eliminating all runner type-display normalizations (`0` normalizations).
- **Language, WKT, Regex & Security Fixes (`lexer/`, `parser/`, `checker/`, `runtime/`, `regex/`, `chrono/`)**:
  - Switched line comments from `#` to CEL-standard `//` (newline/EOF terminated) and permitted all 17 CEL reserved identifiers after `.` and in struct fields (`parse 199/199`, `dynamic 54/54`, `proto2 12/12`).
  - Enforced `FloatValue` f32 narrowing (`Float::from_double`), single-field `Value` oneof & `null_value`/`Struct` checks, `EvalLimits` charging before `@regex.Regex::compile`, container-mask partial-eval soundness, whitespace-free RFC 3339 timestamps/durations, and lossy UTF-8 coalescing in `%s` formatting.
  - Added RE2 `\p{Assigned}`, `\p{ASCII}`, `\p{^...}`/`\P{^...}`, category long aliases, `(?<name>...)`, and rejections for stacked quantifiers & `(?i-)` (`98 / 98` reproducible Go 1.27.4 `regexp` oracle via `scripts/re2_oracle.go` + `scripts/verify_re2_oracle.py`).
- **Attributions & Edge SDK (`NOTICE`, `npm/`, `examples/cf_worker_guardrail/`, `docs/`)**:
  - Added full verbatim `UNICODE LICENSE V3` & Go `BSD-3-Clause` attributions to `NOTICE`, `docs/NOTICE`, `npm/NOTICE`, `scripts/generate_re2_unicode.py`, and `docs/moon_cel_web.js`.
  - Fixed `npm/edge.mjs`, `npm/index.mjs`, `scripts/build_web_demo.py`, and `worker.mjs` so invalid/`<= 0` `maxCost` fails closed (even on `1 + 1`), non-plain `Map`/`Set`/`Date` objects reject cleanly, relative Wasm paths resolve from `process.cwd()`, added Cloudflare Worker fetch tests (`npm/test_worker.mjs`), and added the RE2 Unicode Playground preset.
  - Linux `moonc v1.0.0-rc2+ca74ebe6d` release artifacts: `docs/index.html` (`57,086 B`, `sha256:91531ade...90839ddd5`), `docs/moon_cel_web.js` (`4,279,865 B`, `sha256:4b5452fa...82c5b3bda`), `docs/moon_cel_arena_gc.wasm` & `npm/moon_cel_gc.wasm` (`1,144,353 B` / `1,117.5 KiB`, `sha256:ffd7ace9...dc26a0e6a`), `docs/moon_cel_arena_wasm.wasm` (`1,459,847 B` / `1,425.6 KiB`, `sha256:4024ab25...52bcb409f`).

## [0.2.4] - 2026-12-14

### Full RE2 Regular Expression Conformance (`regex/`)
- **Unicode Simple Case Folding (`SimpleFold`, Unicode 17.0.0)**: Replaced ASCII-only
  `(?i)` folding with full Unicode `SimpleFold` equivalence classes (`regex/re2_unicode_generated.mbt`
  via `scripts/generate_re2_unicode.py`) across literals, bracket classes, negated classes,
  `\p{...}`/`\P{...}`, `\Q...\E`, and POSIX classes (`é`/`É`, Greek `Σ`/`σ`/`ς`, `k`/`K`/`K`, `s`/`S`/`ſ`).
- **Full RE2 Escapes, Properties & POSIX Classes**:
  - Added `\p{Name}` / `\P{Name}` / `\pX` / `\PX` for all 38 Unicode General Categories,
    all 174 Unicode Scripts, and `Any` (both outside and inside `[...]`).
  - Added `\Q...\E` literal quoting (preserving `(?i)` and trailing quantifiers on the last
    quoted char), RE2 octal escapes (`\0`..`\777`), braced hex `\x{...}`, and bell `\a`.
  - Completed all 14 RE2 POSIX classes (`word`, `blank`, `cntrl`, `graph`, `print`, `punct`),
    named capturing groups `(?P<name>...)`, and the ungreedy flag `(?U)`, while keeping
    non-RE2 PCRE syntax (`(a)\1`, single-digit `\1`..`\7`, lookarounds, `\u0041`, `\C`) rejected.
- **Verification & Reference Vectors**: Verified 0 mismatches across 79 Go 1.27.4 `regexp`
  differential vectors (`native` & `wasm-gc`), expanded `scripts/reference_vectors.json`
  against `cel-go v0.33.4` (`44` vectors, `42` matched, `2` existing non-regex divergences),
  and updated [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) to state full RE2 conformance.

## [0.2.3] - 2026-12-13

- Resolve named timezone selectors with embedded, version-pinned IANA TZDB 2026f
  offsets and aliases instead of applying modern rules to historical timestamps.
  Keep fixed offsets and offline, host-independent runtime behavior.
- Generate the lookup tables from pinned TZif, with offsets at one-second precision.
  Add history, DST boundaries, aliases, and far-future coverage.
- Replay historical CEL expressions on rebuilt browser and SDK artifacts and
  include the exact MoonBit core NOTICE for the toolchain used.

## [0.2.2] - 2026-12-10

### Release Packaging, Notice Provenance, & Audit Hardening
- **Apache-2.0 §4(d) & Registry Synchronization**: Synchronized `v0.2.2` across `moon.mod`, `moon_cel.mbt`, `npm/package.json`, `docs/`, `npm/`, and `mooncakes.io` so every release channel distributes identical `LICENSE` and verbatim 157-line `moonbitlang/core` `NOTICE` (`SHA-256 a20a618afc132a32e340f567fc2fb4296cfbefda7284422b6085afcd394e478d`, built with `moonc v0.10.22+124d61d05`).
- **`mooncakes.io` & `npm/README.md` Fixes**: Replaced `.moonignore`-excluded relative links in `README.mbt.md` with canonical GitHub URLs (fixing 404s on `mooncakes.io`), and corrected `npm/README.md` to document local `npm/` / `npm pack` usage instead of an unpublished `npmjs.org` install command.
- **Script & Gate Hardening (`scripts/`, `.github/workflows/ci.yml`)**:
  - `scripts/bench_external.py`: Stopped deleting pre-existing `--tmp-dir` directories by creating isolated `tempfile.mkdtemp()` workspaces inside the target parent directory, and added `MOON_HOME` / `~/.moon` resolution in `find_moon_bin()`.
  - `scripts/build_web_demo.py`: Preflight-checks `node`, fails closed if the verbatim upstream `NOTICE` block is missing, and builds/verifies inside `_build/_web_demo_stage` before atomically replacing `docs/` and `npm/` artifacts.
  - `scripts/conformance/run_conformance.py`: Added result-count and case-ID sequence assertions, locked known divergence IDs when passing `1,771/1,775`, and disclosed `cases.json.gz` SHA-256 (`c5d56e62...`) and stage-only verification of `213` expected-error cases.
  - `scripts/verify_all.sh` & `.github/workflows/ci.yml`: Switched `moon package --list` temp output to `mktemp`, eliminated silent skips when npm/conformance assets are missing, enforced verbatim `NOTICE` / `LICENSE` parity and Node `WebAssembly.Module.imports(mod).length === 0` checks across all `.wasm` binaries, and checked untracked `.mbti` files in CI.
- **Documentation Precision**: Separated raw size ratios (`4.76×`) from `gzip -9` transfer ratios (`1.29×` macOS `zlib` / `1.284×` GNU `gzip 1.13`), clarified mock MCP policy evaluation and CF deploy-stage `CompiledWasm` startup behavior, recorded exact `v0.2.2` artifact SHA-256 hashes, fixed `docs/BENCHMARKS.md` table formatting, enforced unconditional `--warn-list '@a'` in `.github/workflows/ci.yml`, and updated CI references to `[0.2.2]` `main` Run `#48495968537`.

## [0.2.1] - 2026-12-07

### Red-Team Security & Spec Hardening (16 P0 Defects Remediated & Regression-Tested)
- **Parser & AST (`parser/`, `ast/`)**:
  - Added `enter_chain` depth guard across unary (`!`/`-`), binary (`+`/`||`/`&&`/`==`/`*`), and postfix (`.`/`[]`/`()`) chains (`PARSE_DEPTH_EXCEEDED`), while allowing wide non-nested sibling expressions.
  - Added `parse_member_postfix_loop` on folded `Int64::MIN` literals so `-9223372036854775808.foo`, `-9223372036854775808[0]`, and `-9223372036854775808.toString()` parse cleanly.
  - Parenthesized unary and negative literal receivers in `Expr::pretty()` (`(-x)[0]`, `(-5)[0]`, `(-9223372036854775808).a`, `(-1.5).f()`), and extended `pretty_comprehension` / `pretty_comprehension2` for constant-folded `true`/`false` predicates and filters without `__comprehension__` fallback.
- **Lexer & Regex NFA (`lexer/`, `regex/`)**:
  - Enforced strict Unicode scalar bounds on `\u` / `\U` escapes, rejecting `\U80000000..FFFFFFFF`, `\U00110000`, and UTF-16 surrogates (`\U0000D800`, `\uDFFF`) with `LEX_INVALID_ESCAPE`.
  - Rejected unknown RE2 ASCII letter/digit escapes (`\p`, `\u0041`, `\Q..\E`, `\a`, `\0`, `[\b]`, `\1`) with `InvalidSyntax`; added RE2 POSIX character classes (`[[:digit:]]`, `[[:^digit:]]`, `[[:alpha:]]`, etc.); returned `LimitExceeded` on quantifier integer overflow (`a{1000001}`).
- **Optimizer, Checker & Chrono (`optimize/`, `checker/`, `chrono/`)**:
  - Capped compile-time constant-folded string concatenation at `1 MiB` (`1_048_576` bytes).
  - Hardened `checker`: `OptStruct` (`User{?age: ...}`) field/inner-type validation, `optional.or`/`orValue` type compatibility, non-orderable `sort()` rejection, `math.greatest`/`least` numeric list validation, nullable wrapper vs primitive `== null` checks, default-mode (`allow_undeclared_vars`) extension namespace shadowing, and static `estimate_cost` modeling for `lists.range`, `sets.*`, `distinct`, `sort`, `sortBy`, `flatten`, and `Comprehension2`.
  - Expanded `Duration::parse` fractional precision to 15 digits for `h`/`m`/`s` (`0.0000000005h == 1800ns`) and updated `chrono/tz.mbt` for 2024–2026 IANA rules (`Asia/Almaty`, `Africa/Cairo`, `Asia/Jerusalem`).
- **Runtime Partial Eval, DoS Metering & Formatting (`runtime/`)**:
  - Partial eval soundness: preserved `cel.bind` wrappers when non-literal bindings (`Timestamp`/`Optional`) remain referenced, isolated local loop & `cel.bind` variables from `activation.unknowns` hijacking, checked nested `in` unknowns, preserved distinct ternary branch types & nested unknowns, and enforced a `4096`-node budget in `value_to_literal_expr`.
  - DAG & $O(N^2)$ hardening: metered `u ? dag : dag` (`CostLimitExceeded`) and `same_value_types_metered`, added depth/node-bounded `Value::display()` and `Value::to_json()`, metered `transformMap` (`__map_insert__`), `list.join` (1 MiB cap), `string.split`, and `string.replace`, and upgraded substring matching to linear-time KMP (`find_subchars_kmp`).
  - Fixed `runtime/format.mbt` exact decimal formatting for large fixed doubles `>= 2^63` (`1e20`, `9223372036854775808.0`), subnormal scientific doubles (`5e-324`), and `math.abs(-0.0)` positive-zero normalization.

### MCP Guardrail Server, Edge Worker, Conformance & External Benchmark Tooling
- Added real MCP JSON-RPC 2.0 stdio guardrail server (`npm/mcp_stdio_guardrail.mjs` + E2E test `npm/test_mcp_stdio.mjs`) and zero-cold-start Cloudflare Worker gateway (`examples/cf_worker_guardrail/`), backed by split zero-dep SDK modules (`npm/index.mjs` `2.4 KiB` + `npm/edge.mjs` `6.5 KiB` + `npm/moon_cel_gc.wasm` `473.4 KiB`, `0` imports).
- Hardened portable 1-command `google/cel-spec` conformance runner (`scripts/conformance/run_conformance.py`: strict `VALID_ERROR_STAGES`, `106` proto + `13` non-proto container skip split, `unknowns.textproto` empty-stub accounting, `5` type-display normalizations), reproducible external benchmark harness (`scripts/bench_external.py` with dynamic `moon.mod` versioning & symmetric 1-env / 1-policy lazy `cel-go` Wasm cold start, `docs/BENCHMARKS.md`, `docs/assets/bench_external.svg`), Playground (`docs/index.html`, `docs/.nojekyll`), and 3-OS CI (`--warn-list '@a'` with `--deny-warn` fallback, Windows Python/UTF-8/path normalization).
- Added Chinese judging dossier (`docs/JUDGING_DOSSIER.md`) and upstream license/reference disclosure (`NOTICE`); MoonBit test suite expanded to **153 tests** across all 4 targets (`612` runs, `--warn-list '@a'`) with 3-OS GitHub Actions CI green on `v0.2.1` `main` (PR #2 Run `#47992955558`).
- Added full Apache-2.0 §4(d) & third-party BSD/MIT/SunPro redistribution compliance across `NOTICE`, `docs/NOTICE`, `docs/LICENSE`, `npm/NOTICE`, `"NOTICE"` in `npm/package.json`, verbatim 157-line `moonbitlang/core` + IDEA/Go/V8/fdlibm/musl/SunPro/FreeBSD notice embedded at the top of `docs/moon_cel_web.js` (`2,308,244 B` / `gzip -9` `234,015 B`), i18n attribution footer in `docs/index.html`, and strict notice assertions in `.github/workflows/ci.yml` and `scripts/verify_all.sh`.

## [0.2.0] - 2026-12-07

### Official `google/cel-spec` v0.26.0 Conformance Sprint (**1,771 / 1,775 = 99.8%** across all 22 core & standard extension suites; **21/22 suites at 100.0%**)
- **Added Standard CEL Extensions & Language Features**:
  - `string.format(list)` (`runtime/format.mbt`): full `%s`, `%d`, `%f` (IEEE round-half-to-even), `%e`, `%b`, `%o`, `%x`/`%X`, `%%`, `NaN`/`Infinity`/`-Infinity`, lists, and sorted maps (`string_ext`: **216/216 = 100.0%**).
  - Complete `optionals` extension: `optMap`, `optFlatMap`, optional-receiver `.field`/`[idx]`/`has(opt.field)` chaining, optional literal entries `[?e]` / `{?k: v}` / `T{?f: v}`, and `optional_type` (`optionals`: **89/89 = 100.0%**).
  - `sets_ext` (`sets.contains`, `sets.equivalent`, `sets.intersects`: **97/97 = 100.0%**).
  - `lists_ext` (`lists.range`, `slice`, `flatten`, `distinct`, `list.reverse`, `sort`, `sortBy`: **52/52 = 100.0%**).
  - `macros2` two-variable comprehensions (`all(i, v, p)`, `exists(i, v, p)`, `existsOne(i, v, p)`, `transformList`, `transformMap`: **46/46 = 100.0%**).
  - All 14 `google.protobuf.*` well-known wrapper/value/strict `Timestamp` & `Duration` constructors (`wrappers`: **15/15 = 100.0%**), CEP-348 backtick-escaped field selectors (`` .`/api/v1` ``), and longest-prefix qualified identifier resolution (`fields`: **60/60 = 100.0%**, `namespace`: **3/3 non-container = 100.0%**, `11/14` container cases skipped).
  - Zero-dependency pure-MoonBit IANA timezone + POSIX DST rule engine (`chrono/tz.mbt`, ~100+ zones + unsigned `HH:MM` offsets: `timestamps`: **94/94 = 100.0%**).
- **Fixed Spec & Reliability Bugs Caught by Black-Box Conformance**:
  - Fixed `duration.getMilliseconds()` (sub-second ms component per `cel-spec`), `math.round(-1.5)` (round half away from zero), `int(-9223372036854775808.0)` strict lower bound, unpadded RFC 4648 `base64.decode`, Unicode `White_Space` `string.trim()`, Kleene non-bool absorption (`'horses' && false == false`), whole-number `double` list/map indexing and `-0.0` map membership, and declared variable shadowing over extension namespaces.
  - **Partial Evaluation Reliability**: `Expr::pretty()` now decompiles all v1/v2 comprehensions into 100% valid, re-parseable CEL source (never emitting unparseable `__comprehension__(...)`), and lists/maps preserve concrete sibling elements alongside `Unknown` elements during `eval_partial`.
  - **Runtime Cost-Metering & DAG-Bomb Hardening**: Metered `sets.*`, `list.distinct`, `list.sort`/`sortBy`, `list.flatten` (1M element cap + depth guard), `list.slice`/`reverse`, recursive container `==`, `collect_unknowns_checked` (fast-path skipped when non-partial), and $O(1)$ incremental 1 MiB output tracking in `string.format` to stop quadratic and `cel.bind` DAG-amplification DoS inputs immediately with `CostLimitExceeded`.
- **Verification**: 111/111 cross-target tests (444 runs `--deny-warn`), 80/80 Python differential oracle vectors (4/4 residual re-evaluation equivalences), fresh external single-import consumer verified across all 4 targets, and 0-import WasmGC (`405.1 KiB`, 1.73×–3.88× faster and 4.64× smaller than JS on Node v24 V8). See [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md).

## [0.1.0] - 2026-12-07

### Added
- **Core AST & Frontend (`ast/`, `lexer/`, `parser/`)**:
  - `cel-spec` tokenizer supporting single/triple/raw/bytes strings, hex/octal/Unicode escapes, `Int64::MIN` magnitude handling, `#` comments, and CEL reserved-word rejection.
  - Depth-guarded recursive-descent parser expanding all 6 standard macros (`has`, `all`, `exists`, `exists_one`, 2/3-arg `map`, `filter`), **`cel.bind`** local bindings, and **`optional`** syntax (`.?`, `[?]`).
- **Static Type Checker, Cost Estimator & Sound Optimizer (`checker/`, `optimize/`)**:
  - `TypeEnv` with `ObjectSchema` field checks, custom host function overloads, strict equality/conversion argument typing, `Optional<T>`, compile-time regex validation, and Kubernetes-style static `CostEstimate`.
  - Error-preserving constant folding and type-safe Kleene dead-branch elimination.
- **Runtime Evaluator, $O(N)$ Partial Evaluation & Extensions (`runtime/`, `regex/`, `chrono/`)**:
  - Kleene 3-valued `&&`/`||` and `__not_strictly_false__` comprehension error absorption with strict operand type checks and non-absorbable `EvalLimits` (`max_cost`, `max_depth`).
  - Exact 64-bit `Int64`/`UInt64`/`Double` comparisons, checked 64-bit arithmetic, compiled NFA regex cache, and single-pass $O(N)$ memoized `prune_from_memo` residual AST pruner (supporting `cel.bind` & `Map` literals).
  - ReDoS-proof Thompson NFA regex engine (with nesting depth cap, compile-step cap, and exact `(?i)` class-range semantics), strict RFC 3339 `Timestamp`/`Duration` engine, `strings`, `math`, strict RFC 4648 `base64`, and `optional` (`optional.of`, `optional.ofNonZeroValue`, `optional.none`, `.hasValue()`, `.value()`, lazy `.or()`, lazy `.orValue()`).
- **Clean Single-Import Root API, Zero-Import WasmGC SDK & Verification**:
  - Clean single-import `XinOrigin/moon_cel` API (unified `CelError`, `RuntimeError::display()`, ergonomic constructors, zero demo glue in `pkg.generated.mbti`).
  - 104 cross-target tests (`wasm`, `wasm-gc`, `js`, `native` = 416 test runs, `--deny-warn`), 68-vector Python differential oracle (incl. residual re-evaluation equivalence & multi-byte UTF-8/Emoji), 3-OS CI, standalone zero-dependency `npm/` WasmGC SDK (`315.9 KiB`, `0 host imports`, pre-compiled handle cache), and interactive browser Playground with Live JS RegExp vs Thompson NFA ReDoS Duel & 3-Backend Arena.
