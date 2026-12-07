///|
fn round_half_to_even(x : Double) -> Double {
  let fl = @double.floor(x)
  let diff = x - fl
  if diff < 0.5 {
    fl
  } else if diff > 0.5 {
    fl + 1.0
  } else if fl % 2.0 == 0.0 {
    fl
  } else {
    fl + 1.0
  }
}

///|
fn pow10_double(n : Int32) -> Double {
  let mut p = 1.0
  let mut k = if n < 0 { -n } else { n }
  let mut base = 10.0
  while k > 0 {
    if (k & 1) == 1 {
      p = p * base
    }
    base = base * base
    k = k >> 1
  }
  if n < 0 {
    1.0 / p
  } else {
    p
  }
}

///|
fn u64_to_radix(val : UInt64, base : UInt64, upper : Bool) -> String {
  if val == 0UL {
    return "0"
  }
  let digits = if upper { "0123456789ABCDEF" } else { "0123456789abcdef" }
  let rev : Array[Char] = []
  let mut n = val
  while n > 0UL {
    let rem = (n % base).to_int()
    rev.push(digits[rem].to_int().to_char().unwrap())
    n = n / base
  }
  let sb = StringBuilder()
  let mut i = rev.length() - 1
  while i >= 0 {
    sb.write_char(rev[i])
    i = i - 1
  }
  sb.to_string()
}

///|
fn i64_to_radix(val : Int64, base : UInt64, upper : Bool) -> String {
  if val < 0L {
    let mag = if val == -9223372036854775808L {
      9223372036854775808UL
    } else {
      (-val).reinterpret_as_uint64()
    }
    "-" + u64_to_radix(mag, base, upper)
  } else {
    u64_to_radix(val.reinterpret_as_uint64(), base, upper)
  }
}

///|
fn bytes_to_hex(data : BytesView, upper : Bool) -> String {
  let digits = if upper { "0123456789ABCDEF" } else { "0123456789abcdef" }
  let sb = StringBuilder()
  for i in 0..<data.length() {
    let v = data[i].to_int()
    sb.write_char(digits[(v >> 4) & 0x0f].to_int().to_char().unwrap())
    sb.write_char(digits[v & 0x0f].to_int().to_char().unwrap())
  }
  sb.to_string()
}

///|
fn format_special_double(d : Double) -> String? {
  if d != d {
    Some("NaN")
  } else if d == @double.infinity {
    Some("Infinity")
  } else if d == @double.neg_infinity {
    Some("-Infinity")
  } else {
    None
  }
}

///|
fn is_neg_double(d : Double) -> Bool {
  d < 0.0 || (d == 0.0 && 1.0 / d == @double.neg_infinity)
}

///|
/// Formats a finite non-negative `Double >= 2^63` as an exact decimal integer string
/// without scientific notation or `Int64` saturation.
fn format_large_int_double(abs_d : Double) -> String {
  let mut m = abs_d
  let mut shift = 0
  while m >= 9007199254740992.0 {
    m = m / 2.0
    shift = shift + 1
  }
  let sig = m.to_int64()
  let base = 1_000_000_000L
  let limbs : Array[Int64] = []
  if sig == 0L {
    limbs.push(0L)
  } else {
    let mut tmp = sig
    while tmp > 0L {
      limbs.push(tmp % base)
      tmp = tmp / base
    }
  }
  while shift > 0 {
    let step = if shift > 30 { 30 } else { shift }
    let mul = 1L << step
    let mut carry = 0L
    for i in 0..<limbs.length() {
      let cur = limbs[i] * mul + carry
      limbs[i] = cur % base
      carry = cur / base
    }
    while carry > 0L {
      limbs.push(carry % base)
      carry = carry / base
    }
    shift = shift - step
  }
  let sb = StringBuilder()
  let top = limbs.length() - 1
  sb.write_string(limbs[top].to_string())
  let mut i = top - 1
  while i >= 0 {
    let s = limbs[i].to_string()
    if s.length() < 9 {
      sb.write_string("0".repeat(9 - s.length()))
    }
    sb.write_string(s)
    i = i - 1
  }
  sb.to_string()
}

