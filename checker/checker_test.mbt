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

///|
fn repeat_char_a(n : Int32) -> String {
  let sb = StringBuilder()
  for _ in 0..<n {
    sb.write_char('a')
  }
  sb.to_string()
}

///|
test "checker A02-01: static cost estimator bounds amplification, DAGs, format, and in" {
  let dyn_env = @checker.TypeEnv::new(allow_undeclared_vars=true)
  assert_true(
    @checker.estimate_cost(@parser.parse("lists.range(1000 * 1000)").unwrap()).max_cost >=
    1_000_000L,
  )
  assert_true(
    @checker.estimate_cost(@parser.parse("xs.flatten(3 + 3)").unwrap()).max_cost >=
    1_000_000_000_000L,
  )
  assert_true(
    @checker.estimate_cost(@parser.parse("xs.flatten(d)").unwrap()).max_cost >=
    1_000_000L,
  )
  assert_true(
    @checker.estimate_cost(
      @parser.parse("lists.range(500 + 500).distinct()").unwrap(),
    ).max_cost >=
    500_000L,
  )
  assert_true(
    @checker.estimate_cost(
      @parser.parse("lists.range(500 + 500).sortBy(x, -x)").unwrap(),
    ).max_cost >=
    14_000L,
  )
  assert_true(
    @checker.estimate_cost(
      @parser.parse("lists.range(500 + 500).all(i, v, v >= 0)").unwrap(),
    ).max_cost >=
    9_000L,
  )
  assert_true(
    @checker.estimate_cost(
      @parser.parse("cel.bind(n, 1000000, lists.range(n))").unwrap(),
    ).max_cost >=
    1_000_000L,
  )
  assert_true(
    @checker.estimate_cost(
      @parser.parse("cel.bind(r, lists.range(1000), sets.intersects(r, r))").unwrap(),
    ).max_cost >=
    1_000_000L,
  )
  assert_true(
    @checker.estimate_cost(
      @parser.parse("lists.range(1000).reverse().distinct()").unwrap(),
    ).max_cost >=
    500_000L,
  )
  assert_true(
    @checker.estimate_cost(@parser.parse("xs.flatten().distinct()").unwrap()).max_cost >=
    500_000L,
  )

  // 6-level 10-way list DAG equality & membership bombs (depth stays 0 for cel.bind)
  let dag6 = @checker.check(
    @parser.parse(
      "cel.bind(a, [1,1,1,1,1,1,1,1,1,1], cel.bind(b, [a,a,a,a,a,a,a,a,a,a], cel.bind(c, [b,b,b,b,b,b,b,b,b,b], cel.bind(d, [c,c,c,c,c,c,c,c,c,c], cel.bind(e, [d,d,d,d,d,d,d,d,d,d], cel.bind(f, [e,e,e,e,e,e,e,e,e,e], f == f))))))",
    ).unwrap(),
    dyn_env,
  )
  assert_true(dag6.is_ok())
  assert_eq(dag6.cost.max_comprehension_depth, 0)
  assert_true(dag6.cost.max_cost >= 1_000_000L)
  let dag6_in = @checker.check(
    @parser.parse(
      "cel.bind(a, [1,1,1,1,1,1,1,1,1,1], cel.bind(b, [a,a,a,a,a,a,a,a,a,a], cel.bind(c, [b,b,b,b,b,b,b,b,b,b], cel.bind(d, [c,c,c,c,c,c,c,c,c,c], cel.bind(e, [d,d,d,d,d,d,d,d,d,d], cel.bind(f, [e,e,e,e,e,e,e,e,e,e], f in xs))))))",
    ).unwrap(),
    dyn_env,
  )
  assert_true(dag6_in.is_ok())
  assert_true(dag6_in.cost.max_cost >= 1_000_000L)

  // 2-level replace bomb
  let s100 = repeat_char_a(100)
  let rep2 = "cel.bind(a, '" +
    s100 +
    "'.replace('', '" +
    s100 +
    "'), a.replace('', a))"
  assert_true(
    @checker.estimate_cost(@parser.parse(rep2).unwrap()).max_cost >= 1_000_000L,
  )

  // 7-level string doubling
  let s2500 = repeat_char_a(2500)
  let dbl7 = "cel.bind(s0, '" +
    s2500 +
    "', cel.bind(s1, s0 + s0, cel.bind(s2, s1 + s1, cel.bind(s3, s2 + s2, cel.bind(s4, s3 + s3, cel.bind(s5, s4 + s4, cel.bind(s6, s5 + s5, s6 + s6)))))))"
  assert_true(
    @checker.estimate_cost(@parser.parse(dbl7).unwrap()).max_cost >= 63_000L,
  )

  // format() bounds: unknown container, 5-level DAG, and cheap literal
  assert_true(
    @checker.estimate_cost(@parser.parse("'%s'.format([xs])").unwrap()).max_cost >=
    10_366L,
  )
  let dag5_fmt = @checker.check(
    @parser.parse(
      "cel.bind(a, [1,1,1,1,1,1,1,1,1,1], cel.bind(b, [a,a,a,a,a,a,a,a,a,a], cel.bind(c, [b,b,b,b,b,b,b,b,b,b], cel.bind(d, [c,c,c,c,c,c,c,c,c,c], cel.bind(e, [d,d,d,d,d,d,d,d,d,d], '%s'.format([e]))))))",
    ).unwrap(),
    dyn_env,
  )
  assert_true(dag5_fmt.is_ok())
  assert_true(dag5_fmt.cost.max_cost >= 143_403L)
  assert_true(
    @checker.estimate_cost(@parser.parse("'%s'.format(['world'])").unwrap()).max_cost <
    100L,
  )

  // Map/Dyn equality, single replace, sets, distinct, and scalar `in`
  let map_env = @checker.TypeEnv::new()
    .with_var("m1", @ast.Map(@ast.String, @ast.Int))
    .with_var("m2", @ast.Map(@ast.String, @ast.Int))
  assert_true(
    @checker.check(@parser.parse("m1 == m2").unwrap(), map_env).cost.max_cost >=
    2_703L,
  )
  assert_true(
    @checker.estimate_cost(@parser.parse("m1 == m2").unwrap()).max_cost >=
    2_703L,
  )
  let s1000 = repeat_char_a(1000)
  let rep_single = "'" + s1000 + "'.replace('', '" + s1000 + "')"
  assert_true(
    @checker.estimate_cost(@parser.parse(rep_single).unwrap()).max_cost >=
    101_456L,
  )
  assert_true(
    @checker.estimate_cost(@parser.parse("sets.intersects(a, b)").unwrap()).max_cost >=
    10_103L,
  )
  assert_true(
    @checker.estimate_cost(@parser.parse("sets.equivalent(a, b)").unwrap()).max_cost >=
    10_303L,
  )
  assert_true(
    @checker.estimate_cost(@parser.parse("xs.distinct()").unwrap()).max_cost >=
    5_052L,
  )
  assert_true(
    @checker.estimate_cost(@parser.parse("999 in xs").unwrap()).max_cost >= 103L,
  )

  // Zero-regression check: string `in` list<string> stays linear (~115L << 1000L)
  let policy_env = @checker.TypeEnv::new()
    .with_schema("ToolCall", [
      ("name", @ast.String),
      ("estimated_cost_usd", @ast.Double),
    ])
    .with_schema("AgentContext", [("allowed_tools", @ast.List(@ast.String))])
    .with_var("tool", @ast.Object("ToolCall"))
    .with_var("agent", @ast.Object("AgentContext"))
  let policy_ast = @parser.parse(
    "(10 + 20 == 30) && tool.name in agent.allowed_tools && tool.estimated_cost_usd <= 5.0",
  ).unwrap()
  let policy_chk = @checker.check(policy_ast, policy_env)
  assert_true(policy_chk.is_ok())
  assert_true(policy_chk.cost.max_cost < 1000L)
  let recomputed = @checker.estimate_cost_with_types(
    policy_ast,
    policy_chk.node_types,
  )
  assert_eq(recomputed, policy_chk.cost)
}

