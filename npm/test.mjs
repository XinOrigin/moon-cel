import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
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

// 1b. String JSON context + maxCost clamping
const rStrCtx = prog.eval('{"env":"prod","user":{"level":5,"mfa_verified":true}}');
assert.equal(rStrCtx.ok, true);
assert.equal(rStrCtx.value_json, true);

const rStrPartial = prog.evalPartial('{"env":"prod","user":{"level":5}}', ['user.mfa_verified']);
assert.equal(rStrPartial.ok, true);
assert.equal(rStrPartial.residual, 'user.mfa_verified');

const rBadStr = prog.eval('{invalid json');
assert.equal(rBadStr.ok, false);
assert.ok(rBadStr.error.length > 0);

const rBigCost = prog.eval({ env: 'prod', user: { level: 5, mfa_verified: true } }, 3_000_000_000);
assert.equal(rBigCost.ok, true);
assert.equal(rBigCost.value_json, true);

const rTinyCost = prog.eval({ env: 'prod', user: { level: 5, mfa_verified: true } }, 0);
assert.equal(rTinyCost.ok, false);

// 1c. Handle free() idempotency, freed-handle rejection, and slot reuse
const freedHandleId = prog.handle;
assert.equal(prog.free(), true);
assert.equal(prog.free(), false);
assert.equal(prog.eval({ env: 'prod', user: { level: 5, mfa_verified: true } }).ok, false);
assert.equal(prog.evalPartial({}, []).ok, false);

const progReused = cel.compile('1 + 2 == 3');
assert.equal(progReused.handle, freedHandleId, 'Freed handle slot should be reused');
assert.equal(progReused.eval().value_json, true);
assert.equal(
  prog.eval({ env: 'prod', user: { level: 5, mfa_verified: true } }).ok,
  false,
  'Freed handle wrapper must not alias reused slot',
);
assert.equal(progReused.free(), true);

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

// 4. Pre-compiled WebAssembly.Module initialization (Cloudflare Workers pattern)
const wasmBytes = await readFile(new URL('./moon_cel_gc.wasm', import.meta.url));
const wasmModule = await WebAssembly.compile(wasmBytes);
const celFromMod = await createCelEngine(wasmModule);
assert.equal(celFromMod.importsCount, 0);
assert.equal(celFromMod.wasmBytes, null);
const modProg = celFromMod.compile('x * 2 == 42');
assert.equal(modProg.eval({ x: 21 }).value_json, true);
assert.equal(modProg.free(), true);

console.log(`NPM_WASMG_SDK_OK wasm_bytes=${cel.wasmBytes} imports=${cel.importsCount} tests=ALL_PASSED`);
