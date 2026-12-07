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

///|
test "checker: default-mode namespace identifiers work as dyn unless calling known extensions" {
  let dyn_env = @checker.TypeEnv::new(allow_undeclared_vars=true)
  // JSON payload keys named after extension namespaces work cleanly
  let c1 = @checker.check(@parser.parse("lists.size()").unwrap(), dyn_env)
  assert_true(c1.is_ok())
  assert_eq(c1.result_type, @ast.Int)
  let c2 = @checker.check(@parser.parse("lists[0]").unwrap(), dyn_env)
  assert_true(c2.is_ok())
  assert_eq(c2.result_type, @ast.Dyn)
  let c3 = @checker.check(
    @parser.parse("strings.contains('a')").unwrap(),
    dyn_env,
  )
  assert_true(c3.is_ok())
  assert_eq(c3.result_type, @ast.Bool)
  let c4 = @checker.check(@parser.parse("math + 1").unwrap(), dyn_env)
  assert_true(c4.is_ok())
  assert_eq(c4.result_type, @ast.Dyn)
  let c5 = @checker.check(@parser.parse("sets.contains('a')").unwrap(), dyn_env)
  assert_true(c5.is_ok())
  assert_eq(c5.result_type, @ast.Bool)
  let c6 = @checker.check(
    @parser.parse("base64.startsWith('SG')").unwrap(),
    dyn_env,
  )
  assert_true(c6.is_ok())
  assert_eq(c6.result_type, @ast.Bool)
  let c7 = @checker.check(@parser.parse("optional.size()").unwrap(), dyn_env)
  assert_true(c7.is_ok())
  assert_eq(c7.result_type, @ast.Int)

  // Real extension namespace calls still type-check precisely in default mode
  let e1 = @checker.check(
    @parser.parse("math.greatest(1, 5)").unwrap(),
    dyn_env,
  )
  assert_true(e1.is_ok())
  assert_eq(e1.result_type, @ast.Int)
  let e2 = @checker.check(
    @parser.parse("sets.contains([1, 2], [1])").unwrap(),
    dyn_env,
  )
  assert_true(e2.is_ok())
  assert_eq(e2.result_type, @ast.Bool)
  let e3 = @checker.check(@parser.parse("lists.range(5)").unwrap(), dyn_env)
  assert_true(e3.is_ok())
  assert_eq(e3.result_type, @ast.List(@ast.Int))
  let e4 = @checker.check(
    @parser.parse("base64.encode(b'hi')").unwrap(),
    dyn_env,
  )
  assert_true(e4.is_ok())
  assert_eq(e4.result_type, @ast.String)
  let e5 = @checker.check(@parser.parse("optional.of(42)").unwrap(), dyn_env)
  assert_true(e5.is_ok())
  assert_eq(e5.result_type, @ast.Optional(@ast.Int))
  let e6 = @checker.check(
    @parser.parse("strings.quote('hi')").unwrap(),
    dyn_env,
  )
  assert_true(e6.is_ok())
  assert_eq(e6.result_type, @ast.String)

  // Strict mode still rejects undeclared namespace variables used as values
  let strict = @checker.TypeEnv::new()
  assert_false(
    @checker.check(@parser.parse("math + 1").unwrap(), strict).is_ok(),
  )
  assert_false(
    @checker.check(@parser.parse("lists.size()").unwrap(), strict).is_ok(),
  )
  assert_false(
    @checker.check(@parser.parse("strings.contains('a')").unwrap(), strict).is_ok(),
  )
  assert_true(
    @checker.check(@parser.parse("math.greatest(1, 5)").unwrap(), strict).is_ok(),
  )
}

