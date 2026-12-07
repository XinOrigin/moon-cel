# Cloudflare Worker Edge AI Agent & MCP Guardrail Gateway

Zero-cold-start Google CEL policy enforcement at the edge using `@xinorigin/moon-cel` (`0`-import MoonBit WasmGC).

## How Zero-Cold-Start Works

1. `worker.mjs` uses a static ES module `.wasm` import:
   ```js
   import wasmMod from '../../npm/moon_cel_gc.wasm';
   import { createCelEngine } from '../../npm/index.mjs';
   ```
2. `wrangler.toml` compiles `../../npm/moon_cel_gc.wasm` into a `WebAssembly.Module` at deploy time (`type = "CompiledWasm"`).
3. Inside the isolate, `createCelEngine(wasmMod)` instantiates the pre-compiled `WebAssembly.Module` directly (`0` host imports, no `fetch()`, no runtime `WebAssembly.compile()`), and compiles the CEL guardrail policies once into cached handles.

## Local Development & Deployment

From `examples/cf_worker_guardrail/`:

```bash
npx wrangler dev
# or deploy to Cloudflare Workers:
npx wrangler deploy
```

## Endpoints

- `GET /health`: returns WasmGC engine metadata (`imports_count: 0`, `policies_loaded`).
- `POST /guardrail` (or `POST /`): evaluates `{ tool, agent, unknowns? }` against cached CEL guardrail policies (or `{ expr, ctx, unknowns }` for ad-hoc CEL evaluation).
- `POST /mcp`: HTTP JSON-RPC 2.0 MCP endpoint (`initialize`, `tools/call`) returning `-32001 POLICY_BLOCKED` (`403`), `-32002 REQUIRE_HUMAN_APPROVAL` (`428`) with simplified `residual`, or `200` with `cost_used` audit metadata.

## Example Requests

### 1. Safe Read-Only Tool Call (`200 APPROVED`)

```bash
curl -sS -X POST http://127.0.0.1:8787/guardrail \
  -H 'Content-Type: application/json' \
  -d '{
    "tool": { "name": "git_diff", "command": "git diff HEAD~1", "estimated_cost_usd": 0.1 },
    "agent": { "env": "prod", "trust_tier": 3, "allowed_tools": ["git_diff", "deploy_prod"] }
  }'
```

### 2. Destructive Shell Injection (`403 POLICY_BLOCKED`)

```bash
curl -sS -X POST http://127.0.0.1:8787/guardrail \
  -H 'Content-Type: application/json' \
  -d '{
    "tool": { "name": "shell", "command": "rm -rf /etc/app", "estimated_cost_usd": 0.01 },
    "agent": { "env": "prod", "trust_tier": 4, "allowed_tools": ["shell"] }
  }'
```

### 3. High-Cost Prod Deploy with Pending Approval (`428 REQUIRE_HUMAN_APPROVAL`)

```bash
curl -sS -X POST http://127.0.0.1:8787/guardrail \
  -H 'Content-Type: application/json' \
  -d '{
    "tool": { "name": "deploy_prod", "command": "rollout restart", "target_host": "k8s.internal.corp", "estimated_cost_usd": 15.0 },
    "agent": { "env": "prod", "trust_tier": 4, "allowed_tools": ["deploy_prod"], "timestamp": "2026-12-07T14:30:00Z" }
  }'
```

Returns `verdict: "REQUIRE_HUMAN_APPROVAL"` and `residual: "agent.human_approved"`. Re-sending with `"human_approved": true` inside `agent` returns `200` `APPROVED` with `cost_used`.
