#!/usr/bin/env python3
"""Replay the recorded cel-go reference vectors against the built WasmGC SDK.

``scripts/reference_vectors.json`` was produced by ``scripts/reference_oracle.go`` against
cel-go v0.33.4. Re-running cel-go needs Go and network access, so CI replays the recorded
expectations instead: it still catches any change in value, error acceptance, or a
documented divergence that quietly changes shape.

Rows with ``"match": false`` are documented divergences: they must keep producing the
recorded ``moon_cel`` behaviour, so a divergence cannot silently drift into a new one.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "scripts" / "reference_vectors.json"

NODE_RUNNER = r"""
import { readFile } from 'node:fs/promises';
const [sdkPath, fixturePath] = process.argv.slice(2);
const { createCelEngine } = await import(sdkPath);
const fixture = JSON.parse(await readFile(fixturePath, 'utf8'));
const cel = await createCelEngine();
const rows = fixture.vectors.map((vector) => {
  const result = cel.evalPlayground(vector.expr);
  return {
    expr: vector.expr,
    ok: result.ok,
    value: result.ok ? result.value_json : null,
    error: result.ok ? '' : result.error,
  };
});
console.log(JSON.stringify(rows));
"""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--node", default="node")
    parser.add_argument("--fixture", type=Path, default=FIXTURE)
    args = parser.parse_args()

    fixture = json.loads(args.fixture.read_text(encoding="utf-8"))
    probe = ROOT / "_build" / "_reference_vectors.mjs"
    probe.parent.mkdir(parents=True, exist_ok=True)
    probe.write_text(NODE_RUNNER, encoding="utf-8")
    try:
        result = subprocess.run(
            [args.node, str(probe), str(ROOT / "npm" / "index.mjs"), str(args.fixture)],
            cwd=ROOT,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
    finally:
        probe.unlink(missing_ok=True)
    if result.returncode != 0:
        print("REFERENCE_VECTORS_FAILED: the SDK probe crashed", file=sys.stderr)
        print(result.stderr[-3000:], file=sys.stderr)
        return 1

    rows = json.loads(result.stdout.strip().splitlines()[-1])
    failures: list[str] = []
    divergences = 0
    for vector, row in zip(fixture["vectors"], rows):
        expr = vector["expr"]
        if vector.get("match", True):
            expected = vector["cel_go"]
            if expected["ok"] != row["ok"]:
                failures.append(
                    f"{expr}: expected ok={expected['ok']} from cel-go, got ok={row['ok']} "
                    f"({row['error']})"
                )
                continue
            if expected["ok"] and expected.get("value") != row["value"]:
                failures.append(
                    f"{expr}: expected {expected.get('value')!r} from cel-go, got {row['value']!r}"
                )
        else:
            divergences += 1
            pinned = vector["moon_cel"]
            if pinned["ok"] != row["ok"] or (
                pinned["ok"] and pinned.get("value") != row["value"]
            ):
                failures.append(
                    f"{expr}: documented divergence drifted, expected {pinned!r}, got "
                    f"ok={row['ok']} value={row['value']!r}"
                )

    if failures:
        print(f"REFERENCE_VECTORS_FAILED ({len(failures)} vector(s))", file=sys.stderr)
        for line in failures:
            print(f"  - {line}", file=sys.stderr)
        return 1
    matched = len(fixture["vectors"]) - divergences
    print(
        f"REFERENCE_VECTORS_OK vectors={len(fixture['vectors'])} matched={matched} "
        f"documented_divergences={divergences} source={fixture['source']}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
