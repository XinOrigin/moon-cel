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
  // Case 1: non-admin with clearance 4, device.trusted unknown -> residual keeps the bool guard
  let act1 = @runtime.Activation::new()
    .with_json_object(
      "{\"request\": {\"env\": \"prod\"}, \"user\": {\"role\": \"eng\", \"clearance\": 4}, \"device\": {}}",
    )
    .unwrap()
    .with_unknown("device.trusted")
  let rep1 = @runtime.eval_partial(expr, act1).unwrap()
  assert_eq(rep1.value, @runtime.Value::Unknown(["device.trusted"]))
  match rep1.residual {
    Some(r) => {
      // The bare `device.trusted` would accept a non-bool value, so the residual keeps
      // the `&&` guard; a late non-bool binding still fails like the original expression.
      assert_eq(r.pretty(), "(true && device.trusted)")
      assert_true(
        @runtime.eval(
          r,
          @runtime.Activation::new()
          .with_json_object("{\"device\": {\"trusted\": 1}}")
          .unwrap(),
        )
        is Err(@runtime.TypeMismatch(_)),
      )
      assert_eq(
        @runtime.eval(
          r,
          @runtime.Activation::new()
          .with_json_object("{\"device\": {\"trusted\": true}}")
          .unwrap(),
        ).unwrap().value,
        @runtime.Value::Bool(true),
      )
    }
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
    Some(r) => assert_eq(r.pretty(), "(true && u)")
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
  // Equal concrete branches no longer collapse: the unknown condition must stay, or a
  // late non-bool binding would return a value the original expression rejects.
  let equal_arms = @runtime.eval_partial(
    @parser.parse("u ? 1 : 1").unwrap(),
    u_act,
  ).unwrap()
  assert_eq(equal_arms.value, @runtime.Value::Unknown(["u"]))
  match equal_arms.residual {
    Some(r) => {
      assert_eq(r.pretty(), "(u ? 1 : 1)")
      for
        (bound, expected) in [
          (@runtime.Value::Bool(true), @runtime.Value::Int(1L)),
          (@runtime.Value::Bool(false), @runtime.Value::Int(1L)),
        ] {
        assert_eq(
          @runtime.eval(r, @runtime.Activation::new().with_var("u", bound)).unwrap().value,
          expected,
        )
      }
      assert_true(
        @runtime.eval(
          r,
          @runtime.Activation::new().with_var("u", @runtime.Value::Int(1L)),
        )
        is Err(@runtime.TypeMismatch(_)),
      )
    }
    None => fail("expected residual AST for u ? 1 : 1")
  }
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
  // 1. Ternary `u ? dag : dag` must stay linear on a shared DAG (no branch comparison)
  let dag_prefix = "cel.bind(a, [1, 2], cel.bind(b, [a, a], cel.bind(c, [b, b], cel.bind(d, [c, c], cel.bind(e, [d, d], cel.bind(f, [e, e], cel.bind(g, [f, f], cel.bind(h, [g, g], cel.bind(i, [h, h], cel.bind(j, [i, i], cel.bind(k, [j, j], cel.bind(l, [k, k], cel.bind(m, [l, l], cel.bind(n, [m, m], cel.bind(o, [n, n], cel.bind(p, [o, o], cel.bind(q, [p, p], cel.bind(r, [q, q], cel.bind(s, [r, r], cel.bind(t, [s, s], "
  let dag_suffix = "))))))))))))))))))))"
  let dag_ternary = @parser.parse(dag_prefix + "u ? t : t" + dag_suffix).unwrap()
  let dag_limits : @runtime.EvalLimits = { max_cost: 5000L, max_depth: 64, }
  // Collecting nested unknowns still walks the shared DAG, so the cost guard fires and
  // the fatal error must survive partial evaluation (it is never absorbed as Unknown).
  assert_true(
    @runtime.eval_partial(
      dag_ternary,
      @runtime.Activation::new().with_unknown("u"),
      limits=dag_limits,
    )
    is Err(@runtime.CostLimitExceeded(_)),
  )
  // Direct (non-partial) evaluation has no nested-unknown scan, so it also stays unknown
  // instead of comparing the two identical branches.
  assert_eq(
    @runtime.eval(
      dag_ternary,
      @runtime.Activation::new().with_var("u", @runtime.Value::Unknown(["u"])),
      limits=dag_limits,
    ).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  let costly_branch = @parser.parse(
    "u ? [1, 2, 3, 4, 5, 6, 7, 8, 9, 10].all(x, x > 0) : true",
  ).unwrap()
  let tiny : @runtime.EvalLimits = { max_cost: 5L, max_depth: 64, }
  assert_true(
    @runtime.eval(
      costly_branch,
      @runtime.Activation::new().with_var("u", @runtime.Value::Unknown(["u"])),
      limits=tiny,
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

///|
test "F03 A02-02: extension namespace hijack resistance, non-extension fallback, local shadowing, and partial eval" {
  // 1. All 6 namespaces resist untrusted JSON payload keys of the same name
  let attacker_act = @runtime.Activation::new()
    .with_json_object(
      "{\"args\":[\"rm\"],\"sets\":\"attacker\",\"optional\":0,\"lists\":\"bad\",\"math\":99,\"base64\":false,\"strings\":123}",
    )
    .unwrap()
  assert_eq(
    eval_src("sets.intersects(args, ['rm'])", attacker_act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("sets.contains(['rm', 'ls'], args)", attacker_act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("sets.equivalent(args, ['rm'])", attacker_act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("optional.of(1).orValue(0)", attacker_act),
    Ok(@runtime.Value::Int(1L)),
  )
  assert_eq(
    eval_src("optional.ofNonZeroValue(0).orValue(7)", attacker_act),
    Ok(@runtime.Value::Int(7L)),
  )
  assert_eq(
    eval_src("optional.none().orValue(9)", attacker_act),
    Ok(@runtime.Value::Int(9L)),
  )
  assert_eq(
    eval_src("lists.range(3)", attacker_act),
    Ok(
      @runtime.Value::List([
        @runtime.Value::Int(0L),
        @runtime.Value::Int(1L),
        @runtime.Value::Int(2L),
      ]),
    ),
  )
  assert_eq(eval_src("math.abs(-5)", attacker_act), Ok(@runtime.Value::Int(5L)))
  assert_eq(
    eval_src("math.greatest(1, 9)", attacker_act),
    Ok(@runtime.Value::Int(9L)),
  )
  assert_eq(
    eval_src("base64.encode(b'hi')", attacker_act),
    Ok(@runtime.Value::String("aGk=")),
  )
  assert_eq(
    eval_src("base64.decode('aGk=') == b'hi'", attacker_act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("strings.quote('hi')", attacker_act),
    Ok(@runtime.Value::String("\"hi\"")),
  )
  // 2. Non-extension methods on JSON keys named after namespaces still resolve to activation variables
  let benign_act = @runtime.Activation::new()
    .with_json_object(
      "{\"lists\":[1,2,3],\"sets\":\"abc\",\"strings\":\"moon-cel\",\"base64\":\"SGVsbG8=\",\"optional\":[1,2]}",
    )
    .unwrap()
  assert_eq(eval_src("lists.size()", benign_act), Ok(@runtime.Value::Int(3L)))
  assert_eq(
    eval_src("sets.contains('a')", benign_act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("strings.contains('cel')", benign_act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("base64.startsWith('SG')", benign_act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("optional.size()", benign_act),
    Ok(@runtime.Value::Int(2L)),
  )
  assert_eq(
    eval_src("sets.contains('a') && sets.intersects(['x'], ['x'])", benign_act),
    Ok(@runtime.Value::Bool(true)),
  )
  // Missing-key non-extension calls return UndeclaredIdent (not misleading extension NoSuchOverload)
  let empty = @runtime.Activation::new()
  assert_true(
    eval_src("lists.size()", empty) is Err(@runtime.UndeclaredIdent(_)),
  )
  assert_true(
    eval_src("sets.contains('a')", empty) is Err(@runtime.UndeclaredIdent(_)),
  )
  // 3. Local bindings shadow un-dotted namespaces while leading-dot `.sets` bypasses local scope
  assert_eq(
    eval_src("cel.bind(sets, 'local', sets.contains('oc'))", empty),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_true(
    eval_src("cel.bind(sets, 'local', sets.intersects([1], [1]))", empty)
    is Err(@runtime.NoSuchOverload(_)),
  )
  assert_eq(
    eval_src("cel.bind(sets, 'local', .sets.intersects([1], [1]))", empty),
    Ok(@runtime.Value::Bool(true)),
  )
  // 4. Partial evaluation preserves extension namespace receiver under attacker JSON, and prunes non-extension receiver
  let part1 = @runtime.eval_partial(
    @parser.parse("sets.intersects(args, [u])").unwrap(),
    attacker_act.with_unknown("u"),
  ).unwrap()
  assert_eq(part1.value, @runtime.Value::Unknown(["u"]))
  match part1.residual {
    Some(r) => {
      assert_eq(
        @runtime.eval(
          r,
          attacker_act.with_var("u", @runtime.Value::String("rm")),
        ).unwrap().value,
        @runtime.Value::Bool(true),
      )
      assert_eq(
        @runtime.eval(
          r,
          attacker_act.with_var("u", @runtime.Value::String("ls")),
        ).unwrap().value,
        @runtime.Value::Bool(false),
      )
    }
    None => fail("expected residual AST for sets.intersects(args, [u])")
  }
  let hello_sets = @runtime.Activation::new()
    .with_json_object("{\"sets\":\"hello\"}")
    .unwrap()
    .with_unknown("u")
  let part2 = @runtime.eval_partial(
    @parser.parse("sets.contains(u)").unwrap(),
    hello_sets,
  ).unwrap()
  assert_eq(part2.value, @runtime.Value::Unknown(["u"]))
  match part2.residual {
    Some(r) =>
      // Receiver `sets` was pruned to literal "hello", so evaluating without `sets` in activation succeeds
      assert_eq(
        @runtime.eval(
          r,
          @runtime.Activation::new().with_var("u", @runtime.Value::String("he")),
        ).unwrap().value,
        @runtime.Value::Bool(true),
      )
    None => fail("expected residual AST for sets.contains(u)")
  }
}

///|
test "F03 A03-06 + F02/F01 cross-fixes: leading-dot scoping, WKT JSON shadowing, and binder validation" {
  // 1. Leading-dot root lookup bypasses cel.bind, comprehensions, and optMap
  let x99 = @runtime.Activation::new().with_var("x", @runtime.Value::Int(99L))
  assert_eq(eval_src("cel.bind(x, 10, .x)", x99), Ok(@runtime.Value::Int(99L)))
  let x100 = @runtime.Activation::new().with_var("x", @runtime.Value::Int(100L))
  assert_eq(
    eval_src("[1, 2].map(x, x + .x)", x100),
    Ok(
      @runtime.Value::List([
        @runtime.Value::Int(101L),
        @runtime.Value::Int(102L),
      ]),
    ),
  )
  assert_eq(
    eval_src("cel.bind(x, 10, optional.of(20).optMap(x, x + .x))", x99),
    Ok(@runtime.Value::Optional(Some(@runtime.Value::Int(119L)))),
  )
  let dotted_ab = @runtime.Activation::new().with_var(
    "a.b",
    @runtime.Value::Int(99L),
  )
  assert_eq(
    eval_src("cel.bind(a, {'b': 1}, .a.b)", dotted_ab),
    Ok(@runtime.Value::Int(99L)),
  )
  let nested_ab = @runtime.Activation::new()
    .with_json_object("{\"a\":{\"b\":77}}")
    .unwrap()
  assert_eq(
    eval_src("cel.bind(a, {'b': 1}, .a.b)", nested_ab),
    Ok(@runtime.Value::Int(77L)),
  )
  let empty = @runtime.Activation::new()
  assert_eq(
    eval_src(
      "cel.bind(google, 1, .google.protobuf.Timestamp == type(timestamp('2026-01-01T00:00:00Z')))",
      empty,
    ),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("cel.bind(math, 1, .math.abs(-5))", empty),
    Ok(@runtime.Value::Int(5L)),
  )
  // 2. Partial eval with unknown x.y: leading-dot hits root unknown, un-dotted stays local
  let unk_xy = @runtime.Activation::new().with_unknown("x.y")
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("cel.bind(x, {'y': 10}, .x.y)").unwrap(),
      unk_xy,
    ).unwrap().value,
    @runtime.Value::Unknown(["x.y"]),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("cel.bind(x, {'y': 10}, has(.x.y))").unwrap(),
      unk_xy,
    ).unwrap().value,
    @runtime.Value::Unknown(["x.y"]),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("cel.bind(x, {'y': 10}, .x.?y)").unwrap(),
      unk_xy,
    ).unwrap().value,
    @runtime.Value::Unknown(["x.y"]),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("cel.bind(x, {'y': 10}, x.y)").unwrap(),
      unk_xy,
    ).unwrap().value,
    @runtime.Value::Int(10L),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("cel.bind(x, {'y': 10}, has(x.y))").unwrap(),
      unk_xy,
    ).unwrap().value,
    @runtime.Value::Bool(true),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("cel.bind(x, {'y': 10}, x.?y)").unwrap(),
      unk_xy,
    ).unwrap().value,
    @runtime.Value::Optional(Some(@runtime.Value::Int(10L))),
  )
  // 3. Residual pruning: dead cel.bind stripped when only root-qualified `.x` is referenced
  let dead_bind_rep = @runtime.eval_partial(
    @parser.parse("cel.bind(x, timestamp('2026-01-01T00:00:00Z'), .x + 1)").unwrap(),
    @runtime.Activation::new().with_unknown("x"),
  ).unwrap()
  assert_eq(dead_bind_rep.value, @runtime.Value::Unknown(["x"]))
  match dead_bind_rep.residual {
    Some(r) => {
      assert_eq(r.pretty(), "(.x + 1)")
      assert_eq(
        @runtime.eval(
          r,
          @runtime.Activation::new().with_var("x", @runtime.Value::Int(41L)),
        ).unwrap().value,
        @runtime.Value::Int(42L),
      )
    }
    None => fail("expected residual AST for dead cel.bind")
  }
  let live_bind_rep = @runtime.eval_partial(
    @parser.parse(
      "cel.bind(x, timestamp('2026-01-01T00:00:00Z'), x + duration(.x))",
    ).unwrap(),
    @runtime.Activation::new().with_unknown("x"),
  ).unwrap()
  assert_eq(live_bind_rep.value, @runtime.Value::Unknown(["x"]))
  match live_bind_rep.residual {
    Some(r) =>
      assert_eq(
        @runtime.eval(
          r,
          @runtime.Activation::new().with_var("x", @runtime.Value::String("1h")),
        ).unwrap().value,
        eval_src("timestamp('2026-01-01T01:00:00Z')", empty).unwrap(),
      )
    None => fail("expected residual AST for live cel.bind")
  }
  // 4. F02 (A02-07 runtime half): JSON variable named `google` is NOT hijacked by WKT constructors
  let google_json = @runtime.Activation::new()
    .with_json_object("{\"google\":{\"protobuf\":{\"Int64Value\":42}}}")
    .unwrap()
  assert_eq(
    eval_src("google.protobuf.Int64Value", google_json),
    Ok(@runtime.Value::Int(42L)),
  )
  assert_eq(
    eval_src(".google.protobuf.Int64Value", google_json),
    Ok(@runtime.Value::Int(42L)),
  )
  assert_eq(
    eval_src("google.protobuf.Int64Value == type(1)", empty),
    Ok(@runtime.Value::Bool(true)),
  )
  // 5. F01 runtime half: reject leading-dot binder names in optMap/optFlatMap/sortBy if reached directly
  let sp = @parser.parse("1").unwrap().span
  let dot_x = @ast.Expr::new(10, @ast.Ident(".x"), sp)
  let body_x = @ast.Expr::new(11, @ast.Ident("x"), sp)
  let opt_some = @parser.parse("optional.of(1)").unwrap()
  let opt_none = @parser.parse("optional.none()").unwrap()
  let list_12 = @parser.parse("[1, 2]").unwrap()
  assert_true(
    @runtime.eval(
      @ast.Expr::new(
        100,
        @ast.Call(Some(opt_some), "optMap", [dot_x, body_x]),
        sp,
      ),
      empty,
    )
    is Err(@runtime.InvalidArgument(_)),
  )
  assert_true(
    @runtime.eval(
      @ast.Expr::new(
        101,
        @ast.Call(Some(opt_none), "optMap", [dot_x, body_x]),
        sp,
      ),
      empty,
    )
    is Err(@runtime.InvalidArgument(_)),
  )
  assert_true(
    @runtime.eval(
      @ast.Expr::new(
        102,
        @ast.Call(Some(opt_some), "optFlatMap", [dot_x, opt_some]),
        sp,
      ),
      empty,
    )
    is Err(@runtime.InvalidArgument(_)),
  )
  assert_true(
    @runtime.eval(
      @ast.Expr::new(
        103,
        @ast.Call(Some(list_12), "sortBy", [dot_x, body_x]),
        sp,
      ),
      empty,
    )
    is Err(@runtime.InvalidArgument(_)),
  )
}

///|
test "F03 A03-07: partial-eval double negation soundness and ternary -0.0 preservation" {
  // 1. !!x does NOT unsafely collapse to x on unknown dyn
  let x_unk = @runtime.Activation::new().with_unknown("x")
  let notnot = @runtime.eval_partial(@parser.parse("!!x").unwrap(), x_unk).unwrap()
  assert_eq(notnot.value, @runtime.Value::Unknown(["x"]))
  match notnot.residual {
    Some(r) => {
      assert_true(
        @runtime.eval(
          r,
          @runtime.Activation::new().with_var("x", @runtime.Value::Int(1L)),
        )
        is Err(@runtime.NoSuchOverload(_)),
      )
      assert_eq(
        @runtime.eval(
          r,
          @runtime.Activation::new().with_var("x", @runtime.Value::Bool(true)),
        ).unwrap().value,
        @runtime.Value::Bool(true),
      )
      assert_eq(
        @runtime.eval(
          r,
          @runtime.Activation::new().with_var("x", @runtime.Value::Bool(false)),
        ).unwrap().value,
        @runtime.Value::Bool(false),
      )
    }
    None => fail("expected residual AST for !!x")
  }
  // Concrete !!true still folds away via memoization
  let u_unk = @runtime.Activation::new().with_unknown("u")
  let fold_true = @runtime.eval_partial(
    @parser.parse("!!true && u").unwrap(),
    u_unk,
  ).unwrap()
  assert_eq(fold_true.value, @runtime.Value::Unknown(["u"]))
  match fold_true.residual {
    Some(r) => assert_eq(r.pretty(), "(true && u)")
    None => fail("expected residual AST for !!true && u")
  }
  // 2. Ternary +0.0 vs -0.0 must NOT collapse (top-level & nested containers) and preserves -0.0 across pretty()
  let neg0_rep = @runtime.eval_partial(
    @parser.parse("'%.1f'.format([u ? 0.0 : -0.0])").unwrap(),
    u_unk,
  ).unwrap()
  assert_eq(neg0_rep.value, @runtime.Value::Unknown(["u"]))
  match neg0_rep.residual {
    Some(r) => {
      let act_t = @runtime.Activation::new().with_var(
        "u",
        @runtime.Value::Bool(true),
      )
      let act_f = @runtime.Activation::new().with_var(
        "u",
        @runtime.Value::Bool(false),
      )
      assert_eq(
        @runtime.eval(r, act_t).unwrap().value,
        @runtime.Value::String("0.0"),
      )
      assert_eq(
        @runtime.eval(r, act_f).unwrap().value,
        @runtime.Value::String("-0.0"),
      )
      let reparsed = @parser.parse(r.pretty()).unwrap()
      assert_eq(
        @runtime.eval(reparsed, act_t).unwrap().value,
        @runtime.Value::String("0.0"),
      )
      assert_eq(
        @runtime.eval(reparsed, act_f).unwrap().value,
        @runtime.Value::String("-0.0"),
      )
    }
    None => fail("expected residual AST for ternary 0.0 : -0.0")
  }
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("'%.1f'.format(u ? [0.0] : [-0.0])").unwrap(),
      u_unk,
    ).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("u ? {'k': 0.0} : {'k': -0.0}").unwrap(),
      u_unk,
    ).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("u ? optional.of(0.0) : optional.of(-0.0)").unwrap(),
      u_unk,
    ).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  // Same-sign -0.0 : -0.0 collapses AND preserves -0.0 across residual.pretty() round-trip
  let both_neg0 = @runtime.eval_partial(
    @parser.parse("'%.1f %s'.format([u ? -0.0 : -0.0, v])").unwrap(),
    u_unk.with_unknown("v"),
  ).unwrap()
  assert_eq(both_neg0.value, @runtime.Value::Unknown(["u", "v"]))
  match both_neg0.residual {
    Some(r) => {
      let reparsed = @parser.parse(r.pretty()).unwrap()
      for bound in [@runtime.Value::Bool(true), @runtime.Value::Bool(false)] {
        assert_eq(
          @runtime.eval(
            reparsed,
            @runtime.Activation::new()
            .with_var("u", bound)
            .with_var("v", @runtime.Value::String("ok")),
          ).unwrap().value,
          @runtime.Value::String("-0.0 ok"),
        )
      }
      // A late non-bool condition is rejected by the residual too.
      assert_true(
        @runtime.eval(
          reparsed,
          @runtime.Activation::new()
          .with_var("u", @runtime.Value::Int(1L))
          .with_var("v", @runtime.Value::String("ok")),
        )
        is Err(@runtime.TypeMismatch(_)),
      )
    }
    None => fail("expected residual AST for collapsed -0.0 with unknown v")
  }
}

///|
test "F04 A03-01: bounded 1 MiB display() and to_json() on large-leaf DAGs and surrogates" {
  fn make_dag15(leaf : @runtime.Value) -> @runtime.Value {
    let mut node = leaf
    for _ in 0..<15 {
      node = @runtime.Value::List([node, node])
    }
    node
  }
  // 1. 512 KiB String DAG
  let str_dag = make_dag15(@runtime.Value::String("a".repeat(524_288)))
  let str_disp = str_dag.display()
  assert_true(str_disp.length() <= 1_060_000)
  assert_true(str_disp.contains("..."))
  let str_json = str_dag.to_json().stringify()
  assert_true(str_json.length() <= 1_100_000)
  assert_true(str_json.contains("<truncated>"))
  // 2. 512 KiB Bytes DAG (pre-encode budget check avoids repeated base64 allocations)
  let bytes_dag = make_dag15(@runtime.Value::Bytes(Bytes::make(524_288, b'A')))
  let bytes_disp = bytes_dag.display()
  assert_true(bytes_disp.length() <= 1_060_000)
  assert_true(bytes_disp.contains("..."))
  let bytes_json = bytes_dag.to_json().stringify()
  assert_true(bytes_json.length() <= 1_100_000)
  assert_true(bytes_json.contains("<truncated>"))
  // 3. 16 KiB MapKey::String map DAG
  let map_dag = make_dag15(
    @runtime.Value::Map([
      (@runtime.MapKey::String("k".repeat(16_384)), @runtime.Value::Int(1L)),
    ]),
  )
  let map_disp = map_dag.display()
  assert_true(map_disp.length() <= 1_060_000)
  assert_true(map_disp.contains("..."))
  let map_json = map_dag.to_json().stringify()
  assert_true(map_json.length() <= 1_100_000)
  assert_true(map_json.contains("<truncated>"))
  // 4. Normal medium strings and bytes within 1 MiB are NOT truncated
  let med_str = @runtime.Value::String("hello-cel-".repeat(1000))
  assert_eq(med_str.display().length(), 10_000)
  assert_true(!med_str.display().contains("..."))
  assert_true(!med_str.to_json().stringify().contains("<truncated>"))
  let med_bytes = @runtime.Value::Bytes(Bytes::make(1024, b'Z'))
  assert_true(!med_bytes.display().contains("..."))
  assert_true(!med_bytes.to_json().stringify().contains("<truncated>"))
  // 5. UTF-16 surrogate pair safety on huge emoji string truncation
  let emoji_val = @runtime.Value::String("😀".repeat(600_000))
  let emoji_disp = emoji_val.display()
  assert_true(emoji_disp.length() <= 1_060_000)
  assert_true(emoji_disp.has_suffix("..."))
}

///|
test "F04 A03-02: reverse-KMP lastIndexOf edge cases, KMP contains, and cost metering" {
  let empty = @runtime.Activation::new()
  // Exact CEL semantic edge cases (especially max_idx bounding match START, not match END)
  assert_eq(
    eval_src("'hello'.lastIndexOf('lo', 3)", empty),
    Ok(@runtime.Value::Int(3L)),
  )
  assert_eq(
    eval_src("'ababa'.lastIndexOf('aba', 1)", empty),
    Ok(@runtime.Value::Int(0L)),
  )
  assert_eq(
    eval_src("'abab'.lastIndexOf('ba', 1)", empty),
    Ok(@runtime.Value::Int(1L)),
  )
  assert_eq(
    eval_src("'hello'.lastIndexOf('', 2)", empty),
    Ok(@runtime.Value::Int(2L)),
  )
  assert_eq(
    eval_src("'hello'.lastIndexOf('')", empty),
    Ok(@runtime.Value::Int(5L)),
  )
  assert_eq(
    eval_src("'hi'.lastIndexOf('hello')", empty),
    Ok(@runtime.Value::Int(-1L)),
  )
  assert_eq(
    eval_src("'a😀b😀c'.lastIndexOf('😀')", empty),
    Ok(@runtime.Value::Int(3L)),
  )
  assert_eq(
    eval_src("'a😀b😀c'.lastIndexOf('😀', 2)", empty),
    Ok(@runtime.Value::Int(1L)),
  )
  assert_true(
    eval_src("'hello'.lastIndexOf('a', 6)", empty)
    is Err(@runtime.IndexOutOfBounds(_)),
  )
  assert_true(
    eval_src("'hello'.lastIndexOf('a', -1)", empty)
    is Err(@runtime.IndexOutOfBounds(_)),
  )
  // Adversarial O(N*M) patterns complete linearly in O(N+M) and respect cost budget
  let adv_act = @runtime.Activation::new()
    .with_var("hay", @runtime.Value::String("a".repeat(16_000)))
    .with_var("pat", @runtime.Value::String("a".repeat(8_000) + "b"))
    .with_var("pat2", @runtime.Value::String("b" + "a".repeat(8_000)))
  assert_eq(
    eval_src("hay.lastIndexOf(pat)", adv_act),
    Ok(@runtime.Value::Int(-1L)),
  )
  assert_eq(
    eval_src("hay.lastIndexOf(pat2)", adv_act),
    Ok(@runtime.Value::Int(-1L)),
  )
  assert_eq(
    eval_src("hay.contains(pat)", adv_act),
    Ok(@runtime.Value::Bool(false)),
  )
  let tight : @runtime.EvalLimits = { max_cost: 500L, max_depth: 64, }
  assert_true(
    @runtime.eval(
      @parser.parse("hay.lastIndexOf(pat)").unwrap(),
      adv_act,
      limits=tight,
    )
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    @runtime.eval(
      @parser.parse("hay.contains(pat)").unwrap(),
      adv_act,
      limits=tight,
    )
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    eval_src("lists.range(200).all(i, hay.lastIndexOf(pat) == -1)", adv_act)
    is Err(@runtime.CostLimitExceeded(_)),
  )
}

///|
test "F04 A03-03: linear payload metering across DAG eq, compare, sort/sortBy, sets, in, and string builtins" {
  // 1. Depth-11 binary DAG `d11 == e11` of 16 KiB strings hits default 1M CostLimitExceeded
  let s16a = @runtime.Value::String("a".repeat(16_384))
  let s16b = @runtime.Value::String("a".repeat(16_384))
  let mut d11 = s16a
  let mut e11 = s16b
  for _ in 0..<11 {
    d11 = @runtime.Value::List([d11, d11])
    e11 = @runtime.Value::List([e11, e11])
  }
  let dag_act = @runtime.Activation::new()
    .with_var("d11", d11)
    .with_var("e11", e11)
  assert_true(
    eval_src("d11 == e11", dag_act) is Err(@runtime.CostLimitExceeded(_)),
  )
  // 2. sets.contains, distinct, in (map), <, sort, sortBy, math.greatest on 16 KiB strings
  let big_list_items : Array[@runtime.Value] = []
  let big_map_entries : Array[(@runtime.MapKey, @runtime.Value)] = []
  let base16 = "a".repeat(16_380)
  for i in 0..<160 {
    let k = base16 + (160 - i).to_string()
    big_list_items.push(@runtime.Value::String(k))
    big_map_entries.push(
      (@runtime.MapKey::String(k), @runtime.Value::Int(i.to_int64())),
    )
  }
  let big_act = @runtime.Activation::new()
    .with_var("s", @runtime.Value::String("a".repeat(16_384)))
    .with_var("s2", @runtime.Value::String("a".repeat(16_383) + "b"))
    .with_var("xs", @runtime.Value::List(big_list_items))
    .with_var("m", @runtime.Value::Map(big_map_entries))
  assert_true(
    eval_src("sets.contains(xs, xs)", big_act)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    eval_src("xs.distinct().size() > 0", big_act)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    eval_src("xs.sort().size() > 0", big_act)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    eval_src("xs.sortBy(x, x).size() > 0", big_act)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    eval_src("lists.range(30).all(i, s in m || true)", big_act)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    eval_src("lists.range(700).all(i, s < s2)", big_act)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  assert_true(
    eval_src("lists.range(20).all(i, math.greatest(xs) != '')", big_act)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  // 3. String builtins looped 500 times on 16 KiB string hit default 1M CostLimitExceeded
  let metered_exprs = [
    "lists.range(500).all(i, s.lowerAscii().size() > 0)", "lists.range(500).all(i, s.upperAscii().size() > 0)",
    "lists.range(500).all(i, s.trim().size() > 0)", "lists.range(500).all(i, s.substring(0, 1) == 'a')",
    "lists.range(500).all(i, s.charAt(0) == 'a')", "lists.range(500).all(i, s.indexOf('z') == -1)",
    "lists.range(500).all(i, s.contains('z') == false)", "lists.range(500).all(i, strings.quote(s).size() > 0)",
    "lists.range(700).all(i, s.size() > 0)", "lists.range(700).all(i, size(s) > 0)",
    "lists.range(700).all(i, s.startsWith(s))", "lists.range(700).all(i, s.endsWith(s))",
  ]
  for src in metered_exprs {
    assert_true(eval_src(src, big_act) is Err(@runtime.CostLimitExceeded(_)))
  }
  // 4. Direct top-level `strings.quote` AST form is also metered by s.length() / 4
  let sp = @parser.parse("1").unwrap().span
  let top_quote = @ast.Expr::new(
    200,
    @ast.Call(None, "strings.quote", [@ast.Expr::new(201, @ast.Ident("s"), sp)]),
    sp,
  )
  assert_true(
    @runtime.eval(top_quote, big_act, limits={ max_cost: 500L, max_depth: 64, })
    is Err(@runtime.CostLimitExceeded(_)),
  )
}

///|
test "int(string) only accepts signed decimal ASCII digits" {
  let act = @runtime.Activation::new()
  for
    s in [
      "0x10", "0b101", "0o17", "1_000", "-0x10", " 5", "5 ", "", "+", "-", "++5",
      "１２", "9223372036854775808", "-9223372036854775809",
    ] {
    assert_eq(
      eval_src("int('\{s}')", act),
      Err(@runtime.InvalidArgument("invalid int string: \{s}")),
    )
  }
  assert_eq(eval_src("int('+5')", act), Ok(@runtime.Value::Int(5L)))
  assert_eq(eval_src("int('010')", act), Ok(@runtime.Value::Int(10L)))
  assert_eq(
    eval_src("int('-9223372036854775808')", act),
    Ok(@runtime.Value::Int(-9223372036854775808L)),
  )
  assert_eq(
    eval_src("int('9223372036854775807')", act),
    Ok(@runtime.Value::Int(9223372036854775807L)),
  )
}

///|
test "uint(string) only accepts unsigned decimal ASCII digits" {
  let act = @runtime.Activation::new()
  for
    s in [
      "0x10", "0b101", "0o17", "1_0", "+5", "-0", "", " 5", "5 ", "５", "18446744073709551616",
    ] {
    assert_eq(
      eval_src("uint('\{s}')", act),
      Err(@runtime.InvalidArgument("invalid uint string: \{s}")),
    )
  }
  assert_eq(eval_src("uint('010')", act), Ok(@runtime.Value::Uint(10UL)))
  assert_eq(
    eval_src("uint('18446744073709551615')", act),
    Ok(@runtime.Value::Uint(18446744073709551615UL)),
  )
}

///|
test "double(string) accepts NaN without a sign and signed infinities" {
  let act = @runtime.Activation::new()
  for s in ["+NaN", "-NaN", "+nAn", "-NAN"] {
    assert_eq(
      eval_src("double('\{s}')", act),
      Err(@runtime.InvalidArgument("invalid double string: \{s}")),
    )
  }
  assert_eq(
    eval_src("double('nAn') != double('NaN')", act),
    Ok(@runtime.Value::Bool(true)),
  )
  assert_eq(
    eval_src("double('-inf') < 0.0 && double('+Infinity') > 0.0", act),
    Ok(@runtime.Value::Bool(true)),
  )
}
