#!/usr/bin/env python3
"""Independent Python Differential Oracle for XinOrigin/moon_cel.

Verifies:
1. Byte-identical stdout parity between `--target native` and `--target js` for
   `cmd/main` and `examples/agent_guardrail`.
2. 45+ cel-spec conformance & security vectors executed through `moon-cel` (compiled
   as a temporary JS foreign library) and independently verified against Python's
   exact integer/float arithmetic, `datetime`, `re`, `base64`, `json`, Kleene 3-valued
   truth tables, ReDoS timing bounds, cost limits, and partial-evaluation residual equivalence.
"""

from __future__ import annotations

import atexit
import base64
from datetime import datetime, timedelta, timezone
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

try:
    import pwd
except ImportError:
    pwd = None

REPO_ROOT = Path(__file__).resolve().parent.parent
TMP_ORACLE_PKG = "_oracle_probe_tmp"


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
    candidates.append(Path("/Users/xinorigin/.moon"))
    for home in candidates:
        cand = home / "bin" / exe_name
        if cand.is_file() and os.access(cand, os.X_OK):
            env["PATH"] = str(cand.parent) + os.pathsep + env.get("PATH", "")
            env.setdefault("MOON_HOME", str(home))
            return str(cand), env
    raise FileNotFoundError("Could not locate 'moon' executable.")


def run_cmd(cmd: list[str], env: dict[str, str], cwd: Path = REPO_ROOT) -> str:
    proc = subprocess.run(
        cmd,
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            f"Command failed ({proc.returncode}): {' '.join(cmd)}\n"
            f"STDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}"
        )
    return proc.stdout


def check_cli_parity(moon_cmd: str, env: dict[str, str]) -> None:
    for pkg in ("cmd/main", "examples/agent_guardrail"):
        out_native = run_cmd([moon_cmd, "run", pkg, "--target", "native"], env)
        out_js = run_cmd([moon_cmd, "run", pkg, "--target", "js"], env)
        if out_native != out_js:
            raise AssertionError(
                f"Parity mismatch for {pkg} between native and js!\n"
                f"--- NATIVE ---\n{out_native}\n--- JS ---\n{out_js}"
            )
    print("ORACLE_CLI_PARITY_OK cmd/main + examples/agent_guardrail (native == js)")


ORACLE_MOON_PKG = """import {
  "XinOrigin/moon_cel" @cel,
}

pkgtype(kind: "foreign_library")
"""

ORACLE_MBT = """///|
#export_name("evalPlaygroundJson")
pub fn eval_playground_json(
  expr_src : String,
  context_json : String,
  unknowns_csv : String,
  max_cost : Int64,
) -> String {
  @cel.evaluate_playground_json(expr_src, context_json, unknowns_csv, max_cost)
}
"""


