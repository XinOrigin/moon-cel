# Historical timezone verification: 0.2.3 candidate

This is a local Linux candidate, not an online release. The host time
database is not used by the product at runtime. Generated data comes from the
IANA TZDB 2026f POSIX main dataset with backward links. Named-zone results
follow that snapshot's data, not a claim of complete civil-time history before
1970 or a prediction of future legal changes. It does not use the optional IANA
`backzone` dataset or claim full equivalence to Joda's historical offsets.
For example, in the POSIX main dataset Amsterdam follows Brussels in 1900,
so `timestamp('1900-01-01T12:00:00Z').getMinutes('Europe/Amsterdam')`
returns `0`; the Joda timezone data retains a local offset of +00:19:32
for Amsterdam at that instant, giving `19`.

## Reproducible rejection cases

| CEL expression | Published 0.2.2 WasmGC | Candidate |
| --- | ---: | ---: |
| `timestamp('2006-03-20T12:00:00Z').getHours('America/New_York')` | 8 | 7 |
| `timestamp('1991-07-01T12:00:00Z').getHours('Asia/Shanghai')` | 20 | 21 |
| `timestamp('2021-07-01T12:00:00Z').getHours('America/Mexico_City')` | 6 | 7 |
| `timestamp('1970-01-01T00:44:00Z').getSeconds('Africa/Monrovia')` | 0 | 30 |

- Four Linux targets: 158/158 each (Native, JS, Wasm 1.0, WasmGC).
- CEL conformance gate: unchanged 1,771/1,775 in the scored Core + Standard
  Extension subset; timestamp suite 94/94. The four existing numeric divergences
  and corpus exclusions are not counted as passing results.
- The independent Python TZif oracle uses the actual WasmGC engine and all ten
  timestamp getters. Scope: 598 canonical names and aliases combined, each
  TZif transition through 2101 with a sample one second before, at, and one
  second after, plus selected dates from year 0001 through 9999 and an invalid
  name. Same matrix: 77,036/233,001 on 0.2.2, 233,001/233,001 on the candidate. Historical vectors are not
  added to the upstream CEL conformance denominator. The CI path also checks
  an independent, unextended TZif export (123,927/123,927 locally).
- The browser build replays 13 timezone vectors in JS, Wasm 1.0, and WasmGC;
  the same vectors run through the SDK Node and Edge entry points. The packed
  npm SDK was installed offline into an isolated consumer and passed its smoke
  test. The two Wasm formats have zero host imports. Raw file sizes: WasmGC (also shipped in npm)
  998,127 bytes; Wasm 1.0 1,165,793 bytes; JS 3,929,747 bytes. WasmGC is larger
  than the v0.2.2 baseline (484,793 bytes); its new regression ceiling is
  1,100,000 bytes, not the old 500,000-byte ceiling.
- Pending before publication: remote macOS/Windows CI, actual online GitHub
  Pages and Mooncakes installation, and edits to the entrant's own original
  application. No remote writes have been made.

## Browser verification

From the repository root, serve the local fixture over HTTP:

```sh
python3 -m http.server 8000 --bind 127.0.0.1 --directory docs
```

Open the local page, select WasmGC and choose **Historical timezones
(TZDB 2026f)**. The expected list is `[7, 8, 21, 7, 30]`; the second
value is a 2007 control. The timing line identifies the backend that
actually executed the expression. Repeat with Wasm 1.0 and JavaScript.
The page checks the evaluated artifacts against build-pinned SHA-256
digests; a failed or stale backend is blocked, never silently replaced
with a different one.

Verified locally with headless Chromium: all three selected engines returned
the expected list, and the bytes served over HTTP matched the candidate
digests. Supplying the genuine v0.2.2 WasmGC at the candidate URL was rejected
before execution; choosing verified JavaScript explicitly still worked.
Supplying a mismatched JavaScript bundle that claimed the right version was
also rejected, while verified WasmGC still worked.

The optional browser regression is `scripts/verify_playground_review.cjs`.
With Playwright available to Node and its Chromium installed, run
`node scripts/verify_playground_review.cjs docs` from the repo root.
This release-specific test pins the expected 0.2.3 digests and uses the
`v0.2.2` tag for the genuine stale-Wasm fixture. It is not a runtime dependency.


When a version is publicly released, repeat the check using the public URL
on a fresh load and verify the three fetched digests against that exact tag.
Also install the exact Mooncakes version in a fresh project and replay the
historical example. HTTP 200 for a package page is not proof that its ZIP
exists or that the published package is the same build.

## Toolchain and reproduction

Use official MoonBit toolchain `1.0.0-rc2+ca74ebe6d` and Node.js 22 or newer.
The generator pins and verifies both the TZDB data and tzcode archives.

```sh
python3 scripts/generate_tzdb.py --check
moon test --target all --warn-list '@a'
python3 scripts/build_web_demo.py
node npm/test.mjs
node npm/test_mcp_stdio.mjs
python3 scripts/conformance/run_conformance.py
# Pass an independent zic output directory and extracted IANA version file:
python3 scripts/verify_tzdb_wasm.py --tzdir PATH --version-file PATH --expect-zone-count 598
```
