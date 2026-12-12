#!/usr/bin/env python3
"""Compare actual moon-cel WasmGC getter results with Python's TZif reader.

Use an isolated zic output built from the same pinned IANA data release/profile
as moon-cel. Pass the release version file from the extracted IANA source.
No ambient system zones and no production generator code are used as oracle.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timedelta, timezone
from collections.abc import Iterator
from io import BytesIO
import json
from pathlib import Path
import struct
import subprocess
import sys
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[1]
EPOCH = datetime(1970, 1, 1, tzinfo=timezone.utc)
EARLIEST = -62104060800  # 0002-01-01T00:00:00Z, allows negative offsets
LATEST = 253370764800  # 9999-01-01T00:00:00Z, allows positive offsets
ANCHOR_YEARS = (1, 1800, 1850, 1900, 1945, 1970, 2006, 2007, 2025, 2038, 2100, 2400, 9998, 9999)

WASM_RUNNER = r"""
import { readFile } from 'node:fs/promises';
import { createInterface } from 'node:readline';
import { createCelEngine } from './npm/index.mjs';
const [wasm] = process.argv.slice(1);
const cel = await createCelEngine(await readFile(wasm));
if (cel.importsCount !== 0) throw new Error('Wasm has host imports');
const expr = "cel.bind(x, timestamp(t), [x.getFullYear(z), x.getMonth(z), "
  + "x.getDate(z), x.getDayOfMonth(z), x.getDayOfYear(z), x.getDayOfWeek(z), "
  + "x.getHours(z), x.getMinutes(z), x.getSeconds(z), x.getMilliseconds(z)])";
