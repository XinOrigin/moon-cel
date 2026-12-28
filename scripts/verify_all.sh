#!/usr/bin/env bash
set -euo pipefail

export PYTHONUTF8=1
export PYTHONIOENCODING=utf-8

if command -v python >/dev/null 2>&1 && python -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
  PY=python
elif command -v python3 >/dev/null 2>&1 && python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
  PY=python3
else
  echo "ERROR: Python >= 3.9 not found" >&2
  exit 1
fi

if ! command -v moon >/dev/null 2>&1; then
  REAL_HOME="$("$PY" -c 'import os,pwd; print(pwd.getpwuid(os.getuid()).pw_dir)' 2>/dev/null || echo "${HOME}")"
  for cand in "${MOON_HOME:-}/bin" "${HOME}/.moon/bin" "${REAL_HOME}/.moon/bin"; do
    if [ -x "${cand}/moon" ]; then
      export PATH="${cand}:$PATH"
      break
    fi
  done
fi

echo "=== Toolchain ==="
moon version --all

echo "=== Format & Generated Table Check ==="
moon fmt --check
"$PY" scripts/generate_tzdb.py --check
"$PY" scripts/generate_re2_unicode.py --check

echo "=== Interface Freshness (moon info) ==="
moon info
git diff --exit-code -- '*.mbti'
if [ -n "$(git ls-files --others --exclude-standard -- '*.mbti')" ]; then
  echo "ERROR: untracked .mbti files found; commit regenerated interfaces first."
  exit 1
fi

STRICT_WARN_FLAG=(--warn-list '@a')
if ! moon check --help 2>&1 | grep -q -- '--warn-list'; then
  STRICT_WARN_FLAG=(--deny-warn)
fi

echo "=== Strict Check (${STRICT_WARN_FLAG[*]} --target all) ==="
moon check "${STRICT_WARN_FLAG[@]}" --target all

echo "=== Strict Tests (${STRICT_WARN_FLAG[*]} --target all: wasm, wasm-gc, js, native) ==="
moon test "${STRICT_WARN_FLAG[@]}" --target all

echo "=== CLI Demo (native & js) ==="
moon run cmd/main --target native
moon run cmd/main --target js

echo "=== Example: agent_guardrail (native & js) ==="
moon run examples/agent_guardrail --target native
moon run examples/agent_guardrail --target js

echo "=== Independent Python Differential Oracle ==="
"$PY" scripts/verify_oracle.py

echo "=== TZDB Verifier Gate Controls (false-pass rejection) ==="
"$PY" scripts/test_tzdb_gate.py

echo "=== Standalone Zero-Dep npm WasmGC SDK & CF Worker Guardrail Tests ==="
for req in npm/test.mjs npm/test_mcp_stdio.mjs npm/test_worker.mjs npm/moon_cel_gc.wasm scripts/conformance/run_conformance.py scripts/conformance/cases.json.gz scripts/re2_vectors.json; do
  if [ ! -f "$req" ]; then
    echo "ERROR: required verification asset missing: $req" >&2
    exit 1
  fi
done
node npm/test.mjs
node npm/test_worker.mjs

echo "=== Real MCP JSON-RPC 2.0 Stdio Guardrail E2E Test ==="
node npm/test_mcp_stdio.mjs

echo "=== Go 1.27.4 Stdlib RE2 Differential Oracle (98/98 + WasmGC SDK) ==="
"$PY" scripts/verify_re2_oracle.py --check-sdk

echo "=== Official google/cel-spec Conformance Gate (2,698/2,702 across 30 implemented suites, including Proto2 and Proto3) ==="
"$PY" scripts/conformance/run_conformance.py

echo "=== Version Parity Check (moon.mod vs npm/package.json vs docs/index.html) ==="
"$PY" -c '
import json, pathlib, re
mod_ver = re.search(r"^version\s*=\s*\"([^\"]+)\"", pathlib.Path("moon.mod").read_text(encoding="utf-8"), re.M).group(1)
npm_ver = json.loads(pathlib.Path("npm/package.json").read_text(encoding="utf-8"))["version"]
assert npm_ver == mod_ver, f"npm version {npm_ver} != moon.mod {mod_ver}"
html = pathlib.Path("docs/index.html").read_text(encoding="utf-8")
m_html = re.search(r"const releaseVersion = '\''([^'\'']+)'\''", html)
assert m_html and m_html.group(1) == mod_ver, f"docs/index.html releaseVersion != {mod_ver}"
print(f"VERSION_PARITY_OK v{mod_ver}")
'

