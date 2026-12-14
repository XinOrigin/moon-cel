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
/// Decomposes a finite positive `Double` into canonical `(sig, exp2)` with odd
/// `sig > 0` such that `abs_d == sig * 2^exp2` exactly across all targets
/// (including subnormals and `DBL_MAX`).
fn decompose_pos_double(abs_d : Double) -> (Int64, Int32) {
  let p2_52 = 4503599627370496.0 // 2^52
  let p2_53 = 9007199254740992.0 // 2^53
  let p2_64 = 18446744073709551616.0 // 2^64
  let p2_256 = p2_64 * p2_64 * p2_64 * p2_64 // 2^256
  let inv_p2_64 = 1.0 / p2_64 // 2^-64
  let inv_p2_256 = 1.0 / p2_256 // 2^-256
  let mut m = abs_d
  let mut exp2 = 0
  while m >= p2_256 {
    m = m * inv_p2_256
    exp2 = exp2 + 256
  }
  while m >= p2_64 {
    m = m * inv_p2_64
    exp2 = exp2 + 64
  }
  while m >= p2_53 {
    m = m * 0.5
    exp2 = exp2 + 1
  }
  while m < inv_p2_256 {
    m = m * p2_256
    exp2 = exp2 - 256
  }
  while m < inv_p2_64 {
    m = m * p2_64
    exp2 = exp2 - 64
  }
  if m < 1.0 {
    m = m * p2_52
    exp2 = exp2 - 52
  }
  while m < p2_52 {
    m = m * 2.0
    exp2 = exp2 - 1
  }
  let mut sig = m.to_int64()
  while sig > 0L && (sig & 1L) == 0L {
    sig = sig >> 1
    exp2 = exp2 + 1
  }
  (sig, exp2)
}

///|
fn bit_len_i64(v : Int64) -> Int32 {
  let mut x = v
  let mut n = 0
  while x > 0L {
    x = x >> 1
    n = n + 1
  }
  n
}

///|
fn big_from_i64(v : Int64) -> Array[Int64] {
  let base = 1_000_000_000L
  if v <= 0L {
    return [0L]
  }
  let limbs : Array[Int64] = []
  let mut tmp = v
  while tmp > 0L {
    limbs.push(tmp % base)
    tmp = tmp / base
  }
  limbs
}

///|
fn big_trim(limbs : Array[Int64]) -> Unit {
  while limbs.length() > 1 && limbs[limbs.length() - 1] == 0L {
    let _ = limbs.pop()
  }
}

///|
fn big_mul_small(limbs : Array[Int64], factor : Int64) -> Unit {
  let base = 1_000_000_000L
  let mut carry = 0L
  for i in 0..<limbs.length() {
    let cur = limbs[i] * factor + carry
    limbs[i] = cur % base
    carry = cur / base
  }
  while carry > 0L {
    limbs.push(carry % base)
    carry = carry / base
  }
  big_trim(limbs)
}

///|
fn big_mul_pow2(limbs : Array[Int64], exp : Int32) -> Unit {
  let mut rem = exp
  while rem > 0 {
    let step = if rem > 30 { 30 } else { rem }
    big_mul_small(limbs, 1L << step)
    rem = rem - step
  }
}

///|
fn big_mul_pow5(limbs : Array[Int64], exp : Int32) -> Unit {
  let mut rem = exp
  while rem > 0 {
    let step = if rem > 12 { 12 } else { rem }
    let mut factor = 1L
    for _ in 0..<step {
      factor = factor * 5L
    }
    big_mul_small(limbs, factor)
    rem = rem - step
  }
}

///|
fn big_div_pow2_step(limbs : Array[Int64], step : Int32) -> Int64 {
  let base = 1_000_000_000L
  let div = 1L << step
  let mut rem = 0L
  let mut i = limbs.length() - 1
  while i >= 0 {
    let cur = rem * base + limbs[i]
    limbs[i] = cur / div
    rem = cur % div
    i = i - 1
  }
  big_trim(limbs)
  rem
}

///|
fn big_add_one(limbs : Array[Int64]) -> Unit {
  let base = 1_000_000_000L
  let mut carry = 1L
  for i in 0..<limbs.length() {
    let cur = limbs[i] + carry
    if cur >= base {
      limbs[i] = cur - base
      carry = 1L
    } else {
      limbs[i] = cur
      carry = 0L
      break
    }
  }
  if carry > 0L {
    limbs.push(carry)
  }
}

