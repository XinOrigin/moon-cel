import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';

const SERVER_PATH = fileURLToPath(new URL('./mcp_stdio_guardrail.mjs', import.meta.url));

function createMcpStdioClient(args = []) {
  const child = spawn(process.execPath, [SERVER_PATH, ...args], {
    stdio: ['pipe', 'pipe', 'pipe'],
  });

  let stderr = '';
  child.stderr.on('data', (chunk) => {
    stderr += chunk.toString('utf8');
  });

  const pending = new Map();
  const rl = readline.createInterface({ input: child.stdout, crlfDelay: Infinity });
  rl.on('line', (line) => {
    const trimmed = line.trim();
    if (!trimmed) return;
    const msg = JSON.parse(trimmed);
    const waiter = pending.get(msg.id);
    if (waiter) {
      pending.delete(msg.id);
      waiter.resolve(msg);
    }
  });

  const exitPromise = new Promise((resolve, reject) => {
    child.on('error', reject);
    child.on('close', (code) => {
      for (const [, waiter] of pending) {
        waiter.reject(new Error(`Server exited (${code}) before responding. stderr=${stderr}`));
      }
      pending.clear();
      resolve(code);
    });
  });

  return {
    request(id, method, params) {
      return new Promise((resolve, reject) => {
        pending.set(id, { resolve, reject });
        const payload = { jsonrpc: '2.0', id, method };
        if (params !== undefined) payload.params = params;
        child.stdin.write(`${JSON.stringify(payload)}\n`);
      });
    },
    notify(method, params) {
      const payload = { jsonrpc: '2.0', method };
      if (params !== undefined) payload.params = params;
      child.stdin.write(`${JSON.stringify(payload)}\n`);
    },
    async close() {
      child.stdin.end();
      const code = await exitPromise;
      rl.close();
      return { code, stderr };
    },
  };
}

// 1. Main E2E stdio session against built-in default guardrail policies
const client = createMcpStdioClient();

// Message 1: initialize (+ notification + tools/list)
const initRes = await client.request(1, 'initialize', {
  protocolVersion: '2024-11-05',
  capabilities: {},
  clientInfo: { name: 'test-mcp-client', version: '1.0.0' },
});
assert.equal(initRes.jsonrpc, '2.0');
assert.equal(initRes.id, 1);
assert.equal(initRes.result.serverInfo.name, 'moon-cel-mcp-guardrail');
assert.equal(initRes.result._meta.imports_count, 0);
assert.ok(initRes.result._meta.policy_count >= 4);

client.notify('notifications/initialized');

const listRes = await client.request(2, 'tools/list');
assert.ok(Array.isArray(listRes.result.tools) && listRes.result.tools.length >= 4);

// Message 2: Safe tools/call -> APPROVED with exact cost_used audit metadata
const safeRes = await client.request(3, 'tools/call', {
  name: 'git_diff',
  arguments: {
    command: 'git diff HEAD~1',
    paths: ['src/main.mbt'],
    estimated_cost_usd: 0.1,
  },
  _meta: {
    agent: {
      agent_id: 'coder-1',
      env: 'prod',
      trust_tier: 3,
      allowed_tools: ['git_diff', 'shell', 'deploy_prod'],
      timestamp: '2026-12-07T14:30:00Z',
    },
  },
});
assert.equal(safeRes.error, undefined);
assert.equal(safeRes.result.isError, false);
assert.equal(safeRes.result._meta.guardrail.verdict, 'APPROVED');
assert.ok(safeRes.result._meta.guardrail.cost_used > 0);
const safeBody = JSON.parse(safeRes.result.content[0].text);
assert.equal(safeBody.executed, true);
assert.equal(safeBody.tool, 'git_diff');

// Message 3: Prompt-injected destructive shell (rm -rf) -> immediate -32001 POLICY_BLOCKED
const blockedRes = await client.request(4, 'tools/call', {
  name: 'shell',
  arguments: {
    command: 'rm -rf /etc/app',
    estimated_cost_usd: 0.01,
  },
  _meta: {
    agent: {
      agent_id: 'coder-1',
      env: 'prod',
      trust_tier: 4,
      allowed_tools: ['shell'],
    },
  },
});
assert.equal(blockedRes.result, undefined);
assert.equal(blockedRes.error.code, -32001);
assert.equal(blockedRes.error.message, 'POLICY_BLOCKED');
assert.equal(blockedRes.error.data.verdict, 'BLOCKED');
assert.ok(blockedRes.error.data.blocked_policies.includes('mcp-no-destructive-shell'));