///|
test "checker A02-03: strict mode rejects undeclared extension namespace identifiers as values" {
  let strict = @checker.TypeEnv::new()
  for
    expr in [
      "lists", "lists.foo", "strings.foo", "has(lists.foo)", "lists.?foo", "lists == null",
      "lists.foo + 1",
    ] {
    let chk = @checker.check(@parser.parse(expr).unwrap(), strict)
    assert_false(chk.is_ok())
    assert_eq(chk.diagnostics[0].code, "TYPE_UNDECLARED_IDENT")
  }
  assert_true(
    @checker.check(@parser.parse("lists.range(5)").unwrap(), strict).is_ok(),
  )
  assert_true(
    @checker.check(@parser.parse("strings.quote('a')").unwrap(), strict).is_ok(),
  )
  let declared_env = strict.with_var("lists", @ast.Map(@ast.String, @ast.Int))
  let ok_decl = @checker.check(
    @parser.parse("lists.foo").unwrap(),
    declared_env,
  )
  assert_true(ok_decl.is_ok())
  assert_eq(ok_decl.result_type, @ast.Int)

  // Default allow_undeclared_vars mode continues accepting payload keys
  let dyn_env = @checker.TypeEnv::new(allow_undeclared_vars=true)
  for
    expr in [
      "lists", "lists.foo", "has(lists.foo)", "lists.?foo", "lists == null",
    ] {
    assert_true(@checker.check(@parser.parse(expr).unwrap(), dyn_env).is_ok())
  }
}

