///|
/// CEL-01: strings are ordered by Unicode code point, not by UTF-16 code unit.
///
/// MoonBit measures and compares strings in UTF-16 code units, which puts a
/// supplementary-plane code point (a surrogate pair, e.g. U+1F600) before BMP code points
/// above U+D7FF such as U+FFFD. Relations, `sort`, `sortBy` and the min/max helpers must
/// all agree on code-point order, while byte equality and the timezone index stay as they
/// are.
test "CEL-01: relations order strings by code point" {
  let bmp_high = "\u{FFFD}" // 65533
  let supplementary = "\u{1F600}" // 128512
  assert_eq(
    @moon_cel.eval_expr("'\{bmp_high}' < '\{supplementary}'").unwrap(),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    @moon_cel.eval_expr("'\{bmp_high}' > '\{supplementary}'").unwrap(),
    @moon_cel.val_bool(false),
  )
  assert_eq(
    @moon_cel.eval_expr("'\{supplementary}' <= '\{supplementary}'").unwrap(),
    @moon_cel.val_bool(true),
  )
  // Equality is unaffected: the same code points are still equal.
  assert_eq(
    @moon_cel.eval_expr("'\{supplementary}' == '\{supplementary}'").unwrap(),
    @moon_cel.val_bool(true),
  )
}

///|
test "CEL-01: sort and sortBy walk code points, not surrogate pairs" {
  let bmp_a = "\u{0041}" // 'A'
  let bmp_high = "\u{FFFD}"
  let supplementary = "\u{1F600}"
  assert_eq(
    @moon_cel.eval_expr(
      "['\{supplementary}', '\{bmp_high}', '\{bmp_a}'].sort()",
    ).unwrap(),
    @moon_cel.val_list([
      @moon_cel.val_string(bmp_a),
      @moon_cel.val_string(bmp_high),
      @moon_cel.val_string(supplementary),
    ]),
  )
  assert_eq(
    @moon_cel.eval_expr("['\{supplementary}', '\{bmp_high}'].sortBy(x, x)").unwrap(),
    @moon_cel.val_list([
      @moon_cel.val_string(bmp_high),
      @moon_cel.val_string(supplementary),
    ]),
  )
}

///|

///|
test "CEL-06: sub-nanosecond timestamp fractions are truncated, not rejected" {
  // cel-go accepts RFC 3339 fractions longer than 9 digits and truncates to nanoseconds.
  let long = @moon_cel.eval_expr(
    "timestamp('2006-03-20T12:00:00.123456789123Z').getMilliseconds()",
  ).unwrap()
  assert_eq(long, @moon_cel.val_int(123L))
  assert_eq(
    @moon_cel.eval_expr(
      "timestamp('2006-03-20T12:00:00.000000001Z').getMilliseconds()",
    ).unwrap(),
    @moon_cel.val_int(0L),
  )
  assert_eq(
    @moon_cel.eval_expr(
      "timestamp('2006-03-20T12:00:00.999999999999Z').getMilliseconds()",
    ).unwrap(),
    @moon_cel.val_int(999L),
  )
  // A fraction with no digits is still invalid.
  assert_true(
    @moon_cel.eval_expr("timestamp('2006-03-20T12:00:00.Z')") is Err(_),
  )
}

///|
test "CEL-05: mixed numeric equality is opt-in, dynamic equality still works" {
  // Default: production-compatible, `1 == 1.0` type-checks.
  assert_true(@moon_cel.compile("1 == 1.0") is Ok(_))
  let env = @moon_cel.type_env(strict_numeric_equality=true)
    .with_var("i", @ast.CelType::Int)
    .with_var("d", @ast.CelType::Double)
    .with_var("u", @ast.CelType::Uint)
  // Opt-in: static cross-numeric equality is reported.
  assert_true(@moon_cel.compile("i == d", env~) is Err(_))
  assert_true(@moon_cel.compile("i != u", env~) is Err(_))
  // Same-type equality and dynamic operands keep working.
  assert_true(@moon_cel.compile("i == i", env~) is Ok(_))
  assert_true(@moon_cel.compile("dyn(i) == d", env~) is Ok(_))
  assert_eq(
    @moon_cel.eval_expr("dyn(1) == dyn(1.0)").unwrap(),
    @moon_cel.val_bool(true),
  )
}

///|
test "CEL-03: duplicate struct fields are rejected, not silently overwritten" {
  let duplicated = "google.protobuf.Int64Value{value: 1, value: 2}"
  // The checker reports it instead of accepting the last value.
  assert_true(@moon_cel.compile(duplicated) is Err(_))
  // The unchecked runtime path rejects it too.
  assert_true(
    @runtime.eval(
      @parser.parse(duplicated).unwrap(),
      @runtime.Activation::new(),
    )
    is Err(@runtime.InvalidArgument(_)),
  )
  // A single field keeps working.
  assert_eq(
    @moon_cel.eval_expr("google.protobuf.Int64Value{value: 7}").unwrap(),
    @moon_cel.val_int(7L),
  )
}

///|
test "CEL-04: google.protobuf.NullValue resolves to null, not to a type value" {
  assert_eq(
    @moon_cel.eval_expr("google.protobuf.NullValue == null").unwrap(),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    @moon_cel.eval_expr(".google.protobuf.NullValue == null").unwrap(),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    @moon_cel.eval_expr("google.protobuf.NullValue.NULL_VALUE == null").unwrap(),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    @moon_cel.val_as_type(
      @moon_cel.eval_expr("type(google.protobuf.NullValue)").unwrap(),
    ),
    Some(@ast.CelType::Null),
  )
  // A member that does not exist is an error, not a silent null.
  assert_true(
    @runtime.eval(
      @parser.parse("google.protobuf.NullValue.NOT_A_VALUE").unwrap(),
      @runtime.Activation::new(),
    )
    is Err(@runtime.NoSuchField(_)),
  )
  // A user binding named `google` shadows the enum resolution.
  let act = @moon_cel.activation()
    .with_json_object("{\"google\": {\"protobuf\": {\"NullValue\": 7}}}")
    .unwrap()
  assert_eq(
    @moon_cel.compile("google.protobuf.NullValue").unwrap().eval(act).unwrap().value,
    @moon_cel.val_int(7L),
  )
}

///|
test "CEL-01: a surrogate-pair suffix outranks its BMP counterpart" {
  // Shared BMP prefix, then a supplementary code point vs a BMP one. By code point
  // U+1F600 (128512) > U+FFFD (65533); by UTF-16 unit the high surrogate 0xD83D is
  // smaller, so this ordering is exactly what the fix has to change.
  let mixed = "a\u{1F600}"
  let plain = "a\u{FFFD}"
  assert_eq(
    @moon_cel.eval_expr("'\{mixed}' > '\{plain}'").unwrap(),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    @moon_cel.eval_expr("'\{mixed}' < '\{plain}'").unwrap(),
    @moon_cel.val_bool(false),
  )
}
