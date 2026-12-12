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
REFERENCE_VECTORS_OK vectors=30 matched=28 documented_divergences=2
```

Rows marked `"match": false` are the divergences listed on this page; they must keep
producing the recorded `moon_cel` result, so a documented divergence cannot silently turn
into a different one.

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

- The scored corpus is `google/cel-spec` v0.26.0 (corpus SHA-256 pinned in the runner):
  1,775 Core + Standard Extension cases, baseline 1,771/1,775.
- The gate now compares the **failure ID set** with the four registered lossy-double
  comparisons; a new failing ID fails the run even if the total does not drop, and a
  registered ID that starts passing is reported as XPASS and must be de-registered
  explicitly.
- 213 vectors are expected-error cases whose stage is checked as "parse, check, or eval";
  the corpus records the expectation, not the exact stage, so the stage is not pinned per
  ID. Cases excluded upstream (protobuf `TestAllTypes` descriptors, K8s `network_ext`) are
  reported separately and never counted as passes.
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

The engine implements a bounded RE2 subset, and unsupported syntax is rejected rather than
reinterpreted as literals:

- rejected: `\p{...}`, `\Q...\E`, octal escapes such as `\101`, POSIX classes such as
  `[[:word:]]`, backreferences such as `(a)\1`;
- `(?i)` folds ASCII only. Non-ASCII case-insensitive matching is out of scope and pinned as
  a boundary (`(?i)é` does not match `É`), so it is never half-implemented;
- a negated class folds its positive set first: `(?i)[^a]` does not match `A`;
- matching is linear-time (Thompson NFA) with a state and step budget, so pattern length and
  input size are the resource limits rather than backtracking depth.

`regex/regex_dialect_test.mbt` pins all of the above.

## Extension surfaces (CEL-07)

- `transformMapEntry` is provided here but is **not** part of cel-go's default environment
  (it needs the optional extension library). Both engines reject the bare expression in
  their default configuration, so this is a superset, not a divergence in the default
  contract.
- `optional` and `cel.bind` behaviours (including `optional.of(0).orValue(5)` → `0` and
  `[?optional.of(0), ?optional.none()]` → `[0]`) match cel-go.
- Numeric string conversions match: `int('1.5')` and `uint('-1')` are evaluation errors,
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
| `string` path (Node) | relative paths resolve against `npm/index.mjs`; absolute paths and `file:` URLs are read from disk |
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