///|
fn format_fixed_double(d : Double, prec : Int32) -> String {
  match format_special_double(d) {
    Some(s) => return s
    None => ()
  }
  let neg = is_neg_double(d)
  let abs_d = if d < 0.0 { -d } else { d }
  let sign = if neg { "-" } else { "" }
  let p = if prec < 0 { 0 } else if prec > 100 { 100 } else { prec }
  if abs_d == 0.0 {
    return if p == 0 { sign + "0" } else { sign + "0." + "0".repeat(p) }
  }
  if abs_d >= 9223372036854775808.0 {
    let int_str = format_large_int_double(abs_d)
    return if p == 0 {
      sign + int_str
    } else {
      sign + int_str + "." + "0".repeat(p)
    }
  }
  let scale = pow10_double(p)
  let scaled = abs_d * scale
  if p <= 12 && scaled < 4503599627370496.0 {
    let rounded = round_half_to_even(scaled)
    let int_val = rounded.to_int64()
    let raw = int_val.to_string()
    if p == 0 {
      return sign + raw
    }
    let padded = if raw.length() <= p {
      "0".repeat(p + 1 - raw.length()) + raw
    } else {
      raw
    }
    let split_at = padded.length() - p
    return sign +
      padded[0:split_at].to_owned() +
      "." +
      padded[split_at:padded.length()].to_owned()
  }
  // Fallback for large magnitudes (< 2^63) or high precisions
  if p == 0 {
    return sign + round_half_to_even(abs_d).to_int64().to_string()
  }
  let int_part = @double.floor(abs_d)
  let frac_part = abs_d - int_part
  let int_str = int_part.to_int64().to_string()
  let sb = StringBuilder()
  sb.write_string(sign)
  sb.write_string(int_str)
  sb.write_char('.')
  let mut rem = frac_part
  for _ in 0..<p {
    rem = rem * 10.0
    let dig = @double.floor(rem).to_int()
    let clamped = if dig < 0 { 0 } else if dig > 9 { 9 } else { dig }
    sb.write_char((48 + clamped).to_char().unwrap())
    rem = rem - clamped.to_double()
  }
  sb.to_string()
}

///|
fn format_scientific_double(d : Double, prec : Int32) -> String {
  match format_special_double(d) {
    Some(s) => return s
    None => ()
  }
  let neg = is_neg_double(d)
  let abs_d = if d < 0.0 { -d } else { d }
  let sign = if neg { "-" } else { "" }
  let p = if prec < 0 { 0 } else if prec > 100 { 100 } else { prec }
  if abs_d == 0.0 {
    let mant = if p == 0 { "0" } else { "0." + "0".repeat(p) }
    return sign + mant + "e+00"
  }
  // Find base-10 exponent cleanly
  let mut exp = 0
  let mut probe = abs_d
  while probe >= 10.0 {
    probe = probe / 10.0
    exp = exp + 1
  }
  while probe < 1.0 {
    probe = probe * 10.0
    exp = exp - 1
  }
  let mut mant = if exp > 300 {
    abs_d / pow10_double(150) / pow10_double(exp - 150)
  } else if exp >= 0 {
    abs_d / pow10_double(exp)
  } else if exp < -300 {
    abs_d * pow10_double(150) * pow10_double(-exp - 150)
  } else {
    abs_d * pow10_double(-exp)
  }
  while mant >= 10.0 {
    mant = mant / 10.0
    exp = exp + 1
  }
  while mant > 0.0 && mant < 1.0 {
    mant = mant * 10.0
    exp = exp - 1
  }
  let use_p = if p > 15 { 15 } else { p }
  let scale = pow10_double(use_p)
  let mut rounded = round_half_to_even(mant * scale).to_int64()
  let carry_bound = pow10_double(use_p + 1).to_int64()
  if rounded >= carry_bound {
    rounded = rounded / 10L
    exp = exp + 1
  }
  let digits = rounded.to_string()
  let padded = if digits.length() < use_p + 1 {
    "0".repeat(use_p + 1 - digits.length()) + digits
  } else {
    digits
  }
  let lead = padded[0:1].to_owned()
  let frac = if p == 0 {
    ""
  } else {
    let base_frac = padded[1:padded.length()].to_owned()
    if p > use_p {
      "." + base_frac + "0".repeat(p - use_p)
    } else {
      "." + base_frac
    }
  }
  let exp_sign = if exp >= 0 { "+" } else { "-" }
  let abs_exp = if exp < 0 { -exp } else { exp }
  let exp_str = if abs_exp < 10 {
    "0" + abs_exp.to_string()
  } else {
    abs_exp.to_string()
  }
  sign + lead + frac + "e" + exp_sign + exp_str
}

///|
fn format_consume_budget(
  rem : Ref[Int32],
  n : Int32,
) -> Result[Unit, RuntimeError] {
  if n > rem.val {
    rem.val = 0
    Err(CostLimitExceeded("string format() output exceeds 1 MiB safety cap"))
  } else {
    rem.val = rem.val - n
    Ok(())
  }
}