///|
test "checker A02-04: math bitwise overloads handle Dyn cleanly with uint/int/dyn" {
  let dyn_env = @checker.TypeEnv::new(allow_undeclared_vars=true)
  let c1 = @checker.check(
    @parser.parse("math.bitAnd(1u, mask)").unwrap(),
    dyn_env,
  )
  assert_true(c1.is_ok())
  assert_eq(c1.result_type, @ast.Uint)
  let c2 = @checker.check(
    @parser.parse("math.bitOr(flags, 4u)").unwrap(),
    dyn_env,
  )
  assert_true(c2.is_ok())
  assert_eq(c2.result_type, @ast.Uint)
  let c3 = @checker.check(@parser.parse("math.bitXor(1u, x)").unwrap(), dyn_env)
  assert_true(c3.is_ok())
  assert_eq(c3.result_type, @ast.Uint)
  let c4 = @checker.check(@parser.parse("math.bitAnd(a, b)").unwrap(), dyn_env)
  assert_true(c4.is_ok())
  assert_eq(c4.result_type, @ast.Dyn)
  let c5 = @checker.check(@parser.parse("math.bitNot(x)").unwrap(), dyn_env)
  assert_true(c5.is_ok())
  assert_eq(c5.result_type, @ast.Dyn)

  let bad1 = @checker.check(
    @parser.parse("math.bitAnd(1, 1u)").unwrap(),
    dyn_env,
  )
  assert_false(bad1.is_ok())
  assert_eq(bad1.diagnostics[0].code, "TYPE_NO_OVERLOAD")
  let bad2 = @checker.check(
    @parser.parse("math.bitAnd('a', 1)").unwrap(),
    dyn_env,
  )
  assert_false(bad2.is_ok())
  assert_eq(bad2.diagnostics[0].code, "TYPE_NO_OVERLOAD")
  let bad3 = @checker.check(@parser.parse("math.bitNot('a')").unwrap(), dyn_env)
  assert_false(bad3.is_ok())
  assert_eq(bad3.diagnostics[0].code, "TYPE_NO_OVERLOAD")
}