///|
test "checker: static estimate_cost models lists.range, sets, distinct, sort, sortBy, flatten, and Comprehension2" {
  let c_range_lit = @checker.estimate_cost(
    @parser.parse("lists.range(500)").unwrap(),
    max_list_size=100L,
  )
  assert_true(c_range_lit.max_cost >= 500L)

  let c_range_dyn = @checker.estimate_cost(
    @parser.parse("lists.range(n)").unwrap(),
    max_list_size=80L,
  )
  assert_true(c_range_dyn.max_cost >= 80L)

  for
    expr in [
      "sets.contains(a, b)", "sets.equivalent(a, b)", "sets.intersects(a, b)", "xs.distinct()",
    ] {
    let c = @checker.estimate_cost(
      @parser.parse(expr).unwrap(),
      max_list_size=100L,
    )
    assert_true(c.max_cost >= 2500L)
  }

  let c_sort = @checker.estimate_cost(
    @parser.parse("xs.sort()").unwrap(),
    max_list_size=100L,
  )
  assert_true(c_sort.max_cost >= 800L)

  let c_sort_by = @checker.estimate_cost(
    @parser.parse("xs.sortBy(x, -x)").unwrap(),
    max_list_size=100L,
  )
  assert_eq(c_sort_by.max_comprehension_depth, 1)
  assert_true(c_sort_by.max_cost >= 1000L)

  let c_sort_by_nested = @checker.estimate_cost(
    @parser.parse("xs.sortBy(x, xs.exists(y, y == x))").unwrap(),
    max_list_size=50L,
  )
  assert_eq(c_sort_by_nested.max_comprehension_depth, 2)
  assert_true(c_sort_by_nested.max_cost > 5000L)

  let c_flat1 = @checker.estimate_cost(
    @parser.parse("xs.flatten()").unwrap(),
    max_list_size=100L,
  )
  let c_flat2 = @checker.estimate_cost(
    @parser.parse("xs.flatten(2)").unwrap(),
    max_list_size=100L,
  )
  assert_true(c_flat1.max_cost >= 10000L)
  assert_true(c_flat2.max_cost > c_flat1.max_cost)

  // Comprehension2 empty range has depth 0, non-empty has depth 1
  let c_comp2_empty = @checker.estimate_cost(
    @parser.parse("[].all(i, v, v > 0)").unwrap(),
  )
  assert_eq(c_comp2_empty.max_comprehension_depth, 0)
  let c_comp2_empty_map = @checker.estimate_cost(
    @parser.parse("{}.transformMap(k, v, v)").unwrap(),
  )
  assert_eq(c_comp2_empty_map.max_comprehension_depth, 0)
  let c_comp2_nonempty = @checker.estimate_cost(
    @parser.parse("[1, 2].all(i, v, v > 0)").unwrap(),
  )
  assert_eq(c_comp2_nonempty.max_comprehension_depth, 1)
}

