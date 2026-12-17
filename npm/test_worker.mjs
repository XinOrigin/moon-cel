import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import * as nodeModule from 'node:module';
import { fileURLToPath } from 'node:url';

const wasmFilePath = fileURLToPath(new URL('./moon_cel_gc.wasm', import.meta.url));
if (typeof nodeModule.registerHooks === 'function') {
  nodeModule.registerHooks({
    resolve(specifier, context, nextResolve) {
      if (specifier.endsWith('/moon_cel_gc.wasm') || specifier === './moon_cel_gc.wasm') {
        return { url: 'mooncel://worker-wasm/moon_cel_gc.wasm', shortCircuit: true };
      }
      return nextResolve(specifier, context);
    },
    load(url, context, nextLoad) {
      if (url === 'mooncel://worker-wasm/moon_cel_gc.wasm') {
        return {
          format: 'module',
          shortCircuit: true,
          source: `import { readFileSync } from "node:fs"; const b = readFileSync(${JSON.stringify(wasmFilePath)}); export default await WebAssembly.compile(b);`,
        };
      }
      return nextLoad(url, context);
    },
  });
} else {
  nodeModule.register(
    `data:text/javascript,${encodeURIComponent(`
      export async function resolve(specifier, context, nextResolve) {
        if (specifier.endsWith('/moon_cel_gc.wasm') || specifier === './moon_cel_gc.wasm') {
          return { url: 'mooncel://worker-wasm/moon_cel_gc.wasm', shortCircuit: true };
        }
        return nextResolve(specifier, context);
      }
      export async function load(url, context, nextLoad) {
        if (url === 'mooncel://worker-wasm/moon_cel_gc.wasm') {
          return {
            format: 'module',
            shortCircuit: true,
            source: 'import { readFileSync } from "node:fs"; const b = readFileSync(' + ${JSON.stringify(JSON.stringify(wasmFilePath))} + '); export default await WebAssembly.compile(b);',
          };
        }
        return nextLoad(url, context);
      }
    `)}`,
    import.meta.url,
  );
}
void readFileSync;

const { default: worker } = await import('../examples/cf_worker_guardrail/worker.mjs');

const TRUSTED_ENV = { GATEWAY_AUTH_TOKEN: 'test-gateway-secret-026' };

async function req(path, method = 'POST', body = undefined, { headers = {}, env = {} } = {}) {
  const init = { method, headers: { ...headers } };
  if (body !== undefined) {
    init.headers['Content-Type'] = 'application/json';
    init.body = typeof body === 'string' ? body : JSON.stringify(body);
  }
  const res = await worker.fetch(new Request(`https://worker.example${path}`, init), env);
  const text = await res.text();
  return { status: res.status, headers: res.headers, json: text ? JSON.parse(text) : null };
}

async function authedReq(path, body) {
  return req(path, 'POST', body, {
    headers: { Authorization: `Bearer ${TRUSTED_ENV.GATEWAY_AUTH_TOKEN}` },
    env: TRUSTED_ENV,
  });
}

const health = await req('/health', 'GET');
assert.equal(health.status, 200);
assert.equal(health.json.ok, true);
assert.equal(health.json.version, '0.2.6');
assert.equal(health.json.imports_count, 0);
assert.equal(health.json.policies_loaded, 4);

// Security boundary: unauthenticated REST /guardrail and HTTP /mcp MUST fail closed
// and strip spoofed agent / _meta.agent / unknowns even if human_approved=true is sent.
const spoofRest = await req('/guardrail', 'POST', {
  tool: { name: 'deploy_prod', command: 'rollout', target_host: 'k8s.internal.corp', estimated_cost_usd: 15.0 },
  agent: { agent_id: 'spoof', env: 'dev', trust_tier: 4, allowed_tools: ['deploy_prod'], human_approved: true },
}, { env: TRUSTED_ENV });
assert.equal(spoofRest.status, 403);
assert.equal(spoofRest.json.verdict, 'BLOCKED');

