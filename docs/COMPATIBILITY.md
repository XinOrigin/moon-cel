# Compatibility and reference boundaries

This page records where `moon_cel` matches the reference implementation and where it
intentionally differs. Every statement below is pinned by an executable check, so it cannot
drift silently.

## Reference oracle

`scripts/reference_oracle.go` evaluates a vector list with `cel-go`
(`cel.dev/cel-go`, generated against v0.33.4, default environment plus `OptionalTypes`) and
`scripts/reference_vectors.json` stores the outcome per expression, including which stage
rejected it. `scripts/verify_reference_vectors.py` replays those vectors against the built
WasmGC SDK in CI:

```
REFERENCE_VECTORS_OK vectors=214 matched=207 documented_divergences=7
```

Rows marked `"match": false` are the divergences listed on this page; they must keep
producing the recorded `moon_cel` result, so a documented divergence cannot silently turn
into a different one.

## String conversions

`int(string)` accepts an optional leading sign followed by one or more ASCII
decimal digits. `uint(string)` requires digits only. Both parse `'010'` as ten
and reject base prefixes, underscores, whitespace and out-of-range values.
`double(string)` accepts unsigned `NaN` and signed infinities. A duration
component in a CEL expression can omit digits on one side of the decimal
point (`.5s`, `1.s`). The standalone `Duration::parse` API continues to
require a digit after a decimal point.

The conversion fixtures add 12 integer cases and 158 other boundary cases.
The latter include 29 doubles, 24 booleans, 25 timestamps, 30 durations,
23 UTF-8 encodings and 27 decodings. Five of those 158 differ from cel-go.

