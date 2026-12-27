# Official `google/cel-spec` Conformance Harness

Portable conformance runner and compressed test corpus (`cel.dev/expr` v0.25.1 @ `21ec6f4e52e8d694687ff9ed7408d3eccbb955d7` / `google/cel-spec` v0.26.0) for `XinOrigin/moon_cel`.

## 1-Command Reproduction

From the `moon-cel` repository root:

```bash
python3 scripts/conformance/run_conformance.py
```

Requirements:
- `moon` CLI on `PATH`, `$MOON_HOME/bin`, or `~/.moon/bin`
- `node` (Node.js) on `PATH`
- Python 3.9+ (stdlib only)

The runner decompresses `scripts/conformance/cases.json.gz`, loads `scripts/conformance/proto_schemas.json`, builds a temporary MoonBit JS foreign-library probe (`_conf_probe_tmp/`, automatically removed on exit), runs all runnable conformance vectors through `XinOrigin/moon_cel`, and exits non-zero if implemented suites fall below the regression gate (`2,698`).

Optional flags:
- `--min-pass <N>`: override the regression gate threshold (default: `2698`).
- `--failures-out <path>`: write failure details to JSON.

## Score & Scope Accounting

- **Implemented Suites (`30` suites — Core + Standard Extensions + `proto2`/`proto2_ext`/`proto3`/`enums`/`block_ext`/`type_deductions`):** `2,698 / 2,702` (`99.9%`), with **29 / 30 suites at 100.0%**.
  - **4 documented `big_lossy_double` divergences** (`comparisons` suite): exact IEEE-754 boundary comparisons between `9223372036854775807` (`Int64::max_value`) and `9223372036854775808.0` (`2^63`) where `Int64` converts lossily to `double` before comparison.
- **Unimplemented Extension Suite (`1` suite, `69` cases):**
  - `network_ext` (`0 / 69`): Not Yet Implemented (Kubernetes `net.IP` / `net.CIDR`).

### Corpus Breakdown (`tests/simple/testdata`)

- **32 upstream `.textproto` files** (`cel.dev/expr` v0.25.1 / `google/cel-spec` `21ec6f4e52e8d694687ff9ed7408d3eccbb955d7`, `0` files excluded):
  - **32 parsed files** -> **31 non-empty suites + 1 empty upstream stub (`unknowns.textproto`: `0` cases)** -> **2,771 parsed cases**:
    - **2,771 runnable cases** (`2,702` across 30 implemented suites + `69` `network_ext`)
    - **0 skipped cases**

## Files

- `run_conformance.py`: portable Python + Node.js conformance runner & regression gate (exact IEEE-754 float equality `gd == ed`).
- `cases.json.gz`: gzip-compressed JSON conformance vectors exported and adapted from `google/cel-spec` / `cel.dev/expr` (`tests/simple/testdata/*.textproto`, Copyright The CEL Authors, licensed under Apache-2.0 — see `../../LICENSE` and `../../NOTICE`; `sha256=1e4afc7d8ed1a3a3002cc46b68cf36bcdbebde1f755df498e202feb1ef838d0a`, excluded from `moon package` via `.moonignore`). Also verified at runner stage that `len(results) == len(runnable)` with exact `id` alignment, `typed_result` deduction checks, and expected-error vector accounting (`expected_error_total=254`).
- `proto_schemas.json`: exported `proto2`/`proto3` `TestAllTypes` / `NestedTestAllTypes` / `NestedMessage` / `NestedGroup` / `TestRequired` message, enum, and extension descriptors loaded by `run_conformance.py`.
- `export_cases.go`: Go exporter that converts `testdata/*.textproto` (`SimpleTestFile`) into `cases.json` (which can then be re-compressed with `gzip -9 cases.json`).
