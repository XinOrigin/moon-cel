# AI Usage Disclosure (`moon-cel`)

In accordance with MoonBit 2026 Open-Source Hackathon transparency guidelines, this project was developed with AI-assisted coding and verification workflows under direct human architectural direction. Every claim, edge case, and security boundary was gated by deterministic compilers, black-box conformance harnesses, differential oracles, and adversarial red-team regression suites.

## 0.2.4: Full RE2 Regular Expression Conformance (Unicode 17.0.0)

AI-assisted agents audited RE2 gaps flagged in review and implemented Unicode
`SimpleFold` case folding, all 38 Unicode General Categories and 174 Scripts
(`\p{...}`/`\P{...}`), `\Q...\E` quoting, RE2 octal escapes, `\x{...}`, `\a`,
all 14 POSIX classes, `(?P<name>...)`, and `(?U)` inside `regex/` (`scripts/generate_re2_unicode.py`).
All behaviors were checked differentially against Go 1.27.4 `regexp` (RE2) and
`cel.dev/cel-go v0.33.4` (`scripts/reference_vectors.json`).

## 0.2.3: Historical Timezone Correction (IANA TZDB 2026f)

AI-assisted agents independently audited the IANA/CEL behavior and worked on the
TZif-driven generator, runtime integration, historical tests, release replay, and
technical documentation. Automated checks compare actual WasmGC CEL results against
independently compiled `zic` / `TZif` reference data (`598` zones) and expose any
mismatch. Pre-TZDB M4 benchmark captures (`v0.2.1`) remain explicitly labeled as
historical baselines rather than post-TZDB timings.

## How AI Was Used

- **Architecture & Spec Design**: Translating `google/cel-spec` v0.26.0 semantics (lexer escapes, macro expansions, Kleene 3-valued truth tables, cross-type numeric ordering, Kubernetes-style cost estimation, Thompson NFA regex, RFC 3339 Hinnant calendar math, and $O(N)$ partial evaluation residual pruning) into 11 modular, zero-dependency MoonBit packages (`ast`, `lexer`, `parser`, `checker`, `optimize`, `regex`, `chrono`, `runtime`, `moon_cel`, `cmd/main`, `examples/agent_guardrail`).
- **Verification Harnesses & Tooling**: Authoring the portable black-box `cel-spec` conformance harness (`scripts/conformance/run_conformance.py`), the 80-vector Python differential oracle (`scripts/verify_oracle.py`), the reproducible external benchmark harness against `cel-go` and `cel-js` (`scripts/bench_external.py`), the safe-DOM (`textContent`/`createElement`, zero `innerHTML`) 3-backend WasmGC Playground (`docs/index.html`), the zero-dependency `npm/` WasmGC SDK (`npm/index.mjs`), the MCP JSON-RPC 2.0 stdio guardrail server (`npm/mcp_stdio_guardrail.mjs`), and the Cloudflare Worker edge gateway (`examples/cf_worker_guardrail/`).

## Harness-Caught Bug Showcase

AI-generated and initial implementations were never trusted on faith. Automated harnesses and adversarial red-team audits caught **28 concrete specification, soundness, and security bugs**—every one fixed and locked with permanent regression tests:

