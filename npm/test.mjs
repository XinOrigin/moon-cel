import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createCelEngine } from './index.mjs';
import { createCelEngine as createEdgeCelEngine } from './edge.mjs';

const cel = await createCelEngine();
assert.equal(cel.importsCount, 0, 'WasmGC module must have 0 host imports');
// v0.2.3 baseline: the pinned IANA dataset takes WasmGC to ~996 kB on this checkout and
// ~1.0 MB when built with the pinned Linux toolchain, so assert a range, not an exact size.
assert.ok(cel.wasmBytes > 50_000 && cel.wasmBytes <= 1_100_000, 'Unexpected WasmGC size');

const timezoneVectors = JSON.parse(
  await readFile(new URL('../scripts/tz_artifact_vectors.json', import.meta.url), 'utf8'),
);
assert.ok(timezoneVectors.length > 0);
function verifyTimezone(engine) {
  for (const { expression, expected } of timezoneVectors) {
    const result = engine.evalPlayground(expression);
    assert.equal(result.ok, expected !== null, expression);
    if (expected !== null) assert.equal(result.value_json, expected, expression);
    else assert.match(result.error ?? '', /InvalidTimezone/, expression);
  }
}
verifyTimezone(cel);

// 1. Pre-compiled handle with cel.bind + optional (.?) + partial evaluation residual pruning
const prog = cel.compile(
  "cel.bind(lvl, user.?level.orValue(0), env == 'prod' && lvl >= 3 && user.mfa_verified)",
);
const rPartial = prog.evalPartial({ env: 'prod', user: { level: 5 } }, ['user.mfa_verified']);
assert.equal(rPartial.ok, true);
assert.match(rPartial.residual ?? '', /\buser\.mfa_verified\b/);
// The residual keeps the bool guard, so replaying it must match the original expression:
// a late non-bool value has to be rejected, not returned.
const residualProg = cel.compile(rPartial.residual);
assert.equal(residualProg.eval({ user: { mfa_verified: true } }).value_json, true);
assert.equal(residualProg.eval({ user: { mfa_verified: false } }).value_json, false);
assert.equal(residualProg.eval({ user: { mfa_verified: 1 } }).ok, false);
residualProg.free();

const rAllow = prog.eval({ env: 'prod', user: { level: 5, mfa_verified: true } });
assert.equal(rAllow.ok, true);
assert.equal(rAllow.value_json, true);

// 1b. String JSON context + maxCost clamping
const rStrCtx = prog.eval('{"env":"prod","user":{"level":5,"mfa_verified":true}}');
assert.equal(rStrCtx.ok, true);
assert.equal(rStrCtx.value_json, true);

const rStrPartial = prog.evalPartial('{"env":"prod","user":{"level":5}}', ['user.mfa_verified']);
assert.equal(rStrPartial.ok, true);
assert.match(rStrPartial.residual ?? '', /\buser\.mfa_verified\b/);
assert.equal(
  cel.compile(rStrPartial.residual).eval('{"user":{"mfa_verified":true}}').value_json,
  true,
);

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
assert.equal(progReused.handle & 0xffff, freedHandleId & 0xffff, 'Freed handle slot should be reused');
assert.equal(progReused.handle >>> 16, (freedHandleId >>> 16) + 1, 'Handle generation should increment on reuse');
assert.notEqual(progReused.handle, freedHandleId, 'Reused handle must carry a new generation tag');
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