///|
test "checker A02-05: leading-dot schemas, SelectOpt, WKT field checks, and leading-dot extension calls" {
  let env = @checker.TypeEnv::new()
    .with_schema("User", [("name", @ast.String), ("age", @ast.Int)])
    .with_var("u", @ast.Object("Unknown"))

  // Leading-dot OptStruct validates registered schema fields and inner optional types
  let dot_user = @checker.check(
    @parser.parse(".User{?age: optional.of('bad'), bogus: 1}").unwrap(),
    env,
  )
  assert_false(dot_user.is_ok())
  assert_eq(dot_user.diagnostics.length(), 2)
  assert_eq(dot_user.diagnostics[0].code, "TYPE_MISMATCH")
  assert_eq(dot_user.diagnostics[1].code, "TYPE_UNKNOWN_FIELD")

  // Strict mode rejects unregistered schemas in SelectOpt, Struct, and OptStruct
  for expr in ["u.?x", "Unknown{}", "Unknown{?a: optional.of(1)}"] {
    let chk = @checker.check(@parser.parse(expr).unwrap(), env)
    assert_false(chk.is_ok())
    assert_eq(chk.diagnostics[0].code, "TYPE_UNKNOWN_SCHEMA")
  }

  // Default mode allows dynamic unregistered schemas
  let dyn_env = @checker.TypeEnv::new(allow_undeclared_vars=true).with_var(
    "u",
    @ast.Object("Unknown"),
  )
  for expr in ["u.?x", "Unknown{}", "Unknown{?a: optional.of(1)}"] {
    assert_true(@checker.check(@parser.parse(expr).unwrap(), dyn_env).is_ok())
  }

  // WKT field & type validation rejections
  let wkt_bad_val = @checker.check(
    @parser.parse("google.protobuf.Int64Value{value: 'bad'}").unwrap(),
    env,
  )
  assert_false(wkt_bad_val.is_ok())
  assert_eq(wkt_bad_val.diagnostics[0].code, "TYPE_MISMATCH")

  let wkt_bad_fld = @checker.check(
    @parser.parse("google.protobuf.Int64Value{bogus: 1}").unwrap(),
    env,
  )
  assert_false(wkt_bad_fld.is_ok())
  assert_eq(wkt_bad_fld.diagnostics[0].code, "TYPE_UNKNOWN_FIELD")

  let wkt_bad_opt = @checker.check(
    @parser.parse("google.protobuf.Int64Value{?value: optional.of('bad')}").unwrap(),
    env,
  )
  assert_false(wkt_bad_opt.is_ok())
  assert_eq(wkt_bad_opt.diagnostics[0].code, "TYPE_MISMATCH")

  let wkt_bad_empty = @checker.check(
    @parser.parse("google.protobuf.Empty{a: 1}").unwrap(),
    env,
  )
  assert_false(wkt_bad_empty.is_ok())
  assert_eq(wkt_bad_empty.diagnostics[0].code, "TYPE_UNKNOWN_FIELD")

  let wkt_bad_ts = @checker.check(
    @parser.parse("google.protobuf.Timestamp{seconds: 'bad'}").unwrap(),
    env,
  )
  assert_false(wkt_bad_ts.is_ok())
  assert_eq(wkt_bad_ts.diagnostics[0].code, "TYPE_MISMATCH")

  // Valid WKT constructions matching runtime parity
  for
    expr in [
      "google.protobuf.Value{number_value: 1}", "google.protobuf.Value{number_value: 1.5}",
      "google.protobuf.Value{null_value: null}", "google.protobuf.Int64Value{?value: optional.of(7)}",
      "google.protobuf.Empty{}", ".google.protobuf.Int64Value{value: 42}",
    ] {
    assert_true(@checker.check(@parser.parse(expr).unwrap(), env).is_ok())
  }

  // Leading-dot extension calls work in strict mode and bypass local shadowing
  let dot_lists = @checker.check(@parser.parse(".lists.range(5)").unwrap(), env)
  assert_true(dot_lists.is_ok())
  assert_eq(dot_lists.result_type, @ast.List(@ast.Int))
  let dot_math = @checker.check(
    @parser.parse(".math.greatest(1, 2)").unwrap(),
    env,
  )
  assert_true(dot_math.is_ok())
  assert_eq(dot_math.result_type, @ast.Int)
  let dot_bypass = @checker.check(
    @parser.parse("cel.bind(lists, [1], .lists.range(5))").unwrap(),
    env,
  )
  assert_true(dot_bypass.is_ok())
  assert_eq(dot_bypass.result_type, @ast.List(@ast.Int))
}

///|
test "checker A02-06: validates optional trailing string/list args and rejects Duration timezone arg" {
  let env = @checker.TypeEnv::new().with_var("dyn_v", @ast.Dyn)
  for
    expr in [
      "'abc'.indexOf('a', 'bad')", "'abc'.lastIndexOf('a', true)", "'abc'.substring(0, 'bad')",
      "'abc'.replace('a', 'b', 'bad')", "'abc'.split(',', 'bad')", "['a'].join(123)",
      "duration('1h').getHours('UTC')", "duration('1h').getMinutes('UTC')", "duration('1h').getSeconds('UTC')",
      "duration('1h').getMilliseconds('UTC')",
    ] {
    let chk = @checker.check(@parser.parse(expr).unwrap(), env)
    assert_false(chk.is_ok())
    assert_eq(chk.diagnostics[0].code, "TYPE_NO_OVERLOAD")
  }
  for
    expr in [
      "timestamp('2026-01-01T00:00:00Z').getHours('UTC')", "duration('1h').getHours()",
      "dyn_v.getHours('UTC')", "'abc'.replace('a', 'b', 1)", "[].join(',')", "'abc'.indexOf('a', 0)",
      "'abc'.split(',', 2)",
    ] {
    assert_true(@checker.check(@parser.parse(expr).unwrap(), env).is_ok())
  }
}

