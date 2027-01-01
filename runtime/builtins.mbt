///|
fn checked_add_i64(a : Int64, b : Int64) -> Result[Int64, RuntimeError] {
  if (b > 0L && a > 9223372036854775807L - b) ||
    (b < 0L && a < -9223372036854775808L - b) {
    Err(IntOverflow("int64 addition overflow"))
  } else {
    Ok(a + b)
  }
}

///|
fn checked_sub_i64(a : Int64, b : Int64) -> Result[Int64, RuntimeError] {
  if (b < 0L && a > 9223372036854775807L + b) ||
    (b > 0L && a < -9223372036854775808L + b) {
    Err(IntOverflow("int64 subtraction overflow"))
  } else {
    Ok(a - b)
  }
}

///|
fn checked_mul_i64(a : Int64, b : Int64) -> Result[Int64, RuntimeError] {
  if a == 0L || b == 0L {
    return Ok(0L)
  }
  if (a == -1L && b == -9223372036854775808L) ||
    (b == -1L && a == -9223372036854775808L) {
    return Err(IntOverflow("int64 multiplication overflow"))
  }
  let prod = a * b
  if prod / a != b {
    Err(IntOverflow("int64 multiplication overflow"))
  } else {
    Ok(prod)
  }
}

///|
fn checked_div_i64(a : Int64, b : Int64) -> Result[Int64, RuntimeError] {
  if b == 0L {
    Err(DivisionByZero("division by zero"))
  } else if a == -9223372036854775808L && b == -1L {
    Err(IntOverflow("int64 division overflow (MIN / -1)"))
  } else {
    Ok(a / b)
  }
}

///|
fn checked_mod_i64(a : Int64, b : Int64) -> Result[Int64, RuntimeError] {
  if b == 0L {
    Err(DivisionByZero("modulo by zero"))
  } else if a == -9223372036854775808L && b == -1L {
    Err(IntOverflow("int64 modulo overflow (MIN % -1)"))
  } else {
    Ok(a % b)
  }
}

///|
fn checked_neg_i64(a : Int64) -> Result[Int64, RuntimeError] {
  if a == -9223372036854775808L {
    Err(IntOverflow("int64 negation overflow (-MIN)"))
  } else {
    Ok(-a)
  }
}

///|
fn checked_add_u64(a : UInt64, b : UInt64) -> Result[UInt64, RuntimeError] {
  if a > 18446744073709551615UL - b {
    Err(IntOverflow("uint64 addition overflow"))
  } else {
    Ok(a + b)
  }
}

///|
fn checked_sub_u64(a : UInt64, b : UInt64) -> Result[UInt64, RuntimeError] {
  if a < b {
    Err(IntOverflow("uint64 subtraction underflow"))
  } else {
    Ok(a - b)
  }
}

///|
fn checked_mul_u64(a : UInt64, b : UInt64) -> Result[UInt64, RuntimeError] {
  if a == 0UL || b == 0UL {
    return Ok(0UL)
  }
  if a > 18446744073709551615UL / b {
    Err(IntOverflow("uint64 multiplication overflow"))
  } else {
    Ok(a * b)
  }
}

///|
fn checked_div_u64(a : UInt64, b : UInt64) -> Result[UInt64, RuntimeError] {
  if b == 0UL {
    Err(DivisionByZero("uint64 division by zero"))
  } else {
    Ok(a / b)
  }
}

///|
fn checked_mod_u64(a : UInt64, b : UInt64) -> Result[UInt64, RuntimeError] {
  if b == 0UL {
    Err(DivisionByZero("uint64 modulo by zero"))
  } else {
    Ok(a % b)
  }
}

///|
let b64_alphabet : String = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

///|
/// RFC 4648 standard Base64 encoder for CEL `base64.encode(bytes)`.
pub fn base64_encode(data : BytesView) -> String {
  let len = data.length()
  if len == 0 {
    return ""
  }
  let sb = StringBuilder()
  let mut i = 0
  while i < len {
    let b0 = data[i].to_int()
    let has1 = i + 1 < len
    let has2 = i + 2 < len
    let b1 = if has1 { data[i + 1].to_int() } else { 0 }
    let b2 = if has2 { data[i + 2].to_int() } else { 0 }
    let c0 = (b0 >> 2) & 0x3f
    let c1 = ((b0 & 0x03) << 4) | ((b1 >> 4) & 0x0f)
    let c2 = ((b1 & 0x0f) << 2) | ((b2 >> 6) & 0x03)
    let c3 = b2 & 0x3f
    sb.write_char(b64_alphabet[c0].to_int().to_char().unwrap())
    sb.write_char(b64_alphabet[c1].to_int().to_char().unwrap())
    sb.write_char(
      if has1 {
        b64_alphabet[c2].to_int().to_char().unwrap()
      } else {
        '='
      },
    )
    sb.write_char(
      if has2 {
        b64_alphabet[c3].to_int().to_char().unwrap()
      } else {
        '='
      },
    )
    i = i + 3
  }
  sb.to_string()
}

