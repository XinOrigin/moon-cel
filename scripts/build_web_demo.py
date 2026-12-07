#!/usr/bin/env python3
"""Build 3-backend browser artifacts for XinOrigin/moon_cel:
- docs/moon_cel_web.js        (--target js --release)
- docs/moon_cel_arena_gc.wasm (--target wasm-gc --release, 0 JS imports)
- docs/moon_cel_arena_wasm.wasm (--target wasm --release, 0 JS imports)
And verify zero-import instantiation + BIT_EXACT 3-backend parity in Node.js.
"""

from __future__ import annotations

import atexit
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

try:
    import pwd
except ImportError:
    pwd = None

REPO_ROOT = Path(__file__).resolve().parent.parent
TMP_WEB_PKG = "_web_cel_tmp"
TMP_ARENA_PKG = "_arena_cel_tmp"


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


def run_cmd(cmd: list[str], env: dict[str, str]) -> str:
    proc = subprocess.run(
        cmd,
        cwd=str(REPO_ROOT),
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


WEB_MOON_PKG = """import {
  "XinOrigin/moon_cel" @cel,
  "XinOrigin/moon_cel/runtime",
}

pkgtype(kind: "foreign_library")
"""

WEB_MBT = r'''///|
#export_name("libraryVersion")
pub fn library_version() -> String {
  @cel.library_version()
}

///|
#export_name("evalPlayground")
pub fn eval_playground(
  expr_src : String,
  context_json : String,
  unknowns_csv : String,
  max_cost : Int32,
) -> String {
  @cel.evaluate_playground_json(
    expr_src,
    context_json,
    unknowns_csv,
    max_cost.to_int64(),
  )
}

///|
#export_name("evalGuardrailSuite")
pub fn eval_guardrail_suite(
  context_json : String,
  unknowns_csv : String,
) -> String {
  let env = @cel.agent_guardrail_env()
  let base_act = match @runtime.Activation::new().with_json_object(context_json) {
    Ok(a) => a
    Err(e) =>
      return Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("error", Json::string(Debug::to_repr(e).to_string())),
        ]),
      ).stringify()
  }
  let mut act = base_act
  let mut has_unknowns = false
  if !unknowns_csv.trim().is_empty() {
    for raw_part in unknowns_csv.split(",") {
      let t = raw_part.trim().to_owned()
      if !t.is_empty() {
        act = act.with_unknown(t)
        has_unknowns = true
      }
    }
  }
  let policies = @cel.sample_guardrail_policies()
  let results : Array[Json] = []
  let mut denied = 0
  let mut pending = 0
  for p in policies {
    let prog = match @cel.compile(p.2, env~) {
      Ok(pr) => pr
      Err(e) => {
        denied = denied + 1
        results.push(
          Json::object(
            Map([
              ("id", Json::string(p.0)),
              ("title", Json::string(p.1)),
              ("expr", Json::string(p.2)),
              ("status", Json::string("ERROR")),
              ("error", Json::string(e.display())),
            ]),
          ),
        )
        continue
      }
    }
    let rep_res = if has_unknowns {
      prog.eval_partial(act)
    } else {
      prog.eval(act)
    }
    match rep_res {
      Ok(rep) => {
        let (status, waiting, residual) = match rep.value {
          @runtime.Value::Bool(true) => ("ALLOW", [], "")
          @runtime.Value::Bool(false) => {
            denied = denied + 1
            ("DENY", [], "")
          }
          @runtime.Value::Unknown(paths) => {
            pending = pending + 1
            let res_str = match rep.residual {
              Some(r) => r.pretty()
              None => ""
            }
            ("PENDING", paths, res_str)
          }
          _ => {
            denied = denied + 1
            ("DENY", [], "")
          }
        }
        results.push(
          Json::object(
            Map([
              ("id", Json::string(p.0)),
              ("title", Json::string(p.1)),
              ("expr", Json::string(p.2)),
              ("status", Json::string(status)),
              ("cost_used", Json::number(rep.cost_used.to_double())),
              ("max_static_cost", Json::number(prog.cost_estimate().max_cost.to_double())),
              ("waiting_for", Json::array(waiting.map(Json::string))),
              ("residual", Json::string(residual)),
            ]),
          ),
        )
      }
      Err(e) => {
        denied = denied + 1
        results.push(
          Json::object(
            Map([
              ("id", Json::string(p.0)),
              ("title", Json::string(p.1)),
              ("expr", Json::string(p.2)),
              ("status", Json::string("ERROR")),
              ("error", Json::string(Debug::to_repr(e).to_string())),
            ]),
          ),
        )
      }
    }
  }
  let verdict = if denied > 0 {
    "BLOCKED"
  } else if pending > 0 {
    "REQUIRE_HUMAN_APPROVAL"
  } else {
    "APPROVED"
  }
  Json::object(
    Map([
      ("ok", Json::boolean(true)),
      ("verdict", Json::string(verdict)),
      ("policies", Json::array(results)),
    ]),
  ).stringify()
}

///|
fn fold_i64_to_i32(x : Int64) -> Int32 {
  let lo = (x & 0xffffffffL).to_int()
  let hi = ((x >> 32) & 0xffffffffL).to_int()
  lo ^ hi
}

///|
#export_name("arenaRun")
pub fn arena_run(workload_id : Int32, iters : Int32) -> Int32 {
  fold_i64_to_i32(@cel.arena_run_workload(workload_id, iters))
}
'''

ARENA_MOON_PKG = """import {
  "XinOrigin/moon_cel" @cel,
}

options(
  link: {
    "wasm": {
      "exports": ["arena_run"],
    },
    "wasm-gc": {
      "exports": ["arena_run"],
    },
  },
)
"""

ARENA_MBT = """///|
fn fold_i64_to_i32(x : Int64) -> Int32 {
  let lo = (x & 0xffffffffL).to_int()
  let hi = ((x >> 32) & 0xffffffffL).to_int()
  lo ^ hi
}

///|
pub fn arena_run(workload_id : Int32, iters : Int32) -> Int32 {
  fold_i64_to_i32(@cel.arena_run_workload(workload_id, iters))
}
"""


def wrap_umd(raw_js: str) -> str:
    m = re.search(r"export\s*\{([^}]*)\}\s*;?\s*$", raw_js)
    if not m:
        raise RuntimeError("Could not locate trailing ESM export { ... } in MoonBit JS output")
    body = raw_js[: m.start()]
    pairs: list[str] = []
    for item in m.group(1).split(","):
        tok = item.strip()
        if not tok:
            continue
        if " as " in tok:
            src_name, alias = [p.strip() for p in tok.split(" as ", 1)]
            pairs.append(f"    {alias}: {src_name},")
        else:
            pairs.append(f"    {tok}: {tok},")
    export_obj = "{\n" + "\n".join(pairs) + "\n  }"
    return (
        "/* Built from XinOrigin/moon_cel via MoonBit --target js --release */\n"
        "(function (root, factory) {\n"
        "  if (typeof module === 'object' && module.exports) {\n"
        "    module.exports = factory();\n"
        "  } else {\n"
        "    root.MoonCelWeb = factory();\n"
        "  }\n"
        "}(typeof globalThis !== 'undefined' ? globalThis : this, function () {\n"
        + body
        + "\n  return "
        + export_obj
        + ";\n"
        "}));\n"
    )


def main() -> int:
    moon_cmd, env = resolve_moon_env()
    web_dir = REPO_ROOT / TMP_WEB_PKG
    arena_dir = REPO_ROOT / TMP_ARENA_PKG
    docs_dir = REPO_ROOT / "docs"
    docs_dir.mkdir(parents=True, exist_ok=True)

    def cleanup() -> None:
        shutil.rmtree(web_dir, ignore_errors=True)
        shutil.rmtree(arena_dir, ignore_errors=True)

    atexit.register(cleanup)
    cleanup()

    # 1. Build JS release bundle
    web_dir.mkdir(parents=True, exist_ok=True)
    (web_dir / "moon.pkg").write_text(WEB_MOON_PKG, encoding="utf-8")
    (web_dir / "web.mbt").write_text(WEB_MBT, encoding="utf-8")
    run_cmd([moon_cmd, "build", TMP_WEB_PKG, "--target", "js", "--release"], env)
    js_src = REPO_ROOT / "_build" / "js" / "release" / "build" / TMP_WEB_PKG / f"{TMP_WEB_PKG}.js"
    js_dest = docs_dir / "moon_cel_web.js"
    js_dest.write_text(wrap_umd(js_src.read_text(encoding="utf-8")), encoding="utf-8")

    # 2. Build zero-import WasmGC and Wasm 1.0 release binaries
    arena_dir.mkdir(parents=True, exist_ok=True)
    (arena_dir / "moon.pkg").write_text(ARENA_MOON_PKG, encoding="utf-8")
    (arena_dir / "arena.mbt").write_text(ARENA_MBT, encoding="utf-8")

    gc_dest = docs_dir / "moon_cel_arena_gc.wasm"
    w1_dest = docs_dir / "moon_cel_arena_wasm.wasm"
    for target, dest in [("wasm-gc", gc_dest), ("wasm", w1_dest)]:
        run_cmd([moon_cmd, "build", TMP_ARENA_PKG, "--target", target, "--release"], env)
        built = REPO_ROOT / "_build" / target / "release" / "build" / TMP_ARENA_PKG / f"{TMP_ARENA_PKG}.wasm"
        shutil.copyfile(built, dest)

    # 3. Verify all 3 artifacts in Node.js (zero imports + BIT_EXACT checksums across all 5 workloads)
    verify_js = r"""
const fs = require('fs');
const api = require(process.argv[1]);
const gcPath = process.argv[2];
const w1Path = process.argv[3];

(async () => {
  const ver = api.libraryVersion();
  const pg = JSON.parse(api.evalPlayground(
    "request.env == 'prod' && user.clearance >= 3 && user.mfa_verified",
    JSON.stringify({ request: { env: 'prod' }, user: { clearance: 5 } }),
    "user.mfa_verified",
    100000
  ));
  if (!pg.ok || pg.residual !== 'user.mfa_verified') {
    throw new Error('Playground partial eval failed: ' + JSON.stringify(pg));
  }
  const suite = JSON.parse(api.evalGuardrailSuite(
    JSON.stringify({
      tool: { name: 'deploy_prod', category: 'deploy', command: 'rollout', target_host: 'k8s.internal.corp', estimated_cost_usd: 15.0, paths: ['deploy.yaml'] },
      agent: { agent_id: 'sre-1', env: 'prod', trust_tier: 4, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T23:00:00Z' }
    }),
    "agent.human_approved"
  ));
  if (!suite.ok || suite.verdict !== 'REQUIRE_HUMAN_APPROVAL') {
    throw new Error('Guardrail suite failed: ' + JSON.stringify(suite));
  }
  console.log('WEB_BUNDLE_OK', 'v' + ver, 'residual=' + pg.residual, 'verdict=' + suite.verdict);

  const gcBytes = fs.readFileSync(gcPath);
  const w1Bytes = fs.readFileSync(w1Path);
  const gcMod = await WebAssembly.compile(gcBytes);
  const w1Mod = await WebAssembly.compile(w1Bytes);
  const gcImports = WebAssembly.Module.imports(gcMod);
  const w1Imports = WebAssembly.Module.imports(w1Mod);
  if (gcImports.length !== 0) {
    throw new Error('Expected 0 WasmGC imports, got: ' + JSON.stringify(gcImports));
  }
  if (w1Imports.length !== 0) {
    throw new Error('Expected 0 Wasm 1.0 imports, got: ' + JSON.stringify(w1Imports));
  }
  const gc = (await WebAssembly.instantiate(gcMod, {})).exports;
  const w1 = (await WebAssembly.instantiate(w1Mod, {})).exports;

  const checksums = [];
  for (let id = 0; id < 5; id++) {
    const cGc = gc.arena_run(id, 5);
    const cW1 = w1.arena_run(id, 5);
    const cJs = api.arenaRun(id, 5);
    if (cGc !== cW1 || cGc !== cJs) {
      throw new Error(`3-backend parity mismatch on workload ${id}: gc=${cGc} wasm=${cW1} js=${cJs}`);
    }
    checksums.push(cGc);
  }
  console.log(
    'ARENA_3BACKEND_OK',
    'parity=BIT_EXACT',
    'workloads=5',
    'gc_bytes=' + gcBytes.length,
    'wasm_bytes=' + w1Bytes.length,
    'js_bytes=' + fs.statSync(process.argv[1]).size,
    'checksums=' + JSON.stringify(checksums)
  );
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
"""
    out = run_cmd(["node", "-e", verify_js, str(js_dest), str(gc_dest), str(w1_dest)], env)
    print(out.strip())
    return 0


if __name__ == "__main__":
    sys.exit(main())
