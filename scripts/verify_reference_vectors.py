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
import tempfile
from pathlib import Path

from replay_gate import ReplayError, parse_rows, same_json_value

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "scripts" / "reference_vectors.json"

NODE_RUNNER = r"""
import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
const [sdkPath, fixturePath] = process.argv.slice(2);
const { createCelEngine } = await import(pathToFileURL(sdkPath).href);
const fixture = JSON.parse(await readFile(fixturePath, 'utf8'));
const cel = await createCelEngine();
const rows = fixture.vectors.map(({expr}) => {
  let program;
  try {
    program = cel.compile(expr);
  } catch (error) {
    const message = String(error?.message ?? error);
    // The SDK also throws for transport or malformed responses; these are not
    // ordinary language rejections and must not satisfy negative fixtures.
    if (!/^(parse|type) error:/.test(message)) throw error;
    return {expr, ok: false, stage: 'compile', value: null, error: message};
  }
  try {
    const result = program.eval();
    return {
      expr,
      ok: result.ok,
      stage: 'eval',
      value: result.ok ? result.value_json : null,
      error: result.ok ? '' : result.error,
    };
  } finally {
    program.free();
  }
});
console.log(JSON.stringify(rows));
"""


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--node", default="node")
    parser.add_argument("--fixture", type=Path, default=FIXTURE)
    args = parser.parse_args()

    try:
        fixture = json.loads(args.fixture.read_text(encoding="utf-8"))
        if not isinstance(fixture, dict) or not isinstance(fixture.get("source"), str):
            raise ReplayError("fixture has no valid source")
        vectors = fixture.get("vectors")
        if not isinstance(vectors, list) or not vectors:
            raise ReplayError("fixture has no vectors")
        expressions = []
        expectations = []
        for vector in vectors:
            if not isinstance(vector, dict) or not isinstance(vector.get("expr"), str) or not vector["expr"]:
                raise ReplayError("fixture contains a row with no expression")
            matching = vector.get("match", True)
            if type(matching) is not bool:
                raise ReplayError(f"{vector['expr']}: fixture match flag is not a boolean")
            expected = vector.get("cel_go" if matching else "moon_cel")
            if not isinstance(expected, dict) or type(expected.get("ok")) is not bool:
                raise ReplayError(f"{vector['expr']}: fixture has no expected outcome")
            if expected["ok"] and "value" not in expected:
                raise ReplayError(f"{vector['expr']}: fixture has no expected value")
            if not expected["ok"] and expected.get("stage") not in {"compile", "eval"}:
                raise ReplayError(f"{vector['expr']}: fixture has no supported rejection stage")
            expressions.append(vector["expr"])
            expectations.append((matching, expected))
        if len(set(expressions)) != len(expressions):
            raise ReplayError("fixture contains duplicate expressions")

        with tempfile.TemporaryDirectory() as tmp:
            probe = Path(tmp) / "reference_vectors.mjs"
            probe.write_text(NODE_RUNNER, encoding="utf-8")
            result = subprocess.run(
                [args.node, str(probe), str(ROOT / "npm" / "index.mjs"), str(args.fixture.resolve())],
                cwd=ROOT,
                capture_output=True,
                text=True,
                encoding="utf-8",
            )
        if result.returncode != 0:
            raise ReplayError("the SDK probe crashed:\n" + result.stderr[-3000:])
        rows = parse_rows(result.stdout, expressions)
    except (OSError, ValueError) as exc:
        print(f"REFERENCE_VECTORS_FAILED: {exc}", file=sys.stderr)
        return 1

    failures: list[str] = []
    divergences = 0
    for (matching, expected), row in zip(expectations, rows):
        expr = row["expr"]
        divergences += not matching
        label = "cel-go" if matching else "recorded moon_cel divergence"
        if expected["ok"] is not row["ok"]:
            failures.append(f"{expr}: expected ok={expected['ok']} from {label}, got {row}")
        elif expected["ok"]:
            if row.get("stage") != "eval" or "value" not in row or not same_json_value(row["value"], expected["value"]):
                failures.append(f"{expr}: expected eval value {expected['value']!r} from {label}, got {row}")
        elif (
            row.get("stage") != expected["stage"]
            or not isinstance(row.get("error"), str)
            or not row["error"].strip()
        ):
            failures.append(f"{expr}: expected {expected['stage']} rejection from {label}, got {row}")

    if failures:
        print(f"REFERENCE_VECTORS_FAILED ({len(failures)} vector(s))", file=sys.stderr)
        for line in failures:
            print(f"  - {line}", file=sys.stderr)
        return 1
    matched = len(expressions) - divergences
    print(
        f"REFERENCE_VECTORS_OK vectors={len(expressions)} matched={matched} "
        f"documented_divergences={divergences} source={fixture['source']}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