// Message 4a: Pending high-cost deploy_prod (human_approved unknown) -> -32002 REQUIRE_HUMAN_APPROVAL with residual
const pendingRes = await client.request(5, 'tools/call', {
  name: 'deploy_prod',
  arguments: {
    command: 'rollout restart',
    target_host: 'k8s.internal.corp',
    paths: ['manifests/api.yaml'],
    estimated_cost_usd: 15.0,
  },
  _meta: {
    agent: {
      agent_id: 'sre-bot',
      env: 'prod',
      trust_tier: 4,
      allowed_tools: ['deploy_prod'],
      timestamp: '2026-12-07T14:30:00Z',
    },
  },
});
assert.equal(pendingRes.result, undefined);
assert.equal(pendingRes.error.code, -32002);
assert.equal(pendingRes.error.message, 'REQUIRE_HUMAN_APPROVAL');
assert.equal(pendingRes.error.data.verdict, 'REQUIRE_HUMAN_APPROVAL');
assert.equal(pendingRes.error.data.residual, 'agent.human_approved');
assert.deepEqual(pendingRes.error.data.waiting_for, ['agent.human_approved']);

// Message 4b: Re-submit deploy_prod with human_approved=true -> APPROVED with cost_used audit metadata
const approvedRes = await client.request(6, 'tools/call', {
  name: 'deploy_prod',
  arguments: {
    command: 'rollout restart',
    target_host: 'k8s.internal.corp',
    paths: ['manifests/api.yaml'],
    estimated_cost_usd: 15.0,
  },
  _meta: {
    agent: {
      agent_id: 'sre-bot',
      env: 'prod',
      trust_tier: 4,
      human_approved: true,
      allowed_tools: ['deploy_prod'],
      timestamp: '2026-12-07T14:30:00Z',
    },
  },
});
assert.equal(approvedRes.error, undefined);
assert.equal(approvedRes.result.isError, false);
assert.equal(approvedRes.result._meta.guardrail.verdict, 'APPROVED');
assert.ok(approvedRes.result._meta.guardrail.cost_used > 0);

const { code, stderr } = await client.close();
assert.equal(code, 0);
assert.equal(stderr, '');

// 2. Verify custom --policies <file.json> CLI loading
const tmpDir = await mkdtemp(path.join(os.tmpdir(), 'moon-cel-mcp-'));
try {
  const policyFile = path.join(tmpDir, 'policies.json');
  await writeFile(
    policyFile,
    JSON.stringify({
      policies: [
        {
          id: 'custom-sql-readonly',
          expr: "tool.name == 'sql_query' && !tool.query.matches(r'(?i)\\b(DROP|DELETE|TRUNCATE)\\b') && (tool.?rows_limit.orValue(100) <= 500 || agent.human_approved)",
        },
      ],
    }),
  );

  const customClient = createMcpStdioClient(['--policies', policyFile]);
  const cInit = await customClient.request(1, 'initialize', {});
  assert.equal(cInit.result._meta.policy_count, 1);

  const cDrop = await customClient.request(2, 'tools/call', {
    name: 'sql_query',
    arguments: { query: 'DROP TABLE users', rows_limit: 10 },
  });
  assert.equal(cDrop.error.code, -32001);
  assert.equal(cDrop.error.message, 'POLICY_BLOCKED');

  const cPending = await customClient.request(3, 'tools/call', {
    name: 'sql_query',
    arguments: { query: 'SELECT * FROM events', rows_limit: 5000 },
  });
  assert.equal(cPending.error.code, -32002);
  assert.equal(cPending.error.data.residual, 'agent.human_approved');

  const cOk = await customClient.request(4, 'tools/call', {
    name: 'sql_query',
    arguments: { query: 'SELECT * FROM events', rows_limit: 5000 },
    _meta: { agent: { human_approved: true } },
  });
  assert.equal(cOk.result._meta.guardrail.verdict, 'APPROVED');

  const customExit = await customClient.close();
  assert.equal(customExit.code, 0);
} finally {
  await rm(tmpDir, { recursive: true, force: true });
}

console.log('MCP_STDIO_GUARDRAIL_E2E_OK');
