///|
/// Runtime evaluation errors defined by `cel-spec`.
#derive(Eq, Debug)
pub(all) enum RuntimeError {
  DivisionByZero(String)
  IntOverflow(String)
  NoSuchKey(String)
  NoSuchField(String)
  IndexOutOfBounds(String)
  TypeMismatch(String)
  NoSuchOverload(String)
  UndeclaredIdent(String)
  InvalidArgument(String)
  CostLimitExceeded(String)
  DepthLimitExceeded(String)
}

///|
/// Formats a `RuntimeError` into a human-readable diagnostic string.
pub fn RuntimeError::display(self : RuntimeError) -> String {
  match self {
    DivisionByZero(msg) => "division by zero: \{msg}"
    IntOverflow(msg) => "integer overflow: \{msg}"
    NoSuchKey(msg) => "no such key: \{msg}"
    NoSuchField(msg) => "no such field: \{msg}"
    IndexOutOfBounds(msg) => "index out of bounds: \{msg}"
    TypeMismatch(msg) => "type mismatch: \{msg}"
    NoSuchOverload(msg) => "no such overload: \{msg}"
    UndeclaredIdent(msg) => "undeclared identifier: \{msg}"
    InvalidArgument(msg) => "invalid argument: \{msg}"
    CostLimitExceeded(msg) => "cost limit exceeded: \{msg}"
    DepthLimitExceeded(msg) => "depth limit exceeded: \{msg}"
  }
}

///|
/// Legal CEL map keys (`bool`, `int`, `uint`, `string`).
#derive(Eq, Debug)
pub(all) enum MapKey {
  Bool(Bool)
  Int(Int64)
  Uint(UInt64)
  String(String)
}

///|
/// Compares two CEL map keys using `cel-spec` cross-type numeric equality (`1 == 1u`).
pub fn MapKey::cel_eq(self : MapKey, other : MapKey) -> Bool {
  match (self, other) {
    (Bool(a), Bool(b)) => a == b
    (String(a), String(b)) => a == b
    (Int(a), Int(b)) => a == b
    (Uint(a), Uint(b)) => a == b
    (Int(a), Uint(b)) => a >= 0L && a.reinterpret_as_uint64() == b
    (Uint(a), Int(b)) => b >= 0L && a == b.reinterpret_as_uint64()
    _ => false
  }
}

///|
/// Converts a `MapKey` into a `Value`.
pub fn MapKey::to_value(self : MapKey) -> Value {
  match self {
    Bool(b) => Value::Bool(b)
    Int(i) => Value::Int(i)
    Uint(u) => Value::Uint(u)
    String(s) => Value::String(s)
  }
}

///|
/// Runtime values across all 12 Google CEL types plus `Unknown` for partial evaluation.
#derive(Debug)
pub(all) enum Value {
  Null
  Bool(Bool)
  Int(Int64)
  Uint(UInt64)
  Double(Double)
  String(String)
  Bytes(Bytes)
  List(Array[Value])
  Map(Array[(MapKey, Value)])
  Timestamp(@chrono.Timestamp)
  Duration(@chrono.Duration)
  Type(@ast.CelType)
  Optional(Value?)
  Object(String, Array[(MapKey, Value)])
  Unknown(Array[String])
}

///|
/// Returns the runtime `@ast.CelType` of `self`.
pub fn Value::cel_type(self : Value) -> @ast.CelType {
  match self {
    Null => @ast.CelType::Null
    Bool(_) => @ast.CelType::Bool
    Int(_) => @ast.CelType::Int
    Uint(_) => @ast.CelType::Uint
    Double(_) => @ast.CelType::Double
    String(_) => @ast.CelType::String
    Bytes(_) => @ast.CelType::Bytes
    List(_) => @ast.CelType::List(@ast.Dyn)
    Map(_) => @ast.CelType::Map(@ast.Dyn, @ast.Dyn)
    Timestamp(_) => @ast.CelType::Timestamp
    Duration(_) => @ast.CelType::Duration
    Type(_) => @ast.CelType::Type
    Optional(Some(v)) => @ast.CelType::Optional(v.cel_type())
    Optional(None) => @ast.CelType::Optional(@ast.Dyn)
    Object(name, _) => @ast.CelType::Object(name)
    Unknown(_) => @ast.CelType::Dyn
  }
}

