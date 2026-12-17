#!/usr/bin/env node
/**
 * Real MCP (Model Context Protocol) JSON-RPC 2.0 stdio Guardrail Server/Filter
 * powered by @xinorigin/moon-cel (0-import MoonBit WasmGC sandbox).
 *
 * Reads newline-delimited JSON-RPC 2.0 messages from stdin and writes responses
 * to stdout. Diagnostic logs are emitted only to stderr when --verbose is set.
 *
 * Usage:
 *   node mcp_stdio_guardrail.mjs [--policies <file.json>] [--max-cost <n>] [--verbose]
 */

import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { createCelEngine } from './index.mjs';

export const SERVER_VERSION = '0.2.6';
export const MAX_LINE_BYTES = 4_194_304;
const MAX_INT32 = 2_147_483_647;

export const DEFAULT_POLICIES = [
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

export const DEFAULT_AGENT = {
  agent_id: 'mcp-client',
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

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function parseArgs(argv) {
  const opts = {
    policiesPath: null,
    maxCost: 1_000_000,
    maxCostExplicit: false,
    verbose: false,
    help: false,
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--policies' || arg === '-p') {
      if (i + 1 >= argv.length) throw new Error(`${arg} requires a file path`);
      opts.policiesPath = argv[++i];
    } else if (arg.startsWith('--policies=')) {
      opts.policiesPath = arg.slice('--policies='.length);
    } else if (arg === '--max-cost') {
      if (i + 1 >= argv.length) throw new Error('--max-cost requires a number');
      opts.maxCost = Number(argv[++i]);
      opts.maxCostExplicit = true;
    } else if (arg.startsWith('--max-cost=')) {
      opts.maxCost = Number(arg.slice('--max-cost='.length));
      opts.maxCostExplicit = true;
    } else if (arg === '--verbose' || arg === '-v') {
      opts.verbose = true;
    } else if (arg === '--help' || arg === '-h') {
      opts.help = true;
    } else {
      throw new Error(`Unknown CLI argument: ${arg}`);
    }
  }
  if (!Number.isFinite(opts.maxCost) || opts.maxCost <= 0) {
    throw new Error(`Invalid --max-cost value: ${opts.maxCost}`);
  }
  opts.maxCost = Math.min(Math.max(1, Math.trunc(opts.maxCost)), MAX_INT32);
  return opts;
}

export async function loadPolicyConfig(policiesPath, cliMaxCost, cliMaxCostExplicit = false) {
  if (!policiesPath) {
    return {
      policies: DEFAULT_POLICIES,
      defaultAgent: DEFAULT_AGENT,
      defaultUnknowns: [],
      maxCost: cliMaxCost,
    };
  }
  const absPath = path.resolve(process.cwd(), policiesPath);
  const raw = await readFile(absPath, 'utf8');
  const parsed = JSON.parse(raw);
  const list = Array.isArray(parsed) ? parsed : parsed?.policies;
  if (!Array.isArray(list) || list.length === 0) {
    throw new Error(`Policy file ${absPath} must contain a non-empty array or { policies: [...] }`);
  }
  for (const item of list) {
    if (!item || typeof item.id !== 'string' || typeof item.expr !== 'string') {
      throw new Error(`Each policy in ${absPath} must have string "id" and "expr" fields`);
    }
  }
  let effectiveMaxCost = cliMaxCost;
  if (isPlainObject(parsed) && Object.prototype.hasOwnProperty.call(parsed, 'maxCost')) {
    if (typeof parsed.maxCost !== 'number' || !Number.isFinite(parsed.maxCost) || parsed.maxCost <= 0) {
      throw new Error(`Invalid maxCost in ${absPath}: must be a positive finite number`);
    }
    const fileMaxCost = Math.min(Math.max(1, Math.trunc(parsed.maxCost)), MAX_INT32);
    effectiveMaxCost = cliMaxCostExplicit ? Math.min(cliMaxCost, fileMaxCost) : fileMaxCost;
  }
  return {
    policies: list,
    defaultAgent: isPlainObject(parsed?.defaultAgent)
      ? { ...DEFAULT_AGENT, ...parsed.defaultAgent }
      : DEFAULT_AGENT,
    defaultUnknowns: Array.isArray(parsed?.unknowns) ? parsed.unknowns : [],
    maxCost: effectiveMaxCost,
  };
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

export function buildEvalContext(params, config, now = () => new Date().toISOString()) {
  const args = isPlainObject(params?.arguments) ? params.arguments : {};
  const meta = isPlainObject(params?._meta) ? params._meta : {};

  // Canonical tool object: params.name always wins over args.name, and args.tool never shadows arguments.
  const tool = {
    ...args,
    name: typeof params?.name === 'string' ? params.name : '',
  };

  // Strict trust boundary: agent metadata comes ONLY from server config + trusted _meta.agent.
  const rawAgent = isPlainObject(meta.agent) ? meta.agent : {};
  const agent = {
    ...config.defaultAgent,
    ...rawAgent,
  };

  // Inject server-side UTC timestamp only when omitted (undefined); explicit null/"" fails closed.
  if (agent.timestamp === undefined && typeof now === 'function') {
    const ts = now();
    if (ts !== undefined) {
      agent.timestamp = ts;
    }
  }

  // Strict trust boundary: unknowns come ONLY from server config + trusted _meta.unknowns, never tool.* paths.
  const unknownSet = new Set();
  for (const list of [config.defaultUnknowns, meta.unknowns]) {
    if (Array.isArray(list)) {
      for (const u of list) {
        if (isAllowedUnknownPath(u)) {
          unknownSet.add(u.trim());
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

export function evaluateGuardrailPolicies(compiledPolicies, ctx, unknowns, maxCost) {
  const results = [];
  const blockedPolicies = [];
  const pendingPolicies = [];
  const waitingSet = new Set();
  const residuals = [];
  let totalCostUsed = 0;

  for (const policy of compiledPolicies) {
    const res =
      unknowns.length > 0
        ? policy.prog.evalPartial(ctx, unknowns, maxCost)
        : policy.prog.eval(ctx, maxCost);

    const costUsed = Number(res.cost_used || 0);
    totalCostUsed += costUsed;

    if (!res.ok) {
      blockedPolicies.push(policy.id);
      results.push({
        id: policy.id,
        title: policy.title || policy.id,
        status: 'ERROR',
        cost_used: costUsed,
        error: res.error || 'CEL evaluation failed',
      });
      continue;
    }

    if (res.value_json === true) {
      results.push({
        id: policy.id,
        title: policy.title || policy.id,
        status: 'ALLOW',
        cost_used: costUsed,
      });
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
        title: policy.title || policy.id,
        status: 'PENDING',
        cost_used: costUsed,
        waiting_for: waiting,
        residual,
      };
      pendingPolicies.push(entry);
      results.push(entry);
      continue;
    }

    blockedPolicies.push(policy.id);
    results.push({
      id: policy.id,
      title: policy.title || policy.id,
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
  const combinedResidual =
    uniqueResiduals.length <= 1
      ? uniqueResiduals[0] || ''
      : uniqueResiduals.map((r) => `(${r})`).join(' && ');

  return {
    verdict,
    cost_used: totalCostUsed,
    blocked_policies: blockedPolicies,
    pending_policies: pendingPolicies,
    waiting_for: [...waitingSet],
    residual: combinedResidual,
    policies: results,
  };
}

function executeGuardedTool(tool, audit) {
  const summary = {
    executed: true,
    tool: tool.name,
    arguments: tool,
    guardrail_verdict: audit.verdict,
    cost_used: audit.cost_used,
  };
  return {
    content: [
      {
        type: 'text',
        text: JSON.stringify(summary),
      },
    ],
    isError: false,
    _meta: {
      guardrail: {
        verdict: audit.verdict,
        tool: tool.name,
        cost_used: audit.cost_used,
        policies: audit.policies,
      },
    },
  };
}

function rpcResult(id, result) {
  return { jsonrpc: '2.0', id, result };
}

function rpcError(id, code, message, data) {
  const err = { code, message };
  if (data !== undefined) err.data = data;
  return { jsonrpc: '2.0', id, error: err };
}

async function runServer() {
  const opts = parseArgs(process.argv.slice(2));
  if (opts.help) {
    process.stdout.write(
      'Usage: node mcp_stdio_guardrail.mjs [--policies <file.json>] [--max-cost <n>] [--verbose]\n',
    );
    return;
  }

  const initPromise = (async () => {
    const config = await loadPolicyConfig(opts.policiesPath, opts.maxCost, opts.maxCostExplicit);
    const cel = await createCelEngine();
    const compiledPolicies = config.policies.map((p) => ({
      id: p.id,
      title: p.title || p.id,
      expr: p.expr,
      prog: cel.compile(p.expr),
    }));
    if (opts.verbose) {
      process.stderr.write(
        `[moon-cel-mcp] ready: wasm=${cel.wasmBytes}B imports=${cel.importsCount} policies=${compiledPolicies.length}\n`,
      );
    }
    return { cel, config, compiledPolicies };
  })();

  let runtime;
  try {
    runtime = await initPromise;
  } catch (err) {
    process.stderr.write(`[moon-cel-mcp] startup failed: ${err?.stack || err}\n`);
    process.exit(1);
  }

  const writeMsg = (msg) => {
    process.stdout.write(`${JSON.stringify(msg)}\n`);
  };

  async function handleLine(line) {
    const trimmed = line.trim();
    if (!trimmed) return;

    let req;
    try {
      req = JSON.parse(trimmed);
    } catch {
      writeMsg(rpcError(null, -32700, 'Parse error'));
      return;
    }

    if (!isPlainObject(req) || req.jsonrpc !== '2.0' || typeof req.method !== 'string') {
      writeMsg(rpcError(req?.id ?? null, -32600, 'Invalid Request'));
      return;
    }

    const hasId = Object.prototype.hasOwnProperty.call(req, 'id') && req.id !== undefined;
    // JSON-RPC 2.0 notifications (e.g. notifications/initialized) must not receive a response.
    if (!hasId) return;

    try {
      const { cel, config, compiledPolicies } = runtime;

      if (req.method === 'initialize') {
        writeMsg(
          rpcResult(req.id, {
            protocolVersion: '2024-11-05',
            capabilities: {
              tools: { listChanged: false },
            },
            serverInfo: {
              name: 'moon-cel-mcp-guardrail',
              version: SERVER_VERSION,
            },
            _meta: {
              wasm_bytes: cel.wasmBytes,
              imports_count: cel.importsCount,
              policy_count: compiledPolicies.length,
            },
          }),
        );
        return;
      }

      if (req.method === 'ping') {
        writeMsg(rpcResult(req.id, {}));
        return;
      }

      if (req.method === 'tools/list') {
        writeMsg(rpcResult(req.id, { tools: TOOL_CATALOG }));
        return;
      }

      if (req.method === 'tools/call') {
        const params = req.params;
        if (!isPlainObject(params) || typeof params.name !== 'string' || !params.name) {
          writeMsg(rpcError(req.id, -32602, 'Invalid params: tools/call requires params.name'));
          return;
        }
        if (params.arguments !== undefined && !isPlainObject(params.arguments)) {
          writeMsg(rpcError(req.id, -32602, 'Invalid params: tools/call params.arguments must be an object'));
          return;
        }
        if (params._meta !== undefined && !isPlainObject(params._meta)) {
          writeMsg(rpcError(req.id, -32602, 'Invalid params: tools/call params._meta must be an object'));
          return;
        }

        const { ctx, unknowns } = buildEvalContext(params, config);
        const audit = evaluateGuardrailPolicies(compiledPolicies, ctx, unknowns, config.maxCost);

        if (opts.verbose) {
          process.stderr.write(
            `[moon-cel-mcp] tool=${ctx.tool.name} verdict=${audit.verdict} cost_used=${audit.cost_used} residual=${JSON.stringify(audit.residual)}\n`,
          );
        }

        if (audit.verdict === 'BLOCKED') {
          writeMsg(
            rpcError(req.id, -32001, 'POLICY_BLOCKED', {
              verdict: audit.verdict,
              tool: ctx.tool.name,
              cost_used: audit.cost_used,
              blocked_policies: audit.blocked_policies,
              policies: audit.policies,
            }),
          );
          return;
        }

        if (audit.verdict === 'REQUIRE_HUMAN_APPROVAL') {
          writeMsg(
            rpcError(req.id, -32002, 'REQUIRE_HUMAN_APPROVAL', {
              verdict: audit.verdict,
              tool: ctx.tool.name,
              residual: audit.residual,
              waiting_for: audit.waiting_for,
              cost_used: audit.cost_used,
              pending_policies: audit.pending_policies,
              policies: audit.policies,
            }),
          );
          return;
        }

        writeMsg(rpcResult(req.id, executeGuardedTool(ctx.tool, audit)));
        return;
      }

      writeMsg(rpcError(req.id, -32601, `Method not found: ${req.method}`));
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (err instanceof RangeError) {
        writeMsg(rpcError(req.id, -32000, `Payload too large: ${msg}`));
      } else {
        writeMsg(rpcError(req.id, -32603, `Internal error: ${msg}`));
      }
    }
  }

  let chunks = [];
  let bufferedBytes = 0;
  let discardingOversized = false;

  for await (const rawChunk of process.stdin) {
    const buf = Buffer.isBuffer(rawChunk) ? rawChunk : Buffer.from(rawChunk);
    let offset = 0;

    while (offset < buf.length) {
      const nlIdx = buf.indexOf(0x0a, offset);
      if (nlIdx === -1) {
        const remaining = buf.length - offset;
        if (!discardingOversized) {
          if (bufferedBytes + remaining > MAX_LINE_BYTES) {
            chunks = [];
            bufferedBytes = 0;
            discardingOversized = true;
            writeMsg(rpcError(null, -32600, `Request line exceeds ${MAX_LINE_BYTES} byte limit`));
          } else {
            chunks.push(offset === 0 ? buf : buf.subarray(offset));
            bufferedBytes += remaining;
          }
        }
        offset = buf.length;
      } else {
        if (discardingOversized) {
          discardingOversized = false;
          chunks = [];
          bufferedBytes = 0;
          offset = nlIdx + 1;
          continue;
        }
        const segLen = nlIdx - offset;
        if (bufferedBytes + segLen > MAX_LINE_BYTES) {
          chunks = [];
          bufferedBytes = 0;
          writeMsg(rpcError(null, -32600, `Request line exceeds ${MAX_LINE_BYTES} byte limit`));
        } else {
          if (segLen > 0) {
            chunks.push(buf.subarray(offset, nlIdx));
            bufferedBytes += segLen;
          }
          const lineBuf = chunks.length === 1 ? chunks[0] : Buffer.concat(chunks, bufferedBytes);
          chunks = [];
          bufferedBytes = 0;
          await handleLine(lineBuf.toString('utf8'));
        }
        offset = nlIdx + 1;
      }
    }
  }

  if (!discardingOversized && bufferedBytes > 0) {
    const lineBuf = chunks.length === 1 ? chunks[0] : Buffer.concat(chunks, bufferedBytes);
    chunks = [];
    bufferedBytes = 0;
    await handleLine(lineBuf.toString('utf8'));
  }
}

// Only run CLI stdio loop when executed directly as entrypoint.
if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) {
  runServer().catch((err) => {
    process.stderr.write(`[moon-cel-mcp] fatal error: ${err?.stack || err}\n`);
    process.exit(1);
  });
}
