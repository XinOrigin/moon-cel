///|
fn eval_src(
  src : String,
  act : @runtime.Activation,
) -> Result[@runtime.Value, @runtime.RuntimeError] {
  let expr = match @parser.parse(src) {
    Ok(e) => e
    Err(d) => return Err(@runtime.InvalidArgument(d.format()))
  }
  match @runtime.eval(expr, act) {
    Ok(rep) => Ok(rep.value)
    Err(e) => Err(e)
  }
}

///|
test "cel primitives, cross-type numeric equality, overflow, and div0" {
  let act = @runtime.Activation::new()
  assert_eq(eval_src("1 + 2 * 3", act), Ok(@runtime.Value::Int(7L)))
  assert_eq(
    eval_src("1 == 1u && 1u == 1.0 && 1 == 1.0", act),
    Ok(@runtime.Value::Bool(true)),
  )
  // Exact Int64 vs Double boundary (Int64::MAX is 9223372036854775807, double 9223372036854775808.0 is 2^63)
  assert_eq(
    eval_src("9223372036854775807 < 9223372036854775808.0", act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("9223372036854775807 == 9223372036854775808.0", act),
    Ok(@runtime.Value::Bool(false)),
  )
  // NaN semantics
  assert_eq(
    eval_src("(0.0 / 0.0) == (0.0 / 0.0)", act),
    Ok(@runtime.Value::Bool(false)),
  )
  assert_eq(
    eval_src("(0.0 / 0.0) != (0.0 / 0.0)", act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(eval_src("(0.0 / 0.0) < 1.0", act), Ok(@runtime.Value::Bool(false)))
  // Checked integer arithmetic
  assert_true(
    eval_src("9223372036854775807 + 1", act) is Err(@runtime.IntOverflow(_)),
  )
  assert_true(
    eval_src("-9223372036854775808 / -1", act) is Err(@runtime.IntOverflow(_)),
  )
  assert_true(
    eval_src("-(-9223372036854775808)", act) is Err(@runtime.IntOverflow(_)),
  )
  assert_true(eval_src("0u - 1u", act) is Err(@runtime.IntOverflow(_)))
  assert_true(eval_src("10 / 0", act) is Err(@runtime.DivisionByZero(_)))
  assert_true(eval_src("10u % 0u", act) is Err(@runtime.DivisionByZero(_)))
  // Cross-type map key lookup
  assert_eq(eval_src("{1: 'one'}[1u]", act), Ok(@runtime.Value::String("one")))
  assert_eq(eval_src("1u in {1: 'one'}", act), Ok(@runtime.Value::Bool(true)))
}

///|
test "kleene 3-valued logic and error absorption in operators and comprehensions" {
  let act = @runtime.Activation::new()
  // Direct Kleene error absorption
  assert_eq(
    eval_src("false && (1 / 0 == 0)", act),
    Ok(@runtime.Value::Bool(false)),
  )
  assert_eq(
    eval_src("(1 / 0 == 0) && false", act),
    Ok(@runtime.Value::Bool(false)),
  )
  assert_eq(
    eval_src("true || (1 / 0 == 0)", act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("(1 / 0 == 0) || true", act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_true(
    eval_src("true && (1 / 0 == 0)", act) is Err(@runtime.DivisionByZero(_)),
  )
  assert_true(
    eval_src("false || (1 / 0 == 0)", act) is Err(@runtime.DivisionByZero(_)),
  )
  // Kleene error absorption inside exists() and all() comprehensions!
  assert_eq(
    eval_src("[0, 1].exists(x, 10 / x == 10)", act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("[0, -1].all(x, 10 / x > 0 && x > 0)", act),
    Ok(@runtime.Value::Bool(false)),
  )
  assert_true(
    eval_src("[0, 2].exists(x, 10 / x == 10)", act)
    is Err(@runtime.DivisionByZero(_)),
  )
  // All 6 standard macros
  assert_eq(
    eval_src("[1, 2, 3].all(x, x > 0)", act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("[1, 2, 3].exists_one(x, x == 2)", act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("[1, 2, 3].exists_one(x, x > 1)", act),
    Ok(@runtime.Value::Bool(false)),
  )
  assert_eq(
    eval_src("[1, 2, 3, 4].filter(x, x % 2 == 0).map(x, x * 10)", act),
    Ok(
      @runtime.Value::List([@runtime.Value::Int(20L), @runtime.Value::Int(40L)]),
    ),
  )
  assert_eq(
    eval_src("[1, 2, 3, 4].map(x, x > 2, x + 100)", act),
    Ok(
      @runtime.Value::List([
        @runtime.Value::Int(103L),
        @runtime.Value::Int(104L),
      ]),
    ),
  )
  assert_eq(
    eval_src("has({'a': 1}.a) && !has({'a': 1}.b)", act),
    Ok(@runtime.Value::Bool(true)),
  )
}

///|
test "strings, math, base64, regex, chrono, json activation, and host functions" {
  let act = @runtime.Activation::new()
    .with_json_object(
      "{\"user\": {\"name\": \"Alice\", \"roles\": [\"sre\", \"eng\"]}, \"ts\": \"2026-12-07T14:30:00Z\"}",
    )
    .unwrap()
    .with_function("is_even", fn(args) {
      match args {
        [@runtime.Value::Int(n)] => Ok(@runtime.Value::Bool(n % 2L == 0L))
        _ => Err(@runtime.NoSuchOverload("is_even expects 1 int"))
      }
    })
  // strings ext
  assert_eq(
    eval_src(
      "'  Hello CEL  '.trim().lowerAscii().replace('cel', 'moonbit')", act,
    ),
    Ok(@runtime.Value::String("hello moonbit")),
  )
  assert_eq(
    eval_src("'a,b,c'.split(',').join('-')", act),
    Ok(@runtime.Value::String("a-b-c")),
  )
  assert_eq(
    eval_src(
      "'hello'.substring(1, 4) + ':' + 'hello'.reverse() + ':' + 'hello'.charAt(1)",
      act,
    ),
    Ok(@runtime.Value::String("ell:olleh:e")),
  )
  assert_eq(
    eval_src("strings.quote('a\"b\\nc')", act),
    Ok(@runtime.Value::String("\"a\\\"b\\nc\"")),
  )
  // math ext
  assert_eq(
    eval_src("math.greatest(3, 9, 5)", act),
    Ok(@runtime.Value::Int(9L)),
  )
  assert_eq(
    eval_src("math.least([10, 2, 7])", act),
    Ok(@runtime.Value::Int(2L)),
  )
  assert_eq(
    eval_src("math.bitAnd(6, 3) + math.bitShiftLeft(1, 4)", act),
    Ok(@runtime.Value::Int(18L)),
  )
  assert_eq(
    eval_src("math.floor(3.7) == 3.0 && math.ceil(3.2) == 4.0", act),
    Ok(@runtime.Value::Bool(true)),
  )
  // base64 ext
  assert_eq(
    eval_src("string(base64.decode(base64.encode(b'moon-cel')))", act),
    Ok(@runtime.Value::String("moon-cel")),
  )
  // regex + chrono
  assert_eq(
    eval_src("user.name.matches('^A[a-z]+$') && 'sre' in user.roles", act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src(
      "(timestamp(ts) + duration('1h30m')).getHours() == 16 && timestamp(ts).getFullYear() == 2026",
      act,
    ),
    Ok(@runtime.Value::Bool(true)),
  )
  // host function
  assert_eq(
    eval_src("is_even(42) && !is_even(7)", act),
    Ok(@runtime.Value::Bool(true)),
  )
}

///|
test "partial evaluation with UnknownSet, short-circuit absorption, and residual AST pruning" {
  let expr = @parser.parse(
    "request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && device.trusted))",
  ).unwrap()
  // Case 1: non-admin with clearance 4, device.trusted unknown -> residual simplifies strictly to `device.trusted`!
  let act1 = @runtime.Activation::new()
    .with_json_object(
      "{\"request\": {\"env\": \"prod\"}, \"user\": {\"role\": \"eng\", \"clearance\": 4}, \"device\": {}}",
    )
    .unwrap()
    .with_unknown("device.trusted")
  let rep1 = @runtime.eval_partial(expr, act1).unwrap()
  assert_eq(rep1.value, @runtime.Value::Unknown(["device.trusted"]))
  match rep1.residual {
    Some(r) => assert_eq(r.pretty(), "device.trusted")
    None => fail("expected residual AST")
  }
  // Case 2: admin user absorbs unknown device.trusted -> concrete true, no residual needed!
  let act2 = @runtime.Activation::new()
    .with_json_object(
      "{\"request\": {\"env\": \"prod\"}, \"user\": {\"role\": \"admin\", \"clearance\": 1}, \"device\": {}}",
    )
    .unwrap()
    .with_unknown("device.trusted")
  let rep2 = @runtime.eval_partial(expr, act2).unwrap()
  assert_eq(rep2.value, @runtime.Value::Bool(true))
  assert_true(rep2.residual is None)
  // Case 3: cost budget exceeded is NEVER absorbed by false && ...
  let cost_expr = @parser.parse("false && [1, 2, 3, 4, 5].all(x, x > 0)").unwrap()
  let tiny : @runtime.EvalLimits = { max_cost: 1L, max_depth: 64, }
  assert_true(
    @runtime.eval(cost_expr, @runtime.Activation::new(), limits=tiny)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  let cost_expr2 = @parser.parse(
    "[1, 2, 3, 4, 5, 6, 7, 8, 9, 10].all(x, x > 0) && false",
  ).unwrap()
  let small : @runtime.EvalLimits = { max_cost: 5L, max_depth: 64, }
  assert_true(
    @runtime.eval(cost_expr2, @runtime.Activation::new(), limits=small)
    is Err(@runtime.CostLimitExceeded(_)),
  )
}

///|
test "partial eval soundness: cel.bind residual retention, local var hijack, In & Ternary" {
  // 1a. cel.bind with non-literal concrete init (Timestamp) MUST keep cel.bind wrapper when still referenced
  let bind_ts_expr = @parser.parse(
    "cel.bind(ts, timestamp('2026-01-01T00:00:00Z'), ts + duration(u))",
  ).unwrap()
  let bind_ts_rep = @runtime.eval_partial(
    bind_ts_expr,
    @runtime.Activation::new().with_unknown("u"),
  ).unwrap()
  assert_eq(bind_ts_rep.value, @runtime.Value::Unknown(["u"]))
  match bind_ts_rep.residual {
    Some(r) => {
      let reeval = @runtime.eval(
        r,
        @runtime.Activation::new().with_var("u", @runtime.Value::String("1h")),
      ).unwrap()
      assert_eq(
        reeval.value,
        eval_src(
          "timestamp('2026-01-01T01:00:00Z')",
          @runtime.Activation::new(),
        ).unwrap(),
      )
    }
    None => fail("expected residual AST for cel.bind(ts, ...)")
  }
  // 1b. cel.bind with non-literal concrete init (Optional) MUST keep cel.bind wrapper when still referenced
  let bind_opt_expr = @parser.parse(
    "cel.bind(opt, optional.none(), opt.orValue(u))",
  ).unwrap()
  let bind_opt_rep = @runtime.eval_partial(
    bind_opt_expr,
    @runtime.Activation::new().with_unknown("u"),
  ).unwrap()
  assert_eq(bind_opt_rep.value, @runtime.Value::Unknown(["u"]))
  match bind_opt_rep.residual {
    Some(r) => {
      let reeval = @runtime.eval(
        r,
        @runtime.Activation::new().with_var("u", @runtime.Value::Int(42L)),
      ).unwrap()
      assert_eq(reeval.value, @runtime.Value::Int(42L))
    }
    None => fail("expected residual AST for cel.bind(opt, ...)")
  }
  // 1c. cel.bind wrapper IS stripped when pruned_result no longer references bound var
  let bind_strip_expr = @parser.parse("cel.bind(x, 1 + 2, x == 3 && u)").unwrap()
  let bind_strip_rep = @runtime.eval_partial(
    bind_strip_expr,
    @runtime.Activation::new().with_unknown("u"),
  ).unwrap()
  assert_eq(bind_strip_rep.value, @runtime.Value::Unknown(["u"]))
  match bind_strip_rep.residual {
    Some(r) => assert_eq(r.pretty(), "u")
    None => fail("expected residual AST")
  }
  // 1d. prune_from_memo value_to_literal_expr node budget (4096) prevents AST literal explosion
  let big_branch_expr = @parser.parse("u ? lists.range(5000) : []").unwrap()
  let big_branch_rep = @runtime.eval_partial(
    big_branch_expr,
    @runtime.Activation::new().with_unknown("u"),
  ).unwrap()
  assert_eq(big_branch_rep.value, @runtime.Value::Unknown(["u"]))
  match big_branch_rep.residual {
    Some(r) => {
      let pretty = r.pretty()
      assert_true(pretty.contains("lists.range(5000)"))
      assert_true(pretty.length() < 200)
    }
    None => fail("expected residual AST for large list branch")
  }
  // 2. Local / comprehension loop variable MUST NOT be hijacked by activation.unknowns
  let hijack_act = @runtime.Activation::new().with_unknown("x.y")
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("[{'y': 10}].all(x, x.y == 10)").unwrap(),
      hijack_act,
    ).unwrap().value,
    @runtime.Value::Bool(true),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("[{'y': 10}].all(x, has(x.y))").unwrap(),
      hijack_act,
    ).unwrap().value,
    @runtime.Value::Bool(true),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("[{'y': 10}].all(x, x.?y.orValue(0) == 10)").unwrap(),
      hijack_act,
    ).unwrap().value,
    @runtime.Value::Bool(true),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse(
        "cel.bind(x, {'y': 10}, x.y == 10 && has(x.y) && x.?y.orValue(0) == 10)",
      ).unwrap(),
      hijack_act,
    ).unwrap().value,
    @runtime.Value::Bool(true),
  )
  // Non-local has(x.y) and x.?y STILL resolve as Unknown(["x.y"])
  assert_eq(
    @runtime.eval_partial(@parser.parse("has(x.y)").unwrap(), hijack_act).unwrap().value,
    @runtime.Value::Unknown(["x.y"]),
  )
  assert_eq(
    @runtime.eval_partial(@parser.parse("x.?y").unwrap(), hijack_act).unwrap().value,
    @runtime.Value::Unknown(["x.y"]),
  )
  // 3a. `in` checks nested LHS unknowns before scanning RHS list
  let u_act = @runtime.Activation::new().with_unknown("u")
  assert_eq(
    @runtime.eval_partial(@parser.parse("[1, u] in [[1, 2]]").unwrap(), u_act).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  assert_eq(
    @runtime.eval_partial(@parser.parse("[1, 2] in [[1, u]]").unwrap(), u_act).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  assert_eq(
    @runtime.eval_partial(@parser.parse("1 in [u, 1]").unwrap(), u_act).unwrap().value,
    @runtime.Value::Bool(true),
  )
  // 3b. Ternary unknown-cond preserves distinct types and merges nested container unknowns
  assert_eq(
    @runtime.eval_partial(@parser.parse("u ? dyn(1) : dyn(1u)").unwrap(), u_act).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("u ? [dyn(1)] : [dyn(1u)]").unwrap(),
      u_act,
    ).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  assert_eq(
    @runtime.eval_partial(@parser.parse("u ? 1 : 1").unwrap(), u_act).unwrap().value,
    @runtime.Value::Int(1L),
  )
  let uvw_act = @runtime.Activation::new()
    .with_unknown("u")
    .with_unknown("v")
    .with_unknown("w")
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("u ? [1, v] : [1, w]").unwrap(),
      uvw_act,
    ).unwrap().value,
    @runtime.Value::Unknown(["u", "v", "w"]),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("u ? [1, v] : [1, 2]").unwrap(),
      uvw_act,
    ).unwrap().value,
    @runtime.Value::Unknown(["u", "v"]),
  )
}

///|
test "DAG and O(N^2) hardening: ternary DAG, display/to_json bounds, map_insert, join, split, replace" {
  // 1. Ternary `u ? dag : dag` MUST hit CostLimitExceeded in both partial and direct Unknown eval
  let dag_prefix = "cel.bind(a, [1, 2], cel.bind(b, [a, a], cel.bind(c, [b, b], cel.bind(d, [c, c], cel.bind(e, [d, d], cel.bind(f, [e, e], cel.bind(g, [f, f], cel.bind(h, [g, g], cel.bind(i, [h, h], cel.bind(j, [i, i], cel.bind(k, [j, j], cel.bind(l, [k, k], cel.bind(m, [l, l], cel.bind(n, [m, m], cel.bind(o, [n, n], cel.bind(p, [o, o], cel.bind(q, [p, p], cel.bind(r, [q, q], cel.bind(s, [r, r], cel.bind(t, [s, s], "
  let dag_suffix = "))))))))))))))))))))"
  let dag_ternary = @parser.parse(dag_prefix + "u ? t : t" + dag_suffix).unwrap()
  let dag_limits : @runtime.EvalLimits = { max_cost: 5000L, max_depth: 64, }
  assert_true(
    @runtime.eval_partial(
      dag_ternary,
      @runtime.Activation::new().with_unknown("u"),
      limits=dag_limits,
    )
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    @runtime.eval(
      dag_ternary,
      @runtime.Activation::new().with_var("u", @runtime.Value::Unknown(["u"])),
      limits=dag_limits,
    )
    is Err(@runtime.CostLimitExceeded(_)),
  )
  // Partial eval pruning on a DAG with O(1) result MUST terminate fast without exploding AST
  let dag_size_expr = @parser.parse(
    dag_prefix + "u && t.size() == 2" + dag_suffix,
  ).unwrap()
  let dag_size_rep = @runtime.eval_partial(
    dag_size_expr,
    @runtime.Activation::new().with_unknown("u"),
  ).unwrap()
  assert_eq(dag_size_rep.value, @runtime.Value::Unknown(["u"]))
  assert_true(dag_size_rep.residual is Some(_))
  // 2. Bounded Value::display and Value::to_json against deep nesting & exponential DAGs
  let mut deep = @runtime.Value::Int(1L)
  for _ in 0..<80 {
    deep = @runtime.Value::List([deep])
  }
  assert_true(deep.display().contains("..."))
  assert_true(deep.to_json().stringify().contains("<truncated>"))
  let mut dag = @runtime.Value::List([
    @runtime.Value::Int(1L),
    @runtime.Value::Int(2L),
  ])
  for _ in 0..<20 {
    dag = @runtime.Value::List([dag, dag])
  }
  assert_true(dag.display().contains("..."))
  assert_true(dag.to_json().stringify().contains("<truncated>"))
  // 3. __map_insert__ O(N^2) metering in transformMap
  let tmap_expr = @parser.parse("lists.range(500).transformMap(i, v, v)").unwrap()
  assert_true(
    @runtime.eval(tmap_expr, @runtime.Activation::new(), limits=dag_limits)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  // 4. list.join 1 MiB output cap and cost metering
  let join_items : Array[@runtime.Value] = []
  for _ in 0..<300 {
    join_items.push(@runtime.Value::String("a".repeat(4096)))
  }
  let join_act = @runtime.Activation::new().with_var(
    "xs",
    @runtime.Value::List(join_items),
  )
  assert_true(
    eval_src("xs.join('')", join_act) is Err(@runtime.CostLimitExceeded(_)),
  )
  let small_join_items : Array[@runtime.Value] = []
  for _ in 0..<200 {
    small_join_items.push(@runtime.Value::String("abcde"))
  }
  let small_join_act = @runtime.Activation::new().with_var(
    "xs",
    @runtime.Value::List(small_join_items),
  )
  assert_true(
    @runtime.eval(@parser.parse("xs.join(',')").unwrap(), small_join_act, limits={
      max_cost: 50L,
      max_depth: 64,
    })
    is Err(@runtime.CostLimitExceeded(_)),
  )
  // 5. string.split and string.replace cost metering + KMP linear-time matching
  let big_str_act = @runtime.Activation::new().with_var(
    "s",
    @runtime.Value::String("a".repeat(2000)),
  )
  let tight_str_lim : @runtime.EvalLimits = { max_cost: 100L, max_depth: 64, }
  assert_true(
    @runtime.eval(
      @parser.parse("s.split('')").unwrap(),
      big_str_act,
      limits=tight_str_lim,
    )
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    @runtime.eval(
      @parser.parse("s.replace('a', 'bb')").unwrap(),
      big_str_act,
      limits=tight_str_lim,
    )
    is Err(@runtime.CostLimitExceeded(_)),
  )
  let kmp_act = @runtime.Activation::new()
    .with_var("hay", @runtime.Value::String("a".repeat(4000)))
    .with_var("pat", @runtime.Value::String("a".repeat(2000) + "b"))
  assert_eq(
    eval_src(
      "hay.replace(pat, 'x') == hay && hay.split(pat).size() == 1", kmp_act,
    ),
    Ok(@runtime.Value::Bool(true)),
  )
}

///|
test "format.mbt large fixed doubles, subnormal scientific doubles, and math.abs(-0.0)" {
  let act = @runtime.Activation::new()
  // Large fixed doubles (>= 2^63): exact decimal digits, no "1e+20.000000" and no Int64 saturation
  assert_eq(
    eval_src("'%.6f'.format([1e20])", act),
    Ok(@runtime.Value::String("100000000000000000000.000000")),
  )
  assert_eq(
    eval_src("'%.0f'.format([1e20])", act),
    Ok(@runtime.Value::String("100000000000000000000")),
  )
  assert_eq(
    eval_src("'%.0f'.format([9223372036854775808.0])", act),
    Ok(@runtime.Value::String("9223372036854775808")),
  )
  assert_eq(
    eval_src("'%.2f'.format([-1e20])", act),
    Ok(@runtime.Value::String("-100000000000000000000.00")),
  )
  // Subnormal doubles (< 1e-308) in scientific format without pow10_double overflow
  assert_eq(
    eval_src("'%e'.format([5e-324])", act),
    Ok(@runtime.Value::String("4.940656e-324")),
  )
  assert_eq(
    eval_src("'%.2e'.format([1e-310])", act),
    Ok(@runtime.Value::String("1.00e-310")),
  )
  // math.abs(-0.0) MUST return +0.0 (positive zero)
  assert_eq(
    eval_src("'%.1f'.format([math.abs(-0.0)])", act),
    Ok(@runtime.Value::String("0.0")),
  )
  assert_eq(
    eval_src("1.0 / math.abs(-0.0) > 0.0", act),
    Ok(@runtime.Value::Bool(true)),
  )
}