///|
fn big_div_pow2_round_even(limbs : Array[Int64], shift : Int32) -> Unit {
  if shift <= 0 {
    return
  }
  let mut rem_shift = shift - 1
  let mut sticky = false
  while rem_shift > 0 {
    let step = if rem_shift > 30 { 30 } else { rem_shift }
    let r = big_div_pow2_step(limbs, step)
    if r != 0L {
      sticky = true
    }
    rem_shift = rem_shift - step
  }
  let half_bit = big_div_pow2_step(limbs, 1)
  if half_bit == 1L && (sticky || (limbs[0] & 1L) == 1L) {
    big_add_one(limbs)
  }
}

///|
fn big_cmp(a : Array[Int64], b : Array[Int64]) -> Int32 {
  if a.length() != b.length() {
    return if a.length() < b.length() { -1 } else { 1 }
  }
  let mut i = a.length() - 1
  while i >= 0 {
    if a[i] != b[i] {
      return if a[i] < b[i] { -1 } else { 1 }
    }
    i = i - 1
  }
  0
}

///|
fn big_sub_in_place(a : Array[Int64], b : Array[Int64]) -> Unit {
  let base = 1_000_000_000L
  let mut borrow = 0L
  for i in 0..<a.length() {
    let bv = if i < b.length() { b[i] } else { 0L }
    let diff = a[i] - bv - borrow
    if diff < 0L {
      a[i] = diff + base
      borrow = 1L
    } else {
      a[i] = diff
      borrow = 0L
    }
  }
  big_trim(a)
}

