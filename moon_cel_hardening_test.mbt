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

///|
test "v0.2.5: comments, reserved selectors, container resolution, WKT validation, checker, format, chrono, PE" {
  // 1. '//' comments (to \n, not \r alone) and '#' rejection
  assert_eq(
    @moon_cel.eval_expr("// c1\rstill comment\n1 + 2 // c2").unwrap(),
    @runtime.Value::Int(3L),
  )
  assert_true(@moon_cel.parse("# not comment\n1") is Err(_))

  // 2. All 17 reserved words valid as selectors, receiver calls, and struct fields
  for
    kw in [
      "as", "break", "const", "continue", "else", "for", "function", "if", "import",
      "let", "loop", "package", "namespace", "return", "var", "void", "while",
    ] {
    assert_eq(
      @moon_cel.eval_expr("{'\{kw}': 7}.\{kw}").unwrap(),
      @runtime.Value::Int(7L),
    )
    assert_true(@moon_cel.parse("a.\{kw}()") is Ok(_))
    assert_true(@moon_cel.parse("Msg{\{kw}: 1}") is Ok(_))
    assert_true(@moon_cel.parse("\{kw}") is Err(_))
    assert_true(@moon_cel.parse(".\{kw}") is Err(_))
  }

  // 3. Container namespace & leading-dot disambiguation (checked and unchecked)
  let c_env = @moon_cel.type_env(container="com.example")
    .with_var("com.example.y", @ast.CelType::String)
    .with_var("y", @ast.CelType::String)
  let c_act = @moon_cel.activation()
    .with_container("com.example")
    .with_var("com.example.y", @moon_cel.val_string("scoped"))
    .with_var("y", @moon_cel.val_string("root"))
  let p_scoped = @moon_cel.compile("y == 'scoped' && .y == 'root'", env=c_env).unwrap()
  assert_eq(p_scoped.eval(c_act).unwrap().value, @moon_cel.val_bool(true))
  let p_shadow = @moon_cel.compile(
    "['compre'].exists(y, y == 'compre' && .y == 'root')",
    env=c_env,
  ).unwrap()
  assert_eq(p_shadow.eval(c_act).unwrap().value, @moon_cel.val_bool(true))
  let p_unchecked = @moon_cel.parse("y == 'scoped' && .y == 'root'").unwrap()
  assert_eq(
    @runtime.eval(p_unchecked, c_act).unwrap().value,
    @moon_cel.val_bool(true),
  )

  // 4. WKT FloatValue 32-bit narrowing & Value/Struct/ListValue/Empty validation
  assert_eq(
    @moon_cel.eval_expr("google.protobuf.FloatValue{value: 1.333} == 1.333").unwrap(),
    @runtime.Value::Bool(false),
  )
  assert_true(
    @moon_cel.compile(
      "google.protobuf.Value{string_value: 'a', bool_value: true}",
    )
    is Err(_),
  )
  assert_true(
    @moon_cel.eval_expr("google.protobuf.Value{null_value: 'bad'}") is Err(_),
  )
  assert_true(
    @moon_cel.eval_expr("google.protobuf.Struct{fields: {1: 'x'}}") is Err(_),
  )
  assert_true(
    @moon_cel.eval_expr("google.protobuf.ListValue{extra: 1}") is Err(_),
  )
  assert_true(@moon_cel.eval_expr("google.protobuf.Empty{extra: 1}") is Err(_))

  // 5. Type checker soundness, unparameterized type() display, and receiver custom methods
  assert_true(@moon_cel.compile("[1] == ['a']") is Err(_))
  assert_true(@moon_cel.compile("{1: 'a'} == {'x': true}") is Err(_))
  assert_true(@moon_cel.compile("optional.of(1) == optional.of('a')") is Err(_))
  let strict_env = @moon_cel.type_env(strict_numeric_equality=true)
  assert_true(@moon_cel.compile("1 < 1.0", env=strict_env) is Err(_))
  assert_true(@moon_cel.compile("strings.quote(1)") is Err(_))
  assert_true(
    @moon_cel.compile("optional.of(1).optMap(1, bad_ident + 1)") is Err(_),
  )
  assert_eq(@moon_cel.eval_expr("type([1])").unwrap().display(), "list")
  assert_eq(@moon_cel.eval_expr("type({'a': 1})").unwrap().display(), "map")
  let m_env = @moon_cel.type_env().with_function(
    "double_len",
    [@ast.CelType::String],
    @ast.CelType::Int,
  )
  let m_act = @moon_cel.activation().with_function("double_len", fn(args) {
    match args[0] {
      @runtime.Value::String(s) =>
        Ok(@runtime.Value::Int((s.length() * 2).to_int64()))
      _ => Err(@runtime.NoSuchOverload("expected string"))
    }
  })
  assert_eq(
    @moon_cel.compile("'abc'.double_len()", env=m_env)
    .unwrap()
    .eval(m_act)
    .unwrap().value,
    @runtime.Value::Int(6L),
  )

  // 6. string.format("%s", [bytes]) lossy UTF-8 replacement coalescing
  assert_eq(
    @moon_cel.eval_expr("'%s'.format([b'a\\xff\\xfeb'])").unwrap(),
    @runtime.Value::String("a\u{fffd}b"),
  )

  // 7. Strict chrono whitespace & trailing-dot duration rejection
  assert_true(@chrono.Timestamp::parse(" 2026-01-01T00:00:00Z ") is Err(_))
  assert_true(@chrono.Duration::parse(" 1s ") is Err(_))
  assert_true(@chrono.Duration::parse("1.s") is Err(_))
  assert_true(@chrono.resolve_timezone_offset(" UTC ", 0L) is Err(_))

  // 8. Partial-eval container mask soundness & regex compile budget charging
  let pe_act = @moon_cel.activation()
    .with_json_object("{\"user\": {\"tier\": \"pro\"}}")
    .unwrap()
    .with_unknown("user.mfa")
  assert_eq(
    @moon_cel.compile("user.tier == 'pro' && has(user.tier)")
    .unwrap()
    .eval_partial(pe_act)
    .unwrap().value,
    @runtime.Value::Bool(true),
  )
  let pe_whole = @moon_cel.compile("user.mfa && (user == {})")
    .unwrap()
    .eval_partial(pe_act)
    .unwrap()
  assert_true(pe_whole.value is @runtime.Value::Unknown(_))
  let pe_res = pe_whole.residual.unwrap().pretty()
  assert_true(
    pe_res.contains("user == {}"),
    msg="residual must keep user == {}: \{pe_res}",
  )
  let tiny_limits = @moon_cel.eval_limits(3L, 64)
  assert_true(
    @moon_cel.compile("'abc'.matches('^(a+)+$')")
    .unwrap()
    .eval(@moon_cel.activation(), limits=tiny_limits)
    is Err(@runtime.CostLimitExceeded(_)),
  )
}

