#!/usr/bin/env python3
"""Verify XinOrigin/moon_cel RE2 compliance against recorded Go stdlib regexp (RE2) vectors.

Replays all 98 vectors in ``scripts/re2_vectors.json`` (generated from Go 1.27.4
``regexp`` by ``scripts/re2_oracle.go``) through BOTH ``XinOrigin/moon_cel/regex``
and top-level ``String.matches(String)`` evaluation in CEL, optionally cross-checking
the built WasmGC SDK (``npm/moon_cel_gc.wasm``) with ``--check-sdk``.
"""
from __future__ import annotations

import argparse
import atexit
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

try:
    import pwd
except ImportError:
    pwd = None

REPO_ROOT = Path(__file__).resolve().parent.parent
FIXTURE = REPO_ROOT / "scripts" / "re2_vectors.json"
FIXTURE_SHA256 = "da401d9b07e04747641f7bbc4d032e7b7a0f350ada302ac117ddf2a0323bfb7f"
TMP_PKG = "_re2_probe_tmp"

PROBE_PKG = """import {
  "XinOrigin/moon_cel" @cel,
  "XinOrigin/moon_cel/regex",
}

pkgtype(kind: "foreign_library")
"""

PROBE_MBT = r'''///|
#export_name("eval_re2")
pub fn eval_re2(pattern : String, input : String) -> String {
  let re_ok = match @regex.Regex::compile(pattern) {
    Ok(re) => Ok(re.is_match(input))
    Err(@regex.RegexError::InvalidSyntax(msg)) => Err("syntax: " + msg)
    Err(@regex.RegexError::LimitExceeded(msg)) => Err("limit: " + msg)
  }
  let ctx_json = Json::object(
    Map::from_array([("s", Json::string(input)), ("p", Json::string(pattern))]),
  ).stringify()
  let cel_res = @cel.eval_json("s.matches(p)", ctx_json)
  let (cel_ok, cel_match, cel_err) = match cel_res {
    Ok(val) =>
      match val.to_json() {
        True => (true, true, "")
        False => (true, false, "")
        other => (false, false, "unexpected value: " + other.stringify())
      }
    Err(e) => (false, false, e.display())
  }
  match re_ok {
    Ok(m) =>
      Json::object(
        Map([
          ("compile_ok", Json::boolean(true)),
          ("match", Json::boolean(m)),
          ("cel_ok", Json::boolean(cel_ok)),
          ("cel_match", Json::boolean(cel_match)),
          ("cel_err", Json::string(cel_err)),
        ]),
      ).stringify()
    Err(err) =>
      Json::object(
        Map([
          ("compile_ok", Json::boolean(false)),
          ("match", Json::boolean(false)),
          ("error", Json::string(err)),
          ("cel_ok", Json::boolean(cel_ok)),
          ("cel_match", Json::boolean(cel_match)),
          ("cel_err", Json::string(cel_err)),
        ]),
      ).stringify()
  }
}
'''

NODE_JS_PROBE = r"""
const fs = require('fs');
const mod = require(process.argv[1]);
const vectors = JSON.parse(fs.readFileSync(0, 'utf8'));
const rows = vectors.map((v) => JSON.parse(mod.eval_re2(v.pattern, v.input)));
console.log(JSON.stringify(rows));
"""

NODE_WASM_PROBE = r"""
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const [sdkPath] = process.argv.slice(1);
const { createCelEngine } = await import(pathToFileURL(sdkPath).href);
const vectors = JSON.parse(readFileSync(0, 'utf8'));
const cel = await createCelEngine();
const prog = cel.compile('s.matches(p)');
const rows = vectors.map((v) => {
  const res = prog.eval({ s: v.input, p: v.pattern });
  return { ok: res.ok, match: res.ok ? res.value_json === true : false, error: res.error || '' };
});
prog.free();
console.log(JSON.stringify(rows));
"""


def resolve_moon_env() -> tuple[str, dict[str, str]]:
    env = os.environ.copy()
    exe_name = "moon.exe" if os.name == "nt" else "moon"
    which_moon = shutil.which(exe_name) or shutil.which("moon")
    if which_moon:
        return which_moon, env
    candidates: list[Path] = []
    if env.get("MOON_HOME"):
        candidates.append(Path(env["MOON_HOME"]))
    candidates.append(Path.home() / ".moon")
    if pwd is not None and hasattr(os, "getuid"):
        try:
            candidates.append(Path(pwd.getpwuid(os.getuid()).pw_dir) / ".moon")
        except (KeyError, OSError):
            pass
    for home in candidates:
        cand = home / "bin" / exe_name
        if cand.is_file() and os.access(cand, os.X_OK):
            env["PATH"] = str(cand.parent) + os.pathsep + env.get("PATH", "")
            env.setdefault("MOON_HOME", str(home))
            return str(cand), env
    raise FileNotFoundError("Could not locate 'moon' executable.")