///|
/// Converts a `Value` to a `MapKey` for map lookups/indexing (`in`, `m[k]`, `m[?k]`),
/// permitting exact whole-number `Double` keys (including `-0.0` == `0`) per `cel-spec`.
pub fn Value::as_lookup_map_key(self : Value) -> MapKey? {
  match self {
    Bool(b) => Some(MapKey::Bool(b))
    Int(i) => Some(MapKey::Int(i))
    Uint(u) => Some(MapKey::Uint(u))
    String(s) => Some(MapKey::String(s))
    Double(d) =>
      if d != d || d == @double.infinity || d == @double.neg_infinity {
        None
      } else if d != @double.trunc(d) {
        None
      } else if d == 0.0 {
        Some(MapKey::Int(0L))
      } else if d >= -9223372036854775808.0 && d < 9223372036854775808.0 {
        Some(MapKey::Int(d.to_int64()))
      } else if d >= 9223372036854775808.0 && d < 18446744073709551616.0 {
        let u = (d - 9223372036854775808.0).to_int64().reinterpret_as_uint64() +
          9223372036854775808UL
        Some(MapKey::Uint(u))
      } else {
        None
      }
    _ => None
  }
}

///|
/// Converts a CEL numeric list index (`int`, `uint`, or whole-number dynamic `double` per `cel-spec`) to `Int64`.
pub fn Value::as_list_index(self : Value) -> Result[Int64, RuntimeError] {
  match self {
    Int(i) => Ok(i)
    Uint(u) =>
      if u > 9223372036854775807UL {
        Err(IndexOutOfBounds("list index \{u} out of bounds"))
      } else {
        Ok(u.reinterpret_as_int64())
      }
    Double(d) =>
      if d != d ||
        d == @double.infinity ||
        d == @double.neg_infinity ||
        d != @double.trunc(d) {
        Err(InvalidArgument("list index must be an integral number"))
      } else if d < -9223372036854775808.0 || d >= 9223372036854775808.0 {
        Err(IndexOutOfBounds("list index out of bounds"))
      } else {
        Ok(d.to_int64())
      }
    _ =>
      Err(NoSuchOverload("cannot index list with \{self.cel_type().display()}"))
  }
}

///|
/// Collects all unknown attribute paths contained inside `self` (including nested lists/maps).
pub fn collect_value_unknowns(v : Value) -> Array[String]? {
  match v {
    Unknown(ps) => Some(ps)
    List(xs) => {
      let mut acc : Array[String]? = None
      for item in xs {
        match collect_value_unknowns(item) {
          Some(ps) =>
            acc = match acc {
              Some(a) => Some(merge_unknowns(a, ps))
              None => Some(ps)
            }
          None => ()
        }
      }
      acc
    }
    Map(entries) | Object(_, entries) => {
      let mut acc : Array[String]? = None
      for pair in entries {
        match collect_value_unknowns(pair.1) {
          Some(ps) =>
            acc = match acc {
              Some(a) => Some(merge_unknowns(a, ps))
              None => Some(ps)
            }
          None => ()
        }
      }
      acc
    }
    Optional(Some(inner)) => collect_value_unknowns(inner)
    _ => None
  }
}

///|
/// Converts a `Value` to a `MapKey` if it is a legal CEL map key type.
pub fn Value::as_map_key(self : Value) -> Result[MapKey, RuntimeError] {
  match self {
    Bool(b) => Ok(MapKey::Bool(b))
    Int(i) => Ok(MapKey::Int(i))
    Uint(u) => Ok(MapKey::Uint(u))
    String(s) => Ok(MapKey::String(s))
    _ =>
      Err(
        TypeMismatch(
          "unsupported CEL map key type: \{self.cel_type().display()}",
        ),
      )
  }
}

///|
/// Looks up `key` in a CEL `Map` array using cross-type numeric key equality.
pub fn map_get(entries : Array[(MapKey, Value)], key : MapKey) -> Value? {
  for pair in entries {
    if pair.0.cel_eq(key) {
      return Some(pair.1)
    }
  }
  None
}