### A. 12 Black-Box `google/cel-spec` Conformance Bugs Caught by `run_conformance.py` (`v0.1.0 -> v0.2.0`)
1. `duration.getMilliseconds()` initially returned total ms (`s * 1000 + ns / 1e6`) instead of the sub-second ms component (`ns / 1_000_000`).
2. `math.round(-1.5)` rounded half toward $+\infty$ (`-1.0`) instead of `cel-spec` round-half-away-from-zero (`-2.0`).
3. `int(-9223372036854775808.0)` lacked the strict lower bound check `d > -2^63` (`conversions/int/double_int_min_range`).
4. `base64.decode('aGVsbG8')` rejected valid unpadded RFC 4648 payloads (fixed while keeping strict rejection of `len % 4 == 1`, non-zero pad bits, and mixed alphabets).
5. `string.trim()` only trimmed ASCII whitespace instead of full Unicode `White_Space` (`\u0085`, `\u00A0`, `\u2028`, `\u3000`, etc.).
6. Kleene `'horses' && false` and `'horses' || true` failed with `TypeMismatch` instead of absorbing the non-bool operand per `logic.textproto`.
7. `[7, 8, 9][dyn(0.0)]` and `dyn(-0.0) in {0: 'a'}` failed instead of treating whole-number `double` keys/indices as cross-type numeric equals.
8. Strict `google.protobuf.Timestamp`/`Duration` bounds and nullable wrapper (`Int64Value != null`) checks were incomplete across the 14 well-known types.
9. CEP-348 backtick selectors (`` .`/api/v1` ``) and longest-prefix qualified identifier resolution (`a.b.c` before `a.b`) were missing.
10. Missing full `string.format` (IEEE banker's rounding `%f`/`%e`), `optionals` chaining/`optMap`/`optFlatMap`/`{?k: v}`/`[?e]`, `sets_ext`, `lists_ext`, and `macros2`.
11. Declared variables named `math`, `sets`, `lists`, `optional`, `strings`, or `base64` collided with extension namespaces.
12. `Expr::pretty()` emitted unparseable `__comprehension__(...)` on macro residuals, and `eval_partial` dropped concrete sibling elements inside containers holding an `Unknown` (`[0, u].all(x, x > 0)`).

### B. 16 Red-Team P0 Bugs Caught & Regression-Tested (`v0.2.0 -> v0.2.1`)
1. **Parser unary & binary/postfix chain depth bombs**: `!` × 2000, `-` × 5000, or `.a` × 300 bypassed parentheses depth guards → added `enter_chain` (`PARSE_DEPTH_EXCEEDED`).
2. **`Int64::MIN` postfix chain drop**: `-9223372036854775808.foo` / `[0]` / `.toString()` failed after folding `Int64::MIN` → wired `parse_member_postfix_loop`.
3. **AST negative/unary receiver precedence loss**: `(-x)[0]`, `(-5)[0]`, `(-9223372036854775808).a` pretty-printed without parens.
4. **Folded `Comprehension`/`Comprehension2` pretty-print fallback**: Constant-folded `true`/`false` predicates/filters fell back to `__comprehension__`.
5. **Lexer `\U` out-of-range & surrogate escape panic**: `\U80000000`, `\UFFFFFFFF`, `\uDFFF` lacked scalar bounds → `LEX_INVALID_ESCAPE`.
6. **Regex unknown RE2 letter/digit escapes**: `\p`, `\u0041`, `\Q..\E`, `\0`, `[\b]`, `\1` matched literally instead of returning `InvalidSyntax`.
7. **Regex POSIX classes**: Missing `[[:digit:]]` / `[[:^digit:]]` / `[[:alpha:]]` support and malformed `[:...` error handling.
8. **Regex quantifier integer overflow**: `a{1000001}` / `a{99999999999999999999}` backtracked to literal match instead of returning `LimitExceeded`.
9. **Optimizer 1 MiB string-fold OOM**: Folding `524 KiB + 524 KiB` string trees lacked a size ceiling → capped at `1 MiB`.
10. **Checker type soundness**: `OptStruct` (`User{?age: ...}`) unvalidated fields/types, incompatible `optional.or`/`orValue`, non-orderable `sort()`, non-numeric `math.greatest`/`least`, and primitive vs nullable `== null`.
11. **Checker default-mode shadowing & static cost gaps**: `lists.size()`/`math + 1` in `allow_undeclared_vars` mode + unmodeled `lists.range`/`sets`/`distinct`/`sort`/`flatten`/`Comprehension2` costs.
12. **Chrono >9-digit fractional `Duration` & 2024–2026 IANA DST**: `0.0000000005h` truncated to `0ns`; added `Asia/Almaty` UTC+5 and `Africa/Cairo` / `Asia/Jerusalem` 2024–2026 DST rules.
13. **Partial eval soundness**: `cel.bind` stripped concrete `Timestamp`/`Optional` inits still referenced in residual; `activation.unknowns` hijacked local loop vars (`x.y`); `in` & ternary missed nested unknowns/type checks; `u ? lists.range(5000) : []` lacked a 4096-node literal budget.
14. **Ternary DAG & `display`/`to_json` OOM**: `u ? dag : dag` bypassed cost metering; deep/DAG `Value::display()` and `Value::to_json()` lacked depth/node bounds.
15. **$O(N^2)$ & 1 MiB DoS in builtins**: `transformMap` (`__map_insert__`), `list.join`, `string.split`, and `string.replace` lacked cost metering / 1 MiB cap; upgraded substring search to linear-time KMP (`find_subchars_kmp`).
16. **Format & math edge cases**: `%.6f` on `1e20` printed `"1e+20.000000"` or saturated `Int64`, `%e` on subnormal `5e-324` overflowed `pow10_double`, and `math.abs(-0.0)` kept negative zero.

See [docs/CONFORMANCE_REPORT.md](docs/CONFORMANCE_REPORT.md) §5–§6 for the full item-by-item breakdown.

## Human Oversight & Independent Verification Gates

All code, specifications, and claims were verified through deterministic automated gates:
1. `moon fmt --check`, `moon info` (`.mbti` interface freshness), and `moon check --warn-list '@a' --target all` (0 errors / 0 warnings; both `ci.yml` and `verify_all.sh` enforce `--warn-list '@a'`).
2. **182** MoonBit tests (including `README.mbt.md` doc-tests) verified across all 4 targets (`wasm`, `wasm-gc`, `js`, `native` = 728 runs, `--warn-list '@a'`), plus `66`-vector Wasm TZDB gate controls locally and `123,927`-vector `598`-zone `TZif` oracle parity in Linux CI (`v0.2.2` prior baseline: [Run `#48495968537`](https://github.com/XinOrigin/moon-cel/actions/runs/48495968537)).
3. `python3 scripts/conformance/run_conformance.py` passing **1,771 / 1,775 (99.8%)** on exported Core + Standard Extension suites (**21/22 suites at 100.0%**, incl. `213` expected-error vectors verified by stage with result-count/ID-sequence/known-divergence assertions) with strict `VALID_ERROR_STAGES = {"parse", "check", "eval"}`, `106` proto + `13` non-proto container skip split, `unknowns.textproto` empty-stub accounting, and `5` disclosed type-display normalizations.
4. `python3 scripts/verify_oracle.py` validating byte-identical `native == js` CLI/example parity and **80 / 80** differential vectors (4/4 residual re-evaluation equivalences).
5. `node npm/test.mjs` & `node npm/test_mcp_stdio.mjs` validating zero-import `977.9 KiB` (`1,001,420 B`) post-TZDB WasmGC instantiation (`npm/index.mjs` + `npm/edge.mjs`) and end-to-end JSON-RPC 2.0 MCP guardrail enforcement (`MCP_STDIO_GUARDRAIL_E2E_OK`).
6. `python3 scripts/bench_external.py --write-svg` measuring real head-to-head baselines (with symmetric 1-env / 1-policy lazy `cel-go` Wasm cold start) against Google `cel.dev/cel-go v0.33.4` and `@marcbachmann/cel-js v8.0.0` ([docs/BENCHMARKS.md](docs/BENCHMARKS.md)).
7. `moon package --list` confirming clean publish archive hygiene with zero external `[deps]`.
