import assert from 'node:assert/strict';
import { createCelEngine } from './index.mjs';

const cel = await createCelEngine();
assert.equal(cel.importsCount, 0, 'WasmGC module must have 0 host imports');
assert.ok(cel.wasmBytes > 50_000 && cel.wasmBytes < 500_000, 'Unexpected WasmGC size');

// 1. Pre-compiled handle with cel.bind + optional (.?) + partial evaluation residual pruning
const prog = cel.compile(
  "cel.bind(lvl, user.?level.orValue(0), env == 'prod' && lvl >= 3 && user.mfa_verified)",
);
const rPartial = prog.evalPartial({ env: 'prod', user: { level: 5 } }, ['user.mfa_verified']);
assert.equal(rPartial.ok, true);
assert.equal(rPartial.residual, 'user.mfa_verified');

const rAllow = prog.eval({ env: 'prod', user: { level: 5, mfa_verified: true } });
assert.equal(rAllow.ok, true);
assert.equal(rAllow.value_json, true);

// 2. Multi-byte Unicode + ReDoS-safe Thompson NFA
const rUni = cel.evalPlayground(
  "size('🚀🔥中文字') == 5 && '🚀🔥中文字'.reverse() == '字文中🔥🚀' && !'aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'.matches('^(a+)+b$')",
);
assert.equal(rUni.ok, true);
assert.equal(rUni.value_json, true);

// 3. Cached AI Agent MCP Guardrail suite
const grPending = cel.evalGuardrailSuite(
  {
    tool: { name: 'deploy_prod', category: 'deploy', command: 'rollout', target_host: 'k8s.internal.corp', estimated_cost_usd: 15.0, paths: ['deploy.yaml'] },
    agent: { agent_id: 'sre-1', env: 'prod', trust_tier: 4, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T23:00:00Z' },
  },
  ['agent.human_approved'],
);
assert.equal(grPending.ok, true);
assert.equal(grPending.verdict, 'REQUIRE_HUMAN_APPROVAL');

const grApproved = cel.evalGuardrailSuite({
  tool: { name: 'deploy_prod', category: 'deploy', command: 'rollout', target_host: 'k8s.internal.corp', estimated_cost_usd: 15.0, paths: ['deploy.yaml'] },
  agent: { agent_id: 'sre-1', env: 'prod', trust_tier: 4, human_approved: true, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T23:00:00Z' },
});
assert.equal(grApproved.ok, true);
assert.equal(grApproved.verdict, 'APPROVED');

console.log(`NPM_WASMG_SDK_OK wasm_bytes=${cel.wasmBytes} imports=${cel.importsCount} tests=ALL_PASSED`);