///|
/// Inserts or replaces `(key, val)` in a CEL map entry array.
pub fn map_set(
  entries : Array[(MapKey, Value)],
  key : MapKey,
  val : Value,
) -> Unit {
  for i in 0..<entries.length() {
    if entries[i].0.cel_eq(key) {
      entries[i] = (key, val)
      return
    }
  }
  entries.push((key, val))
}

///|
/// Exact mathematical comparison of `Int64` vs IEEE-754 `Double` (no 53-bit precision loss).
/// Returns `None` if `d` is `NaN`; otherwise `Some(-1 | 0 | 1)`.
pub fn compare_i64_double(i : Int64, d : Double) -> Int32? {
  if d != d {
    return None
  }
  if d < -9223372036854775808.0 {
    return Some(1)
  }
  if d >= 9223372036854775808.0 {
    return Some(-1)
  }
  let fl = @double.floor(d)
  let fl_i = fl.to_int64()
  if i < fl_i {
    Some(-1)
  } else if i > fl_i {
    Some(1)
  } else if d > fl {
    Some(-1)
  } else {
    Some(0)
  }
}

///|
/// Exact mathematical comparison of `UInt64` vs IEEE-754 `Double` (no 53-bit precision loss).
/// Returns `None` if `d` is `NaN`; otherwise `Some(-1 | 0 | 1)`.
pub fn compare_u64_double(u : UInt64, d : Double) -> Int32? {
  if d != d {
    return None
  }
  if d < 0.0 {
    return Some(1)
  }
  if d >= 18446744073709551616.0 {
    return Some(-1)
  }
  let fl = @double.floor(d)
  let fl_u = if fl >= 9223372036854775808.0 {
    (fl - 9223372036854775808.0).to_int64().reinterpret_as_uint64() +
    9223372036854775808UL
  } else {
    fl.to_int64().reinterpret_as_uint64()
  }
  if u < fl_u {
    Some(-1)
  } else if u > fl_u {
    Some(1)
  } else if d > fl {
    Some(-1)
  } else {
    Some(0)
  }
}

///|
fn compare_i64_u64(i : Int64, u : UInt64) -> Int32 {
  if i < 0L {
    -1
  } else {
    let iu = i.reinterpret_as_uint64()
    if iu < u {
      -1
    } else if iu > u {
      1
    } else {
      0
    }
  }
}

///|
fn compare_bytes(a : Bytes, b : Bytes) -> Int32 {
  let min_len = if a.length() < b.length() { a.length() } else { b.length() }
  for i in 0..<min_len {
    let ba = a[i].to_int()
    let bb = b[i].to_int()
    if ba < bb {
      return -1
    } else if ba > bb {
      return 1
    }
  }
  if a.length() < b.length() {
    -1
  } else if a.length() > b.length() {
    1
  } else {
    0
  }
}

