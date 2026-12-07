///|
/// Granular `cel-spec`-aligned conformance, multi-byte Unicode, `cel.bind`, `optional`,
/// static type-checking, and partial-evaluation residual equivalence test suite.
fn spec_ok(expr : String, expected : @moon_cel.Value) -> Unit raise {
  let got = @moon_cel.eval_expr(expr).unwrap()
  assert_eq(got, expected)
}

///|
fn spec_json(
  expr : String,
  ctx : String,
  expected : @moon_cel.Value,
) -> Unit raise {
  let got = @moon_cel.eval_json(expr, ctx).unwrap()
  assert_eq(got, expected)
}

// === 1. Basic literals, strings, escapes, comments, precedence ===

///|
test "spec/basic: null and boolean literals" {
  spec_ok("null", @moon_cel.val_null())
  spec_ok("true", @moon_cel.val_bool(true))
  spec_ok("false", @moon_cel.val_bool(false))
  spec_ok("!false && !!true", @moon_cel.val_bool(true))
}

///|
test "spec/basic: decimal and hexadecimal signed integers" {
  spec_ok("0", @moon_cel.val_int(0L))
  spec_ok("42", @moon_cel.val_int(42L))
  spec_ok("0x2a", @moon_cel.val_int(42L))
  spec_ok("0XFF", @moon_cel.val_int(255L))
  spec_ok("-0x10", @moon_cel.val_int(-16L))
  spec_ok("-9223372036854775808", @moon_cel.val_int(-9223372036854775808L))
  spec_ok("9223372036854775807", @moon_cel.val_int(9223372036854775807L))
}

///|
test "spec/basic: unsigned integers and hex uint literals" {
  spec_ok("0u", @moon_cel.val_uint(0UL))
  spec_ok("42U", @moon_cel.val_uint(42UL))
  spec_ok("0xffu", @moon_cel.val_uint(255UL))
  spec_ok("18446744073709551615u", @moon_cel.val_uint(18446744073709551615UL))
}

///|
test "spec/basic: floating-point scientific notation" {
  spec_ok("0.0", @moon_cel.val_double(0.0))
  spec_ok("3.14", @moon_cel.val_double(3.14))
  spec_ok("1e3", @moon_cel.val_double(1000.0))
  spec_ok("2.5e-1", @moon_cel.val_double(0.25))
  spec_ok("-1.5e+2", @moon_cel.val_double(-150.0))
}

///|
test "spec/basic: single, double, triple-quoted, and raw strings" {
  spec_ok("'hello'", @moon_cel.val_string("hello"))
  spec_ok("\"world\"", @moon_cel.val_string("world"))
  spec_ok("'''multi\nline'''", @moon_cel.val_string("multi\nline"))
  spec_ok(
    "\"\"\"triple \"quoted\" ok\"\"\"",
    @moon_cel.val_string("triple \"quoted\" ok"),
  )
  spec_ok("r'\\n\\t\\\\'", @moon_cel.val_string("\\n\\t\\\\"))
  spec_ok("R\"a\\sb\"", @moon_cel.val_string("a\\sb"))
}

///|
test "spec/basic: string escape sequences (hex, unicode, octal)" {
  spec_ok("'\\x41\\u0042\\U00000043'", @moon_cel.val_string("ABC"))
  spec_ok("'\\101\\102'", @moon_cel.val_string("AB"))
  spec_ok("'a\\nb\\tc\\rd'", @moon_cel.val_string("a\nb\tc\rd"))
  spec_ok("'\\u4e2d\\U0001F680'", @moon_cel.val_string("中🚀"))
}

///|
test "spec/basic: bytes literals and raw bytes" {
  spec_ok("b'abc'", @moon_cel.val_bytes(b"abc"))
  spec_ok("b'\\x00\\x7f\\xff'", @moon_cel.val_bytes(b"\x00\x7f\xff"))
  spec_ok("rb'\\n'", @moon_cel.val_bytes(b"\\n"))
  spec_ok("b'ab' + b'cd'", @moon_cel.val_bytes(b"abcd"))
}

///|
test "spec/basic: line comments and whitespace" {
  spec_ok("# header comment\n1 + # inline\n2", @moon_cel.val_int(3L))
}

///|
test "spec/basic: operator precedence and right-associative ternary" {
  spec_ok("1 + 2 * 3 == 7", @moon_cel.val_bool(true))
  spec_ok("(1 + 2) * 3 == 9", @moon_cel.val_bool(true))
  spec_ok("false ? 1 : true ? 2 : 3", @moon_cel.val_int(2L))
  spec_ok("true ? 1 : false ? 2 : 3", @moon_cel.val_int(1L))
  spec_ok("false || true && false", @moon_cel.val_bool(false))
}