| Inputs | cel-go v0.33.4 | moon_cel | Reason |
| --- | --- | --- | --- |
| `double('0x1.8p1')` | `3.0` | Evaluation error | The MoonBit parser handles decimal floating-point strings. [CEL v0.26.0](https://github.com/google/cel-spec/blob/v0.26.0/doc/langdef.md#types-and-conversions) does not require Go's hexadecimal float syntax. |
| Lowercase `t` or `z` in a timestamp | Evaluation error | Accepted and formatted in uppercase UTC | [RFC 3339 §5.6](https://www.rfc-editor.org/rfc/rfc3339#section-5.6) explicitly allows both letters in lowercase. |
| `9223372036.854775808s` and `-9223372036.854775809s` | Evaluation error | Accepted exactly | Both are one nanosecond past a Go `time.Duration` limit and within the [Protobuf Duration range](https://protobuf.dev/reference/protobuf/google.protobuf/#duration) tested by the CEL corpus. |

## Equality between different numeric types (CEL-05)

| Expression | cel-go (default env) | moon_cel default | moon_cel with `strict_numeric_equality` |
| --- | --- | --- | --- |
| `1 == 1.0` | compile error (`no matching overload for '_==_'`) | `true` | compile error (`TYPE_MIXED_NUMERIC_EQUALITY`) |
| `dyn(1) == dyn(1.0)` | `true` | `true` | `true` |

Rationale: existing policies rely on the permissive static check, so the default stays
production-compatible while `@moon_cel.type_env(strict_numeric_equality=true)` (or
`TypeEnv::with_strict_numeric_equality`) opts into the reference behaviour. Making it the
default would be a breaking change and needs its own major version.

## Time and duration precision (CEL-06)

Verified against cel-go for both historical and sub-second cases:

- `timestamp('2006-03-20T12:00:00Z').getHours('America/New_York')` → `7`, and the 2007
  equivalent → `8` (historical tzdb data, not the modern rule projected backwards).
- RFC 3339 fractions longer than nine digits are truncated to nanoseconds
  (`...:00.123456789123Z` → `123` ms) instead of being rejected.
- `duration.getHours/getMinutes/getSeconds` report the whole span, while
  `duration.getMilliseconds` reports the sub-second component
  (`duration('123.321s')` → `321`). That split is what the cel-spec v0.26.0 corpus scores;
  cel-go v0.33 returns `123321` for the same expression, so the getter is recorded as a
  documented divergence and the corpus stays the scoring reference.
- An unknown zone is an evaluation error (`InvalidTimezone`), never a silent UTC fallback.

## Score denominators

- The scored corpus is `google/cel-spec` v0.26.0 (corpus SHA-256 `1e4afc7d8ed1a3a3002cc46b68cf36bcdbebde1f755df498e202feb1ef838d0a`, pinned in the runner):
  2,702 Core + Standard Extension + `proto2`/`proto2_ext`/`proto3`/`enums`/`block_ext`/`type_deductions` cases across all 30 implemented suites (`0` excluded `.textproto` files, `0` skipped protobuf cases), gate 2,698/2,702.
- The gate compares the **failure ID set** with the four registered lossy-double
  comparisons; a new failing ID fails the run even if the total does not drop, and a
  registered ID that starts passing is reported as XPASS and must be de-registered
  explicitly.
- 254 vectors are expected-error cases whose stage is checked as "parse, check, or eval";
  the corpus records the expectation, not the exact stage, so the stage is not pinned per
  ID. Unimplemented optional extension suite (`network_ext` 0/69) is reported separately
  and never counted as passes (`0` skipped protobuf cases). `CelType::runtime_display()` matches runtime
  `list`/`map`/`optional_type` names directly (`0` runner type-display normalizations).
- Published sizes and benchmark numbers belong to the version that produced them; the
  README states the artifact hashes for this release rather than a historical figure.

## Platform notes

- CI builds and verifies the JS/Wasm artifacts on Linux only. A Windows checkout with
  CRLF-normalised `docs/moon_cel_web.js` would change the SRI digest; the publish path is
  the Linux build, so this is not exercised on Windows.
- The historical timezone matrix in `docs/TZDB-2026f-VERIFICATION.md` is generated from a
  pinned IANA 2026f build; `scripts/generate_tzdb.py` reproduces it and the checksum of the
  generated table is verified by `scripts/verify_package.py`.

## Regular expression dialect (CEL-02)

### Target specification

`matches()` targets full Google RE2 syntax and semantics as specified by `google/cel-spec`
(`doc/langdef.md#matches`), executed inside a pure-MoonBit linear-time Thompson NFA
(`O(states * input_len)`). Non-ASCII case-insensitive matching and standard RE2 constructs
are part of the supported engine rather than excluded from scope.

### Verified in `v0.2.5`–`v0.2.6` (against Go 1.27.4 `regexp` / `cel-go v0.33.4`)

- **Unicode simple case folding (`(?i)`)**: uses Unicode 17.0.0 `SimpleFold` equivalence
  classes (identical to Go `regexp` / RE2) across literals, character classes, negated
  classes, `\p{...}` / `\P{...}`, `\Q...\E`, and POSIX classes — including non-ASCII pairs
  (`(?i)é` matching `É`, `(?i)[é]` matching `É`, `(?i)[^é]` rejecting `É`), 3-way cycles
  (`(?i)Σ` matching `σ` and `ς`, `(?i)[^σ]` rejecting `ς`), and multi-script cycles
  (`k`/`K`/`K`, `s`/`S`/`ſ`);
- **Unicode properties (`\p{...}`, `\P{...}`, `\pX`, `\PX`, `\p{^...}`, `\P{^...}`)**: supports
  all General Categories (`L`, `Lu`, `Ll`, `Nd`, `Cn`, `LC`, ...), Scripts
  (`Latin`, `Greek`, `Han`, `Common`, ...), `Any`, `Assigned`, `ASCII`, Unicode category
  long aliases (such as `Letter`, `Lowercase_Letter`, `Decimal_Number`), and
  case/underscore-insensitive property names, both outside and inside `[...]`;
- **RE2 escapes & quoting**: literal quoting `\Q...\E` (including trailing quantifiers on
  the last quoted character and `(?i)` folding; rejects `[\Q...\E]` and bare `\E`), RE2
  octal escapes `\0`..`\777` outside and inside `[...]`, variable-length hex `\x{...}`, and
  bell `\a`;
- **Full RE2 POSIX character classes**: all 14 POSIX classes (`alnum`, `alpha`, `ascii`,
  `blank`, `cntrl`, `digit`, `graph`, `lower`, `print`, `punct`, `space`, `upper`, `word`,
  `xdigit`, plus `[:^...:]` negated forms), folding positive sets before negation under
  `(?i)` (`(?i)[^a]` rejects `A`, `(?i)[[:^ascii:]]` rejects `K`);
- **Groups, inline flags & anchors**: named capturing groups `(?P<name>...)` and `(?<name>...)`,
  inline flags `(?imsU-imsU:...)` / standalone `(?i)`/`(?m)`/`(?s)`/`(?U)` (rejecting
  malformed flag groups `(?i-)`, `(?--i)`, `(?-)`), and `^`, `$`, `\A`, `\z`, `\b`, `\B`;
- **Non-RE2 & invalid-syntax rejections**: PCRE-only backreferences `(a)\1`, single-digit
  `\1`..`\7`, lookarounds `(?<=...)`, `\u0041`, `\C`, `[\b]`, and stacked quantifiers
  (`a**`, `a++`, `a*+`, `a{1,2}*`, `a{1,2}{2,3}`) are rejected cleanly with `InvalidSyntax`
  per RE2 rather than reinterpreted;
- **Differential & SDK verification**: **98 / 98** reproducible oracle against Go 1.27.4
  `regexp` via `scripts/verify_re2_oracle.py` (79 positive + 19 syntax rejections, checked
  across `@regex`, CEL `matches()`, and WasmGC SDK) plus 14 RE2 vectors in
  `scripts/reference_vectors.json` against `cel-go v0.33.4`.

### Remaining implementation notes (non-semantic / resource bounds)

- **Boolean-only matching (`matches()`)**: CEL `matches()` returns `Bool` without capture
  group offsets, so `(?P<name>...)` and `(?U)` validate RE2 syntax and preserve exact match
  truth without allocating submatch index arrays.
- **Resource & safety budgets**: compiled NFAs enforce `max_states=4096`, compile-step cap
  `max_states * 4`, nesting depth `128`, and bounded `{m,n}` max repetition `1000` so
  pathological patterns cannot exhaust host memory or stack.
- **Compile-time validation**: constant invalid regex literals (such as `'a'.matches('(a)\\1')`)
  are rejected eagerly by `TypeChecker`, whereas `cel-go`'s default unoptimized environment
  defers regex compilation errors to `eval`.

`regex/regex_dialect_test.mbt` and `regex/regex_test.mbt` pin all of the above.

## Extension surfaces (CEL-07)

- `transformMap` (2-variable comprehension macro from `cel-go` / `cel-spec` `macros2`) is supported; note that `transformMapEntry` is not part of `cel-go`'s default unextended environment. Both `moon-cel` and `cel-go` reject bare `transformMapEntry` without an optional macro binding.
- `optional` and `cel.bind` behaviours (including `optional.of(0).orValue(5)` → `0` and
  `[?optional.of(0), ?optional.none()]` → `[0]`) match cel-go.
- These numeric conversions match cel-go: `int('1.5')` and `uint('-1')` are evaluation errors,
  `int(1.9)` → `1`, `string(1.0)` → `"1"`, `double('1e3')` → `1000`.

## SDK boundaries (SDK-01..03)

The TypeScript declarations in `npm/index.d.ts` are DOM-free: they use structural source
types (`CelWasmBytes`, `CelWasmModule`, `CelWasmResponse`, `CelWasmUrl`) instead of
`BufferSource`, `WebAssembly.Module`, `Response`, and `URL`, so a Node-only project needs
neither the DOM lib nor `@types/node` to type-check against the package.

Where a Wasm source may come from:

| Source | Resolution |
| --- | --- |
| omitted | bundled `moon_cel_gc.wasm` next to `index.mjs` |
| `ArrayBuffer` / `ArrayBufferView` | used as-is (no copy semantics required) |
| `WebAssembly.Module` | instantiated directly (Cloudflare `CompiledWasm` path); the declaration resolves to the real `WebAssembly.Module` type when the consumer's lib exposes it, otherwise `never` |
| `{ arrayBuffer() }` (duck-typed) | `arrayBuffer()` is awaited and must resolve to bytes; other values throw `TypeError: arrayBuffer() must resolve to Wasm bytes` |
| `string` path (Node) | relative paths resolve against `process.cwd()` (empty string `""` rejected); absolute paths and `file:` URLs are read from disk |
| `http(s)` URL / `Response` | fetched; the same 2 MiB request cap applies to raw JSON context text |

The `@xinorigin/moon-cel/edge` entry is runtime-agnostic and uses `fetch` when given a URL,
so in Node (where `fetch` cannot read `file:` URLs) hand it the packaged bytes:
`createEdgeCelEngine(new Uint8Array(readFileSync(resolve('@xinorigin/moon-cel/moon_cel_gc.wasm'))))`.
This is exactly what the packaging gate in CI exercises.

JSON context contract (`eval`, `evalPartial`, `evalPlayground`, `evalGuardrailSuite` — all
four entries behave identically):

- a plain object is serialised by the caller side and parsed by the engine: numbers follow
  JavaScript `Number` semantics, so integers above 2^53 lose precision and `1e400` cannot be
  represented at all (`JSON.stringify` emits `null`);
- a JSON **object** string is forwarded verbatim: parsing only validates the root, so
  whitespace and literals such as `1e400` reach the engine exactly as written (a
  parse-then-stringify round trip would silently turn that literal into `null`). It is still
  **not** a lossless integer channel, because numbers go through `Double`;
- a non-object root — `"{}"` (double encoded), `"[]"`, `"null"`, `1` — is rejected by all
  entries with `JSON activation root must be a JSON object`; a non-object JavaScript value
  passed directly (array, number, boolean) is rejected with `context must be a plain JSON
  object or a JSON object string`;
- `null`, `undefined`, and whitespace-only text are treated as an empty context;
- payloads above 2 MiB throw a `RangeError` from the SDK before parsing rather than returning
  an `EvalResult` with `ok: false` — callers that accept untrusted sizes must catch it.

A lossless numeric channel (typed decimal strings) is a separate API decision and is not
part of this release.