///|
fn b64_val(code : Int32) -> Int32? {
  if code >= 65 && code <= 90 {
    Some(code - 65)
  } else if code >= 97 && code <= 122 {
    Some(code - 97 + 26)
  } else if code >= 48 && code <= 57 {
    Some(code - 48 + 52)
  } else if code == 43 || code == 45 {
    Some(62)
  } else if code == 47 || code == 95 {
    Some(63)
  } else {
    None
  }
}

///|
/// RFC 4648 strict Base64 decoder for CEL `base64.decode(string)`.
pub fn base64_decode(raw : StringView) -> Result[Bytes, RuntimeError] {
  let s = raw.to_owned()
  let mut end = s.length()
  let mut pad = 0
  while end > 0 && s[end - 1].to_int() == 61 {
    end = end - 1
    pad = pad + 1
  }
  if (pad > 0 && s.length() % 4 != 0) || pad > 2 || end % 4 == 1 {
    return Err(InvalidArgument("invalid base64 length or padding"))
  }
  let out = @buffer.Buffer(capacity=end * 3 / 4 + 1)
  let mut bits = 0
  let mut nbits = 0
  let mut saw_std = false
  let mut saw_url = false
  for i in 0..<end {
    let ch_code = s[i].to_int()
    if ch_code == 43 || ch_code == 47 {
      saw_std = true
    } else if ch_code == 45 || ch_code == 95 {
      saw_url = true
    }
    if saw_std && saw_url {
      return Err(
        InvalidArgument("mixed standard and URL-safe base64 alphabets"),
      )
    }
    match b64_val(ch_code) {
      Some(v) => {
        bits = (bits << 6) | v
        nbits = nbits + 6
        if nbits >= 8 {
          nbits = nbits - 8
          out.write_byte(((bits >> nbits) & 0xff).to_byte())
        }
      }
      None => return Err(InvalidArgument("invalid base64 character"))
    }
  }
  if nbits > 0 {
    let mask = (1 << nbits) - 1
    if (bits & mask) != 0 {
      return Err(InvalidArgument("non-zero base64 trailing padding bits"))
    }
  }
  Ok(out.to_bytes())
}

///|
fn string_to_chars(s : String) -> Array[Char] {
  let out : Array[Char] = []
  for ch in s {
    out.push(ch)
  }
  out
}

///|
fn chars_to_string(chars : Array[Char], start : Int32, end : Int32) -> String {
  let sb = StringBuilder()
  for i in start..<end {
    sb.write_char(chars[i])
  }
  sb.to_string()
}

///|
fn unicode_codepoint_len(s : String) -> Int64 {
  let mut n = 0L
  for _ in s {
    n = n + 1L
  }
  n
}

///|
fn is_cel_whitespace(ch : Char) -> Bool {
  let c = ch.to_int()
  c == 0x20 ||
  (c >= 0x09 && c <= 0x0D) ||
  c == 0x85 ||
  c == 0xA0 ||
  c == 0x1680 ||
  (c >= 0x2000 && c <= 0x200A) ||
  c == 0x2028 ||
  c == 0x2029 ||
  c == 0x202F ||
  c == 0x205F ||
  c == 0x3000
}

///|
fn cel_trim_str(s : String) -> String {
  let cs = string_to_chars(s)
  let mut start = 0
  let mut end = cs.length()
  while start < end && is_cel_whitespace(cs[start]) {
    start = start + 1
  }
  while end > start && is_cel_whitespace(cs[end - 1]) {
    end = end - 1
  }
  chars_to_string(cs, start, end)
}

