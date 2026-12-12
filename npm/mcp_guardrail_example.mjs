import { createCelEngine } from './index.mjs';

const cel = await createCelEngine();
console.log(`Loaded moon-cel WasmGC (${(cel.wasmBytes / 1024).toFixed(1)} KiB, ${cel.importsCount} host imports)`);

// Pre-compile a typed policy handle once in WasmGC memory
const policy = cel.compile(
  "cel.bind(cost, tool.?estimated_cost_usd.orValue(0.0), tool.name in agent.allowed_tools && !tool.command.matches(r'(?i)(rm\\s+-rf|curl.*\\|\\s*sh)') && (cost <= 2.5 || agent.human_approved))",
);
console.log(`Compiled handle #${policy.handle} | type=${policy.staticType} | max_cost=${policy.maxCost}`);

// 1. Safe call -> immediate ALLOW
const r1 = policy.eval({
  tool: { name: 'git_diff', command: 'git diff HEAD~1', estimated_cost_usd: 0.1 },
  agent: { allowed_tools: ['git_diff', 'read_file'], human_approved: false },
});
console.log('1. Safe call     :', r1.value_json, `(cost=${r1.cost_used})`);

// 2. High-cost call with unknown human_approved -> emits a residual that keeps the guard
//    on `agent.human_approved` (the guard is what rejects a late non-bool value).
const r2 = policy.evalPartial(
  {
    tool: { name: 'deploy_prod', command: 'rollout', estimated_cost_usd: 15.0 },
    agent: { allowed_tools: ['deploy_prod'] },
  },
  ['agent.human_approved'],
);
console.log('2. Pending call  :', r2.value_display, '| residual =', r2.residual);

// 3. Prompt-injected destructive shell -> immediate DENY even when human_approved is Unknown!
const r3 = policy.evalPartial(
  {
    tool: { name: 'shell', command: 'rm -rf /etc', estimated_cost_usd: 0.01 },
    agent: { allowed_tools: ['shell'] },
  },
  ['agent.human_approved'],
);
console.log('3. Injection call:', r3.value_json, '(hard blocked without waiting for human approval!)');
