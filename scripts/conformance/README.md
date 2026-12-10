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

The runner decompresses `scripts/conformance/cases.json.gz`, builds a temporary MoonBit JS foreign-library probe (`_conf_probe_tmp/`, automatically removed on exit), runs all runnable conformance vectors through `XinOrigin/moon_cel`, and exits non-zero if Core + Standard Extension passes fall below the regression gate (`1,771`).

Optional flags:
- `--min-pass <N>`: override the regression gate threshold (default: `1771`).
- `--failures-out <path>`: write Core + Standard Extension failure details to JSON.

## Score & Scope Accounting

- **Core + Standard Extension Suites (22 suites):** `1,771 / 1,775` (`99.8%`), with **21 / 22 suites at 100.0%**.
  - **4 documented `big_lossy_double` divergences** (`comparisons` suite): exact IEEE-754 boundary comparisons between `9223372036854775807` (`Int64::max_value`) and `9223372036854775808.0` (`2^63`) where `Int64` converts lossily to `double` before comparison.
- **Optional K8s `network_ext` Suite (1 suite, 69 cases):** **Out of Scope / Not Implemented** (`net.IP` / `net.CIDR` Kubernetes extension). Undeclared-function errors (`ip`, `cidr`, `isIP`) are **never** counted as passes.

### Corpus Breakdown (`tests/simple/testdata`)

- **32 upstream `.textproto` files** (`cel.dev/expr` v0.25.1):
  - **24 parsed files** -> **1,963 parsed cases**:
    - **1,844 runnable cases** (`1,775` Core + Standard Extension across 22 suites + `69` Optional K8s `network_ext`)
    - **119 skipped cases** (proto-reflection / `container` / non-`Timestamp`/`Duration` proto message types)
  - **8 excluded proto-descriptor files** -> **808 cases excluded by `export_cases.go`** (`block_ext`, `dynamic`, `enums`, `parse`, `proto2`, `proto2_ext`, `proto3`, `type_deduction`) due to unregistered `TestAllTypes` `google.protobuf.Any` descriptors in `prototext.Unmarshal`.

## Files

- `run_conformance.py`: portable Python + Node.js conformance runner & regression gate.
- `cases.json.gz`: gzip-compressed JSON conformance vectors exported and adapted from `google/cel-spec` / `cel.dev/expr` (`tests/simple/testdata/*.textproto`, Copyright The CEL Authors, licensed under Apache-2.0 — see `../../LICENSE` and `../../NOTICE`; `sha256=c5d56e6219acfb6d066d20eaabeb1814e979e5a9e0f5aa5fa14cd773d7fccadf`, excluded from `moon package` via `.moonignore`). Also verified at runner stage that `len(results) == len(runnable)` with exact `id` alignment and expected-error vector accounting (`expected_error_total`).
- `export_cases.go`: Go exporter that converts `testdata/*.textproto` (`SimpleTestFile`) into `cases.json` (which can then be re-compressed with `gzip -9 cases.json`).