def build_oracle_vectors() -> list[dict]:
    # Independent Python-computed reference values for RFC 3339, Base64, Regex, Int/Float, Strings, Math
    ts_base = datetime(2026, 12, 7, 14, 30, 0, tzinfo=timezone.utc)
    ts_plus = ts_base + timedelta(hours=1, minutes=45, seconds=10)
    b64_expected = base64.b64encode(b"Hello MoonBit CEL!").decode("ascii")
    b64_roundtrip = base64.b64decode(b64_expected).decode("utf-8")
    re_match_ok = bool(re.search(r"^[a-z]+-[0-9]{3}$", "policy-404"))
    re_match_no = bool(re.search(r"^[a-z]+-[0-9]{3}$", "POLICY-404"))
    re_match_ci = bool(re.search(r"(?i)^[a-z]+-[0-9]{3}$", "POLICY-404"))

    return [
        # 1. Arithmetic & precedence
        {"expr": "1 + 2 * 3 - 4 / 2", "ctx": {}, "expect_ok": True, "expect_val": 1 + 2 * 3 - 4 // 2},
        {"expr": "-(-42)", "ctx": {}, "expect_ok": True, "expect_val": 42},
        {"expr": "17 % 5", "ctx": {}, "expect_ok": True, "expect_val": 17 % 5},
        {"expr": "1 == 1u && 1u == 1.0 && 1 == 1.0", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "9223372036854775807 < 9223372036854775808.0", "ctx": {}, "expect_ok": True, "expect_val": (2**63 - 1) < float(2**63)},
        {"expr": "9223372036854775807 == 9223372036854775808.0", "ctx": {}, "expect_ok": True, "expect_val": (2**63 - 1) == float(2**63)},
        {"expr": "18446744073709551615u < 18446744073709551616.0", "ctx": {}, "expect_ok": True, "expect_val": (2**64 - 1) < float(2**64)},
        {"expr": "-9223372036854775808 == -9223372036854775808.0", "ctx": {}, "expect_ok": True, "expect_val": -(2**63) == float(-(2**63))},
        # 2. Checked overflow & div0
        {"expr": "9223372036854775807 + 1", "ctx": {}, "expect_ok": False, "expect_err_sub": "IntOverflow"},
        {"expr": "-9223372036854775808 / -1", "ctx": {}, "expect_ok": False, "expect_err_sub": "IntOverflow"},
        {"expr": "0u - 1u", "ctx": {}, "expect_ok": False, "expect_err_sub": "IntOverflow"},
        {"expr": "10 / 0", "ctx": {}, "expect_ok": False, "expect_err_sub": "DivisionByZero"},
        # 3. Kleene 3-valued logic & comprehension error absorption
        {"expr": "(1 / 0 == 0) && false", "ctx": {}, "expect_ok": True, "expect_val": False},
        {"expr": "(1 / 0 == 0) || true", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[0, 1].exists(x, 10 / x == 10)", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[0, -1].all(x, 10 / x > 0 && x > 0)", "ctx": {}, "expect_ok": True, "expect_val": False},
        {"expr": "[0, 2].exists(x, 10 / x == 10)", "ctx": {}, "expect_ok": False, "expect_err_sub": "DivisionByZero"},
        # 4. All 6 standard macros
        {"expr": "[2, 4, 6].all(x, x % 2 == 0)", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[1, 2, 3].exists(x, x == 2)", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[1, 2, 3].exists_one(x, x > 2)", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[1, 2, 3].exists_one(x, x > 1)", "ctx": {}, "expect_ok": True, "expect_val": False},
        {"expr": "[1, 2, 3, 4].filter(x, x % 2 == 1).map(x, x * x)", "ctx": {}, "expect_ok": True, "expect_val": [x * x for x in [1, 2, 3, 4] if x % 2 == 1]},
        {"expr": "[1, 2, 3, 4].map(x, x >= 3, x + 10)", "ctx": {}, "expect_ok": True, "expect_val": [x + 10 for x in [1, 2, 3, 4] if x >= 3]},
        {"expr": "has(obj.a) && !has(obj.missing)", "ctx": {"obj": {"a": 1}}, "expect_ok": True, "expect_val": True},
        # 5. Cross-type map keys & list/map indexing
        {"expr": "{1: 'alpha', 2: 'beta'}[1u]", "ctx": {}, "expect_ok": True, "expect_val": "alpha"},
        {"expr": "2u in {1: 'a', 2: 'b'}", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "{'a': 1, 'b': 2}.size() + [10, 20, 30].size()", "ctx": {}, "expect_ok": True, "expect_val": 5},
        # 6. RFC 3339 Timestamp & Duration cross-checked against Python datetime
        {"expr": "(timestamp('2026-12-07T14:30:00Z') + duration('1h45m10s')).getHours()", "ctx": {}, "expect_ok": True, "expect_val": ts_plus.hour},
        {"expr": "(timestamp('2026-12-07T14:30:00Z') + duration('1h45m10s')).getMinutes()", "ctx": {}, "expect_ok": True, "expect_val": ts_plus.minute},
        {"expr": "(timestamp('2026-12-07T14:30:00Z') + duration('1h45m10s')).getSeconds()", "ctx": {}, "expect_ok": True, "expect_val": ts_plus.second},
        {"expr": "timestamp('2026-12-07T14:30:00Z').getFullYear()", "ctx": {}, "expect_ok": True, "expect_val": ts_base.year},
        {"expr": "timestamp('2026-12-07T14:30:00Z').getMonth()", "ctx": {}, "expect_ok": True, "expect_val": ts_base.month - 1},  # CEL getMonth is 0-indexed!
        {"expr": "timestamp('2026-12-07T14:30:00Z').getDayOfMonth()", "ctx": {}, "expect_ok": True, "expect_val": ts_base.day - 1},  # CEL getDayOfMonth is 0-indexed!
        {"expr": "timestamp('2026-12-07T14:30:00Z').getDate()", "ctx": {}, "expect_ok": True, "expect_val": ts_base.day},  # CEL getDate is 1-indexed!
        {"expr": "timestamp('2026-12-07T14:30:00Z').getHours('+08:00')", "ctx": {}, "expect_ok": True, "expect_val": (ts_base + timedelta(hours=8)).hour},
        # 7. Base64 cross-checked against Python base64
        {"expr": "base64.encode(b'Hello MoonBit CEL!')", "ctx": {}, "expect_ok": True, "expect_val": b64_expected},
        {"expr": f"string(base64.decode('{b64_expected}'))", "ctx": {}, "expect_ok": True, "expect_val": b64_roundtrip},
        {"expr": "base64.decode('AB==')", "ctx": {}, "expect_ok": False, "expect_err_sub": "InvalidArgument"},
        # 8. Regex cross-checked against Python re + ReDoS linear-time check
        {"expr": "'policy-404'.matches('^[a-z]+-[0-9]{3}$')", "ctx": {}, "expect_ok": True, "expect_val": re_match_ok},
        {"expr": "'POLICY-404'.matches('^[a-z]+-[0-9]{3}$')", "ctx": {}, "expect_ok": True, "expect_val": re_match_no},
        {"expr": "'POLICY-404'.matches('(?i)^[a-z]+-[0-9]{3}$')", "ctx": {}, "expect_ok": True, "expect_val": re_match_ci},
        {"expr": "'aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'.matches('^(a+)+b$')", "ctx": {}, "expect_ok": True, "expect_val": False},
        # 9. strings & math extensions
        {"expr": "'  Moon-CEL  '.trim().lowerAscii().split('-').join('_')", "ctx": {}, "expect_ok": True, "expect_val": "  Moon-CEL  ".strip().lower().replace("-", "_")},
        {"expr": "'abracadabra'.replace('a', 'A', 2)", "ctx": {}, "expect_ok": True, "expect_val": "abracadabra".replace("a", "A", 2)},
        {"expr": "math.greatest(4, 19, 12) + math.least(4, 19, 12)", "ctx": {}, "expect_ok": True, "expect_val": max(4, 19, 12) + min(4, 19, 12)},
        {"expr": "math.bitXor(10, 6) + math.bitShiftRight(-1, 60)", "ctx": {}, "expect_ok": True, "expect_val": (10 ^ 6) + 15},
        # 10. Partial evaluation + residual AST pruning & cost budget enforcement
        {
            "expr": "env == 'prod' && (role == 'admin' || (level >= 3 && user.mfa_verified))",
            "ctx": {"env": "prod", "role": "sre", "level": 4, "user": {}},
            "unknowns": "user.mfa_verified",
            "expect_ok": True,
            "expect_residual": "user.mfa_verified",
        },
        {
            "expr": "env == 'prod' && (role == 'admin' || (level >= 3 && user.mfa_verified))",
            "ctx": {"env": "prod", "role": "admin", "level": 1, "user": {}},
            "unknowns": "user.mfa_verified",
            "expect_ok": True,
            "expect_val": True,
            "expect_residual": "",
        },
        {
            "expr": "[1,2,3,4,5,6,7,8,9,10].all(x, x > 0)",
            "ctx": {},
            "max_cost": 5,
            "expect_ok": False,
            "expect_err_sub": "CostLimitExceeded",
        },
    ]


def run_differential_vectors(moon_cmd: str, env: dict[str, str]) -> None:
    tmp_dir = REPO_ROOT / TMP_ORACLE_PKG
    atexit.register(lambda: shutil.rmtree(tmp_dir, ignore_errors=True))
    shutil.rmtree(tmp_dir, ignore_errors=True)
    tmp_dir.mkdir(parents=True, exist_ok=True)
    (tmp_dir / "moon.pkg").write_text(ORACLE_MOON_PKG, encoding="utf-8")
    (tmp_dir / "probe.mbt").write_text(ORACLE_MBT, encoding="utf-8")

    run_cmd([moon_cmd, "build", TMP_ORACLE_PKG, "--target", "js", "--release"], env)
    js_path = REPO_ROOT / "_build" / "js" / "release" / "build" / TMP_ORACLE_PKG / f"{TMP_ORACLE_PKG}.js"
    if not js_path.is_file():
        raise FileNotFoundError(f"Expected JS oracle artifact at {js_path}")

    vectors = build_oracle_vectors()
    node_script = r"""
const fs = require('fs');
const mod = require(process.argv[1]);
const vectors = JSON.parse(fs.readFileSync(0, 'utf8'));
const results = [];
const t0 = Date.now();
for (const v of vectors) {
  const raw = mod.evalPlaygroundJson(
    v.expr,
    JSON.stringify(v.ctx || {}),
    v.unknowns || '',
    BigInt(v.max_cost || 1000000)
  );
  results.push(JSON.parse(raw));
}
const elapsedMs = Date.now() - t0;
console.log(JSON.stringify({ elapsedMs, results }));
"""
    t0 = time.monotonic()
    proc = subprocess.run(
        ["node", "-e", node_script, str(js_path)],
        input=json.dumps(vectors),
        capture_output=True,
        text=True,
        check=False,
    )
    wall_ms = (time.monotonic() - t0) * 1000.0
    if proc.returncode != 0:
        raise RuntimeError(f"Node oracle runner failed:\n{proc.stderr}\n{proc.stdout}")
    payload = json.loads(proc.stdout)
    results = payload["results"]
    assert len(results) == len(vectors)

    for idx, (vec, got) in enumerate(zip(vectors, results)):
        if got["ok"] != vec["expect_ok"]:
            raise AssertionError(
                f"Vector #{idx} ({vec['expr']}) ok mismatch: got={got}, expected_ok={vec['expect_ok']}"
            )
        if vec["expect_ok"]:
            if "expect_val" in vec and got["value_json"] != vec["expect_val"]:
                raise AssertionError(
                    f"Vector #{idx} ({vec['expr']}) value mismatch: got={got['value_json']!r}, expected={vec['expect_val']!r}"
                )
            if "expect_residual" in vec and got["residual"] != vec["expect_residual"]:
                raise AssertionError(
                    f"Vector #{idx} ({vec['expr']}) residual mismatch: got={got['residual']!r}, expected={vec['expect_residual']!r}"
                )
        else:
            sub = vec.get("expect_err_sub", "")
            if sub and sub not in got.get("error", ""):
                raise AssertionError(
                    f"Vector #{idx} ({vec['expr']}) error mismatch: got={got.get('error')!r}, expected substring {sub!r}"
                )

    if payload["elapsedMs"] > 2000:
        raise AssertionError(f"Differential suite (incl. ReDoS test) too slow: {payload['elapsedMs']}ms")

    print(
        f"ORACLE_DIFF_OK vectors={len(vectors)}/{len(vectors)} "
        f"node_ms={payload['elapsedMs']} wall_ms={wall_ms:.1f}"
    )


def main() -> int:
    moon_cmd, env = resolve_moon_env()
    check_cli_parity(moon_cmd, env)
    run_differential_vectors(moon_cmd, env)
    return 0


if __name__ == "__main__":
    sys.exit(main())
