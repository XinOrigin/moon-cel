#!/usr/bin/env python3
"""Verify the GitHub Pages assets without a browser and without trusting the page label.

A stale page can be internally consistent: old HTML plus old Wasm still hashes to the SRI
it declares. So this gate pins three independent things:

* every published asset is tracked by git (an untracked file never reaches Pages);
* the SRI digests embedded in ``docs/index.html`` equal the digests of the files beside it,
  so a partially updated publish is rejected;
* the WasmGC build actually answers the historical timezone vectors and the four pinned
  values (New York 2006 vs 2007), executed through the Node host instead of the browser.

The browser-only behaviour (dropdown backend, tamper rejection) stays in
``scripts/verify_playground_review.cjs`` and is reported as NOT_RUN here.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

from replay_gate import ReplayError, parse_rows

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / "docs"

ASSETS = ("moon_cel_web.js", "moon_cel_arena_gc.wasm", "moon_cel_arena_wasm.wasm")
SRI_PATTERNS = {
    "moon_cel_web.js": r'<script[^>]+src="moon_cel_web\.js"[^>]+integrity="sha256-([A-Za-z0-9+/=]+)"',
    "moon_cel_arena_gc.wasm": r"wasmGcIntegrity\s*=\s*'sha256-([A-Za-z0-9+/=]+)'",
    "moon_cel_arena_wasm.wasm": r"wasm1Integrity\s*=\s*'sha256-([A-Za-z0-9+/=]+)'",
}

# The pinned historical contract: 2006 New York used EST (-5), 2007 used the modern DST
# rules. Shanghai stayed on UTC+8 in both years, so it acts as the unchanged control.
EXPECTED_VECTORS = (
    ("timestamp('2006-03-20T12:00:00Z').getHours('America/New_York')", 7),
    ("timestamp('2007-03-20T12:00:00Z').getHours('America/New_York')", 8),
    ("timestamp('2006-03-20T12:00:00Z').getHours('Asia/Shanghai')", 20),
    ("timestamp('2007-03-20T12:00:00Z').getHours('Asia/Shanghai')", 20),
    ("'É'.matches('(?i)é') && 'σ'.matches('(?i)^Σ$') && 'éΣ'.matches('^\\\\p{L}+$') && !'É'.matches('(?i)^[^é]$')", True),
    ("google.protobuf.FloatValue{value: 1.5} == 1.5 && // comment\n{'type': 42}.type == 42", True),
)

NODE_RUNNER = r"""
const [wasmPath, vectorsJson] = process.argv.slice(2);
const wasm = (await import('node:fs')).readFileSync(wasmPath);
const module = await WebAssembly.compile(wasm);
if (WebAssembly.Module.imports(module).length !== 0) {
  throw new Error('WasmGC build has host imports');
}
const instance = await WebAssembly.instantiate(module, {});
const exp = instance.exports;
const enc = new TextEncoder();
const dec = new TextDecoder();
function pushStr(str) {
  const u8 = enc.encode(str);
  if (exp.in_begin(u8.length) !== u8.length) throw new Error('in_begin failed');
  const aligned = u8.length & ~3;
  let i = 0;
  for (; i < aligned; i += 4) {
    const w = (u8[i] | (u8[i + 1] << 8) | (u8[i + 2] << 16) | (u8[i + 3] << 24)) | 0;
    if (exp.in_push_u32(w) !== i + 4) throw new Error('in_push_u32 failed');
  }
  for (; i < u8.length; i++) {
    if (exp.in_push_byte(u8[i]) !== i + 1) throw new Error('in_push_byte failed');
  }
}
function readOutStr() {
  const len = exp.out_len();
  const out = new Uint8Array(len);
  const aligned = len & ~3;
  let i = 0;
  for (; i < aligned; i += 4) {
    const w = exp.out_u32(i);
    out[i] = w & 0xff;
    out[i + 1] = (w >>> 8) & 0xff;
    out[i + 2] = (w >>> 16) & 0xff;
    out[i + 3] = (w >>> 24) & 0xff;
  }
  for (; i < len; i++) out[i] = exp.out_byte(i) & 0xff;
  return dec.decode(out);
}
const results = [];
for (const { expression } of JSON.parse(vectorsJson)) {
  pushStr(JSON.stringify({ expr: expression, ctx: '{}', unknowns: '' }));
  exp.cel_eval_playground(100000);
  const result = JSON.parse(readOutStr());
  results.push({ expr: expression, ok: result.ok, value: result.value_json, error: result.error });
}
console.log(JSON.stringify(results));
"""


class GateError(Exception):
    """The published assets do not satisfy the release contract."""


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def sri_of(path: Path) -> str:
    return base64.b64encode(hashlib.sha256(path.read_bytes()).digest()).decode("ascii")


def check_tracked() -> None:
    result = subprocess.run(
        ["git", "ls-files", "--error-unmatch", "--", "docs/index.html",
         "docs/LICENSE", "docs/NOTICE", *(f"docs/{name}" for name in ASSETS)],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    if result.returncode != 0:
        raise GateError(
            "a published asset is not tracked by git, so Pages would not serve it:\n"
            + result.stdout
        )



def check_sri() -> dict[str, str]:
    html = (DOCS / "index.html").read_text(encoding="utf-8")
    digests: dict[str, str] = {}
    for name, pattern in SRI_PATTERNS.items():
        match = re.search(pattern, html)
        if not match:
            raise GateError(f"docs/index.html has no SRI entry for {name}")
        declared = match.group(1)
        actual = sri_of(DOCS / name)
        if declared != actual:
            raise GateError(
                f"SRI mismatch for {name}: index.html declares {declared}, file hashes to {actual}"
            )
        digests[name] = actual
    return digests


def run_vectors(wasm: Path, node: str) -> None:
    expressions = [expr for expr, _ in EXPECTED_VECTORS]
    payload = json.dumps([{"expression": expression} for expression in expressions])
    with tempfile.TemporaryDirectory() as tmp:
        probe = Path(tmp) / "pages_vectors.mjs"
        probe.write_text(NODE_RUNNER, encoding="utf-8")
        result = subprocess.run(
            [node, str(probe), str(wasm), payload],
            cwd=ROOT,
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
    if result.returncode != 0:
        raise GateError("the Node host could not run the WasmGC vectors:\n" + result.stderr[-4000:])
    for (_, expected), row in zip(EXPECTED_VECTORS, parse_rows(result.stdout, expressions)):
        val = row.get("value")
        if row["ok"] is not True or type(val) is not type(expected) or val != expected:
            raise GateError(
                f"vector failed for {row['expr']}: expected {expected!r}, got {row}"
            )


def run_js_vectors(js_bundle: Path, node: str) -> None:
    expressions = [expr for expr, _ in EXPECTED_VECTORS]
    js_runner = r"""
