///|
test "hardening: 64-bit integer overflow, underflow, div0, and conversion bounds" {
  let act = @runtime.Activation::new()
  // Signed Int64 overflow boundaries
  let int_overflow_exprs = [
    "9223372036854775807 + 1", "-9223372036854775808 - 1", "-9223372036854775808 * -1",
    "4611686018427387904 * 2", "-9223372036854775808 / -1", "-9223372036854775808 % -1",
    "-(-9223372036854775808)", "math.abs(-9223372036854775808)", "int(18446744073709551615u)",
    "int(9223372036854775808.0)", "int(0.0 / 0.0)", "uint(-1)", "uint(-0.5)", "uint(18446744073709551616.0)",
    "18446744073709551615u + 1u", "0u - 1u", "18446744073709551615u * 2u",
  ]
  for src in int_overflow_exprs {
    let prog = @moon_cel.compile(src).unwrap()
    assert_true(prog.eval(act) is Err(@runtime.IntOverflow(_)))
  }
  // Division & modulo by zero
  let div0_exprs = ["1 / 0", "0 / 0", "1 % 0", "1u / 0u", "1u % 0u"]
  for src in div0_exprs {
    let prog = @moon_cel.compile(src).unwrap()
    assert_true(prog.eval(act) is Err(@runtime.DivisionByZero(_)))
  }
  // Int64::MIN itself is representable and parses cleanly
  assert_eq(
    @moon_cel.eval_expr("-9223372036854775808").unwrap(),
    @runtime.Value::Int(-9223372036854775808L),
  )
  // Exact 64-bit vs Double comparisons (no 53-bit float rounding bugs!)
  assert_eq(
    @moon_cel.eval_expr("9223372036854775807 < 9223372036854775808.0").unwrap(),
    @runtime.Value::Bool(true),
  )
  assert_eq(
    @moon_cel.eval_expr("9223372036854775807 == 9223372036854775808.0").unwrap(),
    @runtime.Value::Bool(false),
  )
  assert_eq(
    @moon_cel.eval_expr("18446744073709551615u < 18446744073709551616.0").unwrap(),
    @runtime.Value::Bool(true),
  )
  assert_eq(
    @moon_cel.eval_expr("-9223372036854775808 == -9223372036854775808.0").unwrap(),
    @runtime.Value::Bool(true),
  )
  assert_eq(
    @moon_cel.eval_expr("-1 < 0u && -1 != 0u").unwrap(),
    @runtime.Value::Bool(true),
  )
}

///|
test "hardening: optimizer preserves overflow and div-by-zero errors (soundness)" {
  // Constant folding MUST NOT turn erroring expressions into wrong constants or panic
  let e1 = @moon_cel.parse("1 / 0").unwrap()
  let o1 = @moon_cel.optimize_ast(e1)
  assert_eq(o1.stats.folded_nodes, 0)
  assert_true(
    @runtime.eval(o1.expr, @runtime.Activation::new())
    is Err(@runtime.DivisionByZero(_)),
  )
  let e2 = @moon_cel.parse("9223372036854775807 + 1").unwrap()
  let o2 = @moon_cel.optimize_ast(e2)
  assert_eq(o2.stats.folded_nodes, 0)
  assert_true(
    @runtime.eval(o2.expr, @runtime.Activation::new())
    is Err(@runtime.IntOverflow(_)),
  )
  // Kleene dead-branch elimination IS sound: false && (1 / 0 == 0) => false
  let e3 = @moon_cel.parse("false && (1 / 0 == 0)").unwrap()
  let o3 = @moon_cel.optimize_ast(e3)
  assert_eq(
    @runtime.eval(o3.expr, @runtime.Activation::new()).unwrap().value,
    @runtime.Value::Bool(false),
  )
}

