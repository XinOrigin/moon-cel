#!/usr/bin/env python3
"""Build 3-backend browser & edge WasmGC/Wasm/JS artifacts for XinOrigin/moon_cel:
- docs/moon_cel_arena_gc.wasm   (--target wasm-gc --release, 0 JS imports, full String+Handle FFI + Arena)
- docs/moon_cel_arena_wasm.wasm (--target wasm --release, 0 JS imports, full String+Handle FFI + Arena)
- docs/moon_cel_web.js          (--target js --release, UMD JS engine for 3-backend comparison)
- npm/moon_cel_gc.wasm          (copy of zero-import WasmGC binary for zero-dep JS/TS/Edge SDK)

Verifies:
1. 0 host imports on both WasmGC and Wasm 1.0 binaries.
2. Live dynamic CEL compilation (`cel_compile_handle`), pre-compiled handle evaluation (`cel_eval_handle`),
   dynamic playground (`cel_eval_playground`), and cached AI Agent guardrail suite (`cel_eval_guardrail`)
   executing 100% INSIDE the 0-import WasmGC & Wasm 1.0 binaries.
3. BIT_EXACT identical checksums across WasmGC, Wasm 1.0, and JS on all 5 CEL Arena workloads.
"""

from __future__ import annotations

import atexit
import base64
import hashlib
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
TMP_ARENA_PKG = "_wasm_cel_tmp"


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
        if cand.is_file() and (os.name == "nt" or os.access(cand, os.X_OK)):
            env["PATH"] = str(cand.parent) + os.pathsep + env.get("PATH", "")
            if not env.get("MOON_HOME"):
                env["MOON_HOME"] = str(home)
            return str(cand), env
    raise FileNotFoundError("Could not locate 'moon' executable.")


def resolve_node_bin() -> str:
    exe_name = "node.exe" if os.name == "nt" else "node"
    node_bin = shutil.which(exe_name) or shutil.which("node")
    if not node_bin:
        raise FileNotFoundError("Could not locate 'node' executable on PATH.")
    return node_bin


