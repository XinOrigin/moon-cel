# Official `google/cel-spec` v0.26.0 Conformance & Reliability Report (`moon-cel v0.2.0`)

This report documents the black-box conformance evaluation of **`XinOrigin/moon_cel` (`v0.2.0`)** against the official **`google/cel-spec` (`v0.26.0`)** simple conformance test corpus (`tests/simple/testdata/*.textproto`), parsed directly using Google's official `cel.dev/expr` Go `prototext` parser.

## 1. Executive Summary

- **Core + Standard CEL Extension Suites (22/22 suites)**: **1,771 / 1,775 passed (99.8%)**, with **21 of 22 suites at 100.0%**!
- **All Non-Protobuf Suites Including Optional Kubernetes `network_ext` (23 suites)**: **1,781 / 1,844 passed (96.6%)**.
- **Zero False Positives on Core Spec**: Every single one of the **4 remaining non-`network_ext` divergences** out of 1,775 cases is a deliberate, documented exact-arithmetic design choice on legacy `comparisons` `big_lossy_double` tests (detailed in Section 3).
- **Cross-Target Engine Verification**: **110 / 110 tests passing across all 4 MoonBit targets** (`wasm`, `wasm-gc`, `js`, `native` = 440 runs with `--deny-warn`), **80 / 80 Python differential oracle vectors** (4/4 residual re-evaluation equivalences), fresh external single-import consumer test passing on all 4 targets, and **0-import WasmGC (`396.8 KiB`)** with `BIT_EXACT` 3-backend parity.

## 2. Per-Suite Official `google/cel-spec v0.26.0` Breakdown

| Official Suite (`v0.26.0`) | Passed | Total | Pass Rate | Category / Notes |
| :--- | ---: | ---: | ---: | :--- |
| `basic` | 42 | 42 | **100.0%** | Core literals, identifiers, comments, self-eval |
| `bindings_ext` | 6 | 6 | **100.0%** | `cel.bind` local variable bindings |
| `comparisons` | 476 | 480 | **99.2%** | Only 4 legacy `big_lossy_double` cases differ (see §3.1) |
| `conversions` | 109 | 109 | **100.0%** | `int`, `uint`, `double`, `string`, `bytes`, `bool`, `type`, `dyn` |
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
| `namespace` | 3 | 3 | **100.0%** | Qualified variable lookup |
| `optionals` | 89 | 89 | **100.0%** | `.?`, `[?]`, `optMap`, `optFlatMap`, chaining, `{?k: v}`, `[?e]`, `optional_type` |
| `plumbing` | 5 | 5 | **100.0%** | Evaluator plumbing & error propagation |
| `sets_ext` | 97 | 97 | **100.0%** | `sets.contains`, `sets.equivalent`, `sets.intersects` |
| `string` | 51 | 51 | **100.0%** | Core UTF-8 codepoint string operations & regex `matches` |
| `string_ext` | 216 | 216 | **100.0%** | `format` (banker rounding / `%e` / `%f` / radix / maps / lists), Unicode `trim`, `quote`, `split`, `replace`, `join`, `charAt`, `substring`, `indexOf`, `lastIndexOf`, `reverse` |
| `timestamps` | 94 | 94 | **100.0%** | RFC 3339 timestamps, Protobuf durations, IANA DST zones, fixed offsets |
| `wrappers` | 15 | 15 | **100.0%** | Strict `google.protobuf.Timestamp` & `Duration` bounds + wrapper types |
| **Subtotal (22 Core + Std Ext Suites)** | **1,771** | **1,775** | **99.8%** | **21/22 suites at 100.0%** |
| `network_ext` *(optional K8s ext)* | 10 | 69 | 14.5% | Optional K8s `net.IP` / `net.CIDR` library (out of core scope, see §3.2) |
| **Total Non-Protobuf Runnable** | **1,781** | **1,844** | **96.6%** | 119 Protobuf reflection descriptor cases skipped (see §3.3) |

## 3. Explicit Disclosure of Intentional Deviations & Scope Boundaries

### 3.1 Four Legacy `big_lossy_double` Tests in `comparisons` (4 / 480)
The only 4 non-passing tests across all 1,775 core & standard extension cases are:
- `dyn(9223372036854775807) < 9223372036854775808.0` (`cel-spec` legacy expects `false`, `moon-cel` returns **`true`**)
- `dyn(9223372036854775808.0) > 9223372036854775807` (`cel-spec` legacy expects `false`, `moon-cel` returns **`true`**)
- `dyn(9223372036854775808.0) <= 9223372036854775807` (`cel-spec` legacy expects `true`, `moon-cel` returns **`false`**)
- `dyn(9223372036854775807) >= 9223372036854775808.0` (`cel-spec` legacy expects `true`, `moon-cel` returns **`false`**)

**Why**: Mathematically, $2^{63} - 1 = 9223372036854775807 < 9223372036854775808.0 = 2^{63}$. The legacy test expectations originate from lossy `int64 -> float64` coercion (`float64(2^63 - 1) == 2^63`). `moon-cel` intentionally preserves exact mathematical ordering between 64-bit integers and IEEE-754 doubles (matching Python `(2**63 - 1) < float(2**63) == True` and `cel-spec/doc/langdef.md` numeric value semantics).

### 3.2 Optional Kubernetes `network_ext` (`net.IP` / `net.CIDR`)
`network_ext` tests Kubernetes-specific `ip(...)`, `cidr(...)`, and `isIP(...)` extensions outside standard CEL core/extensions. Users needing custom IP/CIDR rules can register host functions cleanly via `TypeEnv::with_function` and `Activation::with_function`.

### 3.3 Protobuf Wire-Reflection Descriptors (`proto2`, `proto3`, `enums`, `dynamic`)
119 tests requiring binary `.proto` descriptor reflection (`cel.expr.conformance.proto2/proto3.TestAllTypes`) are outside scope. Instead, `moon-cel` natively supports all 14 standard `google.protobuf.*` well-known types (`BoolValue`..`BytesValue`, `Value`, `ListValue`, `Struct`, `Empty`, `Timestamp`, `Duration`) alongside zero-dependency JSON & typed `ObjectSchema` activations.

### 3.4 Pure-MoonBit IANA Timezone Engine (`chrono/tz.mbt`)
`chrono/tz.mbt` embeds ~100+ standard IANA zones and modern POSIX nth-weekday DST rules in pure MoonBit with zero external dependencies and identical results across `wasm`, `wasm-gc`, `js`, and `native`. Pre-2007 historical regional TZDB law changes are not shipped in order to keep the zero-import WasmGC binary compact (`396.8 KiB`).

## 4. `v0.1.0 -> v0.2.0` Defects Found & Remediated via Black-Box Conformance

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