///|
test "hardening: ReDoS-proof Thompson NFA immunity and malformed regex rejection" {
  // Classic catastrophic backtracking patterns finish cleanly in linear time
  let evil_inputs = [
    ("^(a+)+b$", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!"),
    ("^([a-zA-Z]+)*$", "aaaaaaaaaaaaaaaaaaaaaaaaaaaa1"),
    ("^(a|aa)+b$", "aaaaaaaaaaaaaaaaaaaaaaaaaaaa!"),
  ]
  for pair in evil_inputs {
    let re = @regex.Regex::compile(pair.0).unwrap()
    assert_eq(re.is_match(pair.1), false)
  }
  // Invalid regex literal is caught statically at compile time!
  let bad = @moon_cel.compile("'abc'.matches('[unclosed')")
  assert_true(bad is Err(@moon_cel.TypeErrors(_)))
  // State cap prevents memory blowup on giant quantifier repetition
  assert_true(@regex.Regex::compile("a{5000}") is Err(_))
}

///|
test "hardening: parser depth bomb, runtime cost/depth bombs, and static cost cap" {
  // Deeply nested parentheses rejected cleanly without stack overflow
  let mut deep = "1"
  for _ in 0..<80 {
    deep = "(" + deep + ")"
  }
  assert_true(@moon_cel.parse(deep, max_depth=64) is Err(_))
  // Runtime recursion depth limit enforced cleanly
  let mut nested = "1"
  for _ in 0..<25 {
    nested = "(" + nested + " + 1)"
  }
  let prog_nested = @moon_cel.compile(nested, options={
    optimize: false,
    max_static_cost: None,
    max_parse_depth: 64,
  }).unwrap()
  assert_true(
    prog_nested.eval(@runtime.Activation::new(), limits={
      max_cost: 100000L,
      max_depth: 10,
    })
    is Err(@runtime.DepthLimitExceeded(_)),
  )
  // Static nested comprehension cost bomb rejected before execution!
  let env = @checker.TypeEnv::new().with_var(
    "xs",
    @ast.CelType::List(@ast.CelType::Int),
  )
  let bomb = @moon_cel.compile("xs.all(a, xs.all(b, a + b > 0))", env~, options={
    optimize: true,
    max_static_cost: Some(5000L),
    max_parse_depth: 64,
  })
  assert_true(bomb is Err(@moon_cel.CostBudgetExceeded(_, _)))
  // Runtime CostLimitExceeded CANNOT be absorbed by Kleene `&& false` or `|| true`!
  let cost_prog = @moon_cel.compile(
    "[1,2,3,4,5,6,7,8,9,10].all(x, x > 0) || flag",
  ).unwrap()
  let act_flag = @runtime.Activation::new().with_var(
    "flag",
    @runtime.Value::Bool(true),
  )
  assert_true(
    cost_prog.eval(act_flag, limits={ max_cost: 6L, max_depth: 64, })
    is Err(@runtime.CostLimitExceeded(_)),
  )
}

///|
test "hardening: malformed UTF-8, Base64, RFC 3339 timestamps, duplicate map keys, reserved words" {
  let act = @runtime.Activation::new()
  // Invalid UTF-8 bytes in string(bytes)
  assert_true(
    @moon_cel.compile("string(b'\\xff\\xfe')").unwrap().eval(act)
    is Err(@runtime.InvalidArgument(_)),
  )
  // Invalid Base64 inputs (bad char, mod-4==1 length, bad padding, non-zero trailing pad bits)
  for bad_b64 in ["!!!", "a", "ab=", "AA=A", "AB=="] {
    let prog = @moon_cel.compile("base64.decode('\{bad_b64}')").unwrap()
    assert_true(prog.eval(act) is Err(@runtime.InvalidArgument(_)))
  }
  // Invalid RFC 3339 timestamps (non-leap Feb 29, bad month, bad tz offset)
  for
    bad_ts in [
      "2026-02-29T00:00:00Z", "2026-13-01T00:00:00Z", "2026-12-07T25:00:00Z", "2026-12-07T10:00:00+25:00",
      "not-a-timestamp",
    ] {
    let prog = @moon_cel.compile("timestamp('\{bad_ts}')").unwrap()
    assert_true(prog.eval(act) is Err(@runtime.InvalidArgument(_)))
  }
  // Duplicate cross-type map literal keys (1 == 1u) rejected!
  assert_true(
    @moon_cel.compile("{1: 'a', 1u: 'b'}").unwrap().eval(act)
    is Err(@runtime.InvalidArgument(_)),
  )
  // CEL reserved words cannot be used as identifiers
  for kw in ["return", "import", "namespace", "while", "var", "const"] {
    assert_true(@moon_cel.parse("\{kw} == 1") is Err(_))
  }
}

///|
test "hardening: full Kleene truth table across true, false, error, and unknown" {
  let act = @runtime.Activation::new().with_unknown("u")
  // AND truth table
  assert_eq(
    @moon_cel.compile("false && u").unwrap().eval_partial(act).unwrap().value,
    @runtime.Value::Bool(false),
  )
  assert_eq(
    @moon_cel.compile("u && false").unwrap().eval_partial(act).unwrap().value,
    @runtime.Value::Bool(false),
  )
  assert_eq(
    @moon_cel.compile("true && u").unwrap().eval_partial(act).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  assert_eq(
    @moon_cel.compile("(1 / 0 == 0) && u").unwrap().eval_partial(act).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  // OR truth table
  assert_eq(
    @moon_cel.compile("true || u").unwrap().eval_partial(act).unwrap().value,
    @runtime.Value::Bool(true),
  )
  assert_eq(
    @moon_cel.compile("u || true").unwrap().eval_partial(act).unwrap().value,
    @runtime.Value::Bool(true),
  )
  assert_eq(
    @moon_cel.compile("false || u").unwrap().eval_partial(act).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  assert_eq(
    @moon_cel.compile("(1 / 0 == 0) || u").unwrap().eval_partial(act).unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  // Partial evaluation in comprehensions: concrete element absorbs Unknown!
  assert_eq(
    @moon_cel.compile("[1, -1].all(x, x > 0 && u)")
    .unwrap()
    .eval_partial(act)
    .unwrap().value,
    @runtime.Value::Bool(false),
  )
  assert_eq(
    @moon_cel.compile("[1, 2].exists(x, x == 2 || u)")
    .unwrap()
    .eval_partial(act)
    .unwrap().value,
    @runtime.Value::Bool(true),
  )
}

///|
test "hardening: red-team audit regressions (regex DoS/ci-class, chrono, base64, kleene typing, checker)" {
  // 1. Regex empty-group repetition DoS bomb rejected cleanly by step budget!
  assert_true(@regex.Regex::compile("(((?:){1000}){1000}){1000}") is Err(_))
  // 2. Regex deep parenthesis nesting rejected cleanly!
  let mut deep_re = "a"
  for _ in 0..<150 {
    deep_re = "(" + deep_re + ")"
  }
  assert_true(@regex.Regex::compile(deep_re) is Err(_))
  // 3. Exact (?i) character-class range matching (no interval inversion or expansion)
  assert_eq(@regex.is_match("(?i)^[A-_]$", "b"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[A-_]$", "["), Ok(true))
  assert_eq(@regex.is_match("(?i)^[@-Z]$", "["), Ok(false))
  assert_eq(@regex.is_match("(?i)^[@-Z]$", "z"), Ok(true))
  // 4. Valid large nanosecond duration (~11.57 days) no longer falsely overflows
  let dur = @chrono.Duration::parse("999999999999999ns").unwrap()
  assert_eq(dur.seconds, 999999L)
  assert_eq(dur.nanos, 999999999)
  // 5. Strict RFC 3339 rejects space before Z and non-RFC "UTC" suffix
  assert_true(@chrono.Timestamp::parse("2026-12-07T00:00:00 Z") is Err(_))
  assert_true(@chrono.Timestamp::parse("2026-12-07T00:00:00UTC") is Err(_))
  // 6. Base64 rejects mixing standard (+/) and URL-safe (-_) alphabets
  assert_true(
    @moon_cel.compile("base64.decode('ab+_')")
    .unwrap()
    .eval(@runtime.Activation::new())
    is Err(@runtime.InvalidArgument(_)),
  )
  // 7. Static type checker catches cross-type equality ("a" == 1) and invalid conversion args (int([1]))
  assert_true(@moon_cel.compile("'a' == 1") is Err(@moon_cel.TypeErrors(_)))
  assert_true(@moon_cel.compile("int([1])") is Err(@moon_cel.TypeErrors(_)))
  // 8. filter() preserves concrete List element type (list<int>, not list<dyn>)
  let fprog = @moon_cel.compile("[1, 2, 3].filter(x, x > 1)").unwrap()
  assert_eq(fprog.result_type(), @ast.CelType::List(@ast.CelType::Int))
  // 9. Official cel-spec Kleene absorption vs non-absorbed type errors:
  //    'horses' && false == false, 'horses' || true == true; 1 && true -> TypeMismatch
  assert_eq(
    @runtime.eval(
      @moon_cel.parse("'horses' && false").unwrap(),
      @runtime.Activation::new(),
    ).unwrap().value,
    @runtime.Value::Bool(false),
  )
  assert_eq(
    @runtime.eval(
      @moon_cel.parse("'horses' || true").unwrap(),
      @runtime.Activation::new(),
    ).unwrap().value,
    @runtime.Value::Bool(true),
  )
  let raw_bad_and = @moon_cel.parse("1 && true").unwrap()
  assert_true(
    @runtime.eval(raw_bad_and, @runtime.Activation::new())
    is Err(@runtime.TypeMismatch(_)),
  )
  // 10. Optimizer does NOT silently swallow `123 && true`
  let opt_bad = @moon_cel.optimize_ast(@moon_cel.parse("123 && true").unwrap())
  assert_true(
    @runtime.eval(opt_bad.expr, @runtime.Activation::new())
    is Err(@runtime.TypeMismatch(_)),
  )
}