///|
/// Structural and cross-type numeric equality per `cel-spec` (`1 == 1u == 1.0`, `NaN != NaN`).
pub fn cel_eq(a : Value, b : Value) -> Bool {
  match (a, b) {
    (Null, Null) => true
    (Bool(x), Bool(y)) => x == y
    (Int(x), Int(y)) => x == y
    (Uint(x), Uint(y)) => x == y
    (Double(x), Double(y)) => x == y
    (Int(x), Uint(y)) => compare_i64_u64(x, y) == 0
    (Uint(x), Int(y)) => compare_i64_u64(y, x) == 0
    (Int(x), Double(y)) => compare_i64_double(x, y) == Some(0)
    (Double(x), Int(y)) => compare_i64_double(y, x) == Some(0)
    (Uint(x), Double(y)) => compare_u64_double(x, y) == Some(0)
    (Double(x), Uint(y)) => compare_u64_double(y, x) == Some(0)
    (String(x), String(y)) => x == y
    (Bytes(x), Bytes(y)) => x == y
    (Timestamp(x), Timestamp(y)) => x == y
    (Duration(x), Duration(y)) => x == y
    (Type(x), Type(y)) =>
      match (x, y) {
        (@ast.CelType::List(_), @ast.CelType::List(_)) => true
        (@ast.CelType::Map(_, _), @ast.CelType::Map(_, _)) => true
        (@ast.CelType::Optional(_), @ast.CelType::Optional(_)) => true
        _ => x == y
      }
    (Optional(None), Optional(None)) => true
    (Optional(Some(x)), Optional(Some(y))) => cel_eq(x, y)
    (Object(nx, xs), Object(ny, ys)) => {
      if nx != ny || xs.length() != ys.length() {
        return false
      }
      for pair in xs {
        match map_get(ys, pair.0) {
          Some(yv) => if !cel_eq(pair.1, yv) { return false }
          None => return false
        }
      }
      true
    }
    (List(xs), List(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for i in 0..<xs.length() {
        if !cel_eq(xs[i], ys[i]) {
          return false
        }
      }
      true
    }
    (Map(xs), Map(ys)) => {
      if xs.length() != ys.length() {
        return false
      }
      for pair in xs {
        match map_get(ys, pair.0) {
          Some(yv) => if !cel_eq(pair.1, yv) { return false }
          None => return false
        }
      }
      true
    }
    (Unknown(xs), Unknown(ys)) => xs == ys
    _ => false
  }
}

///|
/// Orders two CEL strings by Unicode code point.
///
/// MoonBit strings are measured and compared in UTF-16 code units, so a supplementary
/// code point (a surrogate pair, e.g. U+1F600) sorts before BMP code points above
/// U+D7FF such as U+FFFD. CEL orders strings by code point instead.
pub fn cel_string_compare(a : String, b : String) -> Int32 {
  let left = a.iter()
  let right = b.iter()
  while true {
    match (left.next(), right.next()) {
      (Some(x), Some(y)) =>
        if x != y {
          return if x.to_int() < y.to_int() { -1 } else { 1 }
        }
      (Some(_), None) => return 1
      (None, Some(_)) => return -1
      (None, None) => return 0
    }
  }
  0
}

///|
pub impl Eq for Value with fn equal(self, other) {
  cel_eq(self, other)
}

///|
/// Ordering comparison per `cel-spec`. Returns `Ok(None)` for `NaN` unordered comparisons.
pub fn cel_compare(a : Value, b : Value) -> Result[Int32?, RuntimeError] {
  match (a, b) {
    (Bool(x), Bool(y)) =>
      Ok(Some(if x == y { 0 } else if !x && y { -1 } else { 1 }))
    (Int(x), Int(y)) => Ok(Some(if x < y { -1 } else if x > y { 1 } else { 0 }))
    (Uint(x), Uint(y)) =>
      Ok(Some(if x < y { -1 } else if x > y { 1 } else { 0 }))
    (Double(x), Double(y)) =>
      if x != x || y != y {
        Ok(None)
      } else {
        Ok(Some(if x < y { -1 } else if x > y { 1 } else { 0 }))
      }
    (Int(x), Uint(y)) => Ok(Some(compare_i64_u64(x, y)))
    (Uint(x), Int(y)) => Ok(Some(-compare_i64_u64(y, x)))
    (Int(x), Double(y)) => Ok(compare_i64_double(x, y))
    (Double(x), Int(y)) =>
      match compare_i64_double(y, x) {
        Some(c) => Ok(Some(-c))
        None => Ok(None)
      }
    (Uint(x), Double(y)) => Ok(compare_u64_double(x, y))
    (Double(x), Uint(y)) =>
      match compare_u64_double(y, x) {
        Some(c) => Ok(Some(-c))
        None => Ok(None)
      }
    (String(x), String(y)) => {
      let c = cel_string_compare(x, y)
      Ok(Some(if c < 0 { -1 } else if c > 0 { 1 } else { 0 }))
    }
    (Bytes(x), Bytes(y)) => Ok(Some(compare_bytes(x, y)))
    (Timestamp(x), Timestamp(y)) => Ok(Some(x.compare(y)))
    (Duration(x), Duration(y)) => Ok(Some(x.compare(y)))
    _ =>
      Err(
        NoSuchOverload(
          "cannot order \{a.cel_type().display()} and \{b.cel_type().display()}",
        ),
      )
  }
}

///|
let value_output_max_chars : Int64 = 1_048_576L

///|
fn write_str_bounded(
  s : String,
  sb : StringBuilder,
  rem_chars : Ref[Int64],
) -> Unit {
  let n = s.length().to_int64()
  if n <= rem_chars.val {
    rem_chars.val = rem_chars.val - n
    sb.write_string(s)
    return
  }
  if rem_chars.val > 0L {
    for ch in s {
      let cu : Int64 = if ch.to_int() > 0xFFFF { 2L } else { 1L }
      if cu > rem_chars.val {
        break
      }
      rem_chars.val = rem_chars.val - cu
      sb.write_char(ch)
    }
  }
  rem_chars.val = 0L
  sb.write_string("...")
}

///|
fn write_map_key_display_bounded(
  k : MapKey,
  sb : StringBuilder,
  rem_chars : Ref[Int64],
) -> Unit {
  match k {
    MapKey::Bool(true) => write_str_bounded("true", sb, rem_chars)
    MapKey::Bool(false) => write_str_bounded("false", sb, rem_chars)
    MapKey::Int(i) => write_str_bounded(i.to_string(), sb, rem_chars)
    MapKey::Uint(u) => write_str_bounded(u.to_string() + "u", sb, rem_chars)
    MapKey::String(s) => write_str_bounded(s, sb, rem_chars)
  }
}

///|
fn value_display_bounded(
  v : Value,
  sb : StringBuilder,
  depth : Int32,
  rem : Ref[Int32],
  rem_chars : Ref[Int64],
) -> Unit {
  if rem.val <= 0 || rem_chars.val <= 0L {
    sb.write_string("...")
    return
  }
  rem.val = rem.val - 1
  if depth > 64 {
    sb.write_string("...")
    return
  }
  match v {
    Null => write_str_bounded("null", sb, rem_chars)
    Bool(true) => write_str_bounded("true", sb, rem_chars)
    Bool(false) => write_str_bounded("false", sb, rem_chars)
    Int(i) => write_str_bounded(i.to_string(), sb, rem_chars)
    Uint(u) => write_str_bounded(u.to_string() + "u", sb, rem_chars)
    Double(d) => write_str_bounded(d.to_string(), sb, rem_chars)
    String(s) => write_str_bounded(s, sb, rem_chars)
    Bytes(b) => {
      if rem_chars.val < 3L {
        rem_chars.val = 0L
        sb.write_string("...")
        return
      }
      rem_chars.val = rem_chars.val - 3L
      let hex = "0123456789abcdef"
      sb.write_string("b\"")
      for i in 0..<b.length() {
        if rem_chars.val < 4L {
          rem_chars.val = 0L
          sb.write_string("...\"")
          return
        }
        rem_chars.val = rem_chars.val - 4L
        let bv = b[i].to_int()
        sb.write_string("\\x")
        sb.write_char(hex[(bv >> 4) & 0x0f].to_int().to_char().unwrap())
        sb.write_char(hex[bv & 0x0f].to_int().to_char().unwrap())
      }
      sb.write_char('"')
    }
    List(xs) => {
      sb.write_char('[')
      rem_chars.val = rem_chars.val - 2L
      for i in 0..<xs.length() {
        if i > 0 {
          sb.write_string(", ")
          rem_chars.val = rem_chars.val - 2L
        }
        if rem.val <= 0 || rem_chars.val <= 0L {
          sb.write_string("...")
          break
        }
        value_display_bounded(xs[i], sb, depth + 1, rem, rem_chars)
      }
      sb.write_char(']')
    }
    Map(entries) => {
      sb.write_char('{')
      rem_chars.val = rem_chars.val - 2L
      for i in 0..<entries.length() {
        if i > 0 {
          sb.write_string(", ")
          rem_chars.val = rem_chars.val - 2L
        }
        if rem.val <= 0 || rem_chars.val <= 0L {
          sb.write_string("...")
          break
        }
        let p = entries[i]
        write_map_key_display_bounded(p.0, sb, rem_chars)
        if rem_chars.val <= 0L {
          break
        }
        sb.write_string(": ")
        rem_chars.val = rem_chars.val - 2L
        value_display_bounded(p.1, sb, depth + 1, rem, rem_chars)
      }
      sb.write_char('}')
    }
    Timestamp(t) => write_str_bounded(t.format(), sb, rem_chars)
    Duration(d) => write_str_bounded(d.format(), sb, rem_chars)
    Type(t) => write_str_bounded(t.runtime_display(), sb, rem_chars)
    Optional(Some(inner)) => {
      write_str_bounded("optional.of(", sb, rem_chars)
      if rem_chars.val > 0L {
        value_display_bounded(inner, sb, depth + 1, rem, rem_chars)
      }
      sb.write_char(')')
      rem_chars.val = rem_chars.val - 1L
    }
    Optional(None) => write_str_bounded("optional.none()", sb, rem_chars)
    Object(name, entries) => {
      write_str_bounded(name, sb, rem_chars)
      if rem_chars.val <= 0L {
        return
      }
      sb.write_char('{')
      rem_chars.val = rem_chars.val - 2L
      for i in 0..<entries.length() {
        if i > 0 {
          sb.write_string(", ")
          rem_chars.val = rem_chars.val - 2L
        }
        if rem.val <= 0 || rem_chars.val <= 0L {
          sb.write_string("...")
          break
        }
        let p = entries[i]
        write_map_key_display_bounded(p.0, sb, rem_chars)
        if rem_chars.val <= 0L {
          break
        }
        sb.write_string(": ")
        rem_chars.val = rem_chars.val - 2L
        value_display_bounded(p.1, sb, depth + 1, rem, rem_chars)
      }
      sb.write_char('}')
    }
    Unknown(paths) => {
      write_str_bounded("Unknown(", sb, rem_chars)
      if rem_chars.val > 0L {
        for i in 0..<paths.length() {
          if i > 0 {
            sb.write_string(", ")
            rem_chars.val = rem_chars.val - 2L
          }
          if rem.val <= 0 || rem_chars.val <= 0L {
            sb.write_string("...")
            break
          }
          write_str_bounded(paths[i], sb, rem_chars)
        }
      }
      sb.write_char(')')
      rem_chars.val = rem_chars.val - 1L
    }
  }
}

///|
/// Formats a `Value` for human-readable inspection (bounded against deep/DAG OOM).
pub fn Value::display(self : Value) -> String {
  let sb = StringBuilder()
  let rem : Ref[Int32] = Ref(100_000)
  let rem_chars : Ref[Int64] = Ref(value_output_max_chars)
  value_display_bounded(self, sb, 0, rem, rem_chars)
  sb.to_string()
}

///|
/// Converts a JSON value (`@json.Json`) into a CEL `Value`
/// (exact integral JSON numbers map to `Value::Int`; fractional numbers to `Value::Double`).
pub fn Value::from_json(j : Json) -> Value {
  match j {
    Null => Value::Null
    True => Value::Bool(true)
    False => Value::Bool(false)
    Number(n, ..) => {
      let fl = @double.floor(n)
      if n == fl && n >= -9007199254740991.0 && n <= 9007199254740991.0 {
        Value::Int(n.to_int64())
      } else {
        Value::Double(n)
      }
    }
    String(s) => Value::String(s)
    Array(arr) => Value::List(arr.map(Value::from_json))
    Object(obj) => {
      let out : Array[(MapKey, Value)] = []
      for k, v in obj {
        out.push((MapKey::String(k), Value::from_json(v)))
      }
      Value::Map(out)
    }
  }
}

///|
fn value_to_json_bounded(
  v : Value,
  depth : Int32,
  rem : Ref[Int32],
  rem_chars : Ref[Int64],
) -> Json {
  if rem.val <= 0 || rem_chars.val <= 0L {
    return Json::string("<truncated>")
  }
  rem.val = rem.val - 1
  if depth > 64 {
    return Json::string("<truncated>")
  }
  match v {
    Null => {
      rem_chars.val = rem_chars.val - 4L
      Json::null()
    }
    Bool(b) => {
      rem_chars.val = rem_chars.val - (if b { 4L } else { 5L })
      Json::boolean(b)
    }
    Int(i) => {
      rem_chars.val = rem_chars.val - 12L
      Json::number(i.to_double())
    }
    Uint(u) => {
      rem_chars.val = rem_chars.val - 12L
      Json::number(u.to_double())
    }
    Double(d) => {
      rem_chars.val = rem_chars.val - 12L
      Json::number(d)
    }
    String(s) => {
      let cost = s.length().to_int64() + 2L
      if cost > rem_chars.val {
        rem_chars.val = 0L
        Json::string("<truncated>")
      } else {
        rem_chars.val = rem_chars.val - cost
        Json::string(s)
      }
    }
    Bytes(b) => {
      let enc_len = if b.length() == 0 {
        0L
      } else {
        (b.length().to_int64() + 2L) / 3L * 4L
      }
      if enc_len + 2L > rem_chars.val {
        rem_chars.val = 0L
        Json::string("<truncated>")
      } else {
        rem_chars.val = rem_chars.val - (enc_len + 2L)
        Json::string(base64_encode(b[:]))
      }
    }
    List(xs) => {
      rem_chars.val = rem_chars.val - 2L
      let arr : Array[Json] = []
      for i in 0..<xs.length() {
        if i > 0 {
          rem_chars.val = rem_chars.val - 1L
        }
        if rem.val <= 0 || rem_chars.val <= 0L {
          arr.push(Json::string("<truncated>"))
          break
        }
        arr.push(value_to_json_bounded(xs[i], depth + 1, rem, rem_chars))
      }
      Json::array(arr)
    }
    Map(entries) | Object(_, entries) => {
      rem_chars.val = rem_chars.val - 2L
      let obj : Map[String, Json] = Map([])
      for p in entries {
        if rem.val <= 0 || rem_chars.val <= 0L {
          obj["$truncated"] = Json::boolean(true)
          break
        }
        let k_str = match p.0 {
          MapKey::String(s) => s
          MapKey::Int(i) => i.to_string()
          MapKey::Uint(u) => u.to_string()
          MapKey::Bool(b) => b.to_string()
        }
        let k_cost = k_str.length().to_int64() + 4L
        if k_cost > rem_chars.val {
          rem_chars.val = 0L
          obj["$truncated"] = Json::boolean(true)
          break
        }
        rem_chars.val = rem_chars.val - k_cost
        obj[k_str] = value_to_json_bounded(p.1, depth + 1, rem, rem_chars)
      }
      Json::object(obj)
    }
    Timestamp(t) => {
      let s = t.format()
      let cost = s.length().to_int64() + 2L
      if cost > rem_chars.val {
        rem_chars.val = 0L
        Json::string("<truncated>")
      } else {
        rem_chars.val = rem_chars.val - cost
        Json::string(s)
      }
    }
    Duration(d) => {
      let s = d.format()
      let cost = s.length().to_int64() + 2L
      if cost > rem_chars.val {
        rem_chars.val = 0L
        Json::string("<truncated>")
      } else {
        rem_chars.val = rem_chars.val - cost
        Json::string(s)
      }
    }
    Type(t) => {
      let s = t.runtime_display()
      let cost = s.length().to_int64() + 2L
      if cost > rem_chars.val {
        rem_chars.val = 0L
        Json::string("<truncated>")
      } else {
        rem_chars.val = rem_chars.val - cost
        Json::string(s)
      }
    }
    Optional(Some(inner)) =>
      value_to_json_bounded(inner, depth + 1, rem, rem_chars)
    Optional(None) => {
      rem_chars.val = rem_chars.val - 4L
      Json::null()
    }
    Unknown(paths) => {
      rem_chars.val = rem_chars.val - 14L
      let arr : Array[Json] = []
      for p in paths {
        let cost = p.length().to_int64() + 3L
        if rem.val <= 0 || rem_chars.val <= 0L || cost > rem_chars.val {
          rem_chars.val = 0L
          arr.push(Json::string("<truncated>"))
          break
        }
        rem.val = rem.val - 1
        rem_chars.val = rem_chars.val - cost
        arr.push(Json::string(p))
      }
      Json::object(Map([("$unknown", Json::array(arr))]))
    }
  }
}

///|
/// Converts a CEL `Value` into a standard JSON value for serialization (bounded against deep/DAG OOM).
pub fn Value::to_json(self : Value) -> Json {
  let rem : Ref[Int32] = Ref(100_000)
  let rem_chars : Ref[Int64] = Ref(value_output_max_chars)
  value_to_json_bounded(self, 0, rem, rem_chars)
}

///|
/// Merges two unknown path lists into a sorted deduplicated set.
pub fn merge_unknowns(a : Array[String], b : Array[String]) -> Array[String] {
  let seen : Map[String, Bool] = Map([])
  let out : Array[String] = []
  for s in a {
    if !seen.contains(s) {
      seen[s] = true
      out.push(s)
    }
  }
  for s in b {
    if !seen.contains(s) {
      seen[s] = true
      out.push(s)
    }
  }
  out.sort_by(fn(x, y) { cel_string_compare(x, y) })
  out
}
