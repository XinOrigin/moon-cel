///|
fn eval_fmt_src(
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
test "format.mbt exact IEEE-754 BigUint round-half-to-even for %f and %e" {
  let act = @runtime.Activation::new()
  // High-precision %f rounding (> 12 digits, no FP truncation fallback)
  assert_eq(
    eval_fmt_src("'%.13f'.format([2.0 / 3.0])", act),
    Ok(@runtime.Value::String("0.6666666666667")),
  )
  // Full carry propagation from fractional digits into integer part
  assert_eq(
    eval_fmt_src("'%.13f'.format([0.99999999999999])", act),
    Ok(@runtime.Value::String("1.0000000000000")),
  )
  assert_eq(
    eval_fmt_src("'%.13f'.format([9.99999999999999])", act),
    Ok(@runtime.Value::String("10.0000000000000")),
  )
  // Scaled >= 2^52 rounding and exact half-to-even ties
  assert_eq(
    eval_fmt_src("'%.6f'.format([5000000000.1234569])", act),
    Ok(@runtime.Value::String("5000000000.123457")),
  )
  assert_eq(
    eval_fmt_src("'%.1f'.format([500000000000000.25])", act),
    Ok(@runtime.Value::String("500000000000000.2")),
  )
  assert_eq(
    eval_fmt_src("'%.1f'.format([500000000000000.75])", act),
    Ok(@runtime.Value::String("500000000000000.8")),
  )
  assert_eq(
    eval_fmt_src("'%.0f'.format([4503599627370495.5])", act),
    Ok(@runtime.Value::String("4503599627370496")),
  )
  // High-precision %e (> 15 digits, exact binary64 decimal expansion)
  assert_eq(
    eval_fmt_src("'%.16e'.format([1.2345678901234567])", act),
    Ok(@runtime.Value::String("1.2345678901234567e+00")),
  )
  assert_eq(
    eval_fmt_src("'%.17e'.format([1.2345678901234567])", act),
    Ok(@runtime.Value::String("1.23456789012345669e+00")),
  )
  // Exponent carry and exact half-to-even ties in %e
  assert_eq(
    eval_fmt_src("'%.2e'.format([9.999])", act),
    Ok(@runtime.Value::String("1.00e+01")),
  )
  assert_eq(
    eval_fmt_src("'%.0e'.format([1.5])", act),
    Ok(@runtime.Value::String("2e+00")),
  )
  assert_eq(
    eval_fmt_src("'%.0e'.format([2.5])", act),
    Ok(@runtime.Value::String("2e+00")),
  )
  assert_eq(
    eval_fmt_src("'%.0e'.format([9.5])", act),
    Ok(@runtime.Value::String("1e+01")),
  )
  // Tiny negative zero-rounding preserves negative sign in O(1) fast path
  assert_eq(
    eval_fmt_src("'%.2f'.format([-1e-300])", act),
    Ok(@runtime.Value::String("-0.00")),
  )
  assert_eq(
    eval_fmt_src("'%.0f'.format([-1e-300])", act),
    Ok(@runtime.Value::String("-0")),
  )
  // 53-bit fraction near 1.0 (1.0 - 2^-53) carry and exact digits
  let one_minus_eps = 1.0 - 1.0 / 9007199254740992.0
  assert_eq(
    @runtime.eval_string_format("%.15f", [@runtime.Value::Double(one_minus_eps)]),
    Ok(@runtime.Value::String("1.000000000000000")),
  )
  assert_eq(
    @runtime.eval_string_format("%.16f", [@runtime.Value::Double(one_minus_eps)]),
    Ok(@runtime.Value::String("0.9999999999999999")),
  )
  assert_eq(
    @runtime.eval_string_format("%.14e", [@runtime.Value::Double(one_minus_eps)]),
    Ok(@runtime.Value::String("1.00000000000000e+00")),
  )
  assert_eq(
    @runtime.eval_string_format("%.15e", [@runtime.Value::Double(one_minus_eps)]),
    Ok(@runtime.Value::String("9.999999999999999e-01")),
  )
  // Exact 0.1 binary64 expansion, subnormal, DBL_MAX, max prec clamp, and specials
  assert_eq(
    @runtime.eval_string_format("%.20f", [@runtime.Value::Double(0.1)]),
    Ok(@runtime.Value::String("0.10000000000000000555")),
  )
  assert_eq(
    @runtime.eval_string_format("%.16e", [
      @runtime.Value::Double(1.7976931348623157e+308),
    ]),
    Ok(@runtime.Value::String("1.7976931348623157e+308")),
  )
  assert_eq(
    @runtime.eval_string_format("%.0e", [@runtime.Value::Double(5.0e-324)]),
    Ok(@runtime.Value::String("5e-324")),
  )
  assert_eq(
    @runtime.eval_string_format("%.100f", [@runtime.Value::Double(0.5)]),
    Ok(@runtime.Value::String("0.5" + "0".repeat(99))),
  )
  assert_eq(
    eval_fmt_src("'%.16e'.format([5e-324])", act),
    Ok(@runtime.Value::String("4.9406564584124654e-324")),
  )
  assert_eq(
    eval_fmt_src("'%.100f'.format([5e-324])", act),
    Ok(@runtime.Value::String("0." + "0".repeat(100))),
  )
  assert_eq(
    eval_fmt_src("'%.6e'.format([1.7976931348623157e308])", act),
    Ok(@runtime.Value::String("1.797693e+308")),
  )
  assert_eq(
    eval_fmt_src("'%.2f'.format([-0.0])", act),
    Ok(@runtime.Value::String("-0.00")),
  )
  assert_eq(
    eval_fmt_src("'%.2e'.format([-0.0])", act),
    Ok(@runtime.Value::String("-0.00e+00")),
  )
  assert_eq(
    eval_fmt_src("'%.2f'.format([0.0 / 0.0])", act),
    Ok(@runtime.Value::String("NaN")),
  )
  assert_eq(
    eval_fmt_src("'%.2e'.format([1.0 / 0.0])", act),
    Ok(@runtime.Value::String("Infinity")),
  )
  assert_eq(
    eval_fmt_src("'%.2e'.format([-1.0 / 0.0])", act),
    Ok(@runtime.Value::String("-Infinity")),
  )
}