const [jsPath, vectorsJson] = process.argv.slice(1);
const api = require(jsPath);
const rows = JSON.parse(vectorsJson).map(({ expression }) => {
  const res = JSON.parse(api.evalPlayground(expression, '{}', '', 100000));
  return { expr: expression, ok: res.ok, value: res.value_json, error: res.error };
});
console.log(JSON.stringify(rows));
"""
    result = subprocess.run(
        [node, "-e", js_runner, str(js_bundle), json.dumps([{"expression": e} for e in expressions])],
        cwd=ROOT,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    if result.returncode != 0:
        raise GateError("Node host could not run the JS bundle vectors:\n" + result.stderr[-4000:])
    for (_, expected), row in zip(EXPECTED_VECTORS, parse_rows(result.stdout, expressions)):
        val = row.get("value")
        if row["ok"] is not True or type(val) is not type(expected) or val != expected:
            raise GateError(
                f"JS vector failed for {row['expr']}: expected {expected!r}, got {row}"
            )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--node", default="node", help="Node.js executable")
    parser.add_argument("--skip-vectors", action="store_true", help="skip the Wasm vector run")
    args = parser.parse_args()
    try:
        check_tracked()
        digests = check_sri()
        if not args.skip_vectors:
            run_vectors(DOCS / "moon_cel_arena_gc.wasm", args.node)
            run_vectors(DOCS / "moon_cel_arena_wasm.wasm", args.node)
            run_js_vectors(DOCS / "moon_cel_web.js", args.node)
    except (GateError, ReplayError, OSError) as exc:
        print(f"PAGES_GATE_FAILED: {exc}", file=sys.stderr)
        return 1
    detail = " ".join(f"{name}={digest[:12]}" for name, digest in digests.items())
    print(
        f"PAGES_GATE_OK assets={len(ASSETS)} tracked=yes sri=matched "
        f"vectors={0 if args.skip_vectors else len(EXPECTED_VECTORS)} "
        f"backend={'NOT_RUN' if args.skip_vectors else 'wasm-gc,wasm,js'} {detail} "
        f"browser_backend_check=NOT_RUN"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
