#!/usr/bin/env python3
"""Independent Python Differential Oracle for XinOrigin/moon_cel.

Verifies:
1. Byte-identical stdout parity between `--target native` and `--target js` for
   `cmd/main` and `examples/agent_guardrail`.
2. 62+ cel-spec conformance, Unicode, cel.bind, optional (.?/[?]), and security vectors
   executed through `moon-cel` (compiled as a temporary JS foreign library) and independently
   verified against Python's exact integer/float arithmetic, `datetime`, `re`, `base64`, `json`,
   Kleene 3-valued truth tables, ReDoS timing bounds, cost limits, AND true partial-evaluation
   residual AST re-evaluation equivalence (`eval(residual, full_ctx) == eval(orig, full_ctx)`).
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

from replay_gate import same_json_value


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


def run_cmd(cmd: list[str], env: dict[str, str], cwd: Path = REPO_ROOT) -> str:
    proc = subprocess.run(
        cmd,
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        encoding="utf-8",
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

ORACLE_MBT = r'''///|
#export_name("evalProbeJson")
pub fn eval_probe_json(
  expr_src : String,
  context_json : String,
  unknowns_csv : String,
  max_cost : Int32,
) -> String {
  let prog = match @cel.compile(expr_src) {
    Ok(p) => p
    Err(e) =>
      return Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("error", Json::string(e.display())),
        ]),
      ).stringify()
  }
  let unknowns : Array[String] = []
  if !unknowns_csv.trim().is_empty() {
    for part in unknowns_csv.split(",") {
      let t = part.trim().to_owned()
      if !t.is_empty() {
        unknowns.push(t)
      }
    }
  }
  let lim = @cel.eval_limits(
    if max_cost > 0 { max_cost.to_int64() } else { 1_000_000L },
    128,
  )
  let res = if unknowns.is_empty() {
    if context_json.trim().is_empty() {
      prog.eval(@cel.activation(), limits=lim)
    } else {
      prog.eval_json(context_json, limits=lim)
    }
  } else {
    prog.eval_json_partial(context_json, unknowns, limits=lim)
  }
  match res {
    Ok(rep) => {
      let residual = match rep.residual {
        Some(r) => r.pretty()
        None => ""
      }
      Json::object(
        Map([
          ("ok", Json::boolean(true)),
          ("value_json", rep.value.to_json()),
          ("value_display", Json::string(rep.value.display())),
          ("residual", Json::string(residual)),
          ("cost_used", Json::number(rep.cost_used.to_double())),
        ]),
      ).stringify()
    }
    Err(e) =>
      Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("error", Json::string(e.display())),
        ]),
      ).stringify()
  }
}
'''


def build_oracle_vectors() -> list[dict]:
    ts_base = datetime(2026, 12, 7, 14, 30, 0, tzinfo=timezone.utc)
    ts_plus = ts_base + timedelta(hours=1, minutes=45, seconds=10)
    b64_expected = base64.b64encode(b"Hello MoonBit CEL!").decode("ascii")
    b64_roundtrip = base64.b64decode(b64_expected).decode("utf-8")
    uni = "🚀🔥中文字"

    return [
        # 1. Arithmetic, precedence & exact 64-bit int vs float
        {"expr": "1 + 2 * 3 - 4 / 2", "ctx": {}, "expect_ok": True, "expect_val": 1 + 2 * 3 - 4 // 2},
        {"expr": "-(-42)", "ctx": {}, "expect_ok": True, "expect_val": 42},
        {"expr": "17 % 5", "ctx": {}, "expect_ok": True, "expect_val": 17 % 5},
        {"expr": "1 == 1u && 1u == 1.0 && 1 == 1.0", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "9223372036854775807 < 9223372036854775808.0", "ctx": {}, "expect_ok": True, "expect_val": (2**63 - 1) < float(2**63)},
        {"expr": "9223372036854775807 == 9223372036854775808.0", "ctx": {}, "expect_ok": True, "expect_val": (2**63 - 1) == float(2**63)},
        {"expr": "18446744073709551615u < 18446744073709551616.0", "ctx": {}, "expect_ok": True, "expect_val": (2**64 - 1) < float(2**64)},
        {"expr": "-9223372036854775808 == -9223372036854775808.0", "ctx": {}, "expect_ok": True, "expect_val": -(2**63) == float(-(2**63))},
        # 2. Checked overflow, div0 & static type soundness
        {"expr": "9223372036854775807 + 1", "ctx": {}, "expect_ok": False, "expect_err_sub": "overflow"},
        {"expr": "-9223372036854775808 / -1", "ctx": {}, "expect_ok": False, "expect_err_sub": "overflow"},
        {"expr": "0u - 1u", "ctx": {}, "expect_ok": False, "expect_err_sub": "overflow"},
        {"expr": "10 / 0", "ctx": {}, "expect_ok": False, "expect_err_sub": "division by zero"},
        {"expr": "'a' == 1", "ctx": {}, "expect_ok": False, "expect_err_sub": "TYPE_MISMATCH"},
        {"expr": "int([1])", "ctx": {}, "expect_ok": False, "expect_err_sub": "TYPE_NO_OVERLOAD"},
        # 3. Kleene 3-valued logic & comprehension error absorption
        {"expr": "(1 / 0 == 0) && false", "ctx": {}, "expect_ok": True, "expect_val": False},
        {"expr": "(1 / 0 == 0) || true", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[0, 1].exists(x, 10 / x == 10)", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[0, -1].all(x, 10 / x > 0 && x > 0)", "ctx": {}, "expect_ok": True, "expect_val": False},
        {"expr": "[0, 2].exists(x, 10 / x == 10)", "ctx": {}, "expect_ok": False, "expect_err_sub": "division by zero"},
        # 4. Standard macros + cel.bind + optional (.? / [?] / .orValue)
        {"expr": "[2, 4, 6].all(x, x % 2 == 0)", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[1, 2, 3].exists(x, x == 2)", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[1, 2, 3].exists_one(x, x > 2)", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "[1, 2, 3].exists_one(x, x > 1)", "ctx": {}, "expect_ok": True, "expect_val": False},
        {"expr": "[1, 2, 3, 4].filter(x, x % 2 == 1).map(x, x * x)", "ctx": {}, "expect_ok": True, "expect_val": [x * x for x in [1, 2, 3, 4] if x % 2 == 1]},
        {"expr": "[1, 2, 3, 4].map(x, x >= 3, x + 10)", "ctx": {}, "expect_ok": True, "expect_val": [x + 10 for x in [1, 2, 3, 4] if x >= 3]},
        {"expr": "has(obj.a) && !has(obj.missing)", "ctx": {"obj": {"a": 1}}, "expect_ok": True, "expect_val": True},
        {"expr": "cel.bind(x, 7 * 6, cel.bind(y, x + 8, y))", "ctx": {}, "expect_ok": True, "expect_val": 50},
        {"expr": "user.?profile.?email.orValue('guest@local')", "ctx": {"user": {}}, "expect_ok": True, "expect_val": "guest@local"},
        {"expr": "user.?profile.?email.orValue('guest@local')", "ctx": {"user": {"profile": {"email": "a@b.io"}}}, "expect_ok": True, "expect_val": "a@b.io"},
        {"expr": "xs[?10].or(xs[?1]).orValue(-1)", "ctx": {"xs": [11, 22]}, "expect_ok": True, "expect_val": 22},
        {"expr": "optional.of(77).orValue(1 / 0)", "ctx": {}, "expect_ok": True, "expect_val": 77},
        {"expr": "!optional.ofNonZeroValue('').hasValue() && optional.ofNonZeroValue('ok').value() == 'ok'", "ctx": {}, "expect_ok": True, "expect_val": True},
        # 5. Cross-type map keys
        {"expr": "{1: 'alpha', 2: 'beta'}[1u]", "ctx": {}, "expect_ok": True, "expect_val": "alpha"},
        {"expr": "2u in {1: 'a', 2: 'b'}", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "{'a': 1, 'b': 2}.size() + [10, 20, 30].size()", "ctx": {}, "expect_ok": True, "expect_val": 5},
        # 6. Multi-byte UTF-8 / CJK / 4-byte Emoji parity against Python str (codepoints!)
        {"expr": f"size('{uni}')", "ctx": {}, "expect_ok": True, "expect_val": len(uni)},
        {"expr": f"size(bytes('{uni}'))", "ctx": {}, "expect_ok": True, "expect_val": len(uni.encode("utf-8"))},
        {"expr": f"'{uni}'.charAt(2)", "ctx": {}, "expect_ok": True, "expect_val": uni[2]},
        {"expr": f"'{uni}'.substring(1, 4)", "ctx": {}, "expect_ok": True, "expect_val": uni[1:4]},
        {"expr": f"'{uni}'.reverse()", "ctx": {}, "expect_ok": True, "expect_val": uni[::-1]},
        {"expr": f"'{uni}'.indexOf('中')", "ctx": {}, "expect_ok": True, "expect_val": uni.index("中")},
        # 7. RFC 3339 Timestamp & Duration cross-checked against Python datetime
        {"expr": "(timestamp('2026-12-07T14:30:00Z') + duration('1h45m10s')).getHours()", "ctx": {}, "expect_ok": True, "expect_val": ts_plus.hour},
        {"expr": "(timestamp('2026-12-07T14:30:00Z') + duration('1h45m10s')).getMinutes()", "ctx": {}, "expect_ok": True, "expect_val": ts_plus.minute},
        {"expr": "(timestamp('2026-12-07T14:30:00Z') + duration('1h45m10s')).getSeconds()", "ctx": {}, "expect_ok": True, "expect_val": ts_plus.second},
        {"expr": "timestamp('2026-12-07T14:30:00Z').getFullYear()", "ctx": {}, "expect_ok": True, "expect_val": ts_base.year},
        {"expr": "timestamp('2026-12-07T14:30:00Z').getMonth()", "ctx": {}, "expect_ok": True, "expect_val": ts_base.month - 1},
        {"expr": "timestamp('2026-12-07T14:30:00Z').getDayOfMonth()", "ctx": {}, "expect_ok": True, "expect_val": ts_base.day - 1},
        {"expr": "timestamp('2026-12-07T14:30:00Z').getDate()", "ctx": {}, "expect_ok": True, "expect_val": ts_base.day},
        {"expr": "timestamp('2026-12-07T14:30:00Z').getHours('+08:00')", "ctx": {}, "expect_ok": True, "expect_val": (ts_base + timedelta(hours=8)).hour},
        {"expr": "duration('999999999999999ns').getSeconds()", "ctx": {}, "expect_ok": True, "expect_val": 999999},
        {"expr": "timestamp('2026-12-07T00:00:00 Z')", "ctx": {}, "expect_ok": False, "expect_err_sub": "invalid"},
        {"expr": "timestamp('2026-12-07T00:00:00UTC')", "ctx": {}, "expect_ok": False, "expect_err_sub": "invalid"},
        # 8. Base64 cross-checked against Python base64
        {"expr": "base64.encode(b'Hello MoonBit CEL!')", "ctx": {}, "expect_ok": True, "expect_val": b64_expected},
        {"expr": f"string(base64.decode('{b64_expected}'))", "ctx": {}, "expect_ok": True, "expect_val": b64_roundtrip},
        {"expr": "base64.decode('AB==')", "ctx": {}, "expect_ok": False, "expect_err_sub": "invalid"},
        {"expr": "base64.decode('ab+_')", "ctx": {}, "expect_ok": False, "expect_err_sub": "mixed"},
        # 9. Regex NFA, exact (?i) class ranges, and ReDoS timing
        {"expr": "'policy-404'.matches('^[a-z]+-[0-9]{3}$')", "ctx": {}, "expect_ok": True, "expect_val": bool(re.search(r"^[a-z]+-[0-9]{3}$", "policy-404"))},
        {"expr": "'POLICY-404'.matches('(?i)^[a-z]+-[0-9]{3}$')", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "'b'.matches('(?i)^[A-_]$') && !'['.matches('(?i)^[@-Z]$')", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "'aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'.matches('^(a+)+b$')", "ctx": {}, "expect_ok": True, "expect_val": False},
        {"expr": "'a'.matches('(((?:){1000}){1000}){1000}')", "ctx": {}, "expect_ok": False, "expect_err_sub": "LimitExceeded"},
        # 10. strings & math extensions
        {"expr": "'  Moon-CEL  '.trim().lowerAscii().split('-').join('_')", "ctx": {}, "expect_ok": True, "expect_val": "moon_cel"},
        {"expr": "'abracadabra'.replace('a', 'A', 2)", "ctx": {}, "expect_ok": True, "expect_val": "abracadabra".replace("a", "A", 2)},
        {"expr": "math.greatest(4, 19, 12) + math.least(4, 19, 12)", "ctx": {}, "expect_ok": True, "expect_val": 23},
        {"expr": "math.bitXor(10, 6) + math.bitShiftRight(-1, 60)", "ctx": {}, "expect_ok": True, "expect_val": (10 ^ 6) + 15},
        # 10b. v0.2.0 cel-spec v0.26.0 conformance extensions
        {"expr": "'%.3f %.0f %.0f %.6e'.format([1.2345, 1.5, 2.5, 1052.032911275])", "ctx": {}, "expect_ok": True, "expect_val": "1.234 2 2 1.052033e+03"},
        {"expr": "sets.equivalent([1, 1, 2], [2u, 2.0, 1]) && sets.contains([1, 2.0], [1u]) && sets.intersects([1], [1.0, 9])", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "lists.range(5).slice(1, 4).reverse()", "ctx": {}, "expect_ok": True, "expect_val": [3, 2, 1]},
        {"expr": "[-3, 1, -5, -2, 4].sortBy(e, -(e * e))", "ctx": {}, "expect_ok": True, "expect_val": [-5, 4, -3, -2, 1]},
        {"expr": "[2, 4, 6].transformList(i, v, i != 1, v / 2 + i)", "ctx": {}, "expect_ok": True, "expect_val": [1, 5]},
        {"expr": "{'a': 'x', 'b': 'y'}.transformMap(k, v, k == 'a', k + ':' + v)", "ctx": {}, "expect_ok": True, "expect_val": {"a": "a:x"}},
        {"expr": "{'k': {'sub': 'ok'}}.?k.optFlatMap(m, m.?sub).optMap(s, s.upperAscii()).orValue('no')", "ctx": {}, "expect_ok": True, "expect_val": "OK"},
        {"expr": "[?{}.?a, ?optional.of(7), ?optional.none()]", "ctx": {}, "expect_ok": True, "expect_val": [7]},
        {"expr": "{'/api/v1': 42}.`/api/v1` == 42 && google.protobuf.Int64Value{value: 7} == 7 && dyn(google.protobuf.Value{}) == null", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "timestamp('2009-02-13T23:31:30Z').getDate('Australia/Sydney') == 14 && math.round(-1.5) == -2.0 && string(base64.decode('aGVsbG8')) == 'hello'", "ctx": {}, "expect_ok": True, "expect_val": True},
        {"expr": "duration('1h30m15s500ms').getMilliseconds()", "ctx": {}, "expect_ok": True, "expect_val": 500},
        {
            "expr": "([1, 2] + [3]).all(e, e < u)",
            "ctx": {},
            "unknowns": "u",
            "expect_ok": True,
            "expect_residual": "[1, 2, 3].all(e, (e < u))",
            "full_ctxs": [
                {"u": 5},
                {"u": 2},
            ],
        },
        # 11. Partial evaluation + TRUE residual re-evaluation equivalence + cost cap
        {
            "expr": "env == 'prod' && (role == 'admin' || (level >= 3 && user.mfa_verified))",
            "ctx": {"env": "prod", "role": "sre", "level": 4, "user": {}},
            "unknowns": "user.mfa_verified",
            "expect_ok": True,
            "expect_residual": "(true && user.mfa_verified)",
            "full_ctxs": [
                {"env": "prod", "role": "sre", "level": 4, "user": {"mfa_verified": True}},
                {"env": "prod", "role": "sre", "level": 4, "user": {"mfa_verified": False}},
            ],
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
            "expect_err_sub": "cost limit",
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
  const raw = mod.evalProbeJson(
    v.expr,
    JSON.stringify(v.ctx || {}),
    v.unknowns || '',
    v.max_cost || 1000000
  );
  const parsed = JSON.parse(raw);
  // True residual re-evaluation equivalence check!
  if (v.full_ctxs && parsed.ok && parsed.residual) {
    parsed.equiv_checks = v.full_ctxs.map((fc) => {
      const orig = JSON.parse(mod.evalProbeJson(v.expr, JSON.stringify(fc), '', 1000000));
      const res = JSON.parse(mod.evalProbeJson(parsed.residual, JSON.stringify(fc), '', 1000000));
      return { orig: orig.value_json, res: res.value_json, ok: orig.ok && res.ok };
    });
  }
  results.push(parsed);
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
        encoding="utf-8",
        check=False,
    )
    wall_ms = (time.monotonic() - t0) * 1000.0
    if proc.returncode != 0:
        raise RuntimeError(f"Node oracle runner failed:\n{proc.stderr}\n{proc.stdout}")
    payload = json.loads(proc.stdout)
    results = payload["results"]
    assert len(results) == len(vectors)

    equiv_total = 0
    for idx, (vec, got) in enumerate(zip(vectors, results)):
        if got["ok"] != vec["expect_ok"]:
            raise AssertionError(
                f"Vector #{idx} ({vec['expr']}) ok mismatch: got={got}, expected_ok={vec['expect_ok']}"
            )
        if vec["expect_ok"]:
            if "expect_val" in vec and not same_json_value(got["value_json"], vec["expect_val"]):
                raise AssertionError(
                    f"Vector #{idx} ({vec['expr']}) value mismatch: got={got['value_json']!r}, expected={vec['expect_val']!r}"
                )
            if "expect_residual" in vec and got["residual"] != vec["expect_residual"]:
                raise AssertionError(
                    f"Vector #{idx} ({vec['expr']}) residual mismatch: got={got['residual']!r}, expected={vec['expect_residual']!r}"
                )
            for chk in got.get("equiv_checks", []):
                equiv_total += 1
                if not chk["ok"] or not same_json_value(chk["orig"], chk["res"]):
                    raise AssertionError(f"Residual re-evaluation equivalence failed on #{idx}: {chk}")
        else:
            sub = vec.get("expect_err_sub", "")
            if sub and sub.lower() not in got.get("error", "").lower():
                raise AssertionError(
                    f"Vector #{idx} ({vec['expr']}) error mismatch: got={got.get('error')!r}, expected substring {sub!r}"
                )

    if payload["elapsedMs"] > 2000:
        raise AssertionError(f"Differential suite (incl. ReDoS test) too slow: {payload['elapsedMs']}ms")

    print(
        f"ORACLE_DIFF_OK vectors={len(vectors)}/{len(vectors)} "
        f"residual_equiv={equiv_total}/{equiv_total} "
        f"node_ms={payload['elapsedMs']} wall_ms={wall_ms:.1f}"
    )


def main() -> int:
    moon_cmd, env = resolve_moon_env()
    check_cli_parity(moon_cmd, env)
    run_differential_vectors(moon_cmd, env)
    return 0


if __name__ == "__main__":
    sys.exit(main())
