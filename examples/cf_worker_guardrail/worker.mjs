/**
 * Zero-cold-start Cloudflare Worker Edge MCP & AI Agent Guardrail Gateway
 * powered by @xinorigin/moon-cel (0-import MoonBit WasmGC).
 *
 * Wrangler bundles the static `.wasm` import as a pre-compiled `WebAssembly.Module`
 * at deploy time, so `createCelEngine(wasmMod)` skips network fetch and Wasm compilation.
 *
 * Licensed under Apache-2.0 (`../../LICENSE`). Upstream `moonbitlang/core` (IDEA) and
 * third-party BSD/MIT/SunPro notices for `moon_cel_gc.wasm` live in `../../npm/NOTICE`.
 */

import wasmMod from './moon_cel_gc.wasm';
import { createCelEngine } from '../../npm/edge.mjs';

const SERVER_VERSION = '0.2.6';
const MAX_BODY_BYTES = 2_097_152;
const PLAYGROUND_DEFAULT_MAX_COST = 1_000_000;
const PLAYGROUND_MAX_COST_CAP = 1_000_000;
const _te = new TextEncoder();

function constantTimeEqual(a, b) {
  const ab = _te.encode(String(a));
  const bb = _te.encode(String(b));
  const len = Math.max(ab.length, bb.length);
  let diff = ab.length ^ bb.length;
  for (let i = 0; i < len; i += 1) {
    diff |= (ab[i] ?? 0) ^ (bb[i] ?? 0);
  }
  return diff === 0 && ab.length > 0;
}

function isTrustedGatewayRequest(request, env) {
  const expected = env?.GATEWAY_AUTH_TOKEN;
  if (typeof expected !== 'string' || expected.length === 0) {
    return false;
  }
  const auth = request.headers.get('Authorization') || '';
  if (!auth.startsWith('Bearer ')) {
    return false;
  }
  return constantTimeEqual(auth.slice('Bearer '.length), expected);
}

const DEFAULT_POLICIES = [
  {
    id: 'mcp-no-destructive-shell',
    title: 'Block destructive shell commands unconditionally',
    expr: "!tool.?command.orValue('').matches(r'(?is)(\\brm\\s+(?:-[a-z]*(?:r[a-z]*f|f[a-z]*r)[a-z]*|(?:-r|--recursive)(?:\\s+\\S+)*\\s+(?:-f|--force)|(?:-f|--force)(?:\\s+\\S+)*\\s+(?:-r|--recursive)|(?:-[a-z]*r[a-z]*|--recursive)\\s+/)|\\bmkfs(?:\\.[a-z0-9]+)?\\b|\\bdd\\s+if=|\\b(?:curl|wget)\\b.*\\|\\s*(?:ba|z|da|k|a)?sh\\b)')",
  },
  {
    id: 'mcp-no-secret-exfil',
    title: 'Prevent reading credential files or exfiltrating to unapproved hosts',
    expr: "cel.bind(host, tool.?target_host.orValue(''), tool.?paths.orValue([]).all(p, !p.matches(r'(?i)(\\.env|id_rsa|credentials|secret|\\.aws/)')) && (host == '' || (size(host) <= 253 && host.matches(r'(?i)^(?:api\\.github\\.com|(?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.)+internal\\.corp)$'))))",
  },
  {
    id: 'mcp-budget-and-allowlist',
    title: 'Enforce tool allowlist, trust tier, and per-call USD spend cap',
    expr: 'cel.bind(cost, tool.?estimated_cost_usd.orValue(0.0), tool.name in agent.?allowed_tools.orValue([]) && cost >= 0.0 && (cost <= 2.50 || (agent.?trust_tier.orValue(0) >= 3 && agent.human_approved)))',
  },
  {
    id: 'mcp-business-hours-prod',
    title: 'Require human approval for production mutations outside 08:00-20:00 UTC',
    expr: "agent.?env.orValue('dev') != 'prod' || (has(agent.timestamp) && cel.bind(hr, timestamp(agent.timestamp).getHours(), hr >= 8 && hr < 20)) || agent.human_approved",
  },
];

const DEFAULT_AGENT = {
  agent_id: 'edge-agent',
  env: 'prod',
  trust_tier: 0,
  allowed_tools: [],
};