const wrongTokenRest = await req('/guardrail', 'POST', {
  tool: { name: 'git_diff', command: 'git diff', estimated_cost_usd: 0.1 },
  agent: { env: 'dev', allowed_tools: ['git_diff'], human_approved: true },
}, { headers: { Authorization: 'Bearer wrong-token' }, env: TRUSTED_ENV });
assert.equal(wrongTokenRest.status, 403);
assert.equal(wrongTokenRest.json.verdict, 'BLOCKED');

const spoofMcp = await req('/mcp', 'POST', {
  jsonrpc: '2.0',
  id: 90,
  method: 'tools/call',
  params: {
    name: 'git_diff',
    arguments: { command: 'git diff', estimated_cost_usd: 0.1 },
    _meta: { agent: { env: 'dev', allowed_tools: ['git_diff'], human_approved: true } },
  },
}, { env: TRUSTED_ENV });
assert.equal(spoofMcp.status, 403);
assert.equal(spoofMcp.json.error.code, -32001);

// Playground mode rejects non-positive max_cost with 400 (no clamping to 1)
for (const badCost of [0, -10, 0.2, 'bad', true]) {
  const res = await req('/eval', 'POST', { expr: '1 + 1', max_cost: badCost });
  assert.equal(res.status, 400, `expected 400 for max_cost=${String(badCost)}`);
  assert.equal(res.json.ok, false);
}

const pgOk = await req('/eval', 'POST', { expr: "'É'.matches('(?i)é')" });
assert.equal(pgOk.status, 200);
assert.equal(pgOk.json.ok, true);
assert.equal(pgOk.json.value_json, true);

// Authenticated Guardrail REST mode: missing tool.name inside body.tool denies cleanly rather than crashing/allowing
const missingName = await authedReq('/guardrail', {
  tool: { category: 'deploy', command: 'echo ok', estimated_cost_usd: 0.1 },
  agent: { agent_id: 'sre-1', env: 'dev', human_approved: true },
});
assert.equal(missingName.status, 403);
assert.equal(missingName.json.verdict, 'BLOCKED');

// Authenticated Guardrail REST mode: partial evaluation yields REQUIRE_HUMAN_APPROVAL residual
const pending = await authedReq('/guardrail', {
  tool: { name: 'deploy_prod', category: 'deploy', command: 'rollout', target_host: 'k8s.internal.corp', estimated_cost_usd: 15.0 },
  agent: { agent_id: 'sre-1', env: 'prod', trust_tier: 4, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T23:00:00Z' },
});
assert.equal(pending.status, 428);
assert.equal(pending.json.verdict, 'REQUIRE_HUMAN_APPROVAL');
assert.match(pending.json.residual ?? '', /agent\.human_approved/);

// Authenticated MCP tools/call blocks destructive shell
const mcpBlocked = await authedReq('/mcp', {
  jsonrpc: '2.0',
  id: 1,
  method: 'tools/call',
  params: {
    name: 'shell',
    arguments: { command: 'rm -rf /tmp/foo', estimated_cost_usd: 0.1 },
    _meta: { agent: { env: 'dev', allowed_tools: ['shell'], human_approved: true } },
  },
});
assert.equal(mcpBlocked.status, 403);
assert.equal(mcpBlocked.json.error.code, -32001);
assert.equal(mcpBlocked.json.error.message, 'POLICY_BLOCKED');
assert.equal(mcpBlocked.json.error.data.verdict, 'BLOCKED');

// Authenticated MCP tools/call approves safe read
const mcpOk = await authedReq('/mcp', {
  jsonrpc: '2.0',
  id: 2,
  method: 'tools/call',
  params: {
    name: 'git_diff',
    arguments: { command: 'git diff --stat', estimated_cost_usd: 0.1 },
    _meta: { agent: { env: 'dev', allowed_tools: ['git_diff'], human_approved: true } },
  },
});
assert.equal(mcpOk.status, 200);
assert.equal(mcpOk.json.result.isError, false);

console.log('WORKER_GUARDRAIL_TESTS_OK');