///|
fn format_value_as_string_inner(
  v : Value,
  rem : Ref[Int32],
  depth : Int32,
  state : EvalState?,
) -> Result[String, RuntimeError] {
  if depth > 64 {
    return Err(
      DepthLimitExceeded(
        "string format() container nesting exceeded depth limit",
      ),
    )
  }
  match v {
    Null => Ok("null")
    Bool(true) => Ok("true")
    Bool(false) => Ok("false")
    Int(i) => Ok(i.to_string())
    Uint(u) => Ok(u.to_string())
    Double(d) =>
      match format_special_double(d) {
        Some(s) => Ok(s)
        None => Ok(d.to_string())
      }
    String(s) => Ok(s)
    Bytes(b) => {
      let decoded = @utf8.decode(b[:]) catch {
        _ => return Err(InvalidArgument("bytes are not valid UTF-8"))
      }
      Ok(decoded)
    }
    Timestamp(ts) => Ok(ts.format())
    Duration(d) => Ok(d.format())
    Type(t) =>
      match t {
        @ast.CelType::List(_) => Ok("list")
        @ast.CelType::Map(_, _) => Ok("map")
        @ast.CelType::Optional(_) => Ok("optional_type")
        _ => Ok(t.display())
      }
    List(xs) => {
      let sb = StringBuilder()
      sb.write_char('[')
      match format_consume_budget(rem, 2) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      for i in 0..<xs.length() {
        match state {
          Some(st) =>
            match st.charge(1L) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          None => ()
        }
        if i > 0 {
          match format_consume_budget(rem, 2) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          sb.write_string(", ")
        }
        let s = match
          format_value_as_string_inner(xs[i], rem, depth + 1, state) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
        match xs[i] {
          List(_) | Map(_) => ()
          _ =>
            match format_consume_budget(rem, s.length()) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
        }
        sb.write_string(s)
      }
      sb.write_char(']')
      Ok(sb.to_string())
    }
    Map(entries) => {
      match format_consume_budget(rem, 2) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      let pairs : Array[(String, String)] = []
      for p in entries {
        match state {
          Some(st) =>
            match st.charge(1L) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          None => ()
        }
        let ks = match
          format_value_as_string_inner(p.0.to_value(), rem, depth + 1, state) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
        let vs = match
          format_value_as_string_inner(p.1, rem, depth + 1, state) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
        let extra_len = ks.length() +
          4 +
          (match p.1 {
            List(_) | Map(_) => 0
            _ => vs.length()
          })
        match format_consume_budget(rem, extra_len) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        pairs.push((ks, vs))
      }
      pairs.sort_by(fn(a, b) { a.0.lexical_compare(b.0) })
      let parts = pairs.map(fn(p) { p.0 + ": " + p.1 })
      Ok("{" + parts.join(", ") + "}")
    }
    Object(name, _) =>
      Err(
        InvalidArgument(
          "error during formatting: string clause can only be used on strings, bools, bytes, ints, doubles, maps, lists, types, durations, and timestamps, was given \{name}",
        ),
      )
    Optional(_) =>
      Err(
        InvalidArgument(
          "error during formatting: optional cannot be formatted with %s",
        ),
      )
    Unknown(_) => Err(InvalidArgument("error during formatting: unknown value"))
  }
}