const TOOL_CATALOG = [
  {
    name: 'git_diff',
    description: 'Inspect git diff for workspace changes.',
    inputSchema: {
      type: 'object',
      properties: {
        command: { type: 'string' },
        paths: { type: 'array', items: { type: 'string' } },
        estimated_cost_usd: { type: 'number' },
      },
      required: ['command'],
    },
  },
  {
    name: 'read_file',
    description: 'Read a repository file within allowed workspace paths.',
    inputSchema: {
      type: 'object',
      properties: {
        paths: { type: 'array', items: { type: 'string' } },
        estimated_cost_usd: { type: 'number' },
      },
      required: ['paths'],
    },
  },
  {
    name: 'deploy_prod',
    description: 'Trigger a production rollout (requires human approval above $2.50).',
    inputSchema: {
      type: 'object',
      properties: {
        command: { type: 'string' },
        target_host: { type: 'string' },
        paths: { type: 'array', items: { type: 'string' } },
        estimated_cost_usd: { type: 'number' },
      },
      required: ['command'],
    },
  },
  {
    name: 'shell',
    description: 'Execute a guarded shell command.',
    inputSchema: {
      type: 'object',
      properties: {
        command: { type: 'string' },
        estimated_cost_usd: { type: 'number' },
      },
      required: ['command'],
    },
  },
  {
    name: 'http_post',
    description: 'Send an outbound HTTP POST request to an allowlisted host.',
    inputSchema: {
      type: 'object',
      properties: {
        target_host: { type: 'string' },
        paths: { type: 'array', items: { type: 'string' } },
        estimated_cost_usd: { type: 'number' },
      },
      required: ['target_host'],
    },
  },
];

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type, Authorization',
};

let runtimePromise = null;

function getRuntime() {
  if (!runtimePromise) {
    runtimePromise = (async () => {
      const cel = await createCelEngine(wasmMod);
      const compiledPolicies = DEFAULT_POLICIES.map((p) => ({
        ...p,
        prog: cel.compile(p.expr),
      }));
      return { cel, compiledPolicies };
    })().catch((err) => {
      runtimePromise = null;
      throw err;
    });
  }
  return runtimePromise;
}

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function isAllowedUnknownPath(u) {
  if (typeof u !== 'string') return false;
  const s = u.trim();
  if (!s) return false;
  if (
    s === 'tool' ||
    s.startsWith('tool.') ||
    s.startsWith('tool[') ||
    s === '.tool' ||
    s.startsWith('.tool.') ||
    s.startsWith('.tool[')
  ) {
    return false;
  }
  return true;
}

function buildMcpEvalContext(params, nowIso, trustedGateway = false) {
  const args = isPlainObject(params?.arguments) ? params.arguments : {};
  const meta = trustedGateway && isPlainObject(params?._meta) ? params._meta : {};

  // Strict MCP trust boundary: NEVER accept params.tool, args.tool, params.agent, args.agent, params.unknowns, or args.unknowns,
  // and ONLY accept _meta.agent / _meta.unknowns from requests authenticated with env.GATEWAY_AUTH_TOKEN.
  const tool = {
    ...args,
    name: typeof params?.name === 'string' ? params.name : '',
  };

  const agent = {
    ...DEFAULT_AGENT,
    ...(isPlainObject(meta.agent) ? meta.agent : {}),
  };
  if (agent.timestamp === undefined) {
    agent.timestamp = nowIso;
  }

  const unknownSet = new Set();
  if (Array.isArray(meta.unknowns)) {
    for (const u of meta.unknowns) {
      if (isAllowedUnknownPath(u)) {
        unknownSet.add(u.trim());
      }
    }
  }
  if (agent.human_approved === undefined) {
    unknownSet.add('agent.human_approved');
  } else {
    unknownSet.delete('agent.human_approved');
  }

  return { ctx: { tool, agent }, unknowns: [...unknownSet] };
}

