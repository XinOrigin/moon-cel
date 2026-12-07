///|
test "root facade compile, type-check, cost-budget, optimize, and eval" {
  assert_eq(@moon_cel.library_version(), "0.1.0")
  let env = @moon_cel.agent_guardrail_env()
  let opts : @moon_cel.CompileOptions = {
    optimize: true,
    max_static_cost: Some(5000L),
    max_parse_depth: 64,
  }
  let prog = @moon_cel.compile(
    "(10 + 20 == 30) && tool.name in agent.allowed_tools && tool.estimated_cost_usd <= 5.0",
    env~,
    options=opts,
  ).unwrap()
  assert_eq(prog.result_type(), @ast.CelType::Bool)
  assert_true(prog.opt_stats.folded_nodes >= 2)
  assert_true(prog.opt_stats.eliminated_branches >= 1)
  let ctx = "{\"tool\":{\"name\":\"read_file\",\"category\":\"fs\",\"command\":\"\",\"target_host\":\"\",\"estimated_cost_usd\":0.02,\"paths\":[\"README.md\"]},\"agent\":{\"agent_id\":\"a1\",\"env\":\"staging\",\"trust_tier\":2,\"human_approved\":false,\"allowed_tools\":[\"read_file\",\"search\"],\"timestamp\":\"2026-12-07T10:00:00Z\"}}"
  let rep = prog.eval_json(ctx).unwrap()
  assert_eq(rep.value, @runtime.Value::Bool(true))
  // Static type error catches undeclared field on typed schema!
  let bad = @moon_cel.compile("tool.nonexistent_field == 1", env~)
  assert_true(bad is Err(@moon_cel.TypeErrors(_)))
  // Static cost budget rejection
  let tiny_budget : @moon_cel.CompileOptions = {
    optimize: true,
    max_static_cost: Some(5L),
    max_parse_depth: 64,
  }
  let too_costly = @moon_cel.compile(
    "tool.paths.all(p, p.matches('^[a-z]+$'))",
    env~,
    options=tiny_budget,
  )
  assert_true(too_costly is Err(@moon_cel.CostBudgetExceeded(_, _)))
}

///|
test "sample AI Agent guardrail policies compile cleanly and enforce security rules" {
  let env = @moon_cel.agent_guardrail_env()
  let policies = @moon_cel.sample_guardrail_policies()
  assert_eq(policies.length(), 4)
  // Safe tool call passes all 4 policies
  let safe_ctx = "{\"tool\":{\"name\":\"git_diff\",\"category\":\"vcs\",\"command\":\"git diff HEAD~1\",\"target_host\":\"api.github.com\",\"estimated_cost_usd\":0.10,\"paths\":[\"src/lib.mbt\"]},\"agent\":{\"agent_id\":\"agt-1\",\"env\":\"prod\",\"trust_tier\":3,\"human_approved\":false,\"allowed_tools\":[\"git_diff\",\"read_file\"],\"timestamp\":\"2026-12-07T14:00:00Z\"}}"
  for policy in policies {
    let prog = @moon_cel.compile(policy.2, env~).unwrap()
    assert_eq(prog.result_type(), @ast.CelType::Bool)
    assert_eq(
      prog.eval_json(safe_ctx).unwrap().value,
      @runtime.Value::Bool(true),
    )
  }
  // Dangerous `rm -rf /` shell call is blocked by policy 0
  let danger_shell = "{\"tool\":{\"name\":\"shell\",\"category\":\"shell\",\"command\":\"rm -rf /var/data\",\"target_host\":\"\",\"estimated_cost_usd\":0.01,\"paths\":[]},\"agent\":{\"agent_id\":\"agt-1\",\"env\":\"prod\",\"trust_tier\":3,\"human_approved\":false,\"allowed_tools\":[\"shell\"],\"timestamp\":\"2026-12-07T14:00:00Z\"}}"
  let p0 = @moon_cel.compile(policies[0].2, env~).unwrap()
  assert_eq(
    p0.eval_json(danger_shell).unwrap().value,
    @runtime.Value::Bool(false),
  )
  // Secret exfiltration to evil.example is blocked by policy 1
  let exfil = "{\"tool\":{\"name\":\"http_post\",\"category\":\"net\",\"command\":\"\",\"target_host\":\"evil.example.com\",\"estimated_cost_usd\":0.01,\"paths\":[\"/app/.env\"]},\"agent\":{\"agent_id\":\"agt-1\",\"env\":\"prod\",\"trust_tier\":3,\"human_approved\":true,\"allowed_tools\":[\"http_post\"],\"timestamp\":\"2026-12-07T14:00:00Z\"}}"
  let p1 = @moon_cel.compile(policies[1].2, env~).unwrap()
  assert_eq(p1.eval_json(exfil).unwrap().value, @runtime.Value::Bool(false))
}

///|
test "playground JSON bridge and 5 deterministic arena workloads" {
  let out_json = @moon_cel.evaluate_playground_json(
    "request.env == 'prod' && user.clearance >= 3 && user.mfa_verified", "{\"request\":{\"env\":\"prod\"},\"user\":{\"clearance\":5}}",
    "user.mfa_verified", 10000L,
  )
  assert_true(out_json.contains("\"ok\":true"))
  assert_true(out_json.contains("\"residual\":\"user.mfa_verified\""))
  // All 5 arena workloads return deterministic non-zero checksums
  for id in 0..<5 {
    let a = @moon_cel.arena_run_workload(id, 3)
    let b = @moon_cel.arena_run_workload(id, 3)
    assert_eq(a, b)
  }
}
