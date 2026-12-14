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

The runner decompresses `scripts/conformance/cases.json.gz`, builds a temporary MoonBit JS foreign-library probe (`_conf_probe_tmp/`, automatically removed on exit), runs all runnable conformance vectors through `XinOrigin/moon_cel`, and exits non-zero if Core + Standard Extension passes fall below the regression gate (`2,049`).

Optional flags:
- `--min-pass <N>`: override the regression gate threshold (default: `2049`).
- `--failures-out <path>`: write Core + Standard Extension failure details to JSON.

## Score & Scope Accounting

- **Core + Standard Extension Suites (25 suites):** `2,049 / 2,053` (`99.8%`), with **24 / 25 suites at 100.0%**.
  - **4 documented `big_lossy_double` divergences** (`comparisons` suite): exact IEEE-754 boundary comparisons between `9223372036854775807` (`Int64::max_value`) and `9223372036854775808.0` (`2^63`) where `Int64` converts lossily to `double` before comparison.
- **Optional / Unimplemented Extension Suites (94 cases total):**
  - `network_ext` (`0 / 69`): Out of Scope / Not Implemented (Kubernetes `net.IP` / `net.CIDR`).
  - `block_ext` (`0 / 25`): Not Implemented (compiled-plan `cel.block` / `cel.index` / `cel.iterVar`).

### Corpus Breakdown (`tests/simple/testdata`)

- **32 upstream `.textproto` files** (`cel.dev/expr` v0.25.1, `0` files excluded):
  - **32 parsed files** -> **27 non-empty suites + 1 empty upstream stub (`unknowns.textproto`: `0` cases)** -> **2,771 parsed cases**:
    - **2,147 runnable cases** (`2,053` Core + Standard Extension across 25 suites + `69` `network_ext` + `25` `block_ext`)
    - **624 skipped cases** (`579` protobuf `TestAllTypes`/descriptor/`Any`/`type_env` + `45` `type_deductions` `result_matcher`)

## Files

- `run_conformance.py`: portable Python + Node.js conformance runner & regression gate.
- `cases.json.gz`: gzip-compressed JSON conformance vectors exported and adapted from `google/cel-spec` / `cel.dev/expr` (`tests/simple/testdata/*.textproto`, Copyright The CEL Authors, licensed under Apache-2.0 — see `../../LICENSE` and `../../NOTICE`; `sha256=59bb2951dcd9ed44aa0ad2c87ee6f65466078693b90d4175bed99ce63d1db94d`, excluded from `moon package` via `.moonignore`). Also verified at runner stage that `len(results) == len(runnable)` with exact `id` alignment and expected-error vector accounting (`expected_error_total=230`).
- `export_cases.go`: Go exporter that converts `testdata/*.textproto` (`SimpleTestFile`) into `cases.json` (which can then be re-compressed with `gzip -9 cases.json`).