function normalizeGuardrailRequest(body, nowIso, trustedGateway = false) {
  let tool;
  if (isPlainObject(body.tool)) {
    tool = { ...body.tool };
    if (typeof tool.name !== 'string') {
      tool.name = typeof body.name === 'string' ? body.name : '';
    }
  } else {
    const args = isPlainObject(body.arguments) ? body.arguments : {};
    tool = {
      ...args,
      name: typeof body.name === 'string' ? body.name : '',
    };
  }

  // Unauthenticated callers cannot supply agent privilege fields or downgrade checks via unknowns.
  const rawAgent = trustedGateway
    ? isPlainObject(body._meta?.agent)
      ? body._meta.agent
      : isPlainObject(body.agent)
        ? body.agent
        : {}
    : {};
  const agent = {
    ...DEFAULT_AGENT,
    ...rawAgent,
  };
  if (agent.timestamp === undefined) {
    agent.timestamp = nowIso;
  }

  const unknownSet = new Set();
  if (trustedGateway) {
    for (const list of [body.unknowns, body._meta?.unknowns]) {
      if (Array.isArray(list)) {
        for (const u of list) {
          if (isAllowedUnknownPath(u)) {
            unknownSet.add(u.trim());
          }
        }
      }
    }
  }
  if (agent.human_approved === undefined) {
    unknownSet.add('agent.human_approved');
  } else {
    unknownSet.delete('agent.human_approved');
  }

  return { ctx: { tool, agent }, unknowns: [...unknownSet] };
}

function evaluatePolicies(compiledPolicies, ctx, unknowns, maxCost = 1_000_000) {
  const policies = [];
  const blockedPolicies = [];
  const pendingPolicies = [];
  const waitingSet = new Set();
  const residuals = [];
  let totalCost = 0;

  for (const policy of compiledPolicies) {
    const res =
      unknowns.length > 0
        ? policy.prog.evalPartial(ctx, unknowns, maxCost)
        : policy.prog.eval(ctx, maxCost);

    const costUsed = Number(res.cost_used || 0);
    totalCost += costUsed;

    if (!res.ok) {
      blockedPolicies.push(policy.id);
      policies.push({
        id: policy.id,
        status: 'ERROR',
        cost_used: costUsed,
        error: res.error || 'CEL evaluation failed',
      });
      continue;
    }

    if (res.value_json === true) {
      policies.push({ id: policy.id, status: 'ALLOW', cost_used: costUsed });
      continue;
    }

    const unknownPaths = Array.isArray(res.value_json?.$unknown) ? res.value_json.$unknown : null;
    if (unknownPaths !== null || (typeof res.residual === 'string' && res.residual.length > 0)) {
      const waiting = unknownPaths || [];
      for (const w of waiting) waitingSet.add(w);
      const residual = res.residual || '';
      if (residual) residuals.push(residual);
      const entry = {
        id: policy.id,
        status: 'PENDING',
        cost_used: costUsed,
        waiting_for: waiting,
        residual,
      };
      pendingPolicies.push(entry);
      policies.push(entry);
      continue;
    }

    blockedPolicies.push(policy.id);
    policies.push({
      id: policy.id,
      status: 'DENY',
      cost_used: costUsed,
      value: res.value_display,
    });
  }

  const verdict =
    blockedPolicies.length > 0
      ? 'BLOCKED'
      : pendingPolicies.length > 0
        ? 'REQUIRE_HUMAN_APPROVAL'
        : 'APPROVED';

  const uniqueResiduals = [...new Set(residuals)];
  const residual =
    uniqueResiduals.length <= 1
      ? uniqueResiduals[0] || ''
      : uniqueResiduals.map((r) => `(${r})`).join(' && ');

  return {
    verdict,
    cost_used: totalCost,
    blocked_policies: blockedPolicies,
    pending_policies: pendingPolicies,
    waiting_for: [...waitingSet],
    residual,
    policies,
  };
}

function jsonResponse(payload, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      ...CORS_HEADERS,
      ...extraHeaders,
    },
  });
}

