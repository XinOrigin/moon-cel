/**
 * Zero-cold-start Cloudflare Worker Edge MCP & AI Agent Guardrail Gateway
 * powered by @xinorigin/moon-cel (0-import MoonBit WasmGC).
 *
 * Wrangler bundles the static `.wasm` import as a pre-compiled `WebAssembly.Module`
 * at deploy time, so `createCelEngine(wasmMod)` skips network fetch and Wasm compilation.
 */

import wasmMod from '../../npm/moon_cel_gc.wasm';
import { createCelEngine } from '../../npm/index.mjs';

const DEFAULT_POLICIES = [
  {
    id: 'mcp-no-destructive-shell',
    title: 'Block destructive shell commands unconditionally',
    expr: "!tool.?command.orValue('').matches(r'(?i)(rm\\s+-rf|mkfs|dd\\s+if=|curl.*\\|\\s*sh)')",
  },
  {
    id: 'mcp-no-secret-exfil',
    title: 'Prevent reading credential files or exfiltrating to unapproved hosts',
    expr: "tool.?paths.orValue([]).all(p, !p.matches(r'(?i)(\\.env|id_rsa|credentials|secret|\\.aws/)')) && (tool.?target_host.orValue('') == '' || tool.?target_host.orValue('').endsWith('.internal.corp') || tool.?target_host.orValue('') == 'api.github.com')",
  },
  {
    id: 'mcp-budget-and-allowlist',
    title: 'Enforce tool allowlist, trust tier, and per-call USD spend cap',
    expr: 'cel.bind(cost, tool.?estimated_cost_usd.orValue(0.0), tool.name in agent.?allowed_tools.orValue([]) && (cost <= 2.50 || (agent.?trust_tier.orValue(0) >= 3 && agent.human_approved)))',
  },
  {
    id: 'mcp-business-hours-prod',
    title: 'Require human approval for production mutations outside 08:00-20:00 UTC',
    expr: "agent.?env.orValue('dev') != 'prod' || !has(agent.timestamp) || cel.bind(hr, timestamp(agent.timestamp).getHours(), hr >= 8 && hr < 20) || agent.human_approved",
  },
];

const DEFAULT_AGENT = {
  agent_id: 'edge-agent',
  env: 'prod',
  trust_tier: 4,
  allowed_tools: ['git_diff', 'read_file', 'run_tests', 'deploy_prod', 'shell', 'http_post'],
};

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
    })();
  }
  return runtimePromise;
}

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function normalizeInput(body) {
  const tool = isPlainObject(body.tool)
    ? { ...body.tool }
    : {
        ...(isPlainObject(body.arguments) ? body.arguments : {}),
        name: String(body.name ?? body.arguments?.name ?? ''),
      };
  const agent = {
    ...DEFAULT_AGENT,
    ...(isPlainObject(body._meta?.agent)
      ? body._meta.agent
      : isPlainObject(body.agent)
        ? body.agent
        : {}),
  };

  const unknownSet = new Set(Array.isArray(body.unknowns) ? body.unknowns : []);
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

async function handleMcpRpc(req, runtime) {
  if (!isPlainObject(req) || req.jsonrpc !== '2.0' || typeof req.method !== 'string') {
    return jsonResponse({ jsonrpc: '2.0', id: req?.id ?? null, error: { code: -32600, message: 'Invalid Request' } }, 400);
  }

  if (req.method === 'initialize') {
    return jsonResponse({
      jsonrpc: '2.0',
      id: req.id,
      result: {
        protocolVersion: '2024-11-05',
        capabilities: { tools: { listChanged: false } },
        serverInfo: { name: 'moon-cel-cf-guardrail', version: '0.2.0' },
        _meta: {
          imports_count: runtime.cel.importsCount,
          policy_count: runtime.compiledPolicies.length,
        },
      },
    });
  }

  if (req.method === 'tools/call') {
    const params = req.params;
    if (!isPlainObject(params) || typeof params.name !== 'string' || !params.name) {
      return jsonResponse({
        jsonrpc: '2.0',
        id: req.id,
        error: { code: -32602, message: 'Invalid params: tools/call requires params.name' },
      }, 400);
    }

    const { ctx, unknowns } = normalizeInput(params);
    const audit = evaluatePolicies(runtime.compiledPolicies, ctx, unknowns);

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

  return jsonResponse({
    jsonrpc: '2.0',
    id: req.id ?? null,
    error: { code: -32601, message: `Method not found: ${req.method}` },
  }, 404);
}

export default {
  async fetch(request) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);
    const runtime = await getRuntime();

    if (request.method === 'GET' && url.pathname === '/health') {
      return jsonResponse({
        ok: true,
        runtime: 'cloudflare-worker',
        engine: '@xinorigin/moon-cel',
        imports_count: runtime.cel.importsCount,
        policies_loaded: runtime.compiledPolicies.length,
      });
    }

    if (request.method !== 'POST') {
      return jsonResponse({ ok: false, error: 'Method Not Allowed' }, 405);
    }

    let body;
    try {
      body = await request.json();
    } catch {
      return jsonResponse({ ok: false, error: 'Invalid JSON request body' }, 400);
    }

    if (url.pathname === '/mcp' || body?.jsonrpc === '2.0') {
      return handleMcpRpc(body, runtime);
    }

    if (typeof body?.expr === 'string') {
      const res = runtime.cel.evalPlayground(
        body.expr,
        body.ctx || {},
        body.unknowns || [],
        Number(body.max_cost || 1_000_000),
      );
      return jsonResponse(res, res.ok ? 200 : 400);
    }

    const { ctx, unknowns } = normalizeInput(body || {});
    const audit = evaluatePolicies(runtime.compiledPolicies, ctx, unknowns);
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