///|
fn big_to_decimal_string(limbs : Array[Int64]) -> String {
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
fn double_pow10_ratio(
  sig : Int64,
  exp2 : Int32,
  exp10 : Int32,
) -> (Array[Int64], Array[Int64]) {
  let num = big_from_i64(sig)
  let den = big_from_i64(1L)
  let e2 = exp2 - exp10
  if e2 > 0 {
    big_mul_pow2(num, e2)
  } else if e2 < 0 {
    big_mul_pow2(den, -e2)
  }
  if exp10 < 0 {
    big_mul_pow5(num, -exp10)
  } else if exp10 > 0 {
    big_mul_pow5(den, exp10)
  }
  (num, den)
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
  let (sig, exp2) = decompose_pos_double(abs_d)
  if exp2 >= 0 {
    let limbs = big_from_i64(sig)
    big_mul_pow2(limbs, exp2)
    let int_str = big_to_decimal_string(limbs)
    return if p == 0 {
      sign + int_str
    } else {
      sign + int_str + "." + "0".repeat(p)
    }
  }
  let e2 = exp2 + p
  if e2 < 0 && -e2 >= 54 + 3 * p {
    return if p == 0 { sign + "0" } else { sign + "0." + "0".repeat(p) }
  }
  let limbs = big_from_i64(sig)
  big_mul_pow5(limbs, p)
  if e2 >= 0 {
    big_mul_pow2(limbs, e2)
  } else {
    big_div_pow2_round_even(limbs, -e2)
  }
  let raw = big_to_decimal_string(limbs)
  if p == 0 {
    return sign + raw
  }
  let padded = if raw.length() <= p {
    "0".repeat(p + 1 - raw.length()) + raw
  } else {
    raw
  }
  let split_at = padded.length() - p
  sign +
  padded[0:split_at].to_owned() +
  "." +
  padded[split_at:padded.length()].to_owned()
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
  let (sig, exp2) = decompose_pos_double(abs_d)
  let k = bit_len_i64(sig) - 1 + exp2
  let mut exp = if k >= 0 {
    k * 30103 / 100000
  } else {
    -((-k * 30103 + 99999) / 100000)
  }
  while true {
    let (num, den) = double_pow10_ratio(sig, exp2, exp)
    if big_cmp(num, den) < 0 {
      exp = exp - 1
    } else {
      break
    }
  }
  while true {
    let (num_next, den_next) = double_pow10_ratio(sig, exp2, exp + 1)
    if big_cmp(num_next, den_next) >= 0 {
      exp = exp + 1
    } else {
      break
    }
  }
  let (rem, den) = double_pow10_ratio(sig, exp2, exp)
  let digits : Array[Int32] = []
  for i in 0..<(p + 1) {
    let mut q = 0
    while big_cmp(rem, den) >= 0 {
      big_sub_in_place(rem, den)
      q = q + 1
    }
    digits.push(q)
    if i < p {
      big_mul_small(rem, 10L)
    }
  }
  big_mul_small(rem, 2L)
  let cmp = big_cmp(rem, den)
  if cmp > 0 || (cmp == 0 && (digits[p] & 1) == 1) {
    let mut carry = 1
    let mut idx = p
    while idx >= 0 && carry > 0 {
      let sum = digits[idx] + carry
      if sum == 10 {
        digits[idx] = 0
        carry = 1
      } else {
        digits[idx] = sum
        carry = 0
      }
      idx = idx - 1
    }
    if carry > 0 {
      digits[0] = 1
      exp = exp + 1
    }
  }
  let sb = StringBuilder()
  sb.write_string(sign)
  sb.write_char((48 + digits[0]).to_char().unwrap())
  if p > 0 {
    sb.write_char('.')
    for i in 1..<(p + 1) {
      sb.write_char((48 + digits[i]).to_char().unwrap())
    }
  }
  let exp_sign = if exp >= 0 { "+" } else { "-" }
  let abs_exp = if exp < 0 { -exp } else { exp }
  let exp_str = if abs_exp < 10 {
    "0" + abs_exp.to_string()
  } else {
    abs_exp.to_string()
  }
  sb.write_char('e')
  sb.write_string(exp_sign)
  sb.write_string(exp_str)
  sb.to_string()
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
fn decode_bytes_lossy_utf8(b : Bytes) -> String {
  let sb = StringBuilder()
  let n = b.length()
  let mut i = 0
  let mut in_err = false
  let emit_err = fn() -> Unit {
    if !in_err {
      sb.write_char('\u{fffd}')
      in_err = true
    }
  }
  while i < n {
    let b0 = b[i].to_int()
    if b0 < 0x80 {
      sb.write_char(b0.to_char().unwrap())
      i = i + 1
      in_err = false
    } else if b0 >= 0xc2 && b0 <= 0xdf {
      if i + 1 < n {
        let b1 = b[i + 1].to_int()
        if (b1 & 0xc0) == 0x80 {
          let cp = ((b0 & 0x1f) << 6) | (b1 & 0x3f)
          sb.write_char(cp.to_char().unwrap())
          i = i + 2
          in_err = false
          continue
        }
      }
      emit_err()
      i = i + 1
    } else if b0 >= 0xe0 && b0 <= 0xef {
      if i + 2 < n {
        let b1 = b[i + 1].to_int()
        let b2 = b[i + 2].to_int()
        let ok_b1 = if b0 == 0xe0 {
          b1 >= 0xa0 && b1 <= 0xbf
        } else if b0 == 0xed {
          b1 >= 0x80 && b1 <= 0x9f
        } else {
          (b1 & 0xc0) == 0x80
        }
        if ok_b1 && (b2 & 0xc0) == 0x80 {
          let cp = ((b0 & 0x0f) << 12) | ((b1 & 0x3f) << 6) | (b2 & 0x3f)
          sb.write_char(cp.to_char().unwrap())
          i = i + 3
          in_err = false
          continue
        }
      }
      emit_err()
      i = i + 1
    } else if b0 >= 0xf0 && b0 <= 0xf4 {
      if i + 3 < n {
        let b1 = b[i + 1].to_int()
        let b2 = b[i + 2].to_int()
        let b3 = b[i + 3].to_int()
        let ok_b1 = if b0 == 0xf0 {
          b1 >= 0x90 && b1 <= 0xbf
        } else if b0 == 0xf4 {
          b1 >= 0x80 && b1 <= 0x8f
        } else {
          (b1 & 0xc0) == 0x80
        }
        if ok_b1 && (b2 & 0xc0) == 0x80 && (b3 & 0xc0) == 0x80 {
          let cp = ((b0 & 0x07) << 18) |
            ((b1 & 0x3f) << 12) |
            ((b2 & 0x3f) << 6) |
            (b3 & 0x3f)
          sb.write_char(cp.to_char().unwrap())
          i = i + 4
          in_err = false
          continue
        }
      }
      emit_err()
      i = i + 1
    } else {
      emit_err()
      i = i + 1
    }
  }
  sb.to_string()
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
    Bytes(b) => Ok(decode_bytes_lossy_utf8(b))
    Timestamp(ts) => Ok(ts.format())
    Duration(d) => Ok(d.format())
    Type(t) => Ok(t.runtime_display())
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
      pairs.sort_by(fn(a, b) { cel_string_compare(a.0, b.0) })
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
