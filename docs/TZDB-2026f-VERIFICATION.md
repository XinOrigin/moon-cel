# Historical timezone verification (`v0.2.3` TZDB 2026f baseline & `v0.2.5` re-verification)

This report documents the **IANA TZDB 2026f** historical timezone implementation originally shipped in **`v0.2.3`** ([PR #6](https://github.com/XinOrigin/moon-cel/pull/6)) and continuously re-verified through **`v0.2.5`** (where `183/183` four-target tests, `2,049/2,053` `cel-spec v0.26.0` conformance across all 25 suites, `98/98` Go `regexp` RE2 checks, `13` WasmGC SDK vectors, `6` Pages WasmGC/Wasm/JS vectors, and the `123,927`-vector 598-zone Linux CI `TZif` matrix continue to pass).
“Current branch build” below refers to the pre-doc-sync Linux build at [`847d08c`](https://github.com/XinOrigin/moon-cel/tree/847d08cb8c9c9a02b1d82635bdea47d7953e229e)
and its [three-platform CI run](https://github.com/XinOrigin/moon-cel/actions/runs/48958452057) (re-verified byte-identically on subsequent commits). The product does not use the host timezone database at runtime.
Generated data comes from the
IANA TZDB 2026f POSIX main dataset with backward links. Named-zone results
follow that snapshot's data, not a claim of complete civil-time history before
1970 or a prediction of future legal changes. It does not use the optional IANA
`backzone` dataset or claim full equivalence to Joda's historical offsets.
For example, in the POSIX main dataset Amsterdam follows Brussels in 1900,
so `timestamp('1900-01-01T12:00:00Z').getMinutes('Europe/Amsterdam')`
returns `0`; the Joda timezone data retains a local offset of +00:19:32
for Amsterdam at that instant, giving `19`.

## Evidence status

The legacy ZIP and the current PR build have separate artifact measurements.

- **Legacy candidate build** (the earlier handoff ZIP; artifacts 998,127 / 1,165,793 /
  3,929,747 bytes). Source of the **extended-rule** TZif matrix (233,001) and of the
  headless-Chromium observations only; the standard 123,927 matrix belongs to the current
  artifacts.
- **Current branch build** (artifacts committed on this branch; 1,001,420 / 1,170,680 /
  3,947,504 bytes). Built by the pinned Ubuntu toolchain through GitHub Actions and captured
  from workflow run 48954328889 after the partial-evaluation residual fix; it replaces the
  earlier static 999,909 / 1,168,697 / 3,940,778 bytes (and, before that, the macOS-built
  995,960 / 1,166,283 / 3,914,774). Source of the four-target test counts, the CEL conformance
  gate and the SDK, package and Pages gates.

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

- Four targets (Native, JS, Wasm 1.0, WasmGC): **182/182 each** on Ubuntu, macOS and
  Windows at `847d08c`. The earlier **176/176** result belongs to the
  [`93deb94` Ubuntu job](https://github.com/XinOrigin/moon-cel/actions/runs/48934793037/job/150505389104),
  not this build.
- CEL conformance gate: unchanged 1,771/1,775 in the scored Core + Standard
  Extension subset; timestamp suite 94/94. The four existing numeric divergences
  and corpus exclusions are not counted as passing results.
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
  have zero host imports. Raw file sizes of the current branch build: WasmGC (also shipped in
  npm) 1,001,420 bytes; Wasm 1.0 1,170,680 bytes; JS 3,947,504 bytes. WasmGC is larger than
  the v0.2.2 baseline (484,793 bytes) and below the regression ceiling of 1,100,000 bytes
  (not the old 500,000-byte ceiling). These are the bytes produced by the pinned Linux
  toolchain, so the rebuild-and-diff step compares identical files; see *Artifact
  provenance*.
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
