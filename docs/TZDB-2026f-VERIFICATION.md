# Historical timezone verification (`v0.2.3` TZDB 2026f baseline & `v0.2.6` verification)

This report documents the **IANA TZDB 2026f** historical timezone implementation originally shipped in **`v0.2.3`** ([PR #6](https://github.com/XinOrigin/moon-cel/pull/6)) and continuously re-verified through **`v0.2.6`** (where `184/184` four-target tests, `2,119/2,123` `cel-spec v0.26.0` conformance across all 27 implemented suites incl. `block_ext 25/25` and `type_deductions 45/45`, `98/98` Go `regexp` RE2 checks, `13` WasmGC SDK vectors, `6` Pages WasmGC/Wasm/JS vectors, and the `123,927`-vector 598-zone Linux CI `TZif` matrix continue to pass).
Below, the **historical `v0.2.3` baseline** refers to the pinned Linux build captured in PR #6
([three-platform CI run](https://github.com/XinOrigin/moon-cel/actions/runs/48958452057)), while current **`v0.2.6`** artifact checks run live against freshly built binaries via `scripts/verify_pages_assets.py` and CI rebuild gates. The product does not use the host timezone database at runtime.
Generated data comes from the
IANA TZDB 2026f POSIX main dataset with backward links. Named-zone results
follow that standard POSIX snapshot's data rather than the optional IANA
`backzone` dataset or Joda's `backzone` historical overrides. Future legal
changes require regenerating the TZDB snapshot.
For example, in the POSIX main dataset Amsterdam follows Brussels in 1900,
so `timestamp('1900-01-01T12:00:00Z').getMinutes('Europe/Amsterdam')`
returns `0`; the Joda timezone data retains a local offset of +00:19:32
for Amsterdam at that instant, giving `19`.

## Evidence status

Historical baseline captures (`v0.2.3`) and the current `v0.2.6` build have distinct artifact measurements:

- **Historical `v0.2.3` Linux baseline** (`1,001,420 / 1,170,680 / 3,947,504` bytes; pre-RE2 Unicode 17.0.0 tables). Source of the first 598-zone `123,927/123,927` Ubuntu `TZif` CI verification run. (Earlier candidate builds used `998,127 / 1,165,793 / 3,929,747` for an extended-rule 233,001 matrix and Chromium checks.)
- **Current `v0.2.6` build** (after adding full RE2 Unicode 17.0.0 tables in `v0.2.4`, `cel.block` & HM `RichType` inference in `v0.2.6`; pinned Linux `moonc v1.0.0-rc2+ca74ebe6d`: `1,182,941 / 1,509,940 / 4,461,137` bytes for WasmGC, Wasm 1.0, and JS, verified byte-identically by CI rebuild diff gate). Source of the current `184/184` four-target test counts, `2,119/2,123` CEL conformance gate, and SDK/package/Pages gates.

Each claim below says which build it was measured on. No browser, registry or Pages result
is asserted for the current binary: that replay is **NOT_RUN** here.

## Reproducible rejection cases

| CEL expression | Published 0.2.2 WasmGC | Current branch build |
| --- | ---: | ---: |
| `timestamp('2006-03-20T12:00:00Z').getHours('America/New_York')` | 8 | 7 |
| `timestamp('1991-07-01T12:00:00Z').getHours('Asia/Shanghai')` | 20 | 21 |
| `timestamp('2021-07-01T12:00:00Z').getHours('America/Mexico_City')` | 6 | 7 |
| `timestamp('1970-01-01T00:44:00Z').getSeconds('Africa/Monrovia')` | 0 | 30 |

All four rows were checked separately through the packed SDK for this build. The CI
smoke test uses a different 13-vector set; only the New York row above is in that set.

- Four targets (Native, JS, Wasm 1.0, WasmGC): **184/184 each** (`736` runs) in **`v0.2.6`** (up from `183/183` in `v0.2.5`, `182/182` in `v0.2.3`, and `176/176` in the earlier `93deb94` Ubuntu job).
- CEL conformance gate: **`2,119 / 2,123` (`99.8%`)** across all 27 implemented suites (`26/27` at `100.0%`, incl. `timestamps 94/94`, `block_ext 25/25`, `type_deductions 45/45`). The 4 documented `big_lossy_double` divergences and skipped protobuf/unimplemented `network_ext` cases are not counted as passing results.
- The independent Python TZif oracle uses the actual WasmGC engine and all ten timestamp
  getters. Two matrices exist and are not interchangeable:
  - **standard, unextended TZif export** — **123,927/123,927**, measured on the current
    branch build for all 598 names in the [Ubuntu job](https://github.com/XinOrigin/moon-cel/actions/runs/48958452057/job/150581845045) only.
  - **extended-rule export (transitions through year 9999)** — **233,001/233,001**, measured
    only on the **legacy** candidate build (0.2.2: 77,036/233,001); it was not re-run against
    the current bytes. Only this extended matrix counts as legacy evidence.
  Historical vectors are not added to the upstream CEL conformance denominator.
  `scripts/verify_package.py` checks that the archived `chrono/tzdb_generated.mbt` matches
  the file in the same checkout byte for byte.
- `build_web_demo.py` replays 13 timezone vectors in JS, Wasm 1.0 and WasmGC under
  Node, not in a browser. The source SDK tests run those vectors through both the Node and
  Edge entries. The CI tarball smoke test unpacks the real `npm pack` output, imports it by
  package name, and runs the same 13 vectors through both the packaged **Node** and **Edge**
  entries, asserting the fixture's expected values and its expected error kind; it also
  compares the packaged Wasm and licence files with the checkout byte for byte. The two Wasm formats
  have zero host imports. Historical `v0.2.3` TZDB-only artifact sizes were 1,001,420 bytes (WasmGC), 1,170,680 bytes (Wasm 1.0), and 3,947,504 bytes (JS); the `v0.2.6` pinned Linux `moonc v1.0.0-rc2+ca74ebe6d` build produces 1,182,941 bytes (WasmGC, also in npm), 1,509,940 bytes (Wasm 1.0), and 4,461,137 bytes (JS) (`0` host imports, rebuilt identically by Linux CI so `git diff --exit-code` verifies zero drift). See *Artifact provenance*.
- Publication is separate from the PR checks: this run did not verify a deployed Pages
  instance, a public Mooncakes install or the competition application.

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

Headless Chromium was run on the **legacy** candidate build: all three selected engines
returned the expected list, and the bytes served over HTTP matched that build's digests.
Supplying the genuine v0.2.2 WasmGC at the candidate URL was rejected before execution;
choosing verified JavaScript explicitly still worked. Supplying a mismatched JavaScript
bundle that claimed the right version was also rejected, while verified WasmGC still
worked.

**NOT_RUN for the current branch build:** the CI Pages check is not a browser replay.
`scripts/verify_pages_assets.py` checks the SRI digests in `docs/index.html` against the
checked-in files and uses Node to run four WasmGC controls: New York (7, 8) and Shanghai
(20, 20) on March 20 in 2006 and 2007. These are not the four rejection cases above or
the five-value browser example. This check does not exercise the dropdown, the tamper
path or a real page load.

The optional browser regression is `scripts/verify_playground_review.cjs`. With Playwright
available to Node and its Chromium installed, run
`node scripts/verify_playground_review.cjs docs` from the repo root. It derives the expected
digests from the files in `docs/` at run time; the only pinned digest is the genuine `v0.2.2`
stale-Wasm fixture. It is not a runtime dependency.

## Artifact provenance

The three distribution artifacts are byte-identical to a rebuild by the pinned Linux
toolchain, not to a local macOS build:

- Workflow run 48954328889 (commit `98f3e57`, branch `review/v0.2.3-history-tz`) ran
  `python scripts/build_web_demo.py` on the Ubuntu runner after the partial-evaluation
  residual fix and uploaded exactly five files plus their SHA-256 list (artifact
  `review-artifacts-9cc48f62c9d23efe459be1efa48c390e4c95e60f`, one-day retention). No logs,
  workspace, configuration, cache or credentials were uploaded, and the temporary upload
  step existed only for that single run.
- The downloaded files were re-hashed locally before being committed: `docs/index.html`
  `ce35143d…af0d78d9e`, `docs/moon_cel_web.js` `93178acd…8eceffa5`,
  `docs/moon_cel_arena_gc.wasm` and `npm/moon_cel_gc.wasm` (identical) `07cf31ff…b56ee8e`,
  `docs/moon_cel_arena_wasm.wasm` `d3b9a230…47445a18`.
- `docs/index.html` carries the SRI digests of all three files, and the rebuilt WasmGC binary
  still has zero host imports; `scripts/verify_pages_assets.py` and `node npm/test.mjs`
  re-check both against the committed bytes.

The strict `git diff --stat --exit-code` rebuild check stays in place and was not relaxed
with `continue-on-error`; with the Linux bytes committed it compares identical files. The
capture step itself is gone from the workflow, so the branch is reproduced by re-running
`python scripts/build_web_demo.py` with the pinned toolchain.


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
python3 scripts/test_release_gates.py
python3 scripts/conformance/test_conformance_gate.py
# Pass an independent zic output directory and extracted IANA version file:
python3 scripts/verify_tzdb_wasm.py --tzdir PATH --version-file PATH --expect-zone-count 598
```