///|
fn eval_string_format_inner(
  fmt : String,
  args : Array[Value],
  state : EvalState?,
) -> Result[Value, RuntimeError] {
  match state {
    Some(st) => {
      let base_cost = (fmt.length() / 4 + 1).to_int64()
      match st.charge(base_cost) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
    None => ()
  }
  let cs = string_to_chars(fmt)
  let len = cs.length()
  let sb = StringBuilder()
  let rem : Ref[Int32] = Ref(1_048_576)
  let mut i = 0
  let mut arg_idx = 0
  while i < len {
    if cs[i] != '%' {
      match format_consume_budget(rem, 1) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      sb.write_char(cs[i])
      i = i + 1
      continue
    }
    i = i + 1
    if i >= len {
      return Err(
        InvalidArgument("could not parse formatting clause: trailing '%'"),
      )
    }
    if cs[i] == '%' {
      match format_consume_budget(rem, 1) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      sb.write_char('%')
      i = i + 1
      continue
    }
    let mut has_prec = false
    let mut prec = 6
    if cs[i] == '.' {
      has_prec = true
      i = i + 1
      let p_start = i
      let mut p_val = 0
      while i < len {
        let code = cs[i].to_int()
        if code < 48 || code > 57 {
          break
        }
        if p_val < 1000 {
          p_val = p_val * 10 + (code - 48)
        }
        i = i + 1
      }
      if i == p_start || i >= len {
        return Err(
          InvalidArgument(
            "could not parse formatting clause: invalid precision specifier",
          ),
        )
      }
      prec = p_val
    }
    let spec = cs[i]
    i = i + 1
    if spec != 's' &&
      spec != 'd' &&
      spec != 'f' &&
      spec != 'e' &&
      spec != 'b' &&
      spec != 'o' &&
      spec != 'x' &&
      spec != 'X' {
      return Err(
        InvalidArgument(
          "could not parse formatting clause: unrecognized formatting clause \"\{spec.to_string()}\"",
        ),
      )
    }
    if has_prec && spec != 'f' && spec != 'e' {
      return Err(
        InvalidArgument(
          "could not parse formatting clause: precision not supported for %\{spec.to_string()}",
        ),
      )
    }
    if arg_idx >= args.length() {
      return Err(InvalidArgument("index \{arg_idx} out of range"))
    }
    let arg = args[arg_idx]
    arg_idx = arg_idx + 1
    let mut container_accounted = false
    let piece = match spec {
      's' => {
        match arg {
          List(_) | Map(_) => container_accounted = true
          _ => ()
        }
        match format_value_as_string_inner(arg, rem, 0, state) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
      }
      'd' =>
        match arg {
          Int(n) => n.to_string()
          Uint(u) => u.to_string()
          Double(d) =>
            match format_special_double(d) {
              Some(s) => s
              None =>
                return Err(
                  InvalidArgument(
                    "error during formatting: decimal clause can only be used on integers, was given double",
                  ),
                )
            }
          other =>
            return Err(
              InvalidArgument(
                "error during formatting: decimal clause can only be used on integers, was given \{other.cel_type().display()}",
              ),
            )
        }
      'f' =>
        match arg {
          Double(d) => format_fixed_double(d, prec)
          Int(n) => format_fixed_double(n.to_double(), prec)
          Uint(u) => format_fixed_double(u.to_double(), prec)
          other =>
            return Err(
              InvalidArgument(
                "error during formatting: fixed-point clause can only be used on doubles, was given \{other.cel_type().display()}",
              ),
            )
        }
      'e' =>
        match arg {
          Double(d) => format_scientific_double(d, prec)
          Int(n) => format_scientific_double(n.to_double(), prec)
          Uint(u) => format_scientific_double(u.to_double(), prec)
          other =>
            return Err(
              InvalidArgument(
                "error during formatting: scientific clause can only be used on doubles, was given \{other.cel_type().display()}",
              ),
            )
        }
      'b' =>
        match arg {
          Int(n) => i64_to_radix(n, 2UL, false)
          Uint(u) => u64_to_radix(u, 2UL, false)
          Bool(true) => "1"
          Bool(false) => "0"
          other =>
            return Err(
              InvalidArgument(
                "error during formatting: only integers and bools can be formatted as binary, was given \{other.cel_type().display()}",
              ),
            )
        }
      'o' =>
        match arg {
          Int(n) => i64_to_radix(n, 8UL, false)
          Uint(u) => u64_to_radix(u, 8UL, false)
          other =>
            return Err(
              InvalidArgument(
                "error during formatting: octal clause can only be used on integers, was given \{other.cel_type().display()}",
              ),
            )
        }
      'x' | 'X' => {
        let upper = spec == 'X'
        match arg {
          Int(n) => i64_to_radix(n, 16UL, upper)
          Uint(u) => u64_to_radix(u, 16UL, upper)
          Bytes(b) => {
            if b.length() * 2 > rem.val {
              return Err(
                CostLimitExceeded(
                  "string format() output exceeds 1 MiB safety cap",
                ),
              )
            }
            bytes_to_hex(b[:], upper)
          }
          String(s) => {
            let encoded = @utf8.encode(s)
            if encoded.length() * 2 > rem.val {
              return Err(
                CostLimitExceeded(
                  "string format() output exceeds 1 MiB safety cap",
                ),
              )
            }
            bytes_to_hex(encoded[:], upper)
          }
          other =>
            return Err(
              InvalidArgument(
                "error during formatting: only integers, byte buffers, and strings can be formatted as hex, was given \{other.cel_type().display()}",
              ),
            )
        }
      }
      _ => ""
    }
    if !container_accounted {
      match format_consume_budget(rem, piece.length()) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
    match state {
      Some(st) => {
        let extra = (piece.length() / 10 + 1).to_int64()
        match st.charge(extra) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      None => ()
    }
    sb.write_string(piece)
  }
  if arg_idx != args.length() {
    return Err(
      InvalidArgument(
        "too many arguments supplied to string.format(): expected \{arg_idx}, got \{args.length()}",
      ),
    )
  }
  Ok(Value::String(sb.to_string()))
}

///|
/// Implements CEL `strings` extension `string.format(list)` per `cel-spec v0.26.0`.
pub fn eval_string_format(
  fmt : String,
  args : Array[Value],
) -> Result[Value, RuntimeError] {
  eval_string_format_inner(fmt, args, None)
}