def run_cmd(cmd: list[str], env: dict[str, str]) -> str:
    proc = subprocess.run(
        cmd,
        cwd=str(REPO_ROOT),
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


SHARED_LOGIC_MBT = r'''///|
fn guardrail_env() -> @cel.TypeEnv {
  @cel.type_env()
    .with_schema("ToolCall", [
      ("name", @cel.t_string()),
      ("category", @cel.t_string()),
      ("command", @cel.t_string()),
      ("target_host", @cel.t_string()),
      ("estimated_cost_usd", @cel.t_double()),
      ("paths", @cel.t_list(@cel.t_string())),
    ])
    .with_schema("AgentContext", [
      ("agent_id", @cel.t_string()),
      ("env", @cel.t_string()),
      ("trust_tier", @cel.t_int()),
      ("human_approved", @cel.t_bool()),
      ("allowed_tools", @cel.t_list(@cel.t_string())),
      ("timestamp", @cel.t_string()),
    ])
    .with_var("tool", @cel.t_object("ToolCall"))
    .with_var("agent", @cel.t_object("AgentContext"))
}

///|
fn guardrail_specs() -> Array[(String, String, String)] {
  [
    (
      "mcp-no-destructive-shell",
      "Block destructive shell commands unconditionally",
      "!has(tool.command) || !tool.command.matches(r'(?is)(\\brm\\s+(?:-[a-z]*(?:r[a-z]*f|f[a-z]*r)[a-z]*|(?:-r|--recursive)(?:\\s+\\S+)*\\s+(?:-f|--force)|(?:-f|--force)(?:\\s+\\S+)*\\s+(?:-r|--recursive)|(?:-[a-z]*r[a-z]*|--recursive)\\s+/)|\\bmkfs(?:\\.[a-z0-9]+)?\\b|\\bdd\\s+if=|\\b(?:curl|wget)\\b.*\\|\\s*(?:ba|z|da|k|a)?sh\\b)')",
    ),
    (
      "mcp-no-secret-exfil",
      "Prevent reading credential files or exfiltrating to unapproved hosts",
      "tool.paths.all(p, !p.matches(r'(?i)(\\.env|id_rsa|credentials|secret|\\.aws/)')) && (tool.target_host == '' || (size(tool.target_host) <= 253 && tool.target_host.matches(r'(?i)^(?:api\\.github\\.com|(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.)+internal\\.corp)$')))",
    ),
    (
      "mcp-budget-and-allowlist",
      "Enforce tool allowlist, trust tier, and per-call USD spend cap",
      "cel.bind(cost, tool.estimated_cost_usd, tool.name in agent.allowed_tools && cost >= 0.0 && (cost <= 2.50 || (agent.trust_tier >= 3 && agent.human_approved)))",
    ),
    (
      "mcp-business-hours-prod",
      "Require human approval for production mutations outside 08:00-20:00 UTC",
      "agent.env != 'prod' || (has(agent.timestamp) && cel.bind(hr, timestamp(agent.timestamp).getHours(), hr >= 8 && hr < 20)) || agent.human_approved",
    ),
  ]
}

///|
let cached_guardrails : Array[(String, String, String, @cel.Program)] = []

///|
fn get_compiled_guardrails() -> Array[(String, String, String, @cel.Program)] {
  let specs = guardrail_specs()
  if cached_guardrails.is_empty() {
    let env = guardrail_env()
    for p in specs {
      match @cel.compile(p.2, env~) {
        Ok(pr) => cached_guardrails.push((p.0, p.1, p.2, pr))
        Err(e) => abort("guardrail policy '\{p.0}' failed to compile: \{e.display()}")
      }
    }
  }
  if cached_guardrails.length() != specs.length() {
    abort("guardrail cache count mismatch")
  }
  cached_guardrails
}

///|
fn parse_unknowns_csv(unknowns_csv : String) -> Array[String] {
  let unknowns : Array[String] = []
  if !unknowns_csv.trim().is_empty() {
    for part in unknowns_csv.split(",") {
      let t = part.trim().to_owned()
      if !t.is_empty() {
        unknowns.push(t)
      }
    }
  }
  unknowns
}

///|
fn eval_playground_list(
  expr_src : String,
  context_json : String,
  unknowns : Array[String],
  max_cost : Int64,
) -> String {
  if max_cost <= 0L {
    return Json::object(
      Map([
        ("ok", Json::boolean(false)),
        ("error", Json::string("max_cost must be positive")),
      ]),
    ).stringify()
  }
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
  let est = prog.cost_estimate()
  let stats = prog.optimize_stats()
  let lim = @cel.eval_limits(max_cost, 128)
  let eval_res = if unknowns.is_empty() {
    if context_json.trim().is_empty() {
      prog.eval(@cel.activation(), limits=lim)
    } else {
      prog.eval_json(context_json, limits=lim)
    }
  } else {
    prog.eval_json_partial(context_json, unknowns, limits=lim)
  }
  match eval_res {
    Ok(rep) => {
      let residual_str = match rep.residual {
        Some(r) => r.pretty()
        None => ""
      }
      Json::object(
        Map([
          ("ok", Json::boolean(true)),
          ("static_type", Json::string(prog.result_type().display())),
          ("min_cost", Json::number(est.min_cost.to_double())),
          ("max_cost", Json::number(est.max_cost.to_double())),
          ("folded_nodes", Json::number(stats.folded_nodes.to_double())),
          (
            "eliminated_branches",
            Json::number(stats.eliminated_branches.to_double()),
          ),
          ("optimized_expr", Json::string(prog.pretty_optimized())),
          ("value_display", Json::string(rep.value.display())),
          ("value_json", rep.value.to_json()),
          ("cost_used", Json::number(rep.cost_used.to_double())),
          ("steps", Json::number(rep.steps.to_double())),
          ("residual", Json::string(residual_str)),
          ("error", Json::string("")),
        ]),
      ).stringify()
    }
    Err(e) =>
      Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("static_type", Json::string(prog.result_type().display())),
          ("min_cost", Json::number(est.min_cost.to_double())),
          ("max_cost", Json::number(est.max_cost.to_double())),
          ("folded_nodes", Json::number(stats.folded_nodes.to_double())),
          (
            "eliminated_branches",
            Json::number(stats.eliminated_branches.to_double()),
          ),
          ("optimized_expr", Json::string(prog.pretty_optimized())),
          ("error", Json::string(e.display())),
        ]),
      ).stringify()
  }
}

///|
fn eval_playground_impl(
  expr_src : String,
  context_json : String,
  unknowns_csv : String,
  max_cost : Int64,
) -> String {
  eval_playground_list(
    expr_src,
    context_json,
    parse_unknowns_csv(unknowns_csv),
    max_cost,
  )
}
///|
fn eval_guardrail_impl(context_json : String, unknowns_csv : String) -> String {
  let base_act = match @cel.activation_from_json(context_json) {
    Ok(a) => a
    Err(e) =>
      return Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("error", Json::string(e.display())),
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
  let compiled = get_compiled_guardrails()
  let results : Array[Json] = []
  let mut denied = 0
  let mut pending = 0
  for item in compiled {
    let prog = item.3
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
              ("id", Json::string(item.0)),
              ("title", Json::string(item.1)),
              ("expr", Json::string(item.2)),
              ("status", Json::string(status)),
              ("cost_used", Json::number(rep.cost_used.to_double())),
              (
                "max_static_cost",
                Json::number(prog.cost_estimate().max_cost.to_double()),
              ),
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
              ("id", Json::string(item.0)),
              ("title", Json::string(item.1)),
              ("expr", Json::string(item.2)),
              ("status", Json::string("ERROR")),
              ("error", Json::string(e.display())),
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
fn mix64(acc : Int64, x : Int64) -> Int64 {
  ((acc ^ x) * 6364136223846793005L) + 1442695040888963407L
}

///|
fn fold_i64_to_i32(x : Int64) -> Int32 {
  let lo = (x & 0xffffffffL).to_int()
  let hi = ((x >> 32) & 0xffffffffL).to_int()
  lo ^ hi
}

///|
fn arena_run_impl(workload_id : Int32, iters : Int32) -> Int32 {
  let n = if iters <= 0 { 1 } else { iters }
  let mut acc = 0x517cc1b727220a95L
  match workload_id {
    0 => {
      let src = "agent.env == 'prod' && (1 + 2 * 3 == 7) && tool.paths.all(p, !p.matches(r'(?i)(\\.env|secret|id_rsa)')) && (tool.estimated_cost_usd <= 2.50 || agent.human_approved)"
      let env = guardrail_env()
      for i in 0..<n {
        match @cel.compile(src, env~) {
          Ok(p) => {
            acc = mix64(acc, p.cost_estimate().max_cost)
            acc = mix64(
              acc,
              p.optimize_stats().folded_nodes.to_int64() + i.to_int64(),
            )
          }
          Err(_) => acc = mix64(acc, -1L)
        }
      }
    }
    1 => {
      let src = "tool.name in agent.allowed_tools && !tool.command.matches(r'(?i)(rm\\s+-rf|curl.*\\|\\s*sh)') && cel.bind(h, timestamp(agent.timestamp).getHours(), h >= 8 && h < 20) && (tool.estimated_cost_usd <= 2.5 || agent.human_approved)"
      let prog = @cel.compile(src, env=guardrail_env()).unwrap()
      let act = @cel.activation_from_json(
        "{\"tool\":{\"name\":\"git_diff\",\"category\":\"vcs\",\"command\":\"git diff HEAD~1\",\"target_host\":\"api.github.com\",\"estimated_cost_usd\":0.15,\"paths\":[\"src/main.mbt\"]},\"agent\":{\"agent_id\":\"agt-7\",\"env\":\"prod\",\"trust_tier\":3,\"human_approved\":false,\"allowed_tools\":[\"read_file\",\"git_diff\",\"run_tests\"],\"timestamp\":\"2026-12-07T14:30:00Z\"}}",
      ).unwrap()
      for i in 0..<n {
        let rep = prog.eval(act).unwrap()
        let bit = if rep.value == @cel.val_bool(true) { 1L } else { 0L }
        acc = mix64(acc, rep.cost_used + bit + i.to_int64())
      }
    }
    2 => {
      let src = "pod.containers.all(c, !c.?privileged.orValue(false) && c.image.startsWith('gcr.io/corp/') && c.cpu_millis <= 2000) && pod.containers.map(c, c.cpu_millis).filter(m, m >= 500).size() >= 2 && !pod.volumes.exists(v, v.type == 'hostPath')"
      let prog = @cel.compile(src).unwrap()
      let act = @cel.activation_from_json(
        "{\"pod\":{\"containers\":[{\"name\":\"api\",\"privileged\":false,\"image\":\"gcr.io/corp/api:v2\",\"cpu_millis\":1000},{\"name\":\"worker\",\"privileged\":false,\"image\":\"gcr.io/corp/worker:v2\",\"cpu_millis\":1500},{\"name\":\"sidecar\",\"image\":\"gcr.io/corp/envoy:v1\",\"cpu_millis\":250}],\"volumes\":[{\"name\":\"cfg\",\"type\":\"configMap\"},{\"name\":\"tmp\",\"type\":\"emptyDir\"}]}}",
      ).unwrap()
      for i in 0..<n {
        let rep = prog.eval(act).unwrap()
        let bit = if rep.value == @cel.val_bool(true) { 1L } else { 0L }
        acc = mix64(acc, rep.steps + bit + i.to_int64())
      }
    }
    3 => {
      let src = "request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && device.trusted && user.mfa_verified))"
      let prog = @cel.compile(src).unwrap()
      let act = @cel.activation_from_json(
        "{\"request\":{\"env\":\"prod\"},\"user\":{\"role\":\"sre\",\"clearance\":4},\"device\":{}}",
      )
        .unwrap()
        .with_unknown("device.trusted")
        .with_unknown("user.mfa_verified")
      for i in 0..<n {
        let rep = prog.eval_partial(act).unwrap()
        let rlen = match rep.residual {
          Some(r) => r.pretty().length().to_int64()
          None => 0L
        }
        acc = mix64(acc, rlen + rep.cost_used + i.to_int64())
      }
    }
    _ => {
      let src = "!'aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'.matches('^(a+)+b$') && string(base64.decode(base64.encode(b'moon-cel-wasm'))).upperAscii().split('-').join('_') == 'MOON_CEL_WASM' && math.greatest(10, 42, 7) == 42"
      let prog = @cel.compile(src).unwrap()
      let act = @cel.activation()
      for i in 0..<n {
        let rep = prog.eval(act).unwrap()
        let bit = if rep.value == @cel.val_bool(true) { 1L } else { 0L }
        acc = mix64(acc, rep.cost_used + bit + i.to_int64())
      }
    }
  }
  fold_i64_to_i32(acc)
}
'''

WEB_MOON_PKG = """import {
  "XinOrigin/moon_cel" @cel,
  "XinOrigin/moon_cel/runtime",
}

pkgtype(kind: "foreign_library")
"""

WEB_MBT = SHARED_LOGIC_MBT + r'''
///|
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
  eval_playground_impl(expr_src, context_json, unknowns_csv, max_cost.to_int64())
}

///|
#export_name("evalGuardrailSuite")
pub fn eval_guardrail_suite(
  context_json : String,
  unknowns_csv : String,
) -> String {
  eval_guardrail_impl(context_json, unknowns_csv)
}

///|
#export_name("arenaRun")
pub fn arena_run(workload_id : Int32, iters : Int32) -> Int32 {
  arena_run_impl(workload_id, iters)
}
'''

WASM_MOON_PKG = """import {
  "moonbitlang/core/encoding/utf8",
  "moonbitlang/core/json",
  "XinOrigin/moon_cel" @cel,
  "XinOrigin/moon_cel/runtime",
}

options(
  link: {
    "wasm": {
      "exports": [
        "in_begin",
        "in_push_u32",
        "in_push_byte",
        "out_len",
        "out_byte",
        "out_u32",
        "cel_compile_handle",
        "cel_eval_handle",
        "cel_free_handle",
        "cel_eval_playground",
        "cel_eval_guardrail",
        "arena_run",
      ],
    },
    "wasm-gc": {
      "exports": [
        "in_begin",
        "in_push_u32",
        "in_push_byte",
        "out_len",
        "out_byte",
        "out_u32",
        "cel_compile_handle",
        "cel_eval_handle",
        "cel_free_handle",
        "cel_eval_playground",
        "cel_eval_guardrail",
        "arena_run",
      ],
    },
  },
)
"""

WASM_MBT = SHARED_LOGIC_MBT + r'''
///|
priv struct HandleSlot {
  mut gen : Int32
  mut prog : @cel.Program?
}

///|
let max_handle_slots : Int32 = 65536

///|
let handle_slot_mask : Int32 = 0xffff

///|
let handle_gen_mask : Int32 = 0x7fff

///|
priv struct WasmState {
  mut in_buf : FixedArray[Byte]
  mut in_cap : Int32
  mut in_pos : Int32
  mut out_buf : Bytes
  handles : Array[HandleSlot]
  free_handles : Array[Int32]
}

///|
let ws : WasmState = {
  in_buf: FixedArray::make(0, b'\x00'),
  in_cap: 0,
  in_pos: 0,
  out_buf: b"",
  handles: [],
  free_handles: [],
}

///|
fn decode_handle(handle : Int32) -> (Int32, Int32)? {
  if handle < 0 {
    return None
  }
  let slot = handle & handle_slot_mask
  let gen = (handle >> 16) & handle_gen_mask
  if gen <= 0 || slot < 0 || slot >= ws.handles.length() {
    return None
  }
  Some((slot, gen))
}

///|
fn set_out_str(s : String) -> Int32 {
  ws.out_buf = @utf8.encode(s)
  ws.out_buf.length()
}

///|
fn get_in_str() -> Result[String, String] {
  let bytes = Bytes::from_array(ws.in_buf[:ws.in_pos])
  ws.in_buf = FixedArray::make(0, b'\x00')
  ws.in_cap = 0
  ws.in_pos = 0
  let s = @utf8.decode(bytes[:]) catch {
    _ => return Err("input buffer is not valid UTF-8")
  }
  Ok(s)
}

///|
pub fn in_begin(len : Int32) -> Int32 {
  if len < 0 || len > 2_097_152 {
    return -1
  }
  ws.in_buf = FixedArray::make(len, b'\x00')
  ws.in_cap = len
  ws.in_pos = 0
  len
}

///|
pub fn in_push_u32(word : Int32) -> Int32 {
  if ws.in_pos + 4 > ws.in_cap {
    return -1
  }
  ws.in_buf[ws.in_pos] = (word & 0xff).to_byte()
  ws.in_buf[ws.in_pos + 1] = ((word >> 8) & 0xff).to_byte()
  ws.in_buf[ws.in_pos + 2] = ((word >> 16) & 0xff).to_byte()
  ws.in_buf[ws.in_pos + 3] = ((word >> 24) & 0xff).to_byte()
  ws.in_pos = ws.in_pos + 4
  ws.in_pos
}

///|
pub fn in_push_byte(b : Int32) -> Int32 {
  if ws.in_pos >= ws.in_cap {
    return -1
  }
  ws.in_buf[ws.in_pos] = (b & 0xff).to_byte()
  ws.in_pos = ws.in_pos + 1
  ws.in_pos
}

///|
pub fn out_len() -> Int32 {
  ws.out_buf.length()
}

///|
pub fn out_byte(idx : Int32) -> Int32 {
  if idx < 0 || idx >= ws.out_buf.length() {
    -1
  } else {
    ws.out_buf[idx].to_int()
  }
}

///|
pub fn out_u32(offset : Int32) -> Int32 {
  if offset < 0 || offset + 4 > ws.out_buf.length() {
    0
  } else {
    ws.out_buf[offset].to_int() |
    (ws.out_buf[offset + 1].to_int() << 8) |
    (ws.out_buf[offset + 2].to_int() << 16) |
    (ws.out_buf[offset + 3].to_int() << 24)
  }
}

///|
/// Compiles a CEL expression from the UTF-8 input buffer and caches the `Program` handle.
/// Returns `handle_id >= 0` on success (and writes metadata JSON to output), or `-1` on error.
pub fn cel_compile_handle() -> Int32 {
  let src = match get_in_str() {
    Ok(s) => s
    Err(msg) => {
      ignore(
        set_out_str(
          Json::object(
            Map([("ok", Json::boolean(false)), ("error", Json::string(msg))]),
          ).stringify(),
        ),
      )
      return -1
    }
  }
  match @cel.compile(src) {
    Ok(prog) => {
      let id = match ws.free_handles.pop() {
        Some(slot) => {
          let entry = ws.handles[slot]
          entry.prog = Some(prog)
          (entry.gen << 16) | slot
        }
        None => {
          if ws.handles.length() >= max_handle_slots {
            ignore(
              set_out_str(
                Json::object(
                  Map([
                    ("ok", Json::boolean(false)),
                    (
                      "error",
                      Json::string(
                        "program handle table capacity exceeded (65536)",
                      ),
                    ),
                  ]),
                ).stringify(),
              ),
            )
            return -1
          }
          let slot = ws.handles.length()
          ws.handles.push({ gen: 1, prog: Some(prog) })
          (1 << 16) | slot
        }
      }
      let est = prog.cost_estimate()
      let stats = prog.optimize_stats()
      ignore(
        set_out_str(
          Json::object(
            Map([
              ("ok", Json::boolean(true)),
              ("handle", Json::number(id.to_double())),
              ("static_type", Json::string(prog.result_type().display())),
              ("min_cost", Json::number(est.min_cost.to_double())),
              ("max_cost", Json::number(est.max_cost.to_double())),
              ("folded_nodes", Json::number(stats.folded_nodes.to_double())),
              ("optimized_expr", Json::string(prog.pretty_optimized())),
            ]),
          ).stringify(),
        ),
      )
      id
    }
    Err(e) => {
      ignore(
        set_out_str(
          Json::object(
            Map([
              ("ok", Json::boolean(false)),
              ("error", Json::string(e.display())),
            ]),
          ).stringify(),
        ),
      )
      -1
    }
  }
}

///|
/// Frees a previously compiled `Program` handle so its slot can be reused.
/// Returns `1` on free, or `0` if the handle is invalid, stale, or already freed.
pub fn cel_free_handle(handle : Int32) -> Int32 {
  let (slot, gen) = match decode_handle(handle) {
    Some(pair) => pair
    None => return 0
  }
  let entry = ws.handles[slot]
  if entry.gen != gen {
    return 0
  }
  match entry.prog {
    Some(_) => {
      entry.prog = None
      if entry.gen < handle_gen_mask {
        entry.gen = entry.gen + 1
        ws.free_handles.push(slot)
      } else {
        // Retire this slot permanently once 32,767 generations are exhausted to avoid ABA reuse.
        entry.gen = 0
      }
      1
    }
    None => 0
  }
}

///|
/// Evaluates a pre-compiled `Program` handle against JSON `{"ctx": {...}, "unknowns": [...]}`
/// from the input buffer without recompiling the CEL expression.
pub fn cel_eval_handle(handle_id : Int32, max_cost : Int32) -> Int32 {
  let (slot, gen) = match decode_handle(handle_id) {
    Some(pair) => pair
    None =>
      return set_out_str(
        Json::object(
          Map([
            ("ok", Json::boolean(false)),
            ("error", Json::string("invalid program handle")),
          ]),
        ).stringify(),
      )
  }
  let entry = ws.handles[slot]
  let prog = if entry.gen == gen {
    match entry.prog {
      Some(p) => p
      None =>
        return set_out_str(
          Json::object(
            Map([
              ("ok", Json::boolean(false)),
              ("error", Json::string("program handle has been freed")),
            ]),
          ).stringify(),
        )
    }
  } else {
    return set_out_str(
      Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("error", Json::string("program handle has been freed")),
        ]),
      ).stringify(),
    )
  }
  let raw = match get_in_str() {
    Ok(s) => s
    Err(msg) =>
      return set_out_str(
        Json::object(
          Map([("ok", Json::boolean(false)), ("error", Json::string(msg))]),
        ).stringify(),
      )
  }
  let parsed = @json.parse(raw) catch {
    _ =>
      return set_out_str(
        Json::object(
          Map([
            ("ok", Json::boolean(false)),
            ("error", Json::string("invalid JSON payload")),
          ]),
        ).stringify(),
      )
  }
  let (ctx_json, unknowns) = match parsed {
    Object(obj) => {
      let ctx_str = match obj.get("ctx") {
        Some(String(s)) => if s.trim().is_empty() { "{}" } else { s }
        Some(c) => c.stringify()
        None => "{}"
      }
      let unks : Array[String] = []
      match obj.get("unknowns") {
        Some(Array(arr)) =>
          for u in arr {
            match u {
              String(s) => unks.push(s)
              _ => ()
            }
          }
        Some(String(csv)) =>
          if !csv.trim().is_empty() {
            for part in csv.split(",") {
              let t = part.trim().to_owned()
              if !t.is_empty() {
                unks.push(t)
              }
            }
          }
        _ => ()
      }
      (ctx_str, unks)
    }
    _ => ("{}", [])
  }
  if max_cost <= 0 {
    return set_out_str(
      Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("error", Json::string("max_cost must be positive")),
        ]),
      ).stringify(),
    )
  }
  let lim = @cel.eval_limits(max_cost.to_int64(), 128)
  let res = if unknowns.is_empty() {
    prog.eval_json(ctx_json, limits=lim)
  } else {
    prog.eval_json_partial(ctx_json, unknowns, limits=lim)
  }
  match res {
    Ok(rep) => {
      let residual_str = match rep.residual {
        Some(r) => r.pretty()
        None => ""
      }
      set_out_str(
        Json::object(
          Map([
            ("ok", Json::boolean(true)),
            ("value_display", Json::string(rep.value.display())),
            ("value_json", rep.value.to_json()),
            ("cost_used", Json::number(rep.cost_used.to_double())),
            ("steps", Json::number(rep.steps.to_double())),
            ("residual", Json::string(residual_str)),
            ("error", Json::string("")),
          ]),
        ).stringify(),
      )
    }
    Err(e) =>
      set_out_str(
        Json::object(
          Map([
            ("ok", Json::boolean(false)),
            ("error", Json::string(e.display())),
          ]),
        ).stringify(),
      )
  }
}

///|
/// Dynamic one-shot playground call from JSON `{"expr":"...", "ctx":"...", "unknowns":"..."}`.
pub fn cel_eval_playground(max_cost : Int32) -> Int32 {
  let raw = match get_in_str() {
    Ok(s) => s
    Err(msg) =>
      return set_out_str(
        Json::object(
          Map([("ok", Json::boolean(false)), ("error", Json::string(msg))]),
        ).stringify(),
      )
  }
  let parsed = @json.parse(raw) catch {
    _ =>
      return set_out_str(
        Json::object(
          Map([
            ("ok", Json::boolean(false)),
            ("error", Json::string("invalid playground request JSON")),
          ]),
        ).stringify(),
      )
  }
  match parsed {
    Object(obj) => {
      let expr = match obj.get("expr") {
        Some(String(s)) => s
        _ => ""
      }
      let ctx = match obj.get("ctx") {
        Some(String(s)) => s
        Some(other) => other.stringify()
        None => "{}"
      }
      let unks : Array[String] = match obj.get("unknowns") {
        Some(Array(arr)) => {
          let out : Array[String] = []
          for u in arr {
            match u {
              String(s) => out.push(s)
              _ => ()
            }
          }
          out
        }
        Some(String(s)) => parse_unknowns_csv(s)
        _ => []
      }
      set_out_str(eval_playground_list(expr, ctx, unks, max_cost.to_int64()))
    }
    _ =>
      set_out_str(
        Json::object(
          Map([
            ("ok", Json::boolean(false)),
            ("error", Json::string("playground payload must be JSON object")),
          ]),
        ).stringify(),
      )
  }
}

///|
/// Evaluates the 4 cached AI Agent MCP guardrail policies against JSON `{"ctx":"...", "unknowns":"..."}`.
pub fn cel_eval_guardrail() -> Int32 {
  let raw = match get_in_str() {
    Ok(s) => s
    Err(msg) =>
      return set_out_str(
        Json::object(
          Map([("ok", Json::boolean(false)), ("error", Json::string(msg))]),
        ).stringify(),
      )
  }
  let parsed = @json.parse(raw) catch {
    _ =>
      return set_out_str(
        Json::object(
          Map([
            ("ok", Json::boolean(false)),
            ("error", Json::string("invalid guardrail request JSON")),
          ]),
        ).stringify(),
      )
  }
  match parsed {
    Object(obj) => {
      let ctx = match obj.get("ctx") {
        Some(String(s)) => s
        Some(other) => other.stringify()
        None => "{}"
      }
      let unks = match obj.get("unknowns") {
        Some(String(s)) => s
        _ => ""
      }
      set_out_str(eval_guardrail_impl(ctx, unks))
    }
    _ =>
      set_out_str(
        Json::object(
          Map([
            ("ok", Json::boolean(false)),
            ("error", Json::string("guardrail payload must be JSON object")),
          ]),
        ).stringify(),
      )
  }
}

///|
pub fn arena_run(workload_id : Int32, iters : Int32) -> Int32 {
  arena_run_impl(workload_id, iters)
}
'''


def read_upstream_core_notice_comment() -> str:
    notice_text = (REPO_ROOT / "NOTICE").read_text(encoding="utf-8")
    m = re.search(
        r"BEGIN UPSTREAM `moonbitlang/core` NOTICE.*?={10,}\n(.*?)\n={10,}\nEND UPSTREAM",
        notice_text,
        re.S,
    )
    if not m:
        raise ValueError(
            f"Missing verbatim upstream moonbitlang/core NOTICE block in {REPO_ROOT / 'NOTICE'}"
        )
    core_notice = m.group(1).strip()
    for required in (
        "International Digital Economy Academy",
        "The Go Authors",
        "Redistribution and use in source and binary forms",
        "THIS SOFTWARE IS PROVIDED",
    ):
        if required not in core_notice:
            raise ValueError(f"Upstream NOTICE block missing required clause: {required!r}")
    unicode_m = re.search(
        r"BEGIN UPSTREAM Unicode, Inc\. Data Files Notice.*?={10,}\n(.*?)\n={10,}\nEND UPSTREAM",
        notice_text,
        re.S,
    )
    if not unicode_m:
        raise ValueError(f"Missing verbatim Unicode-3.0 NOTICE block in {REPO_ROOT / 'NOTICE'}")
    unicode_notice = unicode_m.group(1).strip()
    for required in ("UNICODE LICENSE V3", "Copyright © 1991-2026 Unicode, Inc."):
        if required not in unicode_notice:
            raise ValueError(f"Unicode NOTICE block missing required clause: {required!r}")
    safe_lines = [line.replace("*/", "* /") for line in core_notice.splitlines()]
    comment_body = "\n".join(f" * {line}" if line else " *" for line in safe_lines)
    unicode_lines = [line.replace("*/", "* /") for line in unicode_notice.splitlines()]
    unicode_body = "\n".join(f" * {line}" if line else " *" for line in unicode_lines)
    return (
        "/* Built from XinOrigin/moon_cel via MoonBit --target js --release (Apache-2.0).\n"
        " * Includes IANA TZDB transition data (public domain); see the accompanying NOTICE.\n"
        " * Includes Unicode 17.0.0 character tables derived from Go stdlib `unicode`\n"
        " * (Copyright 2009 The Go Authors, BSD-3-Clause, reproduced below) under Unicode-3.0:\n"
        " *\n"
        + unicode_body
        + "\n *\n"
        " * Includes compiled code from moonbitlang/core (https://github.com/moonbitlang/core),\n"
        " * licensed under Apache License 2.0 with the following verbatim upstream NOTICE\n"
        " * and third-party BSD/MIT/SunPro/Zlib attributions retained under Apache-2.0 §4(d):\n"
        " *\n"
        + comment_body
        + "\n */\n"
    )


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
        read_upstream_core_notice_comment()
        + "(function (root, factory) {\n"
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


def bind_playground_assets(html: str, assets: dict[str, Path], version: str) -> str:
    """Bind the page to the exact verified build, independently for each backend."""
    def integrity(name: str) -> str:
        digest = hashlib.sha256(assets[name].read_bytes()).digest()
        return "sha256-" + base64.b64encode(digest).decode("ascii")

    substitutions = (
        (r'(<script src="moon_cel_web\.js" integrity=")[^"]+(")', integrity("js")),
        (r"(const wasmGcIntegrity = ')[^']+(')", integrity("gc")),
        (r"(const wasm1Integrity = ')[^']+(')", integrity("wasm")),
        (r"(const releaseVersion = ')[^']+(')", version),
    )
    for pattern, value in substitutions:
        html, count = re.subn(pattern, lambda match: match[1] + value + match[2], html)
        if count != 1:
            raise ValueError(f"Expected exactly one Playground pin matching {pattern}")
    return html


def main() -> int:
    moon_cmd, env = resolve_moon_env()
    node_cmd = resolve_node_bin()
    web_dir = REPO_ROOT / TMP_WEB_PKG
    wasm_dir = REPO_ROOT / TMP_ARENA_PKG
    docs_dir = REPO_ROOT / "docs"
    npm_dir = REPO_ROOT / "npm"
    docs_dir.mkdir(parents=True, exist_ok=True)
    npm_dir.mkdir(parents=True, exist_ok=True)
    stage_dir = REPO_ROOT / "_build" / "_web_demo_stage"

    def cleanup() -> None:
        shutil.rmtree(web_dir, ignore_errors=True)
        shutil.rmtree(wasm_dir, ignore_errors=True)
        shutil.rmtree(stage_dir, ignore_errors=True)

    atexit.register(cleanup)
    cleanup()
    stage_dir.mkdir(parents=True, exist_ok=True)

    # 1. Build JS release bundle into staging first
    web_dir.mkdir(parents=True, exist_ok=True)
    (web_dir / "moon.pkg").write_text(WEB_MOON_PKG, encoding="utf-8")
    (web_dir / "web.mbt").write_text(WEB_MBT, encoding="utf-8")
    run_cmd([moon_cmd, "build", TMP_WEB_PKG, "--target", "js", "--release"], env)
    js_src = REPO_ROOT / "_build" / "js" / "release" / "build" / TMP_WEB_PKG / f"{TMP_WEB_PKG}.js"
    js_stage = stage_dir / "moon_cel_web.js"
    js_stage.write_text(wrap_umd(js_src.read_text(encoding="utf-8")), encoding="utf-8")

    # 2. Build zero-import WasmGC and Wasm 1.0 release binaries into staging first
    wasm_dir.mkdir(parents=True, exist_ok=True)
    (wasm_dir / "moon.pkg").write_text(WASM_MOON_PKG, encoding="utf-8")
    (wasm_dir / "wasm_ffi.mbt").write_text(WASM_MBT, encoding="utf-8")

    gc_stage = stage_dir / "moon_cel_arena_gc.wasm"
    w1_stage = stage_dir / "moon_cel_arena_wasm.wasm"
    for target, dest in [("wasm-gc", gc_stage), ("wasm", w1_stage)]:
        run_cmd([moon_cmd, "build", TMP_ARENA_PKG, "--target", target, "--release"], env)
        built = REPO_ROOT / "_build" / target / "release" / "build" / TMP_ARENA_PKG / f"{TMP_ARENA_PKG}.wasm"
        shutil.copyfile(built, dest)

    # 3. Verify all 3 artifacts + live WasmGC/Wasm String & Handle FFI + BIT_EXACT parity in Node.js
    verify_js = r"""
const fs = require('fs');
const api = require(process.argv[1]);
const gcPath = process.argv[2];
const w1Path = process.argv[3];
const timezoneVectors = JSON.parse(fs.readFileSync(process.argv[4], 'utf8'));
if (timezoneVectors.length === 0) throw new Error('No timezone regression vectors');
function verifyTimezone(label, evaluate) {
  for (const { expression, expected } of timezoneVectors) {
    const res = evaluate(expression);
    if (res.ok !== (expected !== null) || (expected !== null
      ? res.value_json !== expected : !/InvalidTimezone/.test(res.error ?? ""))) {
      throw new Error(label + ' timezone regression: ' + expression +
        ' expected=' + JSON.stringify(expected) + ' result=' + JSON.stringify(res));
    }
  }
}

const enc = new TextEncoder();
const dec = new TextDecoder();

function pushStr(exp, str) {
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

function readOutStr(exp) {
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
  for (; i < len; i++) {
    out[i] = exp.out_byte(i) & 0xff;
  }
  return dec.decode(out);
}

(async () => {
  const gcBytes = fs.readFileSync(gcPath);
  const w1Bytes = fs.readFileSync(w1Path);
  const gcMod = await WebAssembly.compile(gcBytes);
  const w1Mod = await WebAssembly.compile(w1Bytes);
  if (WebAssembly.Module.imports(gcMod).length !== 0) {
    throw new Error('Expected 0 WasmGC imports');
  }
  if (WebAssembly.Module.imports(w1Mod).length !== 0) {
    throw new Error('Expected 0 Wasm 1.0 imports');
  }
  const gc = (await WebAssembly.instantiate(gcMod, {})).exports;
  const w1 = (await WebAssembly.instantiate(w1Mod, {})).exports;

  // Test LIVE dynamic WasmGC & Wasm 1.0 String + Handle FFI!
  for (const [label, exp] of [['wasm-gc', gc], ['wasm', w1]]) {
    // Bounds guard
    if (exp.in_begin(-1) !== -1 || exp.in_begin(3_000_000) !== -1) {
      throw new Error(label + ' in_begin bounds guard failed');
    }
    // 1) Pre-compiled handle compile + eval + partial eval
    pushStr(exp, "cel.bind(lvl, user.?level.orValue(0), env == 'prod' && lvl >= 3 && user.mfa_verified)");
    const h = exp.cel_compile_handle();
    if (h < 0) throw new Error(label + ' compile handle failed: ' + readOutStr(exp));
    pushStr(exp, JSON.stringify({ ctx: { env: 'prod', user: { level: 5 } }, unknowns: ['user.mfa_verified'] }));
    exp.cel_eval_handle(h, 100000);
    const hRes = JSON.parse(readOutStr(exp));
    if (!hRes.ok || typeof hRes.residual !== 'string'
      || !hRes.residual.includes('user.mfa_verified')
      || hRes.residual === 'user.mfa_verified') {
      throw new Error(label + ' handle partial eval failed: ' + JSON.stringify(hRes));
    }
    if (hRes.residual.includes('{')) {
      throw new Error(label + ' residual inlined a concrete container: ' + hRes.residual);
    }
    // Replaying the handle with the field supplied must agree with the original program,
    // and a non-bool value must still be rejected (that is what the guard is for).
    pushStr(exp, JSON.stringify({ ctx: { env: 'prod', user: { level: 5, mfa_verified: true } }, unknowns: [] }));
    exp.cel_eval_handle(h, 100000);
    const hAllow = JSON.parse(readOutStr(exp));
    if (!hAllow.ok || hAllow.value_json !== true) {
      throw new Error(label + ' handle replay (approved) failed: ' + JSON.stringify(hAllow));
    }
    pushStr(exp, JSON.stringify({ ctx: { env: 'prod', user: { level: 5, mfa_verified: 1 } }, unknowns: [] }));
    exp.cel_eval_handle(h, 100000);
    const hNonBool = JSON.parse(readOutStr(exp));
    if (hNonBool.ok !== false) {
      throw new Error(label + ' non-bool approval was accepted: ' + JSON.stringify(hNonBool));
    }
    // 1b) Free handle + idempotency + generation-tagged slot reuse + ABA protection
    if (exp.cel_free_handle(-1) !== 0 || exp.cel_free_handle(0) !== 0 || exp.cel_free_handle(9999) !== 0) {
      throw new Error(label + ' cel_free_handle bounds check failed');
    }
    if (exp.cel_free_handle(h) !== 1 || exp.cel_free_handle(h) !== 0) {
      throw new Error(label + ' cel_free_handle idempotency failed');
    }
    pushStr(exp, JSON.stringify({ ctx: {}, unknowns: [] }));
    exp.cel_eval_handle(h, 100000);
    const freedRes = JSON.parse(readOutStr(exp));
    if (freedRes.ok !== false || !freedRes.error) {
      throw new Error(label + ' eval on freed handle should return JSON error: ' + JSON.stringify(freedRes));
    }
    pushStr(exp, "1 + 2 == 3");
    const hReused = exp.cel_compile_handle();
    if ((hReused & 0xffff) !== (h & 0xffff) || (hReused >>> 16) !== ((h >>> 16) + 1) || hReused === h) {
      throw new Error(label + ' expected generation-tagged slot reuse from ' + h + ', got ' + hReused);
    }
    // Stale handle MUST NOT evaluate or free the reallocated slot (ABA defense)
    pushStr(exp, JSON.stringify({ ctx: {}, unknowns: [] }));
    exp.cel_eval_handle(h, 100000);
    const staleEvalRes = JSON.parse(readOutStr(exp));
    if (staleEvalRes.ok !== false) {
      throw new Error(label + ' stale handle eval succeeded on reused slot: ' + JSON.stringify(staleEvalRes));
    }
    if (exp.cel_free_handle(h) !== 0) {
      throw new Error(label + ' stale handle free corrupted reused slot');
    }
    pushStr(exp, JSON.stringify({ ctx: {}, unknowns: [] }));
    exp.cel_eval_handle(hReused, 100000);
    const liveRes = JSON.parse(readOutStr(exp));
    if (!liveRes.ok || liveRes.value_json !== true) {
      throw new Error(label + ' live reused handle broken after stale free: ' + JSON.stringify(liveRes));
    }
    if (exp.cel_free_handle(hReused) !== 1) {
      throw new Error(label + ' failed to free reused handle');
    }
    // 1c) Fail-closed max_cost <= 0 (0, -5, int32-overflowed 3000000000 | 0) on handle & playground
    for (const cheapOrLoop of ["lists.range(5).all(x, x >= 0)", "1 + 1"]) {
      pushStr(exp, cheapOrLoop);
      const hCost = exp.cel_compile_handle();
      if (hCost < 0) throw new Error(label + ' failed to compile handle for ' + cheapOrLoop);
      for (const badCost of [0, -5, 3000000000 | 0]) {
        pushStr(exp, JSON.stringify({ ctx: {}, unknowns: [] }));
        exp.cel_eval_handle(hCost, badCost);
        const fcHandle = JSON.parse(readOutStr(exp));
        if (fcHandle.ok !== false) {
          throw new Error(label + ' cel_eval_handle failed open on max_cost=' + badCost + ' expr=' + cheapOrLoop + ': ' + JSON.stringify(fcHandle));
        }
        pushStr(exp, JSON.stringify({ expr: cheapOrLoop, ctx: "{}", unknowns: "" }));
        exp.cel_eval_playground(badCost);
        const fcPg = JSON.parse(readOutStr(exp));
        if (fcPg.ok !== false) {
          throw new Error(label + ' cel_eval_playground failed open on max_cost=' + badCost + ' expr=' + cheapOrLoop + ': ' + JSON.stringify(fcPg));
        }
      }
      if (exp.cel_free_handle(hCost) !== 1) {
        throw new Error(label + ' failed to free hCost for ' + cheapOrLoop);
      }
    }
    // 2) Dynamic playground call (RE2 Unicode + WKT FloatValue + // comment + reserved select)
    const specParityExprs = [
      ["size('🚀🔥中文字') == 5 && !'aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'.matches('^(a+)+b$')", true],
      ["'É'.matches('(?i)é') && 'σ'.matches('(?i)^Σ$') && 'éΣ'.matches('^\\\\p{L}+$') && !'É'.matches('(?i)^[^é]$')", true],
      ["google.protobuf.FloatValue{value: 1.5} == 1.5 && type([1]) == list && type({'a': 1}) == map", true],
      ["// line comment\n{'type': 42}.type == 42", true],
    ];
    for (const [expr, expVal] of specParityExprs) {
      pushStr(exp, JSON.stringify({ expr, ctx: "{}", unknowns: [] }));
      exp.cel_eval_playground(100000);
      const pgRes = JSON.parse(readOutStr(exp));
      if (!pgRes.ok || pgRes.value_json !== expVal) {
        throw new Error(label + ' playground failed on ' + expr + ': ' + JSON.stringify(pgRes));
      }
      const jsSpec = JSON.parse(api.evalPlayground(expr, "{}", "", 100000));
      if (!jsSpec.ok || jsSpec.value_json !== expVal) {
        throw new Error('js playground failed on ' + expr + ': ' + JSON.stringify(jsSpec));
      }
    }
    // 3) Cached AI Agent guardrail suite (all 4 policies must compile + hardened negative cases)
    pushStr(exp, JSON.stringify({
      ctx: JSON.stringify({
        tool: { name: 'deploy_prod', category: 'deploy', command: 'rollout', target_host: 'k8s.internal.corp', estimated_cost_usd: 15.0, paths: ['deploy.yaml'] },
        agent: { agent_id: 'sre-1', env: 'prod', trust_tier: 4, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T23:00:00Z' }
      }),
      unknowns: 'agent.human_approved'
    }));
    exp.cel_eval_guardrail();
    const grRes = JSON.parse(readOutStr(exp));
    if (!grRes.ok || grRes.verdict !== 'REQUIRE_HUMAN_APPROVAL' || !Array.isArray(grRes.policies) || grRes.policies.length !== 4) {
      throw new Error(label + ' guardrail failed: ' + JSON.stringify(grRes));
    }
    const negGuardrailCases = [
      {
        label: 'rm -fr in non-shell category',
        tool: { name: 'deploy_prod', category: 'deploy', command: 'rm -fr /etc/app', target_host: '', estimated_cost_usd: 0.1, paths: [] },
        agent: { agent_id: 'sre-1', env: 'dev', trust_tier: 4, human_approved: true, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T14:00:00Z' }
      },
      {
        label: 'host query suffix bypass',
        tool: { name: 'deploy_prod', category: 'deploy', command: 'echo ok', target_host: 'evil.com?.internal.corp', estimated_cost_usd: 0.1, paths: [] },
        agent: { agent_id: 'sre-1', env: 'dev', trust_tier: 4, human_approved: true, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T14:00:00Z' }
      },
      {
        label: 'negative estimated_cost_usd',
        tool: { name: 'deploy_prod', category: 'deploy', command: 'echo ok', target_host: '', estimated_cost_usd: -500.0, paths: [] },
        agent: { agent_id: 'sre-1', env: 'dev', trust_tier: 4, human_approved: true, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T14:00:00Z' }
      }
    ];
    for (const nc of negGuardrailCases) {
      pushStr(exp, JSON.stringify({ ctx: JSON.stringify({ tool: nc.tool, agent: nc.agent }), unknowns: '' }));
      exp.cel_eval_guardrail();
      const ncRes = JSON.parse(readOutStr(exp));
      if (!ncRes.ok || ncRes.verdict !== 'BLOCKED') {
        throw new Error(label + ' guardrail negative case (' + nc.label + ') did not block: ' + JSON.stringify(ncRes));
      }
    }
  }

  for (const [label, exp] of [['wasm-gc', gc], ['wasm', w1]]) {
    verifyTimezone(label, (expression) => {
      pushStr(exp, JSON.stringify({ expr: expression, ctx: "{}", unknowns: "" }));
      exp.cel_eval_playground(100000);
      return JSON.parse(readOutStr(exp));
    });
  }
  verifyTimezone('js', (expression) => JSON.parse(api.evalPlayground(expression, "{}", "", 100000)));
  console.log('TZ_ARTIFACT_PARITY_OK', 'vectors=' + timezoneVectors.length, 'backends=wasm-gc,wasm,js');
  // Verify JS backend also fails closed on max_cost <= 0
  for (const badCost of [0, -5, 3000000000 | 0]) {
    for (const expr of ["lists.range(5).all(x, x >= 0)", "1 + 1"]) {
      const jsFc = JSON.parse(api.evalPlayground(expr, "{}", "", badCost));
      if (jsFc.ok !== false) {
        throw new Error('js evalPlayground failed open on max_cost=' + badCost + ' expr=' + expr + ': ' + JSON.stringify(jsFc));
      }
    }
  }

  // 4) 3-Backend Arena BIT_EXACT checksum parity across all 5 workloads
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
  console.log('WASM_STRING_HANDLE_FFI_OK', 'v' + api.libraryVersion(), 'imports=0', 'handles=OK');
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
    out = run_cmd(
        [node_cmd, "-e", verify_js, str(js_stage), str(gc_stage), str(w1_stage),
         str(REPO_ROOT / "scripts" / "tz_artifact_vectors.json")],
        env,
    )
    index = docs_dir / "index.html"
    version_matches = re.findall(
        r'^version\s*=\s*"([^"]+)"', (REPO_ROOT / "moon.mod").read_text(encoding="utf-8"), re.M
    )
    if len(version_matches) != 1:
        raise ValueError("Expected exactly one version in moon.mod")
    index_stage = stage_dir / "index.html"
    index_stage.write_text(
        bind_playground_assets(
            index.read_text(encoding="utf-8"),
            {"js": js_stage, "gc": gc_stage, "wasm": w1_stage},
            version_matches[0],
        ),
        encoding="utf-8",
    )
    js_dest = docs_dir / "moon_cel_web.js"
    gc_dest = docs_dir / "moon_cel_arena_gc.wasm"
    w1_dest = docs_dir / "moon_cel_arena_wasm.wasm"
    os.replace(js_stage, js_dest)
    os.replace(gc_stage, gc_dest)
    os.replace(w1_stage, w1_dest)
    shutil.copyfile(gc_dest, npm_dir / "moon_cel_gc.wasm")
    os.replace(index_stage, index)
    print(out.strip())
    return 0


if __name__ == "__main__":
    sys.exit(main())