// 3b. Hardened evalGuardrailSuite negative checks (A04-07)
assert.equal(grApproved.policies.length, 4);
const grShellBypass = cel.evalGuardrailSuite({
  tool: { name: 'deploy_prod', category: 'deploy', command: 'rm -fr /etc/app', target_host: '', estimated_cost_usd: 0.1, paths: [] },
  agent: { agent_id: 'sre-1', env: 'dev', trust_tier: 4, human_approved: true, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T14:00:00Z' },
});
assert.equal(grShellBypass.ok, true);
assert.equal(grShellBypass.verdict, 'BLOCKED');

const grHostBypass = cel.evalGuardrailSuite({
  tool: { name: 'deploy_prod', category: 'deploy', command: 'echo ok', target_host: 'evil.com?.internal.corp', estimated_cost_usd: 0.1, paths: [] },
  agent: { agent_id: 'sre-1', env: 'dev', trust_tier: 4, human_approved: true, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T14:00:00Z' },
});
assert.equal(grHostBypass.ok, true);
assert.equal(grHostBypass.verdict, 'BLOCKED');

const grNegCost = cel.evalGuardrailSuite({
  tool: { name: 'deploy_prod', category: 'deploy', command: 'echo ok', target_host: '', estimated_cost_usd: -500.0, paths: [] },
  agent: { agent_id: 'sre-1', env: 'dev', trust_tier: 4, human_approved: true, allowed_tools: ['deploy_prod'], timestamp: '2026-12-07T14:00:00Z' },
});
assert.equal(grNegCost.ok, true);
assert.equal(grNegCost.verdict, 'BLOCKED');

const grMissingTsDeny = cel.evalGuardrailSuite({
  tool: { name: 'deploy_prod', category: 'deploy', command: 'echo ok', target_host: '', estimated_cost_usd: 0.1, paths: [] },
  agent: { agent_id: 'sre-1', env: 'prod', trust_tier: 4, human_approved: false, allowed_tools: ['deploy_prod'] },
});
assert.equal(grMissingTsDeny.ok, true);
assert.equal(grMissingTsDeny.verdict, 'BLOCKED');

const grMissingTsPending = cel.evalGuardrailSuite(
  {
    tool: { name: 'deploy_prod', category: 'deploy', command: 'echo ok', target_host: '', estimated_cost_usd: 0.1, paths: [] },
    agent: { agent_id: 'sre-1', env: 'prod', trust_tier: 4, allowed_tools: ['deploy_prod'] },
  },
  ['agent.human_approved'],
);
assert.equal(grMissingTsPending.ok, true);
assert.equal(grMissingTsPending.verdict, 'REQUIRE_HUMAN_APPROVAL');

// 4. Pre-compiled WebAssembly.Module initialization (Cloudflare Workers pattern) & pure-Web edge.mjs (A04-04)
const wasmBytes = await readFile(new URL('./moon_cel_gc.wasm', import.meta.url));
const wasmModule = await WebAssembly.compile(wasmBytes);
const celFromMod = await createCelEngine(wasmModule);
assert.equal(celFromMod.importsCount, 0);
assert.equal(celFromMod.wasmBytes, null);
const modProg = celFromMod.compile('x * 2 == 42');
assert.equal(modProg.eval({ x: 21 }).value_json, true);
assert.equal(modProg.free(), true);

const edgeSrc = await readFile(new URL('./edge.mjs', import.meta.url), 'utf8');
assert.equal(edgeSrc.includes('node:'), false, 'edge.mjs must not reference any node:* built-ins');
const edgeFromMod = await createEdgeCelEngine(wasmModule);
verifyTimezone(edgeFromMod);
assert.equal(edgeFromMod.importsCount, 0);
assert.equal(edgeFromMod.evalPlayground('10 + 32').value_json, 42);
const edgeFromU8 = await createEdgeCelEngine(new Uint8Array(wasmBytes));
assert.equal(edgeFromU8.wasmBytes, wasmBytes.byteLength);
assert.equal(edgeFromU8.evalPlayground('6 * 7').value_json, 42);
const edgeFromResp = await createEdgeCelEngine(new Response(wasmBytes, { status: 200 }));
assert.equal(edgeFromResp.wasmBytes, wasmBytes.byteLength);
assert.equal(edgeFromResp.evalPlayground('20 + 22').value_json, 42);

// 5. Raw WasmGC ABI regression tests: generation-tagged ABA defense (A04-05) & fail-closed max_cost <= 0 (A04-06)
{
  const enc = new TextEncoder();
  const dec = new TextDecoder();
  const rawExp = (await WebAssembly.instantiate(wasmModule, {})).exports;
  const pushRaw = (s) => {
    const u8 = enc.encode(s);
    assert.equal(rawExp.in_begin(u8.length), u8.length);
    for (let i = 0; i < u8.length; i += 1) rawExp.in_push_byte(u8[i]);
  };
  const readRaw = () => {
    const len = rawExp.out_len();
    const u8 = new Uint8Array(len);
    for (let i = 0; i < len; i += 1) u8[i] = rawExp.out_byte(i) & 0xff;
    return JSON.parse(dec.decode(u8));
  };

  pushRaw('false');
  const h1 = rawExp.cel_compile_handle();
  assert.ok(h1 >= 65536, 'handle must carry non-zero generation tag');
  assert.equal(rawExp.cel_free_handle(h1), 1);

  pushRaw('true');
  const h2 = rawExp.cel_compile_handle();
  assert.equal(h2 & 0xffff, h1 & 0xffff, 'slot index should be reused');
  assert.equal(h2 >>> 16, (h1 >>> 16) + 1, 'generation must advance on slot reuse');
  assert.notEqual(h2, h1);

  // Stale handle h1 must fail evaluation and must NOT free live h2
  pushRaw(JSON.stringify({ ctx: {}, unknowns: [] }));
  rawExp.cel_eval_handle(h1, 100_000);
  assert.equal(readRaw().ok, false, 'stale handle eval must fail');
  assert.equal(rawExp.cel_free_handle(h1), 0, 'stale handle free must return 0');

  pushRaw(JSON.stringify({ ctx: {}, unknowns: [] }));
  rawExp.cel_eval_handle(h2, 100_000);
  const h2Res = readRaw();
  assert.equal(h2Res.ok, true);
  assert.equal(h2Res.value_json, true);
  assert.equal(rawExp.cel_free_handle(h2), 1);

  // Fail-closed max_cost <= 0 on raw cel_eval_handle and cel_eval_playground
  pushRaw('lists.range(5).all(x, x >= 0)');
  const hLoop = rawExp.cel_compile_handle();
  assert.ok(hLoop >= 65536);
  for (const badCost of [0, -5, 3_000_000_000 | 0]) {
    pushRaw(JSON.stringify({ ctx: {}, unknowns: [] }));
    rawExp.cel_eval_handle(hLoop, badCost);
    assert.equal(readRaw().ok, false, `cel_eval_handle must fail closed for max_cost=${badCost}`);

    pushRaw(JSON.stringify({ expr: 'lists.range(5).all(x, x >= 0)', ctx: '{}', unknowns: '' }));
    rawExp.cel_eval_playground(badCost);
    assert.equal(readRaw().ok, false, `cel_eval_playground must fail closed for max_cost=${badCost}`);
  }
  assert.equal(rawExp.cel_free_handle(hLoop), 1);
}

console.log(`NPM_WASMG_SDK_OK wasm_bytes=${cel.wasmBytes} imports=${cel.importsCount} tests=ALL_PASSED`);