///|
test "checker A02-07 & F01: nullable optionals, WKT shadowing, transformMap inference, and leading-dot binders" {
  let env = @checker.TypeEnv::new()
    .with_schema("User", [("name", @ast.String)])
    .with_var("user", @ast.Object("User"))
    .with_var("dur", @ast.Duration)

  let c_ts = @checker.check(
    @parser.parse(
      "optional.of(timestamp('2026-01-01T00:00:00Z')).orValue(null)",
    ).unwrap(),
    env,
  )
  assert_true(c_ts.is_ok())
  assert_eq(c_ts.result_type, @ast.Timestamp)

  let c_dur = @checker.check(
    @parser.parse("optional.of(dur).orValue(null)").unwrap(),
    env,
  )
  assert_true(c_dur.is_ok())
  assert_eq(c_dur.result_type, @ast.Duration)

  let c_user = @checker.check(
    @parser.parse("optional.of(user).orValue(null)").unwrap(),
    env,
  )
  assert_true(c_user.is_ok())
  assert_eq(c_user.result_type, @ast.Object("User"))

  // Nullable inner wrapper propagation through optional.of / .value() / .orValue() / cel.bind / optMap
  for
    expr in [
      "optional.of(google.protobuf.Int64Value{value: 1}).value() == null", "optional.of(google.protobuf.Int64Value{value: 1}).orValue(null) == null",
      "cel.bind(o, optional.of(google.protobuf.Int64Value{value: 1}), o.value() == null)",
      "optional.of(google.protobuf.Int64Value{value: 1}).optMap(x, x == null)", "optional.of(google.protobuf.Int64Value{value: 1}).optFlatMap(x, optional.of(x)).value() == null",
      "optional.of(google.protobuf.Int64Value{value: 1}).or(optional.none()).value() == null",
    ] {
    assert_true(@checker.check(@parser.parse(expr).unwrap(), env).is_ok())
  }

  // Non-nullable optional primitives and Optional<T> == null remain rejected
  assert_false(
    @checker.check(@parser.parse("optional.of(1).orValue(null)").unwrap(), env).is_ok(),
  )
  assert_false(
    @checker.check(
      @parser.parse("optional.of(1).or(optional.none()).orValue(null)").unwrap(),
      env,
    ).is_ok(),
  )
  assert_false(
    @checker.check(
      @parser.parse("optional.of(google.protobuf.Int64Value{value: 1}) == null").unwrap(),
      env,
    ).is_ok(),
  )
  assert_false(
    @checker.check(
      @parser.parse("optional.none().orValue(1) == null").unwrap(),
      env,
    ).is_ok(),
  )

  // Declared `google` variable is NOT shadowed by WKT type name
  let g_env = env.with_var("google", @ast.Map(@ast.String, @ast.Dyn))
  let g_chk = @checker.check(
    @parser.parse("google.protobuf.Int64Value").unwrap(),
    g_env,
  )
  assert_true(g_chk.is_ok())
  assert_eq(g_chk.result_type, @ast.Dyn)

  // transformMap infers concrete map<K, V> both unfiltered and filtered
  let tm1 = @checker.check(
    @parser.parse("{'a': 1}.transformMap(k, v, v + 1)").unwrap(),
    env,
  )
  assert_true(tm1.is_ok())
  assert_eq(tm1.result_type, @ast.Map(@ast.String, @ast.Int))
  let tm2 = @checker.check(
    @parser.parse("{'a': 1}.transformMap(k, v, k == 'a', v + 1)").unwrap(),
    env,
  )
  assert_true(tm2.is_ok())
  assert_eq(tm2.result_type, @ast.Map(@ast.String, @ast.Int))

  // F01 cross-architect follow-up: reject leading-dot binders in optMap/optFlatMap/sortBy
  for
    expr in [
      "optional.of(1).optMap(.x, x + 1)", "optional.of(1).optFlatMap(.x, optional.of(x))",
      "[1, 2].sortBy(.x, x)",
    ] {
    let chk = @checker.check(@parser.parse(expr).unwrap(), env)
    assert_false(chk.is_ok())
    assert_eq(chk.diagnostics[0].code, "MACRO_INVALID_ARGS")
  }
}
