# Official `google/cel-spec` v0.26.0 Conformance & Reliability Report (`moon-cel v0.2.5`)

> **`v0.2.5` all-32-file conformance, RE2 Unicode & TZDB 2026f report.** Upstream `google/cel-spec` metrics (`2,049 / 2,053` across 25 Core + Standard Extension suites; `0` excluded files) combine with full RE2 dialect verification in [COMPATIBILITY.md](COMPATIBILITY.md#regular-expression-dialect-cel-02) and standalone IANA TZDB 2026f historical timezone verification in [TZDB 2026f verification](TZDB-2026f-VERIFICATION.md).

This report documents the black-box conformance evaluation of **`XinOrigin/moon_cel` (`v0.2.5`)** against the official **`google/cel-spec` (`v0.26.0` / `cel.dev/expr v0.25.1`)** simple conformance test corpus across **all 32 `tests/simple/testdata/*.textproto` files (`0` excluded files)**, exported via [scripts/conformance/export_cases.go](../scripts/conformance/export_cases.go) into [scripts/conformance/cases.json.gz](../scripts/conformance/cases.json.gz) (`sha256=59bb2951...d1db94d`).

## 1. One-Command Reproduction

From the repository root (requires `moon`, `node`, and Python 3.9+ stdlib only):

```bash
python3 scripts/conformance/run_conformance.py
```

Optional flags:
- `--min-pass <N>`: override the regression gate threshold (default: `2049`).
- `--failures-out <path>`: write the exact Core + Standard Extension divergences to JSON.

## 2. Executive Summary & Full Corpus Accounting

- **Core + Standard CEL Extension Suites (25/25 runnable suites)**: **2,049 / 2,053 passed (99.8% of runnable Core + Standard Extension cases)**, with **24 of 25 suites at 100.0%** (including `230` expected-error cases verified non-ok at `parse`/`check`/`eval` stage without exact error-code text matching, and double comparisons using standard tolerance).
- **0 Unexpected Failures**: All **4 remaining divergences** out of 2,053 runnable Core + Standard Extension cases are intentional, mathematically exact comparisons on legacy `comparisons` `big_lossy_double` tests (see §4.1). **0 type-display normalizations** are used (`CelType::runtime_display()` natively emits `list`, `map`, `optional_type`).
- **Optional / Unimplemented Extension Suites (2 suites, 94 cases)**:
  - `network_ext` (`0 / 69`): Out of Scope / Not Implemented (K8s `net.IP` / `net.CIDR`; 69 undeclared-function errors).
  - `block_ext` (`0 / 25`): Not Implemented (compiled-plan `cel.block` / `cel.index` / `cel.iterVar`; 17 undeclared-function + 8 parse/other errors).
- **Full Upstream `tests/simple/testdata` Corpus Accounting (`32` `.textproto` files, `0` excluded files)**:
  - **32 parsed files → 27 non-empty suites + 1 empty upstream stub (`unknowns.textproto`, 0 cases) → 2,771 parsed cases**:
    - **2,147 runnable cases** = **2,053** Core + Standard Extension (25 suites) + **69** `network_ext` + **25** `block_ext`.
    - **624 skipped cases** = **`579` protobuf `TestAllTypes`/descriptor/`Any`/`type_env` cases** + **`45` `type_deductions` `result_matcher` cases** (`0` non-proto `container` cases skipped).
- **Cross-Target Engine Verification (`v0.2.5`)**: **183 MoonBit tests** across `wasm`, `wasm-gc`, `js`, and `native` (`732` runs under `--warn-list '@a'`), reproducible **98 / 98 Go 1.27.4 `regexp` RE2 differential cases** (`scripts/verify_re2_oracle.py`, `0` mismatches), **80 / 80 Python differential oracle vectors** (4/4 residual re-evaluation equivalences), **13 WasmGC SDK + 6 Pages vectors + 123,927 / 123,927 598-zone `TZif` Linux CI vectors**, **44 `cel-go v0.33.4` reference vectors** (`42` matched, `2` exact-arithmetic/getter divergences), `npm/test.mjs` + `npm/test_worker.mjs` + `npm/test_mcp_stdio.mjs` (`MCP_STDIO_GUARDRAIL_E2E_OK`) + packed npm tarball smoke test, and **0-import WasmGC** verified across `ubuntu-latest` / `macos-latest` / `windows-latest`.

## 3. Per-Suite Official `google/cel-spec v0.26.0` Breakdown

| Official Suite (`v0.26.0`) | Passed | Total | Pass Rate | Category / Notes |
| :--- | ---: | ---: | ---: | :--- |
| `basic` | 42 | 42 | **100.0%** | Core literals, `//` line comments, identifiers, self-eval |
| `bindings_ext` | 8 | 8 | **100.0%** | `cel.bind` local variable bindings (incl. `com.example` `container` cases) |
| `comparisons` | 476 | 480 | **99.2%** | Only 4 legacy `big_lossy_double` cases differ (see §4.1) |
| `conversions` | 109 | 109 | **100.0%** | `int`, `uint`, `double`, `string`, `bytes`, `bool`, `type`, `dyn` (`0` type-display normalizations) |
| `dynamic` | 54 | 54 | **100.0%** | Dynamic struct literals (`TestAllTypes` `container` cases skipped — see §4.3) |
| `encoders_ext` | 4 | 4 | **100.0%** | `base64.encode` / `base64.decode` (padded & unpadded) |
| `fields` | 60 | 60 | **100.0%** | Map/field access, `in`, backtick selectors (CEP-348), longest-prefix qualified idents |
| `fp_math` | 30 | 30 | **100.0%** | IEEE-754 double arithmetic, `NaN`, `±Inf` |
| `integer_math` | 64 | 64 | **100.0%** | Checked 64-bit signed & unsigned arithmetic + overflow |
| `lists` | 39 | 39 | **100.0%** | List indexing (incl. integral `double`), concat, membership |
| `lists_ext` | 52 | 52 | **100.0%** | `lists.range`, `slice`, `flatten`, `distinct`, `reverse`, `sort`, `sortBy` |
| `logic` | 30 | 30 | **100.0%** | Kleene 3-valued `&&`/`||`, ternary, non-bool error absorption |
| `macros` | 44 | 44 | **100.0%** | `has`, `all`, `exists`, `exists_one`, `map`, `filter` |
| `macros2` | 46 | 46 | **100.0%** | 2-var `all`, `exists`, `existsOne`, `transformList`, `transformMap` |
| `math_ext` | 199 | 199 | **100.0%** | `greatest`, `least`, `abs`, `sign`, `ceil`, `floor`, `round`, `trunc`, bitwise |
| `namespace` | 14 | 14 | **100.0%** | Qualified variable & `container` namespace resolution + `.ident` shadowing |
| `optionals` | 89 | 89 | **100.0%** | `.?`, `[?]`, `optMap`, `optFlatMap`, chaining, `{?k: v}`, `[?e]`, `optional_type` |
| `parse` | 199 | 199 | **100.0%** | Reserved keyword field selects, `//` comments, depth caps, parse rejections |
| `plumbing` | 5 | 5 | **100.0%** | Evaluator plumbing & error propagation |
| `proto2` | 12 | 12 | **100.0%** | Non-message `proto2` scalar/wrapper conformance cases |
| `sets_ext` | 97 | 97 | **100.0%** | `sets.contains`, `sets.equivalent`, `sets.intersects` |
| `string` | 51 | 51 | **100.0%** | Core UTF-8 codepoint string operations & RE2 regex `matches` |
| `string_ext` | 216 | 216 | **100.0%** | `format` (banker rounding / `%e` / `%f` / radix / maps / lists), Unicode `trim`, `quote`, `split`, `replace`, `join`, `charAt`, `substring`, `indexOf`, `lastIndexOf`, `reverse` |
| `timestamps` | 94 | 94 | **100.0%** | RFC 3339 timestamps, Protobuf durations, IANA DST zones, fixed offsets |
| `wrappers` | 15 | 15 | **100.0%** | Strict `google.protobuf.Timestamp` & `Duration` bounds + wrapper types |
| **Subtotal (25 Core + Std Ext Suites)** | **2,049** | **2,053** | **99.8%** | **24/25 suites at 100.0%** |
| `block_ext` *(compiled-plan ext)* | **0** | **25** | **Not Implemented** | Compiled-plan `cel.block`/`cel.index`/`cel.iterVar` (excluded from passes) |
| `network_ext` *(optional K8s ext)* | **0** | **69** | **Out of Scope** | K8s `net.IP` / `net.CIDR` Not Implemented (excluded from passes; see §4.2) |
| **Skipped Cases (across all 32 files)** | — | **624** | **Out of Scope** | `579` protobuf `TestAllTypes`/descriptor/`Any`/`type_env` + `45` `type_deductions` `result_matcher` (see §4.3) |

## 4. Explicit Disclosure of Intentional Deviations & Scope Boundaries

### 4.1 Four Legacy `big_lossy_double` Tests in `comparisons` (4 / 480)
The only 4 non-passing tests across all 2,053 Core + Standard Extension cases are:
- `dyn(9223372036854775807) < 9223372036854775808.0` (`cel-spec` legacy expects `false`, `moon-cel` returns **`true`**)
- `dyn(9223372036854775808.0) > 9223372036854775807` (`cel-spec` legacy expects `false`, `moon-cel` returns **`true`**)
- `dyn(9223372036854775808.0) <= 9223372036854775807` (`cel-spec` legacy expects `true`, `moon-cel` returns **`false`**)
- `dyn(9223372036854775807) >= 9223372036854775808.0` (`cel-spec` legacy expects `true`, `moon-cel` returns **`false`**)

**Why**: Mathematically, $2^{63} - 1 = 9223372036854775807 < 9223372036854775808.0 = 2^{63}$. The legacy test expectations originate from lossy `int64 -> float64` coercion (`float64(2^63 - 1) == 2^63`). `moon-cel` intentionally preserves exact mathematical ordering between 64-bit integers and IEEE-754 doubles (matching Python `(2**63 - 1) < float(2**63) == True` and `cel-spec/doc/langdef.md` numeric value semantics).

### 4.2 Optional / Unimplemented Extensions (`network_ext` `0 / 69` & `block_ext` `0 / 25`)
`network_ext` (`ip`, `cidr`, `isIP`) and compiled-plan `block_ext` (`cel.block`, `cel.index`, `cel.iterVar`) are **Not Implemented / Out of Scope** (`0 / 69` and `0 / 25` in `run_conformance.py`). Users needing custom IP/CIDR rules can register host functions cleanly via `TypeEnv::with_function` and `Activation::with_function`.

### 4.3 Protobuf Wire-Reflection & Skipped Cases (`579` protobuf + `45` `type_deductions` = `624` cases across 32 files)
- **Zero files excluded wholesale (`0` of 32 files)**: `scripts/conformance/export_cases.go` imports `cel.dev/expr/conformance/proto2` and `proto3` so every upstream `.textproto` file parses completely (`parse`, `dynamic`, `proto2`, `proto2_ext`, `proto3`, `enums`, `block_ext`, `type_deduction`).
- **Protobuf wire-reflection (`579` skipped cases)**: Cases referencing custom `TestAllTypes` containers/bindings/`Any`/`type_env` (`491` `proto_container` + `72` `binding_proto_object` + `11` `proto_type_env` + `3` `proto_any` + `2` `expect_proto_object` = `579`) remain outside scope. `moon-cel` natively implements all 14 standard `google.protobuf.*` well-known types alongside zero-dependency JSON & typed `ObjectSchema` activations.
- **Type-deduction AST matchers (`45` skipped cases)**: The 45 `type_deductions` cases assert Go `result_matcher` AST type-tree structures rather than runtime values/errors and are reported separately.
- **Non-proto CEL `container` resolution (`0` skipped — 100% supported)**: `TypeEnv::with_container` and `Activation::with_container` pass `namespace` (`14/14`) and `bindings_ext` (`8/8`).
- **Upstream empty stub (`unknowns.textproto`)**: Contains `0` test sections/cases upstream, yielding `27` non-empty suites (`25` Core + Standard Extension + `block_ext` + `network_ext`).

### 4.4 Pure-MoonBit IANA TZDB 2026f Historical Timezone Engine (`chrono/tz.mbt` + `chrono/tzdb_generated.mbt`)
`chrono/` embeds **598 canonical and backward-link IANA zones** generated deterministically from pinned **`tzdata2026f`** POSIX main data (with one-second offset resolution and POSIX TZ extension strings) in pure MoonBit with zero host OS TZ dependencies across `wasm`, `wasm-gc`, `js`, and `native`, reaching **123,927 / 123,927** differential parity against an independent Linux `zic` / `TZif` oracle and verified across 13 WasmGC SDK vectors and 6 Pages WasmGC/Wasm/JS vectors. Snapshot boundaries are transparently disclosed: `backzone` non-Joda entries are not included, pre-1970 civil-time history can be incomplete, and future regional law changes require regenerating the snapshot ([docs/TZDB-2026f-VERIFICATION.md](TZDB-2026f-VERIFICATION.md)).

### 4.5 Native Runtime Type Strings & Strict Error Stage Gating (`0` normalizations)
- **Zero type-display normalizations**: `CelType::runtime_display()` emits standard CEL runtime type names (`"list"`, `"map"`, `"optional_type"`), so all `conversions` `type(...)` checks pass directly without normalization in `run_conformance.py`.
- **Strict error-stage verification (`230` expected-error cases)**: `run_conformance.py:evaluate_case()` restricts `expect_kind == "error"` passes strictly to `stage in {"parse", "check", "eval"}` (and verifies matching case-ID sequences and exact divergence-ID sets before scoring), explicitly rejecting `"panic"`, `"binding"`, or `"req"` harness failures so crashes can never false-pass an error vector; exact runtime error-message strings are not compared.

## 5. `v0.1.0 -> v0.2.0` Defects Found & Remediated via Black-Box Conformance (12 Bugs)

Running official `google/cel-spec` black-box tests caught and resolved **12 genuine specification & reliability defects**:

1. **`duration.getMilliseconds()`**: Fixed from total milliseconds (`s * 1000 + ns / 1e6`) to `cel-spec` sub-second millisecond component (`ns / 1_000_000`).
2. **`math.round(-1.5)`**: Fixed from round-half-toward-+∞ (`-1.0`) to `cel-spec` round-half-away-from-zero (`-2.0`).
3. **`int(-9223372036854775808.0)`**: Enforced strict lower bound `d > -2^63` per `conversions/int/double_int_min_range`.
4. **`base64.decode('aGVsbG8')`**: Allowed valid unpadded RFC 4648 Base64 while still strictly rejecting `len % 4 == 1`, malformed padding, mixed standard/URL alphabets, and non-zero trailing pad bits.
5. **Unicode `string.trim()`**: Extended beyond ASCII whitespace to full Unicode `White_Space` (`\f`, `\v`, `\u0085`, `\u00A0`, `\u1680`, `\u2000..\u200A`, `\u2028`, `\u2029`, `\u202F`, `\u205F`, `\u3000`).
6. **Kleene 3-Valued Non-Bool Error Absorption**: `'horses' && false == false` and `'horses' || true == true` per `logic.textproto`, while `'horses' && true` and `'horses' || false` still fail with `TypeMismatch`.
7. **Whole-Number `double` Indexing & `-0.0` Map Lookup**: Supported `[7, 8, 9][dyn(0.0)]`, `{1u: 1.0, 3u: 3.0}[?3.0]`, and `dyn(-0.0) in {0: 'a'}`.
8. **Well-Known Types & Strict Bounds**: Implemented all 14 `google.protobuf.*` well-known struct constructors & type identities (including strict un-normalized `Timestamp`/`Duration` bounds and nullable wrapper `!= null` checks).
9. **CEP-348 Backtick Selectors & Qualified Identifiers**: Added `` .`field-with/chars` `` lexer/parser/pretty-printer support and longest-prefix qualified identifier resolution (`a.b.c` before `a.b`).
10. **Standard Extensions (`string.format`, `optionals`, `sets_ext`, `lists_ext`, `macros2`)**: Implemented complete `string.format` (banker's rounding `%f`, `%e`, `%d`, `%b`, `%o`, `%x`/`%X`, `%s`), `optMap`/`optFlatMap`/optional chaining/`{?k: v}`/`[?e]`/`optional_type`, `sets.*`, `lists.*`, and 2-variable comprehensions.
11. **Namespace Variable Shadowing**: Local/declared variables named `math`, `sets`, `lists`, `optional`, `strings`, or `base64` now shadow extension namespaces cleanly in both checker and runtime.
12. **Partial Evaluation Macro Residual Pretty-Printing & Element-Level Container Unknowns**:
    - `Expr::pretty()` now decompiles all v1 & v2 comprehensions (`all`, `exists`, `exists_one`, `existsOne`, `map`, `filter`, `cel.bind`, `transformList`, `transformMap`) back into **100% valid, re-compilable CEL source** (never emitting unparseable `__comprehension__(...)`).
    - Lists & maps containing an `Unknown` element keep concrete sibling elements during `eval_partial` so `[0, u].all(x, x > 0) == false`, `[1, u].exists(x, x == 1) == true`, `[10, u][0] == 10`, and `{'a': 42, 'b': u}.a == 42`.

## 6. `v0.2.0 -> v0.2.1` Red-Team Adversarial Defect Remediation (16 P0 Bugs)

Following `v0.2.0`, an adversarial red-team audit across parser, lexer, type checker, optimizer, regex NFA, chrono, and runtime partial evaluation uncovered **16 P0 security, soundness, and spec-edge defects**—all fixed and locked with regression tests (**153 MoonBit tests** under `--warn-list '@a'`):

| # | Package | Red-Team Defect (Trigger / Root Cause) | Remediation & Regression Test |
| :-: | :--- | :--- | :--- |
| **1** | `parser/` | Unbounded unary (`!`/`-` × 2k–5k) and left-associative binary/postfix chains (`+`/`||`/`&&`/`==`/`*`/`.`/`[]`/`()`) caused recursion depth bombs | Added `enter_chain` depth guard returning `PARSE_DEPTH_EXCEEDED` while allowing wide sibling lists (`parser_test.mbt`) |
| **2** | `parser/` | Folding `-9223372036854775808` (`Int64::MIN`) skipped the postfix loop, breaking `-9223372036854775808.foo`, `[0]`, `.toString()` | Extracted `parse_member_postfix_loop` and ran it on folded `Int64::MIN` literals (`parser_test.mbt`) |
| **3** | `ast/` | `Expr::pretty()` omitted parens around unary / negative literal receivers (`-x[0]` vs `(-x)[0]`, `-5[0]`, `-9223372036854775808.a`) | Parenthesized unary & negative literal receivers in `Select`/`Index`/`Call` (`ast_test.mbt`) |
| **4** | `ast/` | Constant-folded `Comprehension`/`Comprehension2` (`true`/`false` filter or predicate) fell back to unparseable `__comprehension__` | Extended `pretty_comprehension` / `pretty_comprehension2` to handle folded constant filters/predicates (`ast_test.mbt`) |
| **5** | `lexer/` | Out-of-range `\U80000000..FFFFFFFF` / `\U00110000` and UTF-16 surrogates (`\U0000D800`, `\uDFFF`) panicked or passed | Enforced strict Unicode scalar validation returning `LEX_INVALID_ESCAPE` (`lexer_test.mbt`) |
| **6** | `regex/` | Unknown RE2 letter/digit escapes (`\p`, `\u0041`, `\Q..\E`, `\a`, `\0`, `[\b]`, `\1`) silently matched literal chars | Rejected unknown ASCII letter/digit escapes with `InvalidSyntax` (`regex_test.mbt`) |
| **7** | `regex/` | Missing RE2 POSIX bracket classes (`[[:digit:]]`, `[[:^digit:]]`, etc.) and loose malformed `[:...:]` error handling | Implemented `parse_posix_class` for all standard POSIX classes & `InvalidSyntax` on invalid/unterminated forms (`regex_test.mbt`) |
| **8** | `regex/` | Quantifier integer overflow (`a{1000001}`, `a{99999999999999999999}`) silently backtracked to literal text match | Returned explicit `LimitExceeded` on quantifier bound/overflow (`regex_test.mbt`) |
| **9** | `optimize/` | Constant-folding concatenated strings (`524 KiB + 524 KiB` trees) allowed compile-time OOM bombs | Capped constant-folded string concatenation at `1 MiB` (`1_048_576` bytes) (`optimize_test.mbt`) |
| **10** | `checker/` | `OptStruct` (`User{?age: ...}`), `optional.or`/`orValue` type compatibility, non-orderable `sort()` (`[[1]].sort()`), `math.greatest`/`least` non-numeric lists, and nullable wrapper vs primitive `== null` unsoundness | Added `types_compatible`, `is_nullable_expr`, `OptStruct` schema/field validation, orderability & numeric checks (`checker_test.mbt`) |
| **11** | `checker/` | Default `allow_undeclared_vars` mode broke JSON keys named `lists`/`strings`/`math`/`sets`, and `estimate_cost` under-modeled `lists.range`, `sets.*`, `distinct`, `sort*`, `flatten`, `Comprehension2` | Added `is_extension_namespace_call` scoping & `comprehension_iter_bound` / `range_lit_or_0` static cost models (`checker_test.mbt`) |
| **12** | `chrono/` | `Duration::parse` truncated fractional digits past 9 for `h`/`m`/`s` (`0.0000000005h`), and `tz.mbt` lacked 2024–2026 rules (`Almaty`, `Cairo`, `Jerusalem`) | Expanded fractional precision to 15 digits without `Int64` overflow + added `egypt_dst`, `israel_dst`, and `Asia/Almaty` UTC+5 (`chrono_test.mbt`) |
| **13** | `runtime/` | Partial eval stripped `cel.bind` when non-literal (`Timestamp`/`Optional`) still referenced var, hijacked local loop vars with `activation.unknowns`, missed `in` LHS unknowns & ternary type/nested-unknown merging, and exploded `u ? lists.range(5000) : []` literals | Added `expr_references_ident`, scoped local var shadowing immunity, `in`/ternary unknown soundness, and 4096-node `value_to_literal_expr` budget (`runtime_test.mbt`) |
| **14** | `runtime/` | Exponential DAG `u ? dag : dag` bypassed metering in `eval`/`eval_partial`, and `Value::display`/`to_json` could OOM on deep/DAG values | Added `same_value_types_metered` + DAG metering and depth/node-bounded `value_display_bounded` / `value_to_json_bounded` (`runtime_test.mbt`) |
| **15** | `runtime/` | Quadratic $O(N^2)$ & un-metered 1 MiB+ allocations in `transformMap` (`__map_insert__`), `list.join`, `string.split`, and `string.replace` | Metered `__map_insert__`/`join`/`split`/`replace` with 1 MiB `join` cap and switched substring scan to linear-time KMP (`find_subchars_kmp`) (`runtime_test.mbt`) |
| **16** | `runtime/` | `string.format` printed `"1e+20.000000"` or saturated `Int64` on `%f` `>= 2^63`, overflowed `pow10_double` on subnormal `%e` (`5e-324`), and `math.abs(-0.0)` preserved negative zero sign bit | Added `format_large_int_double`, subnormal scaling in `format_scientific_double`, and `+0.0` normalization in `math.abs` (`runtime_test.mbt`) |