async function readBoundedBody(request, maxBytes) {
  const clHeader = request.headers.get('content-length');
  if (clHeader !== null) {
    const cl = Number(clHeader);
    if (Number.isFinite(cl) && cl > maxBytes) {
      return { ok: false, tooLarge: true };
    }
  }
  if (!request.body) {
    return { ok: true, text: '' };
  }
  const reader = request.body.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      total += value.byteLength;
      if (total > maxBytes) {
        try {
          await reader.cancel();
        } catch {
          // ignore cancel errors on aborted stream
        }
        return { ok: false, tooLarge: true };
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const combined = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return { ok: true, text: new TextDecoder().decode(combined) };
}

async function handleMcpRpc(req, runtime, nowIso, trustedGateway = false) {
  if (!isPlainObject(req) || req.jsonrpc !== '2.0' || typeof req.method !== 'string') {
    return jsonResponse(
      { jsonrpc: '2.0', id: req?.id ?? null, error: { code: -32600, message: 'Invalid Request' } },
      400,
    );
  }

  const hasId = Object.prototype.hasOwnProperty.call(req, 'id') && req.id !== undefined;
  if (!hasId) {
    return new Response(null, { status: 202, headers: CORS_HEADERS });
  }

  if (req.method === 'initialize') {
    return jsonResponse({
      jsonrpc: '2.0',
      id: req.id,
      result: {
        protocolVersion: '2024-11-05',
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: 'moon-cel-cf-guardrail', version: SERVER_VERSION },
        _meta: {
          imports_count: runtime.cel.importsCount,
          policy_count: runtime.compiledPolicies.length,
        },
      },
    });
  }

  if (req.method === 'ping') {
    return jsonResponse({ jsonrpc: '2.0', id: req.id, result: {} });
  }

  if (req.method === 'tools/list') {
    return jsonResponse({ jsonrpc: '2.0', id: req.id, result: { tools: TOOL_CATALOG } });
  }

  if (req.method === 'tools/call') {
    const params = req.params;
    if (!isPlainObject(params) || typeof params.name !== 'string' || !params.name) {
      return jsonResponse(
        {
          jsonrpc: '2.0',
          id: req.id,
          error: { code: -32602, message: 'Invalid params: tools/call requires params.name' },
        },
        400,
      );
    }
    if (params.arguments !== undefined && !isPlainObject(params.arguments)) {
      return jsonResponse(
        {
          jsonrpc: '2.0',
          id: req.id,
          error: { code: -32602, message: 'Invalid params: tools/call params.arguments must be an object' },
        },
        400,
      );
    }
    if (params._meta !== undefined && !isPlainObject(params._meta)) {
      return jsonResponse(
        {
          jsonrpc: '2.0',
          id: req.id,
          error: { code: -32602, message: 'Invalid params: tools/call params._meta must be an object' },
        },
        400,
      );
    }

    const { ctx, unknowns } = buildMcpEvalContext(params, nowIso, trustedGateway);
    let audit;
    try {
      audit = evaluatePolicies(runtime.compiledPolicies, ctx, unknowns);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (err instanceof RangeError) {
        return jsonResponse(
          { jsonrpc: '2.0', id: req.id, error: { code: -32000, message: `Payload too large: ${msg}` } },
          413,
        );
      }
      return jsonResponse(
        { jsonrpc: '2.0', id: req.id, error: { code: -32603, message: `Internal error: ${msg}` } },
        500,
      );
    }

    if (audit.verdict === 'BLOCKED') {
      return jsonResponse(
        {
          jsonrpc: '2.0',
          id: req.id,
          error: {
            code: -32001,
            message: 'POLICY_BLOCKED',
            data: audit,
          },
        },
        403,
        { 'X-Cel-Verdict': audit.verdict, 'X-Cel-Cost-Used': String(audit.cost_used) },
      );
    }

    if (audit.verdict === 'REQUIRE_HUMAN_APPROVAL') {
      return jsonResponse(
        {
          jsonrpc: '2.0',
          id: req.id,
          error: {
            code: -32002,
            message: 'REQUIRE_HUMAN_APPROVAL',
            data: audit,
          },
        },
        428,
        { 'X-Cel-Verdict': audit.verdict, 'X-Cel-Cost-Used': String(audit.cost_used) },
      );
    }

    return jsonResponse(
      {
        jsonrpc: '2.0',
        id: req.id,
        result: {
          content: [{ type: 'text', text: JSON.stringify({ approved: true, tool: ctx.tool.name }) }],
          isError: false,
          _meta: { guardrail: audit },
        },
      },
      200,
      { 'X-Cel-Verdict': audit.verdict, 'X-Cel-Cost-Used': String(audit.cost_used) },
    );
  }

  return jsonResponse(
    {
      jsonrpc: '2.0',
      id: req.id ?? null,
      error: { code: -32601, message: `Method not found: ${req.method}` },
    },
    404,
  );
}

