# Cloudflare Worker Edge AI Agent & MCP Guardrail Gateway

Pre-compiled deployment-stage Google CEL policy enforcement at the edge using the in-repo `@xinorigin/moon-cel` SDK (`0`-import MoonBit WasmGC, packed via `./npm` rather than `npmjs.org`).

## How Pre-Compiled Edge Loading Works

1. `worker.mjs` uses a static ES module `.wasm` import alongside the pure-Web edge entrypoint (zero `node:*` imports, no `nodejs_compat` flag required):
   ```js
   import wasmMod from './moon_cel_gc.wasm';
   import { createCelEngine } from '../../npm/edge.mjs';
   ```
   (When using a local `npm pack` tarball of `npm/`, import `@xinorigin/moon-cel/edge` and `@xinorigin/moon-cel/moon_cel_gc.wasm`.)
2. `wrangler.toml` runs a cross-platform `[build]` hook to stage `./moon_cel_gc.wasm` inside the Worker root and compiles it into a `WebAssembly.Module` at deploy time (`type = "CompiledWasm"`).
3. Inside the isolate, `createCelEngine(wasmMod)` instantiates the pre-compiled `WebAssembly.Module` (skipping fetch and runtime `WebAssembly.compile()`, while module instantiation and CEL policy handle compilation still execute once on isolate cold start).

## Local Development & Deployment

From `examples/cf_worker_guardrail/`:

```bash
npx wrangler dev
# or deploy to Cloudflare Workers:
npx wrangler deploy
```

## Endpoints

- `GET /health`: returns WasmGC engine metadata (`version: "0.2.7"`, `imports_count: 0`, `policies_loaded`).
- `POST /guardrail` (or `POST /`): evaluates `{ tool, agent, unknowns? }` against cached CEL guardrail policies, or `{ expr, ctx?, unknowns?, max_cost? }` for ad-hoc CEL evaluation (`max_cost` is server-capped to `[1, 1_000_000]` and payloads over `2 MiB` return HTTP `413`).
- `POST /mcp`: HTTP JSON-RPC 2.0 MCP endpoint (`initialize`, `ping`, `tools/list`, `tools/call`, and notifications returning HTTP `202`), returning JSON-RPC `-32700` on malformed JSON (`400`), `-32000` on payloads exceeding `2 MiB` (`413`), `-32001 POLICY_BLOCKED` (`403`), `-32002 REQUIRE_HUMAN_APPROVAL` (`428`) with simplified `residual`, or `200` with `cost_used` audit metadata.

> **Security note:** `DEFAULT_AGENT` fails closed (`trust_tier: 0`, `allowed_tools: []`). Client-supplied `body.agent`, `body.unknowns`, and `_meta.agent` / `_meta.unknowns` are stripped and ignored unless the request carries a valid `Authorization: Bearer <GATEWAY_AUTH_TOKEN>` matching Worker secret `env.GATEWAY_AUTH_TOKEN`. On `/mcp`, untrusted `params.arguments.{agent,tool,unknowns}` and `params.tool` are always ignored, and `tool.*` paths are blocked from `unknowns`. Include that `Authorization` header for protected `/guardrail` and `/mcp` calls. Without it, the fail-closed default agent causes policy-protected calls to return HTTP `403`, while `/health` remains public.

## Example Requests

### 1. Safe Read-Only Tool Call (`200 APPROVED`)

```bash
curl -sS -X POST http://127.0.0.1:8787/guardrail \
  -H 'Content-Type: application/json' \
  -H "Authorization: Bearer ${GATEWAY_AUTH_TOKEN}" \
  -d '{
    "tool": { "name": "git_diff", "command": "git diff HEAD~1", "estimated_cost_usd": 0.1 },
    "agent": { "env": "prod", "trust_tier": 3, "allowed_tools": ["git_diff", "deploy_prod"], "timestamp": "2026-12-07T14:30:00Z" }
  }'
```

### 2. Destructive Shell Injection (`403 POLICY_BLOCKED`)

```bash
curl -sS -X POST http://127.0.0.1:8787/guardrail \
  -H 'Content-Type: application/json' \
  -H "Authorization: Bearer ${GATEWAY_AUTH_TOKEN}" \
  -d '{
    "tool": { "name": "shell", "command": "rm -rf /etc/app", "estimated_cost_usd": 0.01 },
    "agent": { "env": "prod", "trust_tier": 4, "allowed_tools": ["shell"] }
  }'
```

### 3. High-Cost Prod Deploy with Pending Approval (`428 REQUIRE_HUMAN_APPROVAL`)

```bash
curl -sS -X POST http://127.0.0.1:8787/guardrail \
  -H 'Content-Type: application/json' \
  -H "Authorization: Bearer ${GATEWAY_AUTH_TOKEN}" \
  -d '{
    "tool": { "name": "deploy_prod", "command": "rollout restart", "target_host": "k8s.internal.corp", "estimated_cost_usd": 15.0 },
    "agent": { "env": "prod", "trust_tier": 4, "allowed_tools": ["deploy_prod"], "timestamp": "2026-12-07T14:30:00Z" }
  }'
```

Returns `verdict: "REQUIRE_HUMAN_APPROVAL"` and `residual: "(true && agent.human_approved)"` — the residual keeps the `&&` guard, because a bare `agent.human_approved` would accept a non-bool value that the policy rejects. Re-sending with `"human_approved": true` inside `agent` returns `200` `APPROVED` with `cost_used`.

## Local staging caveat

The `[build]` hook rewrites `./moon_cel_gc.wasm` from `../../npm/moon_cel_gc.wasm` on every
deploy and exits non-zero when that source is missing. Do not hand-copy an old wasm into
this directory: a previously staged file made `/health` report the current version while the
isolate still answered historical timezone queries with the previous engine's values. That
failure mode was observed only with local stale staging; there is no evidence of it on a
deployed endpoint, and `python scripts/verify_pages_assets.py` / `node npm/test.mjs` pin the
built artifact instead of the staged copy.

## License & Upstream Notices

Apache-2.0 ([../../LICENSE](../../LICENSE)) — the bundled `moon_cel_gc.wasm` module compiled via `moonbitlang/core` carries full upstream IDEA (`https://www.idea.edu.cn/`) and third-party BSD/MIT/SunPro notices (`The Go Authors`, `V8`, `fdlibm`, `musl`, `SunPro`, `FreeBSD`) in [../../npm/LICENSE](../../npm/LICENSE) and [../../npm/NOTICE](../../npm/NOTICE).
