///|
test "checker validates schemas, comprehensions, extensions, regex literals, and cost budgets" {
  let env = @checker.TypeEnv::new()
    .with_schema("ToolCall", [
      ("tool", @ast.String),
      ("args", @ast.List(@ast.String)),
      ("risk_score", @ast.Int),
    ])
    .with_var("call", @ast.Object("ToolCall"))
    .with_var("now", @ast.Timestamp)

  let ok_expr = @parser.parse(
    "call.tool == 'shell' && call.risk_score < 80 && !call.args.exists(a, a.matches('rm\\\\s+-rf')) && now.getHours('+08:00') >= 9",
  ).unwrap()
  let checked = @checker.check(ok_expr, env)
  assert_true(checked.is_ok())
  assert_eq(checked.result_type, @ast.Bool)
  assert_eq(checked.cost.max_comprehension_depth, 1)
  assert_true(checked.cost.max_cost > checked.cost.min_cost)

  // Static error detection: unknown field, unary '-' on uint, bad regex literal, undeclared var
  let bad_field = @parser.parse("call.nonexistent == 1").unwrap()
  let r1 = @checker.check(bad_field, env)
  assert_false(r1.is_ok())
  assert_eq(r1.diagnostics[0].code, "TYPE_UNKNOWN_FIELD")

  let bad_uint_neg = @parser.parse("-1u").unwrap()
  let r2 = @checker.check(bad_uint_neg, env)
  assert_false(r2.is_ok())
  assert_eq(r2.diagnostics[0].code, "TYPE_MISMATCH")

  let bad_regex = @parser.parse("call.tool.matches('[unclosed')").unwrap()
  let r3 = @checker.check(bad_regex, env)
  assert_false(r3.is_ok())
  assert_eq(r3.diagnostics[0].code, "TYPE_INVALID_REGEX")

  let nested = @parser.parse("call.args.all(a, call.args.exists(b, a == b))").unwrap()
  let r4 = @checker.check(nested, env, max_list_size=50L)
  assert_true(r4.is_ok())
  assert_eq(r4.cost.max_comprehension_depth, 2)
  assert_true(r4.cost.max_cost > 2500L)
}

///|
test "checker: static equality mismatch and invalid conversion rejection" {
  let env = @checker.TypeEnv::new()
    .with_var("s", @ast.CelType::String)
    .with_var("n", @ast.CelType::Int)
  assert_true(!@checker.check(@parser.parse("s == n").unwrap(), env).is_ok())
  assert_true(
    !@checker.check(@parser.parse("int([1, 2])").unwrap(), env).is_ok(),
  )
  assert_true(!@checker.check(@parser.parse("bool(n)").unwrap(), env).is_ok())
  assert_true(@checker.check(@parser.parse("n == 1u").unwrap(), env).is_ok())
  assert_true(@checker.check(@parser.parse("n == 1.5").unwrap(), env).is_ok())
}

///|
test "checker: filter preserves concrete list element type and optional typing" {
  let env = @checker.TypeEnv::new()
    .with_schema("Cfg", [("port", @ast.CelType::Int)])
    .with_var("cfg", @ast.CelType::Object("Cfg"))
  let c1 = @checker.check(
    @parser.parse("[1, 2, 3].filter(x, x > 1)").unwrap(),
    env,
  )
  assert_true(c1.is_ok())
  assert_eq(c1.result_type, @ast.CelType::List(@ast.CelType::Int))
  let c2 = @checker.check(
    @parser.parse("cfg.?port.orValue(8080)").unwrap(),
    env,
  )
  assert_true(c2.is_ok())
  assert_eq(c2.result_type, @ast.CelType::Int)
  let c3 = @checker.check(@parser.parse("cfg.?bad").unwrap(), env)
  assert_true(!c3.is_ok())
}

///|
test "checker: cel.bind infers body type with zero loop depth" {
  let env = @checker.TypeEnv::new()
  let c = @checker.check(
    @parser.parse("cel.bind(x, 'hello', x.size() + 1)").unwrap(),
    env,
  )
  assert_true(c.is_ok())
  assert_eq(c.result_type, @ast.CelType::Int)
  assert_eq(c.cost.max_comprehension_depth, 0)
}

///|
test "checker: rejects unregistered object schema and non-string map select" {
  let env = @checker.TypeEnv::new()
    .with_var("u", @ast.CelType::Object("UnknownSchema"))
    .with_var("m", @ast.CelType::Map(@ast.CelType::Int, @ast.CelType::String))
  assert_true(!@checker.check(@parser.parse("u.x").unwrap(), env).is_ok())
  assert_true(!@checker.check(@parser.parse("m.x").unwrap(), env).is_ok())
}