const pr = cel.compile(expr);
const lines = createInterface({input: process.stdin, crlfDelay: Infinity});
let passed = 0;
let checked = 0;
const failed = [];
for await (const line of lines) {
  if (!line) continue;
  const [t, z, expected] = JSON.parse(line);
  checked++;
  const actual = pr.eval({t, z});
  const ok = expected === null
    ? actual.ok === false && /timezone/i.test(actual.error ?? '')
    : actual.ok === true && JSON.stringify(actual.value_json) === JSON.stringify(expected);
  if (ok) {
    passed++;
  } else if (failed.length < 15) {
    failed.push({t, z, expected, actual: actual.ok ? actual.value_json : actual.error});
  }
}
pr.free();
console.log(JSON.stringify({checked, passed, failed}));
process.exitCode = checked > 0 && passed === checked ? 0 : 1;
"""


def transition_times(raw: bytes) -> tuple[int, ...]:
    """Read only the transition instants used for test cases, not their offsets."""
    def header(at: int) -> tuple[bytes, tuple[int, ...]]:
        if raw[at:at + 4] != b"TZif":
            raise ValueError("bad TZif magic")
        return raw[at + 4:at + 5], struct.unpack_from(">6I", raw, at + 20)

    version, (utc_count, std_count, leap_count, time_count, type_count, chars) = header(0)
    start, width = 44, 4
    if version in (b"2", b"3", b"4"):
        at = 44 + 5 * time_count + 6 * type_count + chars + 8 * leap_count + utc_count + std_count
        _, (_, _, _, time_count, _, _) = header(at)
        start, width = at + 44, 8
    return struct.unpack_from(f">{time_count}{'q' if width == 8 else 'i'}", raw, start)


def expected_at(utc: datetime, zone: ZoneInfo) -> list[int]:
    local = utc.astimezone(zone)
    return [
        local.year, local.month - 1, local.day, local.day - 1,
        local.timetuple().tm_yday - 1, (local.weekday() + 1) % 7,
        local.hour, local.minute, local.second, local.microsecond // 1000,
    ]


def vectors_for_zone(
    zone_name: str, raw: bytes, transition_limit: int
) -> Iterator[tuple[str, str, list[int]]]:
    zone = ZoneInfo.from_file(BytesIO(raw), key=zone_name)
    instants = {
        int((datetime(year, month, 15, 12, tzinfo=timezone.utc) - EPOCH).total_seconds())
        for year in ANCHOR_YEARS for month in (1, 4, 7, 10)
    }
    # Cover proleptic Gregorian 400-year block seams in addition to real transitions.
    instants.update(
        int((datetime(year, 1, 1, tzinfo=timezone.utc) - EPOCH).total_seconds()) + delta
        for year in (2100, 2500, 9700) for delta in (-1, 0, 1)
    )
    instants.update(
        t + delta for t in transition_times(raw) for delta in (-1, 0, 1)
        if EARLIEST <= t + delta < transition_limit
    )
    for unix in sorted(instants):
        utc = EPOCH + timedelta(seconds=unix, milliseconds=125)
        yield utc.isoformat().replace("+00:00", "Z"), zone_name, expected_at(utc, zone)


def read_zonefiles(path: Path, names: list[str] | None) -> dict[str, bytes]:
    files: dict[str, bytes] = {}
    for p in sorted(path.rglob("*")):
        name = p.relative_to(path).as_posix()
        if not p.is_file() or name in {"localtime", "posixrules"} or name.startswith(("posix/", "right/")):
            continue
        if names and name not in names:
            continue
        raw = p.read_bytes()
        if raw.startswith(b"TZif"):
            files[name] = raw
    if not files or (names and set(names) != set(files)):
        raise ValueError(f"Missing requested TZif files under {path}: {set(names or ()) - set(files)}")
    return files


class GateError(Exception):
    """The child summary cannot be trusted as evidence."""


def _int_field(summary: dict, name: str) -> int:
    value = summary.get(name)
    # bool subclasses int; a folded `true` is not a count.
    if type(value) is not int:
        raise GateError(
            f"summary field {name!r} must be an integer, got {type(value).__name__}: {value!r}"
        )
    return value


def parse_summary(output: str, sent: int) -> dict:
    """Accept a summary only when every count and detail agrees with what was sent."""
    if not output.strip():
        raise GateError("subprocess exited without printing a summary")
    try:
        summary = json.loads(output)
    except json.JSONDecodeError as exc:
        raise GateError(f"subprocess summary is not valid JSON: {exc}") from exc
    if not isinstance(summary, dict):
        raise GateError(
            f"subprocess summary must be a JSON object, got {type(summary).__name__}"
        )
    checked = _int_field(summary, "checked")
    passed = _int_field(summary, "passed")
    failed = summary.get("failed")
    if not isinstance(failed, list):
        raise GateError(
            f"summary field 'failed' must be a list, got {type(failed).__name__}"
        )
    if sent <= 0:
        raise GateError("no vectors were sent to the subprocess")
    if checked != sent:
        raise GateError(f"subprocess consumed {checked} of {sent} vectors")
    if not 0 <= passed <= checked:
        raise GateError(f"passed={passed} is outside [0, {checked}]")
    if len(failed) > 15:
        raise GateError(
            f"summary lists {len(failed)} failures; the runner caps the list at 15"
        )
    if passed == checked and failed:
        raise GateError(
            f"summary claims {passed}/{checked} passed but also lists {len(failed)} failures"
        )
    return summary


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tzdir", type=Path, required=True, help="isolated zic output, not system zoneinfo")
    parser.add_argument("--version-file", type=Path, required=True, help="version file from pinned IANA release")
    parser.add_argument("--wasm", type=Path, default=ROOT / "npm" / "moon_cel_gc.wasm")
    parser.add_argument("--zone", action="append", help="sample specific zone(s); default checks all files")
    parser.add_argument("--node", default="node")
    parser.add_argument("--expect-zone-count", type=int,
                        help="fail unless the TZif tree contains this many zone files")
    parser.add_argument("--transition-through", type=int, default=2101,
                        help="edge probes through this UTC year; anchors always include years 1, 2400, 9999")
    parser.add_argument("--expect-tzdb-version",
                        help="fail unless the pinned release version file reads exactly this")
    parser.add_argument("--expect-vector-count", type=int,
                        help="fail unless exactly this many vectors were sent")
    args = parser.parse_args()
    if not 1800 <= args.transition_through <= 9998:
        parser.error("--transition-through must be in [1800, 9998]")
    cutoff = min(LATEST, int((datetime(args.transition_through + 1, 1, 1, tzinfo=timezone.utc)
                             - EPOCH).total_seconds()))
    version = args.version_file.read_text(encoding="ascii").strip()
    if args.expect_tzdb_version is not None and version != args.expect_tzdb_version:
        print(
            f"TZDB_WASM_ORACLE_FAILED: release {version!r} is not "
            f"{args.expect_tzdb_version!r}",
            file=sys.stderr,
        )
        return 1
    files = read_zonefiles(args.tzdir, args.zone)
    if args.expect_zone_count is not None and len(files) != args.expect_zone_count:
        parser.error(f"found {len(files)} zones, expected {args.expect_zone_count}")
    sent = 0
    with subprocess.Popen(
        [args.node, "--input-type=module", "-e", WASM_RUNNER, str(args.wasm.resolve())],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd=ROOT,
        encoding="utf-8",
    ) as proc:
        assert proc.stdin is not None and proc.stdout is not None
        try:
            for name, raw in files.items():
                for vector in vectors_for_zone(name, raw, cutoff):
                    proc.stdin.write(json.dumps(vector, separators=(",", ":")) + "\n")
                    sent += 1
            proc.stdin.write('["2006-03-20T12:00:00Z","Not/A_Zone",null]\n')
            sent += 1
            proc.stdin.close()
        except BrokenPipeError:
            # Node already printed the underlying error to inherited stderr.
            return proc.wait() or 1
        if args.expect_vector_count is not None and sent != args.expect_vector_count:
            proc.kill()
            proc.wait()
            print(
                f"TZDB_WASM_ORACLE_FAILED: sent {sent} vectors, "
                f"expected {args.expect_vector_count}",
                file=sys.stderr,
            )
            return 1
        output = proc.stdout.read()
        proc.wait()
    rc = proc.returncode
    try:
        summary = parse_summary(output, sent)
    except GateError as exc:
        print(f"TZDB_WASM_ORACLE_INVALID: {exc}", file=sys.stderr)
        return 1
    print(f"TZDB_WASM_ORACLE release={version} zones={len(files)} "
          f"transition_through={args.transition_through} "
          f"passed={summary['passed']}/{summary['checked']}")
    for row in summary["failed"]:
        print(json.dumps(row, ensure_ascii=False))
    if rc != 0:
        print(f"TZDB_WASM_ORACLE_FAILED: subprocess exited {rc}", file=sys.stderr)
        return 1
    if summary["failed"]:
        print(
            f"TZDB_WASM_ORACLE_FAILED: {len(summary['failed'])} vectors mismatched",
            file=sys.stderr,
        )
        return 1
    if summary["passed"] != summary["checked"]:
        print(
            f"TZDB_WASM_ORACLE_FAILED: {summary['passed']}/{summary['checked']} "
            f"vectors passed",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
