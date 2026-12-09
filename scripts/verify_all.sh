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

echo "=== Format Check ==="
moon fmt --check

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

if [ -f npm/test.mjs ] && [ -f npm/moon_cel_gc.wasm ]; then
  echo "=== Standalone Zero-Dep npm WasmGC SDK Test ==="
  node npm/test.mjs
fi

if [ -f npm/test_mcp_stdio.mjs ] && [ -f npm/moon_cel_gc.wasm ]; then
  echo "=== Real MCP JSON-RPC 2.0 Stdio Guardrail E2E Test ==="
  node npm/test_mcp_stdio.mjs
fi

if [ -f scripts/conformance/run_conformance.py ]; then
  echo "=== Official google/cel-spec v0.26.0 Conformance Gate (1,771/1,775) ==="
  "$PY" scripts/conformance/run_conformance.py
fi

echo "=== Apache-2.0 4(d) & BSD Upstream Notice Attribution Check ==="
for nf in NOTICE docs/NOTICE npm/NOTICE docs/moon_cel_web.js; do
  for needle in \
    "International Digital Economy Academy" \
    "The Go Authors" \
    "Redistribution and use in source and binary forms" \
    "THIS SOFTWARE IS PROVIDED"; do
    if ! grep -q "$needle" "$nf"; then
      echo "ERROR: missing upstream notice ($needle) in $nf"
      exit 1
    fi
  done
done
test -f docs/LICENSE
test -f npm/LICENSE

echo "=== Package Archive Hygiene (moon package --list) ==="
trap 'rm -f pkg-list.txt' EXIT
moon package --list 2>&1 | tr '\\' '/' | tr -d '\r' | sed 's|^\./||' >pkg-list.txt
cat pkg-list.txt
if grep -E '^(scripts/|_build/|target/|\.github/|docs/|npm/|examples/cf_worker_guardrail/|PROJECT_PROPOSAL\.md|AI_USAGE\.md|README\.md$|pkg-list\.txt$)|(\.DS_Store|\.tmp)$' pkg-list.txt; then
  echo "ERROR: non-package files leaked into moon package"
  exit 1
fi
rm -f pkg-list.txt
trap - EXIT

echo "=== ALL VERIFICATION GATES PASSED ==="
