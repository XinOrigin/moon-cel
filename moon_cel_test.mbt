///|
fn demo_env() -> @moon_cel.TypeEnv {
  @moon_cel.type_env()
  .with_schema("ToolCall", [
    ("name", @moon_cel.t_string()),
    ("category", @moon_cel.t_string()),
    ("command", @moon_cel.t_string()),
    ("target_host", @moon_cel.t_string()),
    ("estimated_cost_usd", @moon_cel.t_double()),
    ("paths", @moon_cel.t_list(@moon_cel.t_string())),
  ])
  .with_schema("AgentContext", [
    ("agent_id", @moon_cel.t_string()),
    ("env", @moon_cel.t_string()),
    ("trust_tier", @moon_cel.t_int()),
    ("human_approved", @moon_cel.t_bool()),
    ("allowed_tools", @moon_cel.t_list(@moon_cel.t_string())),
    ("timestamp", @moon_cel.t_string()),
  ])
  .with_var("tool", @moon_cel.t_object("ToolCall"))
  .with_var("agent", @moon_cel.t_object("AgentContext"))
}

///|
test "root facade compile, type-check, cost-budget, optimize, and single-import DX" {
  assert_eq(@moon_cel.library_version(), "0.2.3")
  let env = demo_env()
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
  assert_eq(prog.result_type(), @moon_cel.t_bool())
  assert_true(prog.optimize_stats().folded_nodes >= 2)
  assert_true(prog.optimize_stats().eliminated_branches >= 1)
  let ctx = "{\"tool\":{\"name\":\"read_file\",\"category\":\"fs\",\"command\":\"\",\"target_host\":\"\",\"estimated_cost_usd\":0.02,\"paths\":[\"README.md\"]},\"agent\":{\"agent_id\":\"a1\",\"env\":\"staging\",\"trust_tier\":2,\"human_approved\":false,\"allowed_tools\":[\"read_file\",\"search\"],\"timestamp\":\"2026-12-07T10:00:00Z\"}}"
  let rep = prog.eval_json(ctx).unwrap()
  assert_eq(rep.value, @moon_cel.val_bool(true))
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
test "cel.bind local binding macro and optional (.?, [?], orValue, or, ofNonZeroValue)" {
  // cel.bind avoids recomputing sub-expressions & works with static typing
  let bind_res = @moon_cel.eval_json(
    "cel.bind(total, items.map(x, x * 2), total.size() == 3 && total[2] == 6)", "{\"items\": [1, 2, 3]}",
  ).unwrap()
  assert_eq(bind_res, @moon_cel.val_bool(true))
  // Nested cel.bind
  let nested = @moon_cel.eval_expr("cel.bind(a, 10, cel.bind(b, a + 5, a * b))").unwrap()
  assert_eq(nested, @moon_cel.val_int(150L))
  // Optional field chaining & fallback on sparse JSON
  let opt1 = @moon_cel.eval_json(
    "user.?profile.?email.orValue('anonymous@local')", "{\"user\": {}}",
  ).unwrap()
  assert_eq(opt1, @moon_cel.val_string("anonymous@local"))
  let opt2 = @moon_cel.eval_json(
    "user.?profile.?email.orValue('anonymous@local')", "{\"user\": {\"profile\": {\"email\": \"alice@corp.io\"}}}",
  ).unwrap()
  assert_eq(opt2, @moon_cel.val_string("alice@corp.io"))
  // Optional list/map indexing [?]
  let opt3 = @moon_cel.eval_json(
    "items[?10].or(items[?1]).orValue(-1)", "{\"items\": [100, 200]}",
  ).unwrap()
  assert_eq(opt3, @moon_cel.val_int(200L))
  // Lazy short-circuiting: optional.of(42).orValue(1 / 0) never evaluates 1 / 0!
  let lazy_opt = @moon_cel.eval_expr("optional.of(42).orValue(1 / 0)").unwrap()
  assert_eq(lazy_opt, @moon_cel.val_int(42L))
  // ofNonZeroValue + hasValue + value
  assert_eq(
    @moon_cel.eval_expr(
      "!optional.ofNonZeroValue('').hasValue() && optional.ofNonZeroValue('hi').value() == 'hi'",
    ).unwrap(),
    @moon_cel.val_bool(true),
  )
}

///|
test "custom schema + host function single-import workflow and partial eval JSON helper" {
  let env = @moon_cel.type_env()
    .with_schema("User", [
      ("name", @moon_cel.t_string()),
      ("tier", @moon_cel.t_int()),
    ])
    .with_var("user", @moon_cel.t_object("User"))
    .with_function("is_vip", [@moon_cel.t_int()], @moon_cel.t_bool())
  let prog = @moon_cel.compile(
    "user.name.startsWith('A') && is_vip(user.tier)",
    env~,
  ).unwrap()
  let act = @moon_cel.activation_from_json(
      "{\"user\": {\"name\": \"Alice\", \"tier\": 5}}",
    )
    .unwrap()
    .with_function("is_vip", fn(args) {
      match args {
        [@runtime.Value::Int(t)] => Ok(@moon_cel.val_bool(t >= 4L))
        _ => Err(@runtime.NoSuchOverload("is_vip expects int"))
      }
    })
  assert_eq(prog.eval(act).unwrap().value, @moon_cel.val_bool(true))
  // Partial eval JSON helper with residual verification
  let p2 = @moon_cel.compile(
    "env == 'prod' && user.clearance >= 3 && user.mfa_verified",
  ).unwrap()
  let rep = p2
    .eval_json_partial("{\"env\":\"prod\",\"user\":{\"clearance\":5}}", [
      "user.mfa_verified",
    ])
    .unwrap()
  assert_eq(rep.residual.unwrap().pretty(), "(true && user.mfa_verified)")
}

///|
test "v0.2.1: A02-01 compile pipeline order (check -> optimize -> post-opt cost budget)" {
  let env = demo_env()
  let opts : @moon_cel.CompileOptions = {
    optimize: true,
    max_static_cost: Some(5000L),
    max_parse_depth: 64,
  }
  // Existing guardrail expression still compiles under max_static_cost = 5000L
  let ok_prog = @moon_cel.compile(
    "(10 + 20 == 30) && tool.name in agent.allowed_tools && tool.estimated_cost_usd <= 5.0",
    env~,
    options=opts,
  ).unwrap()
  assert_true(ok_prog.cost_estimate().max_cost <= 5000L)

  // Dead-branch type errors MUST still be caught BEFORE optimization eliminates the dead branch
  let dead_type_err = @moon_cel.compile(
    "true ? 1 : tool.nonexistent",
    env~,
    options=opts,
  )
  assert_true(dead_type_err is Err(@moon_cel.TypeErrors(_)))

  // Constant-folded / bound-propagated expensive expressions MUST be rejected by max_static_cost
  for
    expensive in [
      "lists.range(1000 * 1000)", "cel.bind(n, 1000000, lists.range(n))", "tool.paths.flatten(3 + 3)",
      "lists.range(500 + 500).distinct()",
    ] {
    match @moon_cel.compile(expensive, env~, options=opts) {
      Err(@moon_cel.CostBudgetExceeded(est, limit)) => {
        assert_eq(limit, 5000L)
        assert_true(est.max_cost > 5000L)
      }
      _ => fail("expected CostBudgetExceeded for \{expensive}")
    }
  }

  // Dead expensive branch pruned by optimizer reflects post-optimization cost in Program.cost_estimate()
  let pruned_opts : @moon_cel.CompileOptions = {
    optimize: true,
    max_static_cost: Some(500L),
    max_parse_depth: 64,
  }
  let pruned = @moon_cel.compile(
    "false ? lists.range(1000 * 1000) : [1]",
    env~,
    options=pruned_opts,
  ).unwrap()
  assert_true(pruned.cost_estimate().max_cost <= 500L)
  assert_eq(pruned.pretty_optimized(), "[1]")

  // Without optimization, the same dead branch keeps its unpruned static cost and is rejected
  let unopt_opts : @moon_cel.CompileOptions = {
    optimize: false,
    max_static_cost: Some(500L),
    max_parse_depth: 64,
  }
  assert_true(
    @moon_cel.compile(
      "false ? lists.range(1000 * 1000) : [1]",
      env~,
      options=unopt_opts,
    )
    is Err(@moon_cel.CostBudgetExceeded(_, 500L)),
  )
}