def resolve_node() -> str:
    node = shutil.which("node")
    if not node:
        raise FileNotFoundError("Could not locate 'node' executable.")
    return node


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fixture", type=Path, default=FIXTURE)
    parser.add_argument("--check-sdk", action="store_true", help="Also verify npm WasmGC SDK")
    args = parser.parse_args(argv)

    fixture_bytes = args.fixture.read_bytes()
    if args.fixture.resolve() == FIXTURE.resolve():
        digest = hashlib.sha256(fixture_bytes.replace(b"\r\n", b"\n")).hexdigest()
        if digest != FIXTURE_SHA256:
            print(f"RE2_ORACLE_FAILED: fixture SHA-256 mismatch: expected {FIXTURE_SHA256}, got {digest}", file=sys.stderr)
            return 1
    fixture = json.loads(fixture_bytes.decode("utf-8"))
    vectors = fixture["vectors"]
    if len(vectors) != fixture.get("total"):
        print(f"RE2_ORACLE_FAILED: vector count {len(vectors)} != declared {fixture.get('total')}", file=sys.stderr)
        return 1

    moon_cmd, env = resolve_moon_env()
    node_cmd = resolve_node()

    tmp_dir = REPO_ROOT / TMP_PKG
    atexit.register(lambda: shutil.rmtree(tmp_dir, ignore_errors=True))
    shutil.rmtree(tmp_dir, ignore_errors=True)
    tmp_dir.mkdir(parents=True, exist_ok=True)
    (tmp_dir / "moon.pkg").write_text(PROBE_PKG, encoding="utf-8")
    (tmp_dir / "probe.mbt").write_text(PROBE_MBT, encoding="utf-8")

    build = subprocess.run(
        [moon_cmd, "build", TMP_PKG, "--target", "js", "--release"],
        cwd=str(REPO_ROOT),
        env=env,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    if build.returncode != 0:
        print(build.stdout + build.stderr, file=sys.stderr)
        return 1
    js_path = REPO_ROOT / "_build" / "js" / "release" / "build" / TMP_PKG / f"{TMP_PKG}.js"

    proc = subprocess.run(
        [node_cmd, "-e", NODE_JS_PROBE, str(js_path)],
        cwd=str(REPO_ROOT),
        input=json.dumps(vectors),
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    if proc.returncode != 0:
        print(proc.stderr, file=sys.stderr)
        return 1
    rows = json.loads(proc.stdout)
    if len(rows) != len(vectors):
        print(f"RE2_ORACLE_FAILED: expected {len(vectors)} rows, got {len(rows)}", file=sys.stderr)
        return 1

    failures: list[str] = []
    for vec, got in zip(vectors, rows):
        pat = vec["pattern"]
        inp = vec["input"]
        exp_compile = vec["compile_ok"]
        exp_match = vec["match"]
        if got["compile_ok"] != exp_compile:
            failures.append(f"[{vec['category']}] compile_ok mismatch for {pat!r}: got={got}")
        elif exp_compile and got["match"] != exp_match:
            failures.append(f"[{vec['category']}] @regex match mismatch for {pat!r} vs {inp!r}: got={got}")
        if got["cel_ok"] != exp_compile:
            failures.append(f"[{vec['category']}] CEL compile/eval ok mismatch for {pat!r}: got={got}")
        elif exp_compile and got["cel_match"] != exp_match:
            failures.append(f"[{vec['category']}] CEL matches() mismatch for {pat!r} vs {inp!r}: got={got}")

    if args.check_sdk:
        sdk_proc = subprocess.run(
            [node_cmd, "--input-type=module", "-e", NODE_WASM_PROBE, str(REPO_ROOT / "npm" / "index.mjs")],
            cwd=str(REPO_ROOT),
            input=json.dumps(vectors),
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        if sdk_proc.returncode != 0:
            print(sdk_proc.stderr, file=sys.stderr)
            return 1
        sdk_rows = json.loads(sdk_proc.stdout)
        if len(sdk_rows) != len(vectors):
            print(f"RE2_ORACLE_FAILED: WasmGC SDK row count {len(sdk_rows)} != {len(vectors)}", file=sys.stderr)
            return 1
        for vec, got in zip(vectors, sdk_rows):
            if got["ok"] != vec["compile_ok"] or (vec["compile_ok"] and got["match"] != vec["match"]):
                failures.append(f"[{vec['category']}] WasmGC SDK mismatch for {vec['pattern']!r}: got={got} exp={vec}")

    if failures:
        print(f"RE2_ORACLE_FAILED ({len(failures)} divergence(s)):", file=sys.stderr)
        for item in failures[:20]:
            print("  -", item, file=sys.stderr)
        return 1

    neg = sum(1 for v in vectors if not v["compile_ok"])
    pos = len(vectors) - neg
    sdk_note = " + WasmGC SDK" if args.check_sdk else ""
    print(f"RE2_ORACLE_OK {len(vectors)}/{len(vectors)} matched ({fixture['source']}; pos={pos}, neg_reject={neg}) via @regex + CEL matches(){sdk_note}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
