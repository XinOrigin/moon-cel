# Historical timezone verification: 0.2.3 candidate

This documents the 0.2.3 candidate on branch `review/v0.2.3-history-tz` (draft PR #6); it is
not a published release. The host time
database is not used by the product at runtime. Generated data comes from the
IANA TZDB 2026f POSIX main dataset with backward links. Named-zone results
follow that snapshot's data, not a claim of complete civil-time history before
1970 or a prediction of future legal changes. It does not use the optional IANA
`backzone` dataset or claim full equivalence to Joda's historical offsets.
For example, in the POSIX main dataset Amsterdam follows Brussels in 1900,
so `timestamp('1900-01-01T12:00:00Z').getMinutes('Europe/Amsterdam')`
returns `0`; the Joda timezone data retains a local offset of +00:19:32
for Amsterdam at that instant, giving `19`.

## Evidence status

Two builds are referenced below and they must not be conflated.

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

All four rows were re-run against the current branch build through the packed SDK.

- Four targets: 176/176 each (Native, JS, Wasm 1.0, WasmGC), on the CI Linux runner and
  locally on the current branch build.
- CEL conformance gate: unchanged 1,771/1,775 in the scored Core + Standard
  Extension subset; timestamp suite 94/94. The four existing numeric divergences
  and corpus exclusions are not counted as passing results.
- The independent Python TZif oracle uses the actual WasmGC engine and all ten timestamp
  getters. Two matrices exist and are not interchangeable:
  - **standard, unextended TZif export** — **123,927/123,927**, measured on the current
    branch build by the Ubuntu job 150500232336 (part of the three-OS CI on this branch).
  - **extended-rule export (transitions through year 9999)** — **233,001/233,001**, measured
    only on the **legacy** candidate build (0.2.2: 77,036/233,001); it was not re-run against
    the current bytes. Only this extended matrix counts as legacy evidence.
  Historical vectors are not added to the upstream CEL conformance denominator, and the
  generated table `chrono/tzdb_generated.mbt` is byte-identical across the builds (enforced by
  `scripts/verify_package.py`).
- The browser build replays 13 timezone vectors in JS, Wasm 1.0, and WasmGC
  (`build_web_demo.py`). In the source-version SDK tests those 13 vectors run through **both**
  the Node entry and the Edge entry; the packed-tarball consumer test runs the vectors on the
  **Node** entry only, so it is not evidence for the packaged Edge entry. The two Wasm formats
  have zero host imports. Raw file sizes of the current branch build: WasmGC (also shipped in
  npm) 1,001,420 bytes; Wasm 1.0 1,170,680 bytes; JS 3,947,504 bytes. WasmGC is larger than
  the v0.2.2 baseline (484,793 bytes) and below the regression ceiling of 1,100,000 bytes
  (not the old 500,000-byte ceiling). These are the bytes produced by the pinned Linux
  toolchain, so the rebuild-and-diff step compares identical files; see *Artifact
  provenance*.
- Pending before publication: an online GitHub Pages and Mooncakes installation, and edits
  to the entrant's own original application. The branch is pushed and draft PR #6 is open;
  the historical timezone suites pass on Linux, macOS and Windows (timestamps are in the PR
  check list). The earlier Ubuntu failure was the post-rebuild artifact diff only, which the
  provenance section below resolves by committing the Linux-built bytes.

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

**NOT_RUN for the current branch build:** no browser was launched against the artifacts
committed here. `scripts/verify_pages_assets.py` executes the same historical vectors in the
Node host against `docs/moon_cel_arena_gc.wasm` and checks that the SRI digests in
`docs/index.html` match the published files; it does not exercise the dropdown, the tamper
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