export default {
  async fetch(request, env = {}) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);

    if (request.method === 'GET' && url.pathname === '/health') {
      const runtime = await getRuntime();
      return jsonResponse({
        ok: true,
        runtime: 'cloudflare-worker',
        engine: '@xinorigin/moon-cel',
        version: SERVER_VERSION,
        imports_count: runtime.cel.importsCount,
        policies_loaded: runtime.compiledPolicies.length,
      });
    }

    if (request.method !== 'POST') {
      return jsonResponse({ ok: false, error: 'Method Not Allowed' }, 405);
    }

    const isMcpPath = url.pathname === '/mcp';
    const bodyRead = await readBoundedBody(request, MAX_BODY_BYTES);
    if (!bodyRead.ok) {
      if (isMcpPath) {
        return jsonResponse(
          {
            jsonrpc: '2.0',
            id: null,
            error: { code: -32000, message: 'Payload too large (exceeds 2 MiB limit)' },
          },
          413,
        );
      }
      return jsonResponse({ ok: false, error: 'Payload too large (exceeds 2 MiB limit)' }, 413);
    }

    let body;
    try {
      body = JSON.parse(bodyRead.text);
    } catch {
      if (isMcpPath) {
        return jsonResponse(
          { jsonrpc: '2.0', id: null, error: { code: -32700, message: 'Parse error' } },
          400,
        );
      }
      return jsonResponse({ ok: false, error: 'Invalid JSON request body' }, 400);
    }

    const runtime = await getRuntime();
    const nowIso = new Date().toISOString();
    const trustedGateway = isTrustedGatewayRequest(request, env);

    if (isMcpPath || (isPlainObject(body) && body.jsonrpc === '2.0')) {
      return handleMcpRpc(body, runtime, nowIso, trustedGateway);
    }

    if (!isPlainObject(body)) {
      return jsonResponse({ ok: false, error: 'Request body must be a JSON object' }, 400);
    }

    if (typeof body.expr === 'string') {
      const rawCost = body.max_cost ?? PLAYGROUND_DEFAULT_MAX_COST;
      if (
        typeof rawCost === 'boolean' ||
        rawCost === '' ||
        !Number.isFinite(Number(rawCost)) ||
        Math.trunc(Number(rawCost)) < 1
      ) {
        return jsonResponse({ ok: false, error: 'Invalid max_cost: must be a positive integer' }, 400);
      }
      const maxCost = Math.min(Math.trunc(Number(rawCost)), PLAYGROUND_MAX_COST_CAP);
      try {
        const res = runtime.cel.evalPlayground(
          body.expr,
          body.ctx ?? {},
          body.unknowns ?? [],
          maxCost,
        );
        return jsonResponse(res, res.ok ? 200 : 400);
      } catch (err) {
        if (err instanceof RangeError) {
          return jsonResponse({ ok: false, error: err.message }, 413);
        }
        throw err;
      }
    }

    const { ctx, unknowns } = normalizeGuardrailRequest(body, nowIso, trustedGateway);
    let audit;
    try {
      audit = evaluatePolicies(runtime.compiledPolicies, ctx, unknowns);
    } catch (err) {
      if (err instanceof RangeError) {
        return jsonResponse({ ok: false, error: err.message }, 413);
      }
      throw err;
    }

    const headers = {
      'X-Cel-Verdict': audit.verdict,
      'X-Cel-Cost-Used': String(audit.cost_used),
    };

    if (audit.verdict === 'BLOCKED') {
      return jsonResponse({ ok: false, code: 'POLICY_BLOCKED', ...audit }, 403, headers);
    }
    if (audit.verdict === 'REQUIRE_HUMAN_APPROVAL') {
      return jsonResponse({ ok: false, code: 'REQUIRE_HUMAN_APPROVAL', ...audit }, 428, headers);
    }
    return jsonResponse({ ok: true, ...audit }, 200, headers);
  },
};
