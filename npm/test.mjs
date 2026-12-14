import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { createCelEngine } from './index.mjs';
import { createCelEngine as createEdgeCelEngine } from './edge.mjs';

const cel = await createCelEngine();
assert.equal(cel.importsCount, 0, 'WasmGC module must have 0 host imports');
// v0.2.4 baseline: embeds RE2 Unicode 17.0.0 tables alongside IANA TZDB 2026f;
// assert a bounded ceiling rather than exact byte size across macOS/Linux builds.
assert.ok(cel.wasmBytes > 50_000 && cel.wasmBytes <= 1_250_000, 'Unexpected WasmGC size');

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

// 4b. The declaration promises a structural `{ arrayBuffer() }` source; the runtime must
//     accept exactly that shape instead of only `Response` instances.
const duckSource = { arrayBuffer: async () => wasmBytes };
const edgeFromDuck = await createEdgeCelEngine(duckSource);
assert.equal(edgeFromDuck.wasmBytes, wasmBytes.byteLength);
assert.equal(edgeFromDuck.evalPlayground('19 + 23').value_json, 42);
await assert.rejects(
  () => createEdgeCelEngine({ arrayBuffer: async () => 'not wasm bytes' }),
  /arrayBuffer\(\) must resolve to Wasm bytes/,
);

// 4c. Context contract: the same input must behave identically through evalPlayground,
//     compile().eval and compile().evalPartial on both the Node and the Edge entry.
//     Raw JSON strings are forwarded verbatim (parsing only validates), and a non-object
//     root is rejected by all three entries with the same reason.
function checkCtxContract(engine, label) {
  const program = engine.compile('1 + 1 == 2');
  const accepted = [
    ['object', { env: 'prod' }],
    ['object text', '{"env":"prod"}'],
    ['object text with whitespace', '  {  "env" : "prod" }  '],
  ];
  const rejected = [
    ['non-object root', JSON.stringify('{}')],
    ['array root', '[]'],
    ['null root', 'null'],
    ['double encoded', JSON.stringify('{"env":"prod"}')],
    ['invalid json', '{invalid'],
  ];
  for (const [name, ctx] of accepted) {
    for (const [entry, result] of [
      ['eval', program.eval(ctx)],
      ['evalPartial', program.evalPartial(ctx, [])],
      ['evalPlayground', engine.evalPlayground('1 + 1 == 2', ctx)],
    ]) {
      assert.equal(result.ok, true, `${label} ${entry} ${name}: ${result.error}`);
      assert.equal(result.value_json, true, `${label} ${entry} ${name}`);
    }
  }
  for (const [name, ctx] of rejected) {
    for (const [entry, result] of [
      ['eval', program.eval(ctx)],
      ['evalPartial', program.evalPartial(ctx, [])],
      ['evalPlayground', engine.evalPlayground('1 + 1 == 2', ctx)],
    ]) {
      assert.equal(result.ok, false, `${label} ${entry} ${name} was accepted`);
      assert.match(
        result.error ?? '',
        /JSON activation root|invalid JSON context|context must be/,
        `${label} ${entry} ${name}: ${result.error}`,
      );
    }
  }
  program.free();
}
checkCtxContract(cel, 'node');
checkCtxContract(edgeFromU8, 'edge');

// 4d. Raw JSON text is forwarded unchanged: JSON.parse + JSON.stringify would turn the
//     `1e400` literal into `null`, which would turn this into an evaluation error.
const literalProgram = cel.compile('x > 0');
const literalResult = literalProgram.eval('{"x": 1e400}');
assert.equal(literalResult.ok, true, literalResult.error);
assert.equal(literalResult.value_json, true);
literalProgram.free();
// Non-object JavaScript inputs are rejected like non-object JSON roots.
for (const bad of [[], 0, true]) {
  const result = cel.evalPlayground('1 + 1 == 2', bad);
  assert.equal(result.ok, false, `input ${JSON.stringify(bad)} was accepted`);
  assert.match(result.error ?? '', /context must be a plain JSON object/);
}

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

