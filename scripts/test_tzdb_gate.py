#!/usr/bin/env python3
"""Negative and positive controls for ``scripts/verify_tzdb_wasm.py``.

The verifier runs the WasmGC getter comparison inside a JavaScript child and
trusts the child's JSON summary.  A child that exits 0 after printing nothing,
printing a broken summary, misreporting the vector count, or claiming a perfect
score while listing failures must never become a PASS.  Each case below pins one
of those shapes against a synthetic TZif tree, so no IANA download is needed.
"""
from __future__ import annotations

import json
import os
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VERIFIER = ROOT / "scripts" / "verify_tzdb_wasm.py"

FAKE_NODE = '''#!/usr/bin/env python3
"""Stand-in for node that only replays the summary shape under test."""
import json
import os
import sys

mode = os.environ["TZDB_GATE_MODE"]
sent = len([line for line in sys.stdin.read().splitlines() if line.strip()])


def summary(checked, passed, failed):
    return {"checked": checked, "passed": passed, "failed": failed}


if mode == "empty":
    sys.exit(0)
if mode == "blank":
    print("   \\n")
    sys.exit(0)
if mode == "badjson":
    print("{not json")
    sys.exit(0)
if mode == "array":
    print(json.dumps([sent, sent, []]))
    sys.exit(0)
if mode == "missing":
    print(json.dumps({"checked": sent, "passed": sent}))
    sys.exit(0)
if mode == "bool":
    print(json.dumps({"checked": sent, "passed": True, "failed": []}))
    sys.exit(0)
if mode == "count":
    print(json.dumps(summary(sent - 1, sent - 1, [])))
    sys.exit(0)
if mode == "zero":
    print(json.dumps(summary(0, 0, [])))
    sys.exit(0)
if mode == "zero_pass":
    print(json.dumps(summary(sent, 0, [])))
    sys.exit(0)
if mode == "listed":
    print(json.dumps(summary(sent, sent, [{"t": "2006-03-20T12:00:00Z", "z": "Test/Zone"}])))
    sys.exit(0)
if mode == "nonzero_exit":
    print(json.dumps(summary(sent, sent, [])))
    sys.exit(3)
if mode == "ok":
    print(json.dumps(summary(sent, sent, [])))
    sys.exit(0)
raise SystemExit("unknown mode " + mode)
'''

# A version-1 TZif with no transitions: enough for ZoneInfo to load and for the
# vector generator to enumerate anchor instants.
MINIMAL_TZIF = (
    b"TZif"
    + b"\x00"
    + b"\x00" * 15
    + struct.pack(">6I", 0, 0, 0, 0, 1, 4)
    + struct.pack(">iBB", 0, 0, 0)
    + b"UTC\x00"
)

NEGATIVE_CASES = (
    "empty",
    "blank",
    "badjson",
    "array",
    "missing",
    "bool",
    "count",
    "zero",
    "zero_pass",
    "listed",
    "nonzero_exit",
)


def build_workdir(base: Path) -> Path:
    work = base / "tzdb-gate"
    (work / "zones" / "Test").mkdir(parents=True)
    (work / "zones" / "Test" / "Zone").write_bytes(MINIMAL_TZIF)
    (work / "version").write_text("2026f\n", encoding="ascii")
    node = work / "fake-node"
    node.write_text(FAKE_NODE, encoding="utf-8")
    node.chmod(0o755)
    return work


def run_verifier(
    work: Path, mode: str, extra: list[str] | None = None
) -> subprocess.CompletedProcess[str]:
    env = dict(os.environ, TZDB_GATE_MODE=mode)
    args = [
        sys.executable,
        str(VERIFIER),
        "--tzdir",
        str(work / "zones"),
        "--version-file",
        str(work / "version"),
        "--node",
        str(work / "fake-node"),
        "--transition-through",
        "2101",
        *(extra or []),
    ]
    return subprocess.run(
        args,
        cwd=ROOT,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )


def main() -> int:
    failures: list[str] = []
    with tempfile.TemporaryDirectory() as tmp:
        work = build_workdir(Path(tmp))

        for mode in NEGATIVE_CASES:
            result = run_verifier(work, mode)
            if result.returncode == 0:
                failures.append(f"{mode}: expected a non-zero exit, got 0")
                print(f"FAIL {mode}: exited 0\n{result.stdout}{result.stderr}")
                continue
            if not result.stderr.strip():
                failures.append(f"{mode}: non-zero exit without a diagnostic")
                print(f"FAIL {mode}: no diagnostic on stderr")
                continue
            print(f"PASS {mode}: exit={result.returncode} stderr={result.stderr.strip().splitlines()[0]}")

        control = run_verifier(work, "ok")
        if control.returncode != 0:
            failures.append(f"ok: positive control failed with {control.returncode}")
            print(f"FAIL ok: {control.returncode}\n{control.stdout}{control.stderr}")
            return 1
        print(f"PASS ok: {control.stdout.strip()}")

        sent = 0
        for token in control.stdout.split():
            if token.startswith("passed="):
                total = token.split("/")[1]
                sent = int(total)
        if sent <= 0:
            failures.append("ok: could not read the vector count from the summary line")
            print(f"FAIL ok: unparsable summary line {control.stdout!r}")
            return 1

        pinned = (
            (["--expect-vector-count", str(sent)], True),
            (["--expect-vector-count", str(sent + 1)], False),
            (["--expect-tzdb-version", "2026f"], True),
            (["--expect-tzdb-version", "2026e"], False),
        )
        for extra, expect_pass in pinned:
            result = run_verifier(work, "ok", extra)
            ok = (result.returncode == 0) == expect_pass
            label = " ".join(extra)
            if not ok:
                failures.append(f"pin {label}: expected {'pass' if expect_pass else 'fail'}")
                print(f"FAIL pin {label}: exit={result.returncode}")
            else:
                print(f"PASS pin {label}: exit={result.returncode}")

    if failures:
        print(f"\nTZDB_GATE_CONTROLS_FAILED ({len(failures)} case(s))")
        for line in failures:
            print(f"  - {line}")
        return 1
    print(
        f"\nTZDB_GATE_CONTROLS_OK negative={len(NEGATIVE_CASES)} "
        f"positive=1 pins=4 vectors={sent}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