///|
test "spec/basic: trailing commas in lists, maps, and calls" {
  spec_ok("[1, 2, 3,].size()", @moon_cel.val_int(3L))
  spec_ok("{'a': 1, 'b': 2,}.size()", @moon_cel.val_int(2L))
  spec_ok("math.greatest(1, 5, 3,)", @moon_cel.val_int(5L))
}

// === 2. Arithmetic & numeric conversions ===

///|
test "spec/int_math: signed arithmetic and negative modulo" {
  spec_ok("10 + 5", @moon_cel.val_int(15L))
  spec_ok("10 - 25", @moon_cel.val_int(-15L))
  spec_ok("-7 * 6", @moon_cel.val_int(-42L))
  spec_ok("-7 / 2", @moon_cel.val_int(-3L))
  spec_ok("-7 % 2", @moon_cel.val_int(-1L))
  spec_ok("7 % -2", @moon_cel.val_int(1L))
}

///|
test "spec/int_math: unsigned arithmetic" {
  spec_ok("10u + 20u", @moon_cel.val_uint(30UL))
  spec_ok("20u - 5u", @moon_cel.val_uint(15UL))
  spec_ok("6u * 7u", @moon_cel.val_uint(42UL))
  spec_ok("23u / 5u", @moon_cel.val_uint(4UL))
  spec_ok("23u % 5u", @moon_cel.val_uint(3UL))
}