///|
test "checker: soundness for OptStruct schemas, optional or/orValue, sort/math, and nullable comparisons" {
  let env = @checker.TypeEnv::new()
    .with_schema("User", [("name", @ast.String), ("age", @ast.Int)])
    .with_var("user", @ast.Object("User"))
    .with_var("now", @ast.Timestamp)
    .with_var("dur", @ast.Duration)

  // (a) OptStruct schema field & inner type validation
  assert_true(
    @checker.check(
      @parser.parse("User{name: 'alice', ?age: optional.of(30)}").unwrap(),
      env,
    ).is_ok(),
  )
  assert_true(
    @checker.check(
      @parser.parse("User{name: 'alice', ?age: optional.none()}").unwrap(),
      env,
    ).is_ok(),
  )
  let bad_opt_ty = @checker.check(
    @parser.parse("User{name: 'alice', ?age: optional.of('thirty')}").unwrap(),
    env,
  )
  assert_false(bad_opt_ty.is_ok())
  assert_eq(bad_opt_ty.diagnostics[0].code, "TYPE_MISMATCH")
  let bad_opt_field = @checker.check(
    @parser.parse("User{?unknown_field: optional.of(1)}").unwrap(),
    env,
  )
  assert_false(bad_opt_field.is_ok())
  assert_eq(bad_opt_field.diagnostics[0].code, "TYPE_UNKNOWN_FIELD")

  // (b) optional.orValue / optional.or reject incompatible concrete types, allow Dyn
  assert_false(
    @checker.check(@parser.parse("optional.of(1).orValue('bad')").unwrap(), env).is_ok(),
  )
  assert_false(
    @checker.check(
      @parser.parse("optional.of(1).or(optional.of('bad'))").unwrap(),
      env,
    ).is_ok(),
  )
  assert_false(
    @checker.check(
      @parser.parse("optional.of(1).or(optional.none()).orValue('bad')").unwrap(),
      env,
    ).is_ok(),
  )
  assert_false(
    @checker.check(
      @parser.parse("optional.of([1, 2]).orValue(['bad'])").unwrap(),
      env,
    ).is_ok(),
  )
  let ok_orv = @checker.check(
    @parser.parse("optional.of(1).or(optional.none()).orValue(2)").unwrap(),
    env,
  )
  assert_true(ok_orv.is_ok())
  assert_eq(ok_orv.result_type, @ast.Int)
  assert_true(
    @checker.check(
      @parser.parse("optional.of(1).orValue(dyn('ok'))").unwrap(),
      env,
    ).is_ok(),
  )
  let ok_list_orv = @checker.check(
    @parser.parse("optional.of([1, 2]).orValue([])").unwrap(),
    env,
  )
  assert_true(ok_list_orv.is_ok())
  assert_eq(ok_list_orv.result_type, @ast.List(@ast.Int))

  // (c) sort() orderability & math.greatest/least numeric list checks
  assert_false(
    @checker.check(@parser.parse("[[1], [2]].sort()").unwrap(), env).is_ok(),
  )
  assert_false(
    @checker.check(@parser.parse("[{'a': 1}].sort()").unwrap(), env).is_ok(),
  )
  assert_true(
    @checker.check(@parser.parse("[3, 1, 2].sort()").unwrap(), env).is_ok(),
  )
  assert_false(
    @checker.check(@parser.parse("math.greatest(['a', 'b'])").unwrap(), env).is_ok(),
  )
  assert_false(
    @checker.check(@parser.parse("math.least([true, false])").unwrap(), env).is_ok(),
  )
  assert_false(
    @checker.check(@parser.parse("math.greatest([1, 'bad'])").unwrap(), env).is_ok(),
  )
  assert_true(
    @checker.check(@parser.parse("math.greatest([5.4, 10, 3u])").unwrap(), env).is_ok(),
  )

  // (d) Timestamp, Duration, Struct, and wrapped variables compare cleanly with null
  assert_true(
    @checker.check(@parser.parse("now == null").unwrap(), env).is_ok(),
  )
  assert_true(
    @checker.check(@parser.parse("null != now").unwrap(), env).is_ok(),
  )
  assert_true(
    @checker.check(@parser.parse("dur == null").unwrap(), env).is_ok(),
  )
  assert_true(
    @checker.check(@parser.parse("user == null").unwrap(), env).is_ok(),
  )
  assert_true(
    @checker.check(
      @parser.parse("google.protobuf.Struct{} == null").unwrap(),
      env,
    ).is_ok(),
  )
  assert_true(
    @checker.check(
      @parser.parse(
        "cel.bind(w, google.protobuf.Int64Value{value: 1}, w == null)",
      ).unwrap(),
      env,
    ).is_ok(),
  )
  assert_true(
    @checker.check(
      @parser.parse(
        "cel.bind(w, google.protobuf.Int64Value{value: 1}, w != null && w == 1)",
      ).unwrap(),
      env,
    ).is_ok(),
  )
  assert_true(
    @checker.check(
      @parser.parse("cel.bind(s, google.protobuf.Struct{}, s != null)").unwrap(),
      env,
    ).is_ok(),
  )
  // Plain primitives remain non-nullable
  assert_false(@checker.check(@parser.parse("1 == null").unwrap(), env).is_ok())
  assert_false(
    @checker.check(@parser.parse("cel.bind(x, 1, x == null)").unwrap(), env).is_ok(),
  )
}