// 4. RE2 Unicode SimpleFold, Unicode properties, quoting, octal, POSIX, and PCRE rejection
{
  const re2Pass = [
    ["'É'.matches('(?i)é')", true],
    ["'σ'.matches('(?i)^Σ$')", true],
    ["'ς'.matches('(?i)^[σ]$')", true],
    ["'É'.matches('(?i)^[^é]$')", false],
    ["'a'.matches('(?i)^[^é]$')", true],
    ["'K'.matches('(?i)^k$')", true],
    ["'éΣ你'.matches('^\\\\p{L}+$')", true],
    ["'Σσς'.matches('^\\\\p{Greek}+$')", true],
    ["'μ'.matches('(?i)^\\\\P{Greek}$')", false],
    ["'a.b+*'.matches('^\\\\Qa.b+*\\\\E$')", true],
    ["'A'.matches('^\\\\101$')", true],
    ["'😀'.matches('^\\\\x{1F600}$')", true],
    ["'aZ_09'.matches('^[[:word:]]+$')", true],
    ["'abc'.matches('^(?P<tok>[a-z]+)$')", true],
    ["'ÉΣ'.matches('^\\\\p{Assigned}+$')", true],
    ["'a'.matches('^(?<x>a)$')", true],
    ["google.protobuf.FloatValue{value: 1.5} == 1.5", true],
    ["// CEL line comment\n{'type': 7}.type == 7", true],
  ];
  for (const [expr, expected] of re2Pass) {
    const res = cel.evalPlayground(expr);
    assert.equal(res.ok, true, expr);
    assert.equal(res.value_json, expected, expr);
  }
  for (const badExpr of [
    "'a'.matches('(a)\\\\1')",
    "'a'.matches('\\\\u0041')",
    "'a'.matches('(?<=a)b')",
    "'a'.matches('a**')",
    "'a'.matches('(?i-)')",
    "# non-CEL hash comment\ntrue",
    "google.protobuf.Value{string_value: 'a', bool_value: true}",
  ]) {
    const res = cel.evalPlayground(badExpr);
    assert.equal(res.ok, false, `non-RE2 pattern must be rejected: ${badExpr}`);
  }
}

// Non-plain objects and invalid maxCost/expr inputs must fail closed (never coerce to {} or maxCost=1_000_000).
for (const nonPlain of [new Map(), new Set([1]), new Date(0), /abc/]) {
  const res = cel.evalPlayground('1 + 1 == 2', nonPlain);
  assert.equal(res.ok, false, `non-plain ctx ${Object.prototype.toString.call(nonPlain)} was accepted`);
  assert.match(res.error ?? '', /plain JSON object/);
}
for (const badExpr of [null, undefined, 123, {}]) {
  assert.throws(() => cel.compile(badExpr), /expr must be a string/);
  const pgRes = cel.evalPlayground(badExpr);
  assert.equal(pgRes.ok, false);
  assert.match(pgRes.error ?? '', /expr must be a string/);
}
const cheapProg = cel.compile('1 + 1');
for (const badCost of [0, -1, 0.5, 'abc', '', true, Infinity, NaN]) {
  const pgRes = cel.evalPlayground('1 + 1', {}, '', badCost);
  assert.equal(pgRes.ok, false, `evalPlayground failed open on maxCost=${String(badCost)}`);
  const hRes = cheapProg.eval({}, badCost);
  assert.equal(hRes.ok, false, `compile.eval failed open on maxCost=${String(badCost)}`);
  const pRes = cheapProg.evalPartial({}, [], badCost);
  assert.equal(pRes.ok, false, `compile.evalPartial failed open on maxCost=${String(badCost)}`);
}
cheapProg.free();

// Relative filesystem path resolves from process.cwd() and empty string rejects.
await assert.rejects(() => createCelEngine(''), /cannot be empty/);
{
  const prevCwd = process.cwd();
  try {
    process.chdir(fileURLToPath(new URL('..', import.meta.url)));
    const celRel = await createCelEngine('npm/moon_cel_gc.wasm');
    assert.equal(celRel.evalPlayground('1 + 2').value_json, 3);
  } finally {
    process.chdir(prevCwd);
  }
}

console.log(`NPM_WASMG_SDK_OK wasm_bytes=${cel.wasmBytes} imports=${cel.importsCount} tests=ALL_PASSED`);