///|
test "spec/fp_math: IEEE-754 double arithmetic, Inf, and NaN" {
  spec_ok("1.5 + 2.25 == 3.75", @moon_cel.val_bool(true))
  spec_ok("math.isInf(1.0 / 0.0)", @moon_cel.val_bool(true))
  spec_ok("math.isInf(-1.0 / 0.0)", @moon_cel.val_bool(true))
  spec_ok("math.isNaN(0.0 / 0.0)", @moon_cel.val_bool(true))
  spec_ok(
    "!math.isFinite(1.0 / 0.0) && math.isFinite(42.5)",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/conversions: int() from int, uint, double, string, timestamp" {
  spec_ok("int(42)", @moon_cel.val_int(42L))
  spec_ok("int(42u)", @moon_cel.val_int(42L))
  spec_ok("int(-3.9)", @moon_cel.val_int(-3L))
  spec_ok("int('-12345')", @moon_cel.val_int(-12345L))
  spec_ok("int(timestamp('1970-01-01T00:01:00Z'))", @moon_cel.val_int(60L))
}

///|
test "spec/conversions: uint(), double(), bool(), string(), bytes()" {
  spec_ok("uint(42) == 42u", @moon_cel.val_bool(true))
  spec_ok("uint(3.9) == 3u", @moon_cel.val_bool(true))
  spec_ok("uint('99') == 99u", @moon_cel.val_bool(true))
  spec_ok(
    "double(42) == 42.0 && double(42u) == 42.0 && double('2.5') == 2.5",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "bool('true') && bool('TRUE') && !bool('false') && !bool('0')",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "string(true) == 'true' && string(-7) == '-7' && string(7u) == '7'",
    @moon_cel.val_bool(true),
  )
  spec_ok("string(bytes('hello')) == 'hello'", @moon_cel.val_bool(true))
}

///|
test "spec/conversions: type() reflection and dyn()" {
  spec_ok(
    "type(1) == int && type(1u) == uint && type(1.0) == double",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "type('a') == string && type(b'a') == bytes && type(true) == bool",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "type([1]) == list && type({'a': 1}) == map && type(null) == null_type",
    @moon_cel.val_bool(true),
  )
  spec_ok("type(int) == type", @moon_cel.val_bool(true))
  spec_ok("dyn(1) == 1u", @moon_cel.val_bool(true))
}

// === 3. Comparisons & Equality ===

///|
test "spec/comparisons: cross-type int/uint/double equality and ordering" {
  spec_ok("0 == 0u && 0u == 0.0 && -0.0 == 0", @moon_cel.val_bool(true))
  spec_ok(
    "-1 < 0u && 0u > -1 && -1 <= 0u && !(0u <= -1)",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "9223372036854775807 < 9223372036854775808.0",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "9223372036854775807 != 9223372036854775808.0",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "18446744073709551615u < 18446744073709551616.0",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "-9223372036854775808 == -9223372036854775808.0",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/comparisons: NaN ordering always false" {
  spec_ok(
    "!((0.0 / 0.0) < 0.0) && !((0.0 / 0.0) <= 0.0)",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "!((0.0 / 0.0) > 0.0) && !((0.0 / 0.0) >= 0.0)",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "!((0.0 / 0.0) == (0.0 / 0.0)) && ((0.0 / 0.0) != (0.0 / 0.0))",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/comparisons: booleans, strings, bytes, timestamps, durations ordering" {
  spec_ok("false < true && !(true < false)", @moon_cel.val_bool(true))
  spec_ok("'abc' < 'abd' && 'ab' < 'abc'", @moon_cel.val_bool(true))
  spec_ok("b'\\x01\\x02' < b'\\x01\\x03'", @moon_cel.val_bool(true))
  spec_ok(
    "timestamp('2025-01-01T00:00:00Z') < timestamp('2026-01-01T00:00:00Z')",
    @moon_cel.val_bool(true),
  )
  spec_ok("duration('30s') < duration('1m')", @moon_cel.val_bool(true))
}

///|
test "spec/comparisons: deep list and map structural equality" {
  spec_ok("[1, 2u, 3.0] == [1.0, 2, 3u]", @moon_cel.val_bool(true))
  spec_ok(
    "{'a': [1, 2], 'b': true} == {'b': true, 'a': [1u, 2.0]}",
    @moon_cel.val_bool(true),
  )
  spec_ok("{1: 'x'} == {1u: 'x'}", @moon_cel.val_bool(true))
  spec_ok("[1, 2] != [2, 1]", @moon_cel.val_bool(true))
}

// === 4. Containers, indexing, membership ===

///|
test "spec/containers: list concatenation, indexing, size, and in" {
  spec_ok("([1, 2] + [3, 4])[2]", @moon_cel.val_int(3L))
  spec_ok("[1, 2, 3][1u]", @moon_cel.val_int(2L))
  spec_ok("2u in [1, 2, 3] && !(4 in [1, 2, 3])", @moon_cel.val_bool(true))
  spec_ok("size([1, 2, 3]) == 3 && [].size() == 0", @moon_cel.val_bool(true))
}

///|
test "spec/containers: list index out of bounds error" {
  assert_true(
    @moon_cel.eval_expr("[1, 2][-1]")
    is Err(@moon_cel.Runtime(@runtime.IndexOutOfBounds(_))),
  )
  assert_true(
    @moon_cel.eval_expr("[1, 2][2]")
    is Err(@moon_cel.Runtime(@runtime.IndexOutOfBounds(_))),
  )
}

///|
test "spec/containers: map lookup, select, has(), and missing key errors" {
  spec_ok("{'k': 10}.k == 10 && {'k': 10}['k'] == 10", @moon_cel.val_bool(true))
  spec_ok(
    "has({'k': 10}.k) && !has({'k': 10}.missing)",
    @moon_cel.val_bool(true),
  )
  spec_ok("{true: 'yes', false: 'no'}[true]", @moon_cel.val_string("yes"))
  assert_true(
    @moon_cel.eval_expr("{'k': 1}['z']")
    is Err(@moon_cel.Runtime(@runtime.NoSuchKey(_))),
  )
  assert_true(
    @moon_cel.eval_expr("{'k': 1}.z")
    is Err(@moon_cel.Runtime(@runtime.NoSuchField(_))),
  )
}

// === 5. Standard macros & cel.bind ===

///|
test "spec/macros: all() on lists, empty lists, and maps" {
  spec_ok("[2, 4, 6].all(x, x % 2 == 0)", @moon_cel.val_bool(true))
  spec_ok("[2, 3, 6].all(x, x % 2 == 0)", @moon_cel.val_bool(false))
  spec_ok("[].all(x, x > 0)", @moon_cel.val_bool(true))
  spec_ok(
    "{'a': 1, 'ab': 2}.all(k, k.startsWith('a'))",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/macros: exists() on lists, empty lists, and maps" {
  spec_ok("[1, 3, 4].exists(x, x % 2 == 0)", @moon_cel.val_bool(true))
  spec_ok("[1, 3, 5].exists(x, x % 2 == 0)", @moon_cel.val_bool(false))
  spec_ok("[].exists(x, x > 0)", @moon_cel.val_bool(false))
  spec_ok("{'a': 1, 'b': 2}.exists(k, k == 'b')", @moon_cel.val_bool(true))
}

///|
test "spec/macros: exists_one() exact count semantics" {
  spec_ok("[1, 2, 3].exists_one(x, x == 2)", @moon_cel.val_bool(true))
  spec_ok("[1, 2, 2].exists_one(x, x == 2)", @moon_cel.val_bool(false))
  spec_ok("[1, 3, 5].exists_one(x, x == 2)", @moon_cel.val_bool(false))
  spec_ok("[].exists_one(x, x == 1)", @moon_cel.val_bool(false))
}

///|
test "spec/macros: map() 2-arg, 3-arg, and filter() chaining" {
  spec_ok(
    "[1, 2, 3].map(x, x * 10)",
    @moon_cel.val_list([
      @moon_cel.val_int(10L),
      @moon_cel.val_int(20L),
      @moon_cel.val_int(30L),
    ]),
  )
  spec_ok(
    "[1, 2, 3, 4].map(x, x % 2 == 0, x * x)",
    @moon_cel.val_list([@moon_cel.val_int(4L), @moon_cel.val_int(16L)]),
  )
  spec_ok(
    "[1, 2, 3, 4, 5].filter(x, x > 2).filter(x, x < 5)",
    @moon_cel.val_list([@moon_cel.val_int(3L), @moon_cel.val_int(4L)]),
  )
}

///|
test "spec/macros: comprehension variable shadowing preserves outer binding" {
  spec_json(
    "x == 99 && [1, 2, 3].all(x, x < 10) && x == 99",
    "{\"x\": 99}",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/macros: cel.bind simple, nested, and shadowing" {
  spec_ok("cel.bind(x, 6 * 7, x + x)", @moon_cel.val_int(84L))
  spec_ok(
    "cel.bind(a, [1, 2, 3], cel.bind(b, a.map(x, x + 1), b[2]))",
    @moon_cel.val_int(4L),
  )
  spec_json("cel.bind(x, x + 1, x * 2)", "{\"x\": 10}", @moon_cel.val_int(22L))
}

// === 6. Optional extension (.?, [?], optional.*) ===

///|
test "spec/optional: optional.of, optional.none, hasValue, value" {
  spec_ok(
    "optional.of(7).hasValue() && optional.of(7).value() == 7",
    @moon_cel.val_bool(true),
  )
  spec_ok("!optional.none().hasValue()", @moon_cel.val_bool(true))
  spec_ok(
    "optional.of(1) == optional.of(1u) && optional.none() == optional.none()",
    @moon_cel.val_bool(true),
  )
  assert_true(
    @moon_cel.eval_expr("optional.none().value()")
    is Err(@moon_cel.Runtime(@runtime.NoSuchKey(_))),
  )
}

///|
test "spec/optional: optional.ofNonZeroValue across zero/non-zero values" {
  spec_ok("!optional.ofNonZeroValue(0).hasValue()", @moon_cel.val_bool(true))
  spec_ok("!optional.ofNonZeroValue('').hasValue()", @moon_cel.val_bool(true))
  spec_ok("!optional.ofNonZeroValue([]).hasValue()", @moon_cel.val_bool(true))
  spec_ok("!optional.ofNonZeroValue({}).hasValue()", @moon_cel.val_bool(true))
  spec_ok(
    "!optional.ofNonZeroValue(false).hasValue()",
    @moon_cel.val_bool(true),
  )
  spec_ok("optional.ofNonZeroValue(1).value() == 1", @moon_cel.val_bool(true))
  spec_ok("optional.ofNonZeroValue([0]).hasValue()", @moon_cel.val_bool(true))
}

///|
test "spec/optional: safe field selection .? and nested chaining" {
  spec_json(
    "a.?b.?c.orValue('default')",
    "{\"a\": {}}",
    @moon_cel.val_string("default"),
  )
  spec_json(
    "a.?b.?c.orValue('default')",
    "{\"a\": {\"b\": {}}}",
    @moon_cel.val_string("default"),
  )
  spec_json(
    "a.?b.?c.orValue('default')",
    "{\"a\": {\"b\": {\"c\": \"found\"}}}",
    @moon_cel.val_string("found"),
  )
}

///|
test "spec/optional: safe list and map indexing [?]" {
  spec_ok("[10, 20][?1].orValue(0)", @moon_cel.val_int(20L))
  spec_ok("[10, 20][?5].orValue(0)", @moon_cel.val_int(0L))
  spec_ok("[10, 20][?-1].orValue(0)", @moon_cel.val_int(0L))
  spec_ok("{'a': 1}[?'a'].orValue(99)", @moon_cel.val_int(1L))
  spec_ok("{'a': 1}[?'z'].orValue(99)", @moon_cel.val_int(99L))
  spec_ok("{1: 'one'}[?1u].orValue('miss')", @moon_cel.val_string("one"))
}

///|
test "spec/optional: lazy short-circuiting in .or() and .orValue()" {
  spec_ok("optional.of(99).orValue(1 / 0)", @moon_cel.val_int(99L))
  spec_ok(
    "optional.of(99).or(optional.of(1 / 0)).value()",
    @moon_cel.val_int(99L),
  )
  spec_ok(
    "optional.none().or(optional.of(5)).orValue(0)",
    @moon_cel.val_int(5L),
  )
}

///|
test "spec/optional: static type checking for .? and orValue()" {
  let env = @moon_cel.type_env()
    .with_schema("Profile", [("email", @moon_cel.t_string())])
    .with_schema("User", [("profile", @moon_cel.t_object("Profile"))])
    .with_var("user", @moon_cel.t_object("User"))
  let p = @moon_cel.compile("user.?profile.?email.orValue('none')", env~).unwrap()
  assert_eq(p.result_type(), @moon_cel.t_string())
  assert_true(
    @moon_cel.compile("user.?missing_field", env~)
    is Err(@moon_cel.TypeErrors(_)),
  )
}

// === 7. Multi-byte UTF-8 / CJK / 4-byte Emoji Unicode cross-target parity ===

///|
test "spec/unicode: size() counts Unicode codepoints, not UTF-16 or UTF-8 bytes" {
  spec_ok("size('🚀🔥中文字')", @moon_cel.val_int(5L))
  spec_ok("'🚀🔥中文字'.size()", @moon_cel.val_int(5L))
  spec_ok("size(bytes('🚀🔥中文字'))", @moon_cel.val_int(17L))
}

///|
test "spec/unicode: charAt, substring, reverse on CJK + Emoji" {
  spec_ok("'🚀中a🔥'.charAt(0)", @moon_cel.val_string("🚀"))
  spec_ok("'🚀中a🔥'.charAt(1)", @moon_cel.val_string("中"))
  spec_ok("'🚀中a🔥'.charAt(3)", @moon_cel.val_string("🔥"))
  spec_ok("'🚀中a🔥'.charAt(4)", @moon_cel.val_string(""))
  spec_ok("'🚀中a🔥'.substring(1, 3)", @moon_cel.val_string("中a"))
  spec_ok("'🚀中a🔥'.reverse()", @moon_cel.val_string("🔥a中🚀"))
}

///|
test "spec/unicode: indexOf, lastIndexOf, replace, split on CJK + Emoji" {
  spec_ok("'🚀中🔥中'.indexOf('中')", @moon_cel.val_int(1L))
  spec_ok("'🚀中🔥中'.lastIndexOf('中')", @moon_cel.val_int(3L))
  spec_ok(
    "'🚀-中-🔥'.split('-').join('·')",
    @moon_cel.val_string("🚀·中·🔥"),
  )
  spec_ok(
    "'中a中b中'.replace('中', '🚀', 2)",
    @moon_cel.val_string("🚀a🚀b中"),
  )
  spec_ok(
    "string(bytes('你好🚀世界'))",
    @moon_cel.val_string("你好🚀世界"),
  )
}

// === 8. Strings, Math, Base64, Chrono, Regex extensions ===

///|
test "spec/strings: contains, startsWith, endsWith, trim, case, quote" {
  spec_ok(
    "'hello world'.contains('wor') && 'hello'.startsWith('he') && 'hello'.endsWith('lo')",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "'  AbC  '.trim().lowerAscii() == 'abc' && '  AbC  '.trim().upperAscii() == 'ABC'",
    @moon_cel.val_bool(true),
  )
  spec_ok("'a,b,c,d'.split(',', 2) == ['a', 'b,c,d']", @moon_cel.val_bool(true))
  spec_ok("'a,b,c'.split(',', 0) == []", @moon_cel.val_bool(true))
  spec_ok(
    "strings.quote('line1\\n\"line2\"') == '\"line1\\\\n\\\\\"line2\\\\\"\"'",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/math: greatest, least, abs, sign, rounding, bitwise" {
  spec_ok("math.greatest(-5, 0, 12, 3)", @moon_cel.val_int(12L))
  spec_ok("math.least([10.5, 2.5, 7.5])", @moon_cel.val_double(2.5))
  spec_ok(
    "math.abs(-42) == 42 && math.abs(-3.5) == 3.5",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "math.sign(-9) == -1 && math.sign(0) == 0 && math.sign(9) == 1",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "math.ceil(2.1) == 3.0 && math.floor(2.9) == 2.0 && math.trunc(-2.9) == -2.0",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "math.bitAnd(12, 10) == 8 && math.bitOr(12, 10) == 14 && math.bitXor(12, 10) == 6",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "math.bitNot(0) == -1 && math.bitShiftLeft(1, 10) == 1024",
    @moon_cel.val_bool(true),
  )
  spec_ok("math.bitShiftRight(-1, 60) == 15", @moon_cel.val_bool(true))
}

///|
test "spec/base64: RFC 4648 encode/decode round-trip and empty bytes" {
  spec_ok(
    "base64.encode(b'') == '' && base64.decode('') == b''",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "base64.encode(b'f') == 'Zg==' && base64.encode(b'fo') == 'Zm8=' && base64.encode(b'foo') == 'Zm9v'",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "string(base64.decode('SGVsbG8gQ0VM')) == 'Hello CEL'",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/chrono: RFC 3339 timestamps, leap year, timezones, and getters" {
  spec_ok(
    "timestamp('2024-02-29T23:30:00Z').getFullYear() == 2024",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('2024-02-29T23:30:00Z').getMonth() == 1",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('2024-02-29T23:30:00Z').getDate() == 29",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('2024-02-29T23:30:00Z').getDayOfMonth() == 28",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('2024-02-29T23:30:00Z').getDayOfYear() == 59",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('2024-02-29T23:30:00Z').getDayOfWeek() == 4",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('2024-02-29T23:30:00Z').getHours('+02:00') == 1",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('2024-02-29T23:30:00Z').getDate('+02:00') == 1",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('2026-12-07T14:30:45.678Z').getMilliseconds() == 678",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/chrono: timestamp & duration arithmetic" {
  spec_ok(
    "(timestamp('2026-12-07T10:00:00Z') + duration('2h30m')) == timestamp('2026-12-07T12:30:00Z')",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "(duration('2h30m') + timestamp('2026-12-07T10:00:00Z')) == timestamp('2026-12-07T12:30:00Z')",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "(timestamp('2026-12-07T12:30:00Z') - timestamp('2026-12-07T10:00:00Z')) == duration('9000s')",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "duration('1h30m15s500ms').getHours() == 1 && duration('1h30m15s500ms').getMinutes() == 90",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "duration('1h30m15s500ms').getSeconds() == 5415 && duration('1h30m15s500ms').getMilliseconds() == 5415500",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/regex: RE2 anchors, classes, quantifiers, word boundaries, flags" {
  spec_ok("'foo bar baz'.matches(r'\\bbar\\b')", @moon_cel.val_bool(true))
  spec_ok("'foobar'.matches(r'\\bbar\\b')", @moon_cel.val_bool(false))
  spec_ok("'abc123'.matches(r'^[a-z]{3}[0-9]{2,4}$')", @moon_cel.val_bool(true))
  spec_ok(
    "'a\\nb'.matches('(?s)a.b') && !'a\\nb'.matches('a.b')",
    @moon_cel.val_bool(true),
  )
  spec_ok("'line1\\nline2'.matches('(?m)^line2$')", @moon_cel.val_bool(true))
  spec_ok("matches('HELLO-42', '(?i)^hello-[0-9]+$')", @moon_cel.val_bool(true))
}

// === 9. Partial Evaluation Residual Re-Evaluation Equivalence ===

///|
fn assert_residual_equivalent(
  policy : String,
  partial_ctx : String,
  unknowns : Array[String],
  full_ctx : String,
) -> Unit raise {
  let prog = @moon_cel.compile(policy).unwrap()
  let part_rep = prog.eval_json_partial(partial_ctx, unknowns).unwrap()
  let direct_val = prog.eval_json(full_ctx).unwrap().value
  match part_rep.residual {
    Some(res_ast) => {
      let res_prog = @moon_cel.compile(res_ast.pretty()).unwrap()
      let res_val = res_prog.eval_json(full_ctx).unwrap().value
      assert_eq(res_val, direct_val)
    }
    None => assert_eq(part_rep.value, direct_val)
  }
}

///|
test "spec/partial_eval: residual equivalence on prod/mfa allow and deny paths" {
  let policy = "env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && device.trusted && user.mfa_verified))"
  let partial = "{\"env\":\"prod\",\"user\":{\"role\":\"sre\",\"clearance\":4},\"device\":{}}"
  assert_residual_equivalent(
    policy,
    partial,
    ["device.trusted", "user.mfa_verified"],
    "{\"env\":\"prod\",\"user\":{\"role\":\"sre\",\"clearance\":4,\"mfa_verified\":true},\"device\":{\"trusted\":true}}",
  )
  assert_residual_equivalent(
    policy,
    partial,
    ["device.trusted", "user.mfa_verified"],
    "{\"env\":\"prod\",\"user\":{\"role\":\"sre\",\"clearance\":4,\"mfa_verified\":false},\"device\":{\"trusted\":true}}",
  )
}

///|
test "spec/partial_eval: residual equivalence with ternary and arithmetic simplification" {
  let policy = "(tier >= 2 ? (cost <= 10.0 || approved) : false) && env == 'prod'"
  let partial = "{\"tier\":3,\"cost\":25.0,\"env\":\"prod\"}"
  assert_residual_equivalent(
    policy,
    partial,
    ["approved"],
    "{\"tier\":3,\"cost\":25.0,\"env\":\"prod\",\"approved\":true}",
  )
  assert_residual_equivalent(
    policy,
    partial,
    ["approved"],
    "{\"tier\":3,\"cost\":25.0,\"env\":\"prod\",\"approved\":false}",
  )
}

///|
test "spec/partial_eval: residual equivalence with negation and unknown prefix" {
  let policy = "env == 'prod' && !user.suspended && user.quota > 0"
  let partial = "{\"env\":\"prod\",\"user\":{\"quota\":10}}"
  assert_residual_equivalent(
    policy,
    partial,
    ["user.suspended"],
    "{\"env\":\"prod\",\"user\":{\"quota\":10,\"suspended\":false}}",
  )
  assert_residual_equivalent(
    policy,
    partial,
    ["user.suspended"],
    "{\"env\":\"prod\",\"user\":{\"quota\":10,\"suspended\":true}}",
  )
}

///|
test "spec/partial_eval: concrete short-circuit eliminates Unknown without residual" {
  let prog = @moon_cel.compile("env == 'prod' && (role == 'admin' || mfa_ok)").unwrap()
  let rep = prog
    .eval_json_partial("{\"env\":\"prod\",\"role\":\"admin\"}", ["mfa_ok"])
    .unwrap()
  assert_eq(rep.value, @moon_cel.val_bool(true))
  assert_true(rep.residual is None)
}

// === 10. Static Checker & Optimizer Soundness ===

///|
test "spec/checker: rejects mismatched equality, invalid conversions, undeclared vars" {
  let strict = @moon_cel.type_env().with_var("n", @moon_cel.t_int())
  assert_true(
    @moon_cel.compile("n == 'abc'", env=strict) is Err(@moon_cel.TypeErrors(_)),
  )
  assert_true(
    @moon_cel.compile("bool(n)", env=strict) is Err(@moon_cel.TypeErrors(_)),
  )
  assert_true(
    @moon_cel.compile("bytes(n)", env=strict) is Err(@moon_cel.TypeErrors(_)),
  )
  assert_true(
    @moon_cel.compile("missing_var + 1", env=strict)
    is Err(@moon_cel.TypeErrors(_)),
  )
}

///|
test "spec/checker: rejects unregistered object schema and bad map key selection" {
  let strict = @moon_cel.type_env()
    .with_var("ghost", @moon_cel.t_object("Unregistered"))
    .with_var("imap", @moon_cel.t_map(@moon_cel.t_int(), @moon_cel.t_string()))
  assert_true(
    @moon_cel.compile("ghost.foo", env=strict) is Err(@moon_cel.TypeErrors(_)),
  )
  assert_true(
    @moon_cel.compile("imap.foo", env=strict) is Err(@moon_cel.TypeErrors(_)),
  )
}

///|
test "spec/checker: cel.bind preserves inferred type and zero loop depth" {
  let p = @moon_cel.compile("cel.bind(xs, [1, 2, 3].filter(x, x > 1), xs)").unwrap()
  assert_eq(p.result_type(), @moon_cel.t_list(@moon_cel.t_int()))
  assert_eq(p.cost_estimate().max_comprehension_depth, 1)
  let p_bind_only = @moon_cel.compile("cel.bind(x, 1 + 2, x * 3)").unwrap()
  assert_eq(p_bind_only.result_type(), @moon_cel.t_int())
  assert_eq(p_bind_only.cost_estimate().max_comprehension_depth, 0)
}

///|
test "spec/checker: compile-time cost budget rejects quadratic comprehensions" {
  let env = @moon_cel.type_env().with_var(
    "xs",
    @moon_cel.t_list(@moon_cel.t_int()),
  )
  let res = @moon_cel.compile("xs.all(a, xs.exists(b, a == b))", env~, options={
    optimize: true,
    max_static_cost: Some(2000L),
    max_parse_depth: 64,
  })
  assert_true(res is Err(@moon_cel.CostBudgetExceeded(_, _)))
}

// === 11. Additional cel-spec Edge Cases (structs, negative indexing, empty ops, nested macros) ===

///|
test "spec/edge: struct literal field selection and has()" {
  spec_ok("Point{x: 3, y: 4}.x + Point{x: 3, y: 4}.y", @moon_cel.val_int(7L))
  spec_ok("has(Point{x: 1}.x) && !has(Point{x: 1}.z)", @moon_cel.val_bool(true))
}

///|
test "spec/edge: string concatenation, empty checks, and charAt end-of-string" {
  spec_ok("'' + 'abc' + '' == 'abc'", @moon_cel.val_bool(true))
  spec_ok("'abc'.charAt(3) == ''", @moon_cel.val_bool(true))
  spec_ok(
    "'abc'.indexOf('') == 0 && 'abc'.lastIndexOf('') == 3",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "'abc'.substring(0, 0) == '' && 'abc'.substring(3, 3) == ''",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/edge: string indexOf / lastIndexOf with explicit offset" {
  spec_ok("'ababa'.indexOf('ab', 1)", @moon_cel.val_int(2L))
  spec_ok("'ababa'.lastIndexOf('ab', 2)", @moon_cel.val_int(2L))
  spec_ok("'ababa'.lastIndexOf('ab', 1)", @moon_cel.val_int(0L))
  spec_ok("'ababa'.indexOf('zz')", @moon_cel.val_int(-1L))
}

///|
test "spec/edge: string replace with limit 0, negative limit, and empty needle" {
  spec_ok("'aaa'.replace('a', 'b', 0)", @moon_cel.val_string("aaa"))
  spec_ok("'aaa'.replace('a', 'b', -1)", @moon_cel.val_string("bbb"))
  spec_ok("'ab'.replace('', '-')", @moon_cel.val_string("-a-b-"))
  spec_ok("'ab'.replace('', '-', 2)", @moon_cel.val_string("-a-b"))
}

///|
test "spec/edge: list.join default empty separator and single element" {
  spec_ok("['a', 'b', 'c'].join()", @moon_cel.val_string("abc"))
  spec_ok("['only'].join(',')", @moon_cel.val_string("only"))
  spec_ok("[].join(',')", @moon_cel.val_string(""))
}

///|
test "spec/edge: nested comprehensions and map-filter pipelines" {
  spec_ok(
    "[[1, 2], [3, 4]].all(xs, xs.exists(x, x % 2 == 0))",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "[[1, 3], [2, 4]].all(xs, xs.exists(x, x % 2 == 0))",
    @moon_cel.val_bool(false),
  )
  spec_ok("[1, 2, 3].map(x, [x, x * 10]).size()", @moon_cel.val_int(3L))
}

///|
test "spec/edge: uint bitwise math and shift >= 64 returns zero" {
  spec_ok(
    "math.bitAnd(15u, 6u) == 6u && math.bitOr(8u, 1u) == 9u",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "math.bitShiftLeft(1u, 64) == 0u && math.bitShiftRight(99u, 64) == 0u",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "math.bitShiftLeft(1, 64) == 0 && math.bitShiftRight(-1, 64) == 0",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/edge: negative shift amount returns InvalidArgument error" {
  assert_true(
    @moon_cel.eval_expr("math.bitShiftLeft(1, -1)")
    is Err(@moon_cel.Runtime(@runtime.InvalidArgument(_))),
  )
  assert_true(
    @moon_cel.eval_expr("math.bitShiftRight(1, -1)")
    is Err(@moon_cel.Runtime(@runtime.InvalidArgument(_))),
  )
}

///|
test "spec/edge: duration negative formatting, subtraction, and zero" {
  spec_ok("duration('0') == duration('0s')", @moon_cel.val_bool(true))
  spec_ok(
    "duration('1m') - duration('90s') == duration('-30s')",
    @moon_cel.val_bool(true),
  )
  spec_ok("string(duration('-1500ms')) == '-1.5s'", @moon_cel.val_bool(true))
}

///|
test "spec/edge: timestamp unix epoch and negative pre-1970 dates" {
  spec_ok(
    "timestamp(0) == timestamp('1970-01-01T00:00:00Z')",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('1969-12-31T23:59:59Z') < timestamp(0)",
    @moon_cel.val_bool(true),
  )
  spec_ok(
    "timestamp('1969-12-31T23:59:59Z').getFullYear() == 1969",
    @moon_cel.val_bool(true),
  )
}

///|
test "spec/edge: invalid string/bytes conversions and bad bool strings" {
  assert_true(
    @moon_cel.eval_expr("int('not_a_num')")
    is Err(@moon_cel.Runtime(@runtime.InvalidArgument(_))),
  )
  assert_true(
    @moon_cel.eval_expr("uint('-5')")
    is Err(@moon_cel.Runtime(@runtime.InvalidArgument(_))),
  )
  assert_true(
    @moon_cel.eval_expr("bool('maybe')")
    is Err(@moon_cel.Runtime(@runtime.InvalidArgument(_))),
  )
  assert_true(
    @moon_cel.eval_expr("double('xyz')")
    is Err(@moon_cel.Runtime(@runtime.InvalidArgument(_))),
  )
}

///|
test "spec/edge: optional chaining over unknown path emits residual" {
  let prog = @moon_cel.compile("env == 'prod' && cfg.?retries.orValue(3) >= 2").unwrap()
  let rep = prog.eval_json_partial("{\"env\":\"prod\"}", ["cfg"]).unwrap()
  assert_true(rep.residual is Some(_))
  let res_prog = @moon_cel.compile(rep.residual.unwrap().pretty()).unwrap()
  assert_eq(
    res_prog.eval_json("{\"cfg\": {\"retries\": 5}}").unwrap().value,
    @moon_cel.val_bool(true),
  )
  assert_eq(
    res_prog.eval_json("{\"cfg\": {}}").unwrap().value,
    @moon_cel.val_bool(true),
  )
  assert_eq(
    res_prog.eval_json("{\"cfg\": {\"retries\": 1}}").unwrap().value,
    @moon_cel.val_bool(false),
  )
}

///|
test "spec/edge: RuntimeError and CelError display() produce non-empty diagnostics" {
  match @moon_cel.eval_expr("1 / 0") {
    Err(e) => assert_true(e.display().contains("division by zero"))
    Ok(_) => fail("expected division by zero")
  }
  match @moon_cel.eval_expr("1 + 'a'") {
    Err(e) => assert_true(e.display().contains("TYPE_NO_OVERLOAD"))
    Ok(_) => fail("expected type error")
  }
}