///|
test "v0.2.6: security boundaries, short-circuit unknowns, overload specificity, WKT oneof, regex budget, and cel.block" {
  assert_eq(@moon_cel.library_version(), "0.2.6")

  // 1. Dotted JSON top-level keys must not hijack field selection
  let dotted_act = @moon_cel.activation_from_json(
    "{\"a.b\": 99, \"a\": {\"b\": 1}}",
  ).unwrap()
  assert_eq(
    @moon_cel.compile("a.b").unwrap().eval(dotted_act).unwrap().value,
    @runtime.Value::Int(1L),
  )

  // 2. Unknown receiver short-circuits .or() / .orValue() without evaluating div-by-zero fallback
  let unk_act = @moon_cel.activation().with_unknown("u")
  let or_pe = @moon_cel.compile("u.orValue(1 / 0)")
    .unwrap()
    .eval_partial(unk_act)
    .unwrap()
  assert_true(or_pe.value is @runtime.Value::Unknown(_))
  let or2_pe = @moon_cel.compile("u.or(optional.of(1 / 0))")
    .unwrap()
    .eval_partial(unk_act)
    .unwrap()
  assert_true(or2_pe.value is @runtime.Value::Unknown(_))

  // 3. Static `in` left-operand mismatch, WKT Empty identity, Value oneof/null_value checks
  assert_true(@moon_cel.compile("1 in ['a']") is Err(_))
  assert_true(@moon_cel.compile("'k' in {1: 'a'}") is Err(_))
  assert_eq(
    @moon_cel.eval_expr(
      "type(google.protobuf.Empty{}) == google.protobuf.Empty",
    ).unwrap(),
    @runtime.Value::Bool(true),
  )
  assert_true(
    @moon_cel.compile(
      "google.protobuf.Value{number_value: 1.0, ?string_value: optional.none()}",
    )
    is Err(_),
  )
  assert_true(
    @moon_cel.compile("google.protobuf.Value{null_value: 1}") is Err(_),
  )

  // 4. Timestamp/duration parse budget metering & regex node count limit
  let tiny_parse_lim = @moon_cel.eval_limits(2L, 64)
  assert_true(
    @moon_cel.compile("timestamp('2026-01-01T00:00:00.000000000Z')")
    .unwrap()
    .eval(@moon_cel.activation(), limits=tiny_parse_lim)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  let huge_pat = "a".repeat(20000)
  assert_true(@regex.Regex::compile(huge_pat) is Err(@regex.LimitExceeded(_)))

  // 5. Emoji UTF-16 output cap & dyn-typed ternary partial-eval residual preservation
  let emoji_act = @moon_cel.activation()
    .with_var("s", @runtime.Value::String("x".repeat(600)))
    .with_var("rep", @runtime.Value::String("\u{1F600}".repeat(900)))
  assert_true(
    @moon_cel.compile("s.replace('x', rep)").unwrap().eval(emoji_act)
    is Err(@runtime.CostLimitExceeded(_)),
  )
  let pe_flag = @moon_cel.compile("flag ? dyn(1) : 2")
    .unwrap()
    .eval_partial(@moon_cel.activation().with_unknown("flag"))
    .unwrap()
  assert_true(pe_flag.value is @runtime.Value::Unknown(_))
  assert_true(pe_flag.residual is Some(_))

  // 6. Custom overload specificity: concrete (int)->int beats (dyn)->string regardless of registration order
  let ovl_env = @moon_cel.type_env()
    .with_function("pick", [@ast.CelType::Dyn], @ast.CelType::String)
    .with_function("pick", [@ast.CelType::Int], @ast.CelType::Int)
  let pick_chk = @checker.check(@parser.parse("pick(1)").unwrap(), ovl_env)
  assert_true(pick_chk.is_ok())
  assert_eq(pick_chk.result_type, @ast.CelType::Int)

  // 7. cel.block lazy memoized slots & pretty-printing round-trip
  let block_ast = @parser.parse("cel.block([1 / 0, 21 * 2], cel.index(1))").unwrap()
  let block_chk = @checker.check(block_ast, @moon_cel.type_env())
  assert_true(block_chk.is_ok())
  assert_eq(block_chk.result_type, @ast.CelType::Int)
  assert_eq(
    @moon_cel.compile("cel.block([1 / 0, 21 * 2], cel.index(1))")
    .unwrap()
    .eval(@moon_cel.activation())
    .unwrap().value,
    @runtime.Value::Int(42L),
  )
}
