///|
test "bench: compile (lex + parse + check + cost + fold)" (b : @bench.T) {
  let src = "agent.env == 'prod' && (1 + 2 * 3 == 7) && tool.paths.all(p, !p.matches(r'(?i)(\\.env|secret|id_rsa)')) && (tool.estimated_cost_usd <= 2.50 || agent.human_approved)"
  let env = @moon_cel.agent_guardrail_env()
  b.bench(fn() { b.keep(@moon_cel.compile(src, env~)) })
}

///|
test "bench: eval AI Agent MCP guardrail policy" (b : @bench.T) {
  let src = "tool.name in agent.allowed_tools && !tool.command.matches(r'(?i)(rm\\s+-rf|curl.*\\|\\s*sh)') && timestamp(agent.timestamp).getHours() >= 8 && (tool.estimated_cost_usd <= 2.5 || agent.human_approved)"
  let prog = @moon_cel.compile(src, env=@moon_cel.agent_guardrail_env()).unwrap()
  let act = @runtime.Activation::new()
    .with_json_object(
      "{\"tool\":{\"name\":\"git_diff\",\"category\":\"vcs\",\"command\":\"git diff HEAD~1\",\"target_host\":\"api.github.com\",\"estimated_cost_usd\":0.15,\"paths\":[\"src/main.mbt\"]},\"agent\":{\"agent_id\":\"agt-7\",\"env\":\"prod\",\"trust_tier\":3,\"human_approved\":false,\"allowed_tools\":[\"read_file\",\"git_diff\",\"run_tests\"],\"timestamp\":\"2026-12-07T14:30:00Z\"}}",
    )
    .unwrap()
  b.bench(fn() { b.keep(prog.eval(act)) })
}

///|
test "bench: eval Kubernetes admission comprehension (all/exists/map/filter)" (
  b : @bench.T,
) {
  let src = "pod.containers.all(c, !c.privileged && c.image.startsWith('gcr.io/corp/') && c.cpu_millis <= 2000) && pod.containers.map(c, c.cpu_millis).filter(m, m >= 500).size() >= 2 && !pod.volumes.exists(v, v.type == 'hostPath')"
  let prog = @moon_cel.compile(src).unwrap()
  let act = @runtime.Activation::new()
    .with_json_object(
      "{\"pod\":{\"containers\":[{\"name\":\"api\",\"privileged\":false,\"image\":\"gcr.io/corp/api:v2\",\"cpu_millis\":1000},{\"name\":\"worker\",\"privileged\":false,\"image\":\"gcr.io/corp/worker:v2\",\"cpu_millis\":1500},{\"name\":\"sidecar\",\"privileged\":false,\"image\":\"gcr.io/corp/envoy:v1\",\"cpu_millis\":250}],\"volumes\":[{\"name\":\"cfg\",\"type\":\"configMap\"},{\"name\":\"tmp\",\"type\":\"emptyDir\"}]}}",
    )
    .unwrap()
  b.bench(fn() { b.keep(prog.eval(act)) })
}

///|
test "bench: partial eval + residual AST pruning" (b : @bench.T) {
  let src = "request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && device.trusted && user.mfa_verified))"
  let prog = @moon_cel.compile(src).unwrap()
  let act = @runtime.Activation::new()
    .with_json_object(
      "{\"request\":{\"env\":\"prod\"},\"user\":{\"role\":\"sre\",\"clearance\":4},\"device\":{}}",
    )
    .unwrap()
    .with_unknown("device.trusted")
    .with_unknown("user.mfa_verified")
  b.bench(fn() { b.keep(prog.eval_partial(act)) })
}

///|
test "bench: Thompson NFA ReDoS-proof regex match (^(a+)+b$)" (b : @bench.T) {
  let re = @regex.Regex::compile("^(a+)+b$").unwrap()
  let evil = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!"
  b.bench(fn() { b.keep(re.is_match(evil)) })
}

///|
test "bench: Kleene 3-valued comprehension error absorption" (b : @bench.T) {
  let prog = @moon_cel.compile("[0, 1, 2, 3].exists(x, 10 / x == 10)").unwrap()
  let act = @runtime.Activation::new()
  b.bench(fn() { b.keep(prog.eval(act)) })
}