echo "=== Apache-2.0 4(d) + Unicode-3.0 + BSD-3-Clause Verbatim Notice & 0-Import Wasm Check ==="
"$PY" -c '
import hashlib, pathlib, re
root_notice = pathlib.Path("NOTICE").read_text(encoding="utf-8")
m = re.search(r"BEGIN UPSTREAM `moonbitlang/core` NOTICE.*?={10,}\n(.*?)\n={10,}\nEND UPSTREAM", root_notice, re.S)
assert m, "Missing upstream core NOTICE block in NOTICE"
core_block = m.group(1)
assert hashlib.sha256((core_block + "\n").encode("utf-8")).hexdigest() == "ea653d03f1a8528128a650333f6cfb83f41165ce80e7d5689e7459d528714d52", "Unexpected upstream core NOTICE digest"
for req in ("International Digital Economy Academy", "Orson Peters", "The Go Authors", "Redistribution and use in source and binary forms", "THIS SOFTWARE IS PROVIDED"):
    assert req in core_block, f"Missing {req}"
for req_top in ("UNICODE LICENSE V3", "Copyright © 1991-2026 Unicode, Inc.", "Copyright 2009 The Go Authors."):
    assert req_top in root_notice, f"Missing top-level attribution: {req_top}"
for copy_path in ("docs/NOTICE", "npm/NOTICE"):
    assert pathlib.Path(copy_path).read_text(encoding="utf-8") == root_notice, f"{copy_path} differs from root NOTICE"
root_lic = pathlib.Path("LICENSE").read_bytes()
for lic_path in ("docs/LICENSE", "npm/LICENSE"):
    assert pathlib.Path(lic_path).read_bytes() == root_lic, f"{lic_path} differs from root LICENSE"
js_header = pathlib.Path("docs/moon_cel_web.js").read_text(encoding="utf-8").split("*/", 1)[0]
expected = "\n".join((" * " + line.replace("*/", "* /")) if line else " *" for line in core_block.splitlines())
assert expected in js_header, "JS bundle header does not carry the complete core NOTICE in order"
for req_js in ("UNICODE LICENSE V3", "Copyright 2009 The Go Authors"):
    assert req_js in js_header, f"JS bundle header missing {req_js}"
'
node -e '
const fs = require("fs");
for (const p of ["docs/moon_cel_arena_gc.wasm", "docs/moon_cel_arena_wasm.wasm", "npm/moon_cel_gc.wasm"]) {
  const m = new WebAssembly.Module(fs.readFileSync(p));
  const imps = WebAssembly.Module.imports(m);
  if (imps.length !== 0) { throw new Error(p + " has non-zero imports: " + JSON.stringify(imps)); }
}
'

echo "=== Package Archive Hygiene (moon package --list) ==="
PKG_LIST="$(mktemp)"
trap 'rm -f "$PKG_LIST"' EXIT
moon package --list 2>&1 | tr '\\' '/' | tr -d '\r' | sed 's|^\./||' >"$PKG_LIST"
cat "$PKG_LIST"
if grep -E '^(scripts/|_build/|target/|\.github/|docs/|npm/|examples/cf_worker_guardrail/|PROJECT_PROPOSAL\.md|AI_USAGE\.md|README\.md$|pkg-list\.txt$)|(\.DS_Store|\.tmp)$' "$PKG_LIST"; then
  echo "ERROR: non-package files leaked into moon package"
  exit 1
fi
rm -f "$PKG_LIST"
trap - EXIT

echo "=== Moon Package Archive Gate (members, licences, generated table, self-check) ==="
"$PY" scripts/verify_package.py

echo "=== GitHub Pages Asset Gate (tracked, SRI match, WasmGC history vectors) ==="
"$PY" scripts/verify_pages_assets.py

echo "=== cel-go Reference Vectors (recorded fixture, documented divergences pinned) ==="
"$PY" scripts/verify_reference_vectors.py

echo "=== Release and conformance gate self-tests ==="
"$PY" scripts/test_release_gates.py
"$PY" scripts/conformance/test_conformance_gate.py

echo "=== ALL VERIFICATION GATES PASSED ==="
