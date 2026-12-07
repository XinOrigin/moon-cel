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