///|
fn ascii_lower_str(s : String) -> String {
  let sb = StringBuilder()
  for ch in s {
    let c = ch.to_int()
    if c >= 65 && c <= 90 {
      sb.write_char((c + 32).to_char().unwrap())
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
fn ascii_upper_str(s : String) -> String {
  let sb = StringBuilder()
  for ch in s {
    let c = ch.to_int()
    if c >= 97 && c <= 122 {
      sb.write_char((c - 32).to_char().unwrap())
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
fn kmp_build_lps(needle : Array[Char]) -> Array[Int32] {
  let n = needle.length()
  let lps : Array[Int32] = Array(capacity=n)
  for _ in 0..<n {
    lps.push(0)
  }
  let mut len = 0
  let mut i = 1
  while i < n {
    if needle[i] == needle[len] {
      len = len + 1
      lps[i] = len
      i = i + 1
    } else if len > 0 {
      len = lps[len - 1]
    } else {
      lps[i] = 0
      i = i + 1
    }
  }
  lps
}

///|
fn find_subchars_kmp(
  hay : Array[Char],
  needle : Array[Char],
  lps : Array[Int32],
  from : Int32,
) -> Int32 {
  let hlen = hay.length()
  let nlen = needle.length()
  if nlen == 0 {
    return if from <= hlen { from } else { -1 }
  }
  if from < 0 || from + nlen > hlen {
    return -1
  }
  let mut i = from
  let mut j = 0
  while i < hlen {
    if hay[i] == needle[j] {
      i = i + 1
      j = j + 1
      if j == nlen {
        return i - nlen
      }
    } else if j > 0 {
      j = lps[j - 1]
    } else {
      i = i + 1
    }
  }
  -1
}

///|
fn find_subchars(
  hay : Array[Char],
  needle : Array[Char],
  from : Int32,
) -> Int32 {
  let hlen = hay.length()
  let nlen = needle.length()
  if nlen == 0 {
    return if from <= hlen { from } else { -1 }
  }
  if from < 0 || from + nlen > hlen {
    return -1
  }
  if nlen == 1 {
    let target = needle[0]
    for i in from..<hlen {
      if hay[i] == target {
        return i
      }
    }
    return -1
  }
  let lps = kmp_build_lps(needle)
  find_subchars_kmp(hay, needle, lps, from)
}

///|
fn rfind_subchars(
  hay : Array[Char],
  needle : Array[Char],
  max_idx : Int32,
) -> Int32 {
  let hlen = hay.length()
  let nlen = needle.length()
  if max_idx < 0 || max_idx > hlen {
    return -1
  }
  if nlen == 0 {
    return max_idx
  }
  let max_start = if max_idx > hlen - nlen { hlen - nlen } else { max_idx }
  if max_start < 0 {
    return -1
  }
  if nlen == 1 {
    let target = needle[0]
    let mut i = max_start
    while i >= 0 {
      if hay[i] == target {
        return i
      }
      i = i - 1
    }
    return -1
  }
  let rev : Array[Char] = Array(capacity=nlen)
  for k in 0..<nlen {
    rev.push(needle[nlen - 1 - k])
  }
  let lps = kmp_build_lps(rev)
  let mut i = max_start + nlen - 1
  let mut j = 0
  while i >= 0 {
    if hay[i] == rev[j] {
      i = i - 1
      j = j + 1
      if j == nlen {
        return i + 1
      }
    } else if j > 0 {
      j = lps[j - 1]
    } else {
      i = i - 1
    }
  }
  -1
}

///|
fn eval_size(v : Value) -> Result[Value, RuntimeError] {
  match v {
    String(s) => Ok(Int(unicode_codepoint_len(s)))
    Bytes(b) => Ok(Int(b.length().to_int64()))
    List(xs) => Ok(Int(xs.length().to_int64()))
    Map(entries) => Ok(Int(entries.length().to_int64()))
    _ => Err(NoSuchOverload("size() not defined on \{v.cel_type().display()}"))
  }
}

///|
/// CEL string conversions disallow the prefixes and separators of numeric literals.
fn is_decimal_integer(s : String, signed~ : Bool) -> Bool {
  let start = if signed && s.length() > 0 && (s[0] == '+' || s[0] == '-') {
    1
  } else {
    0
  }
  for i in start..<s.length() {
    if s[i] < '0' || s[i] > '9' {
      return false
    }
  }
  start < s.length()
}

///|
fn eval_convert_int(v : Value) -> Result[Value, RuntimeError] {
  match v {
    Int(i) => Ok(Int(i))
    Uint(u) =>
      if u > 9223372036854775807UL {
        Err(IntOverflow("uint out of int64 range"))
      } else {
        Ok(Int(u.reinterpret_as_int64()))
      }
    Double(d) =>
      if d != d || d <= -9223372036854775808.0 || d >= 9223372036854775808.0 {
        Err(IntOverflow("double out of int64 range"))
      } else {
        Ok(Int(@double.trunc(d).to_int64()))
      }
    String(s) => {
      guard is_decimal_integer(s, signed=true) else {
        return Err(InvalidArgument("invalid int string: \{s}"))
      }
      let parsed = @string.parse_int64(s, radix=10) catch {
        _ => return Err(InvalidArgument("invalid int string: \{s}"))
      }
      Ok(Int(parsed))
    }
    Timestamp(ts) => Ok(Int(ts.seconds))
    _ => Err(NoSuchOverload("int() not defined on \{v.cel_type().display()}"))
  }
}

///|
fn eval_convert_uint(v : Value) -> Result[Value, RuntimeError] {
  match v {
    Uint(u) => Ok(Uint(u))
    Int(i) =>
      if i < 0L {
        Err(IntOverflow("negative int cannot convert to uint"))
      } else {
        Ok(Uint(i.reinterpret_as_uint64()))
      }
    Double(d) =>
      if d != d || d < 0.0 || d >= 18446744073709551616.0 {
        Err(IntOverflow("double out of uint64 range"))
      } else {
        let tr = @double.trunc(d)
        let u = if tr >= 9223372036854775808.0 {
          (tr - 9223372036854775808.0).to_int64().reinterpret_as_uint64() +
          9223372036854775808UL
        } else {
          tr.to_int64().reinterpret_as_uint64()
        }
        Ok(Uint(u))
      }
    String(s) => {
      guard is_decimal_integer(s, signed=false) else {
        return Err(InvalidArgument("invalid uint string: \{s}"))
      }
      let parsed = @string.parse_uint64(s, radix=10) catch {
        _ => return Err(InvalidArgument("invalid uint string: \{s}"))
      }
      Ok(Uint(parsed))
    }
    _ => Err(NoSuchOverload("uint() not defined on \{v.cel_type().display()}"))
  }
}

///|
fn eval_convert_double(v : Value) -> Result[Value, RuntimeError] {
  match v {
    Double(d) => Ok(Double(d))
    Int(i) => Ok(Double(i.to_double()))
    Uint(u) => Ok(Double(u.to_double()))
    String(s) => {
      let parsed = @string.parse_double(s) catch {
        _ => return Err(InvalidArgument("invalid double string: \{s}"))
      }
      // ParseFloat allows a sign on Inf and Infinity, but not on NaN.
      if parsed.is_nan() && (s[0] == '+' || s[0] == '-') {
        return Err(InvalidArgument("invalid double string: \{s}"))
      }
      Ok(Double(parsed))
    }
    _ =>
      Err(NoSuchOverload("double() not defined on \{v.cel_type().display()}"))
  }
}

///|
fn eval_convert_string(v : Value) -> Result[Value, RuntimeError] {
  match v {
    String(s) => Ok(String(s))
    Bool(true) => Ok(String("true"))
    Bool(false) => Ok(String("false"))
    Int(i) => Ok(String(i.to_string()))
    Uint(u) => Ok(String(u.to_string()))
    Double(d) => Ok(String(d.to_string()))
    Bytes(b) => {
      let decoded = @utf8.decode(b[:]) catch {
        _ => return Err(InvalidArgument("bytes are not valid UTF-8"))
      }
      Ok(String(decoded))
    }
    Timestamp(ts) => Ok(String(ts.format()))
    Duration(d) => Ok(String(d.format()))
    _ =>
      Err(NoSuchOverload("string() not defined on \{v.cel_type().display()}"))
  }
}

///|
fn eval_convert_bytes(v : Value) -> Result[Value, RuntimeError] {
  match v {
    Bytes(b) => Ok(Bytes(b))
    String(s) => Ok(Bytes(@utf8.encode(s)))
    _ => Err(NoSuchOverload("bytes() not defined on \{v.cel_type().display()}"))
  }
}

///|
fn eval_convert_bool(v : Value) -> Result[Value, RuntimeError] {
  match v {
    Bool(b) => Ok(Bool(b))
    String(s) =>
      match s {
        "1" | "t" | "T" | "TRUE" | "true" | "True" => Ok(Bool(true))
        "0" | "f" | "F" | "FALSE" | "false" | "False" => Ok(Bool(false))
        _ => Err(InvalidArgument("invalid bool string: \{s}"))
      }
    _ => Err(NoSuchOverload("bool() not defined on \{v.cel_type().display()}"))
  }
}

///|
fn eval_math_ext(
  name : String,
  args : Array[Value],
) -> Result[Value, RuntimeError] {
  match name {
    "greatest" | "least" => {
      let items : Array[Value] = if args.length() == 1 {
        match args[0] {
          List(xs) => xs
          other => [other]
        }
      } else {
        args
      }
      if items.is_empty() {
        return Err(InvalidArgument("math.\{name}() requires non-empty input"))
      }
      let mut best = items[0]
      for i in 1..<items.length() {
        let cur = items[i]
        match cel_compare(cur, best) {
          Ok(Some(c)) =>
            if (name == "greatest" && c > 0) || (name == "least" && c < 0) {
              best = cur
            }
          Ok(None) => return Ok(Double(@double.not_a_number))
          Err(e) => return Err(e)
        }
      }
      Ok(best)
    }
    "abs" if args.length() == 1 =>
      match args[0] {
        Int(i) =>
          if i == -9223372036854775808L {
            Err(IntOverflow("math.abs(Int64::MIN) overflow"))
          } else if i < 0L {
            Ok(Int(-i))
          } else {
            Ok(Int(i))
          }
        Uint(u) => Ok(Uint(u))
        Double(d) => Ok(Double(if d <= 0.0 { 0.0 - d } else { d }))
        _ => Err(NoSuchOverload("math.abs() requires numeric argument"))
      }
    "sign" if args.length() == 1 =>
      match args[0] {
        Int(i) => Ok(Int(if i < 0L { -1L } else if i > 0L { 1L } else { 0L }))
        Uint(u) => Ok(Uint(if u == 0UL { 0UL } else { 1UL }))
        Double(d) =>
          if d != d {
            Ok(Double(@double.not_a_number))
          } else if d < 0.0 {
            Ok(Double(-1.0))
          } else if d > 0.0 {
            Ok(Double(1.0))
          } else {
            Ok(Double(0.0))
          }
        _ => Err(NoSuchOverload("math.sign() requires numeric argument"))
      }
    "ceil" if args.length() == 1 =>
      match args[0] {
        Double(d) => Ok(Double(@double.ceil(d)))
        _ => Err(NoSuchOverload("math.ceil() requires double"))
      }
    "floor" if args.length() == 1 =>
      match args[0] {
        Double(d) => Ok(Double(@double.floor(d)))
        _ => Err(NoSuchOverload("math.floor() requires double"))
      }
    "round" if args.length() == 1 =>
      match args[0] {
        Double(d) =>
          if d != d ||
            d == 0.0 ||
            d == @double.infinity ||
            d == @double.neg_infinity {
            Ok(Double(d))
          } else {
            // Round half away from zero per cel-spec (`math.round(-1.5) == -2.0`)
            let t = @double.trunc(d)
            let f = d - t
            if f >= 0.5 {
              Ok(Double(t + 1.0))
            } else if f <= -0.5 {
              Ok(Double(t - 1.0))
            } else {
              Ok(Double(t))
            }
          }
        _ => Err(NoSuchOverload("math.round() requires double"))
      }
    "trunc" if args.length() == 1 =>
      match args[0] {
        Double(d) => Ok(Double(@double.trunc(d)))
        _ => Err(NoSuchOverload("math.trunc() requires double"))
      }
    "isNaN" if args.length() == 1 =>
      match args[0] {
        Double(d) => Ok(Bool(d != d))
        _ => Err(NoSuchOverload("math.isNaN() requires double"))
      }
    "isInf" if args.length() == 1 =>
      match args[0] {
        Double(d) =>
          Ok(Bool(d == @double.infinity || d == @double.neg_infinity))
        _ => Err(NoSuchOverload("math.isInf() requires double"))
      }
    "isFinite" if args.length() == 1 =>
      match args[0] {
        Double(d) =>
          Ok(Bool(d == d && d != @double.infinity && d != @double.neg_infinity))
        _ => Err(NoSuchOverload("math.isFinite() requires double"))
      }
    "bitAnd" if args.length() == 2 =>
      match (args[0], args[1]) {
        (Int(a), Int(b)) => Ok(Int(a & b))
        (Uint(a), Uint(b)) => Ok(Uint(a & b))
        _ => Err(NoSuchOverload("math.bitAnd() requires matching int or uint"))
      }
    "bitOr" if args.length() == 2 =>
      match (args[0], args[1]) {
        (Int(a), Int(b)) => Ok(Int(a | b))
        (Uint(a), Uint(b)) => Ok(Uint(a | b))
        _ => Err(NoSuchOverload("math.bitOr() requires matching int or uint"))
      }
    "bitXor" if args.length() == 2 =>
      match (args[0], args[1]) {
        (Int(a), Int(b)) => Ok(Int(a ^ b))
        (Uint(a), Uint(b)) => Ok(Uint(a ^ b))
        _ => Err(NoSuchOverload("math.bitXor() requires matching int or uint"))
      }
    "bitNot" if args.length() == 1 =>
      match args[0] {
        Int(a) => Ok(Int(a.lnot()))
        Uint(a) => Ok(Uint(a.lnot()))
        _ => Err(NoSuchOverload("math.bitNot() requires int or uint"))
      }
    "bitShiftLeft" if args.length() == 2 =>
      match (args[0], args[1]) {
        (Int(a), Int(s)) =>
          if s < 0L {
            Err(InvalidArgument("negative shift amount"))
          } else if s >= 64L {
            Ok(Int(0L))
          } else {
            Ok(Int(a << s.to_int()))
          }
        (Uint(a), Int(s)) =>
          if s < 0L {
            Err(InvalidArgument("negative shift amount"))
          } else if s >= 64L {
            Ok(Uint(0UL))
          } else {
            Ok(Uint(a << s.to_int()))
          }
        _ => Err(NoSuchOverload("math.bitShiftLeft() requires (int|uint, int)"))
      }
    "bitShiftRight" if args.length() == 2 =>
      match (args[0], args[1]) {
        (Int(a), Int(s)) =>
          if s < 0L {
            Err(InvalidArgument("negative shift amount"))
          } else if s >= 64L {
            Ok(Int(0L))
          } else {
            // CEL math.bitShiftRight performs zero-fill logical shift per cel-go spec
            let shifted = a.reinterpret_as_uint64() >> s.to_int()
            Ok(Int(shifted.reinterpret_as_int64()))
          }
        (Uint(a), Int(s)) =>
          if s < 0L {
            Err(InvalidArgument("negative shift amount"))
          } else if s >= 64L {
            Ok(Uint(0UL))
          } else {
            Ok(Uint(a >> s.to_int()))
          }
        _ =>
          Err(NoSuchOverload("math.bitShiftRight() requires (int|uint, int)"))
      }
    _ => Err(NoSuchOverload("unknown math extension function 'math.\{name}'"))
  }
}

///|
fn eval_method_builtin(
  recv : Value,
  name : String,
  args : Array[Value],
) -> Result[Value, RuntimeError] {
  match (recv, name) {
    (_, "size") if args.is_empty() => eval_size(recv)
    (String(s), "contains") if args.length() == 1 =>
      match args[0] {
        String(sub) =>
          if s.length() > 64 && sub.length() > 1 {
            Ok(
              Bool(
                find_subchars(string_to_chars(s), string_to_chars(sub), 0) >= 0,
              ),
            )
          } else {
            Ok(Bool(s.contains(sub)))
          }
        _ => Err(NoSuchOverload("contains() expects string"))
      }
    (String(s), "startsWith") if args.length() == 1 =>
      match args[0] {
        String(pre) => Ok(Bool(s.has_prefix(pre)))
        _ => Err(NoSuchOverload("startsWith() expects string"))
      }
    (String(s), "endsWith") if args.length() == 1 =>
      match args[0] {
        String(suf) => Ok(Bool(s.has_suffix(suf)))
        _ => Err(NoSuchOverload("endsWith() expects string"))
      }
    (String(s), "matches") if args.length() == 1 =>
      match args[0] {
        String(pat) =>
          match @regex.is_match(pat, s) {
            Ok(m) => Ok(Bool(m))
            Err(e) =>
              Err(
                InvalidArgument(
                  "invalid regex in matches(): \{Debug::to_repr(e).to_string()}",
                ),
              )
          }
        _ => Err(NoSuchOverload("matches() expects string pattern"))
      }
    // CEL strings extension
    (String(s), "lowerAscii") if args.is_empty() =>
      Ok(String(ascii_lower_str(s)))
    (String(s), "upperAscii") if args.is_empty() =>
      Ok(String(ascii_upper_str(s)))
    (String(s), "trim") if args.is_empty() => Ok(String(cel_trim_str(s)))
    (String(s), "format") if args.length() == 1 =>
      match args[0] {
        List(fmt_args) => eval_string_format(s, fmt_args)
        _ => Err(NoSuchOverload("format() expects list argument"))
      }
    (String(s), "reverse") if args.is_empty() => {
      let cs = string_to_chars(s)
      cs.rev_in_place()
      Ok(String(chars_to_string(cs, 0, cs.length())))
    }
    (List(xs), "reverse") if args.is_empty() => {
      let out : Array[Value] = Array(capacity=xs.length())
      let mut i = xs.length() - 1
      while i >= 0 {
        out.push(xs[i])
        i = i - 1
      }
      Ok(List(out))
    }
    (List(xs), "slice") if args.length() == 2 =>
      match (args[0], args[1]) {
        (Int(s), Int(e)) => {
          let len = xs.length().to_int64()
          if s < 0L || e < 0L || s > e || e > len {
            Err(InvalidArgument("slice indices out of range: [\{s}, \{e})"))
          } else {
            let out : Array[Value] = []
            for i in s.to_int()..<e.to_int() {
              out.push(xs[i])
            }
            Ok(List(out))
          }
        }
        _ => Err(NoSuchOverload("slice() expects (int, int)"))
      }
    (List(xs), "flatten") if args.length() <= 1 => {
      let depth = if args.length() == 1 {
        match args[0] {
          Int(d) =>
            if d < 0L {
              return Err(InvalidArgument("flatten depth cannot be negative"))
            } else {
              d
            }
          _ => return Err(NoSuchOverload("flatten() depth must be int"))
        }
      } else {
        1L
      }
      fn go(items : Array[Value], rem : Int64, acc : Array[Value]) -> Unit {
        for item in items {
          match item {
            List(sub) if rem > 0L => go(sub, rem - 1L, acc)
            _ => acc.push(item)
          }
        }
      }
      let out : Array[Value] = []
      go(xs, depth, out)
      Ok(List(out))
    }
    (List(xs), "distinct") if args.is_empty() => {
      let out : Array[Value] = []
      for item in xs {
        let mut seen = false
        for prev in out {
          if cel_eq(item, prev) {
            seen = true
            break
          }
        }
        if !seen {
          out.push(item)
        }
      }
      Ok(List(out))
    }
    (List(xs), "sort") if args.is_empty() => eval_list_sort(xs)
    (String(s), "charAt") if args.length() == 1 =>
      match args[0] {
        Int(idx) => {
          let cs = string_to_chars(s)
          let len = cs.length().to_int64()
          if idx < 0L || idx > len {
            Err(IndexOutOfBounds("charAt index out of bounds"))
          } else if idx == len {
            Ok(String(""))
          } else {
            Ok(String(cs[idx.to_int()].to_string()))
          }
        }
        _ => Err(NoSuchOverload("charAt() expects int"))
      }
    (String(s), "indexOf") if args.length() == 1 || args.length() == 2 =>
      match args[0] {
        String(needle) => {
          let cs = string_to_chars(s)
          let ns = string_to_chars(needle)
          let from = if args.length() == 2 {
            match args[1] {
              Int(o) =>
                if o < 0L || o > cs.length().to_int64() {
                  return Err(IndexOutOfBounds("indexOf offset out of bounds"))
                } else {
                  o.to_int()
                }
              _ => return Err(NoSuchOverload("indexOf offset must be int"))
            }
          } else {
            0
          }
          Ok(Int(find_subchars(cs, ns, from).to_int64()))
        }
        _ => Err(NoSuchOverload("indexOf() expects string"))
      }
    (String(s), "lastIndexOf") if args.length() == 1 || args.length() == 2 =>
      match args[0] {
        String(needle) => {
          let cs = string_to_chars(s)
          let ns = string_to_chars(needle)
          let max_i = if args.length() == 2 {
            match args[1] {
              Int(o) =>
                if o < 0L || o > cs.length().to_int64() {
                  return Err(
                    IndexOutOfBounds("lastIndexOf offset out of bounds"),
                  )
                } else {
                  o.to_int()
                }
              _ => return Err(NoSuchOverload("lastIndexOf offset must be int"))
            }
          } else {
            cs.length()
          }
          Ok(Int(rfind_subchars(cs, ns, max_i).to_int64()))
        }
        _ => Err(NoSuchOverload("lastIndexOf() expects string"))
      }
    (String(s), "substring") if args.length() == 1 || args.length() == 2 =>
      match args[0] {
        Int(start_i64) => {
          let cs = string_to_chars(s)
          let len = cs.length().to_int64()
          let end_i64 = if args.length() == 2 {
            match args[1] {
              Int(e) => e
              _ => return Err(NoSuchOverload("substring end must be int"))
            }
          } else {
            len
          }
          if start_i64 < 0L || end_i64 < start_i64 || end_i64 > len {
            Err(IndexOutOfBounds("substring indices out of bounds"))
          } else {
            Ok(
              String(chars_to_string(cs, start_i64.to_int(), end_i64.to_int())),
            )
          }
        }
        _ => Err(NoSuchOverload("substring() expects int start"))
      }
    (String(s), "replace") if args.length() == 2 || args.length() == 3 =>
      match (args[0], args[1]) {
        (String(old), String(rep)) => {
          let limit = if args.length() == 3 {
            match args[2] {
              Int(n) => n
              _ => return Err(NoSuchOverload("replace limit must be int"))
            }
          } else {
            -1L
          }
          if limit == 0L {
            return Ok(String(s))
          }
          let cs = string_to_chars(s)
          let os = string_to_chars(old)
          let rep_len = rep.length().to_int64()
          if os.is_empty() {
            let max_ins = if limit < 0L {
              cs.length().to_int64() + 1L
            } else if limit < cs.length().to_int64() + 1L {
              limit
            } else {
              cs.length().to_int64() + 1L
            }
            if cs.length().to_int64() + max_ins * rep_len > 1_048_576L {
              return Err(
                CostLimitExceeded(
                  "string replace() output exceeds 1 MiB safety cap",
                ),
              )
            }
          }
          let sb = StringBuilder()
          let mut pos = 0
          let mut count = 0L
          let mut out_len = 0L
          if os.is_empty() {
            // Replace empty string between codepoints per CEL spec
            while pos <= cs.length() {
              if limit < 0L || count < limit {
                sb.write_string(rep)
                count = count + 1L
              }
              if pos < cs.length() {
                sb.write_char(cs[pos])
              }
              pos = pos + 1
            }
            return Ok(String(sb.to_string()))
          }
          while pos < cs.length() {
            if limit >= 0L && count >= limit {
              sb.write_string(chars_to_string(cs, pos, cs.length()))
              break
            }
            let hit = find_subchars(cs, os, pos)
            if hit < 0 {
              sb.write_string(chars_to_string(cs, pos, cs.length()))
              break
            }
            out_len = out_len + (hit - pos).to_int64() + rep_len
            if out_len > 1_048_576L {
              return Err(
                CostLimitExceeded(
                  "string replace() output exceeds 1 MiB safety cap",
                ),
              )
            }
            sb.write_string(chars_to_string(cs, pos, hit))
            sb.write_string(rep)
            pos = hit + os.length()
            count = count + 1L
          }
          Ok(String(sb.to_string()))
        }
        _ => Err(NoSuchOverload("replace() expects (string, string[, int])"))
      }
    (String(s), "split") if args.length() == 1 || args.length() == 2 =>
      match args[0] {
        String(sep) => {
          let limit = if args.length() == 2 {
            match args[1] {
              Int(n) => n
              _ => return Err(NoSuchOverload("split limit must be int"))
            }
          } else {
            -1L
          }
          if limit == 0L {
            return Ok(List([]))
          }
          if limit == 1L {
            return Ok(List([String(s)]))
          }
          let out : Array[Value] = []
          let cs = string_to_chars(s)
          let ss = string_to_chars(sep)
          if ss.is_empty() {
            for i in 0..<cs.length() {
              if limit > 0L && out.length().to_int64() == limit - 1L {
                out.push(String(chars_to_string(cs, i, cs.length())))
                return Ok(List(out))
              }
              out.push(String(cs[i].to_string()))
            }
            return Ok(List(out))
          }
          let mut pos = 0
          while true {
            if limit > 0L && out.length().to_int64() == limit - 1L {
              out.push(String(chars_to_string(cs, pos, cs.length())))
              break
            }
            let hit = find_subchars(cs, ss, pos)
            if hit < 0 {
              out.push(String(chars_to_string(cs, pos, cs.length())))
              break
            }
            out.push(String(chars_to_string(cs, pos, hit)))
            pos = hit + ss.length()
          }
          Ok(List(out))
        }
        _ => Err(NoSuchOverload("split() expects string separator"))
      }
    (List(xs), "join") if args.length() <= 1 => {
      let sep = if args.length() == 1 {
        match args[0] {
          String(s) => s
          _ => return Err(NoSuchOverload("join() separator must be string"))
        }
      } else {
        ""
      }
      let sep_len = sep.length().to_int64()
      let sb = StringBuilder()
      let mut out_len = 0L
      for i in 0..<xs.length() {
        match xs[i] {
          String(s) => {
            out_len = out_len +
              s.length().to_int64() +
              (if i > 0 { sep_len } else { 0L })
            if out_len > 1_048_576L {
              return Err(
                CostLimitExceeded("list join() output exceeds 1 MiB safety cap"),
              )
            }
            if i > 0 {
              sb.write_string(sep)
            }
            sb.write_string(s)
          }
          _ => return Err(TypeMismatch("join() requires list of strings"))
        }
      }
      Ok(String(sb.to_string()))
    }
    // Timestamp accessors
    (Timestamp(ts), m) if args.length() <= 1 => {
      let tz_opt : String? = if args.length() == 1 {
        match args[0] {
          String(tz) => Some(tz)
          _ => return Err(NoSuchOverload("timezone argument must be string"))
        }
      } else {
        None
      }
      let res : Result[Int64, @chrono.ChronoError] = match (m, tz_opt) {
        ("getFullYear", None) => ts.get_full_year()
        ("getFullYear", Some(tz)) => ts.get_full_year(tz~)
        ("getMonth", None) => ts.get_month()
        ("getMonth", Some(tz)) => ts.get_month(tz~)
        ("getDate", None) => ts.get_date()
        ("getDate", Some(tz)) => ts.get_date(tz~)
        ("getDayOfMonth", None) => ts.get_day_of_month()
        ("getDayOfMonth", Some(tz)) => ts.get_day_of_month(tz~)
        ("getDayOfYear", None) => ts.get_day_of_year()
        ("getDayOfYear", Some(tz)) => ts.get_day_of_year(tz~)
        ("getDayOfWeek", None) => ts.get_day_of_week()
        ("getDayOfWeek", Some(tz)) => ts.get_day_of_week(tz~)
        ("getHours", None) => ts.get_hours()
        ("getHours", Some(tz)) => ts.get_hours(tz~)
        ("getMinutes", None) => ts.get_minutes()
        ("getMinutes", Some(tz)) => ts.get_minutes(tz~)
        ("getSeconds", None) => ts.get_seconds()
        ("getSeconds", Some(tz)) => ts.get_seconds(tz~)
        ("getMilliseconds", None) => ts.get_milliseconds()
        ("getMilliseconds", Some(tz)) => ts.get_milliseconds(tz~)
        _ => return Err(NoSuchOverload("unknown timestamp method '\{m}'"))
      }
      match res {
        Ok(n) => Ok(Int(n))
        Err(e) => Err(InvalidArgument(Debug::to_repr(e).to_string()))
      }
    }
    // Duration accessors
    (Duration(d), "getHours") if args.is_empty() => Ok(Int(d.get_hours()))
    (Duration(d), "getMinutes") if args.is_empty() => Ok(Int(d.get_minutes()))
    (Duration(d), "getSeconds") if args.is_empty() => Ok(Int(d.get_seconds()))
    (Duration(d), "getMilliseconds") if args.is_empty() =>
      Ok(Int(d.get_milliseconds()))
    _ =>
      Err(
        NoSuchOverload(
          "no matching overload for method '\{name}' on \{recv.cel_type().display()}",
        ),
      )
  }
}
