///|
/// Message schema lookup, default values, proto2/proto3 presence, oneofs, and Any wire codec.

///|
fn EvalState::lookup_message(
  self : EvalState,
  type_name : String,
) -> @ast.MessageSchema? {
  let root_q = type_name.has_prefix(".")
  let clean = strip_leading_dot(type_name)
  if root_q {
    return self.activation.registry.messages.get(clean)
  }
  for cand in container_candidates(self.activation.container, clean) {
    match self.activation.registry.messages.get(cand) {
      Some(ms) => return Some(ms)
      None => ()
    }
  }
  None
}

///|
fn EvalState::lookup_enum_member(
  self : EvalState,
  full_path : String,
  root_qualified : Bool,
) -> (String, Int64, Bool)? {
  let clean = strip_leading_dot(full_path)
  let cands = if root_qualified {
    [clean]
  } else {
    container_candidates(self.activation.container, clean)
  }
  for cand in cands {
    match cand.rev_find(".") {
      Some(dot_idx) => {
        let enum_name = cand[:dot_idx].to_owned()
        let entry_name = cand[dot_idx + 1:].to_owned()
        match self.activation.registry.enums.get(enum_name) {
          Some(es) =>
            match es.values.get(entry_name) {
              Some(v) => return Some((enum_name, v, true))
              None => return Some((enum_name, 0L, false))
            }
          None => ()
        }
      }
      None => ()
    }
  }
  None
}

///|
fn EvalState::lookup_extension(
  self : EvalState,
  ext_path : String,
  extendee : String,
  root_qualified : Bool,
) -> @ast.ExtensionSchema? {
  let clean = strip_leading_dot(ext_path)
  let clean_ext = strip_leading_dot(extendee)
  let cands = if root_qualified {
    [clean]
  } else {
    container_candidates(self.activation.container, clean)
  }
  for cand in cands {
    match self.activation.registry.extensions.get(cand) {
      Some(ext) if ext.extendee == clean_ext => return Some(ext)
      _ => ()
    }
  }
  None
}

///|
fn EvalState::lookup_message_field(
  self : EvalState,
  schema : @ast.MessageSchema,
  field : String,
) -> @ast.FieldSchema? {
  match schema.fields.get(field) {
    Some(f) => Some(f)
    None =>
      if field.contains(".") {
        self.lookup_extension(field, schema.name, true).map(fn(e) { e.field })
      } else {
        None
      }
  }
}

///|
fn default_scalar_value(sk : @ast.ScalarKind) -> Value {
  match sk {
    Bool => Value::Bool(false)
    Int32 | Int64 | Sint32 | Sint64 | Sfixed32 | Sfixed64 | Enum(_) =>
      Value::Int(0L)
    Uint32 | Uint64 | Fixed32 | Fixed64 => Value::Uint(0UL)
    Float | Double => Value::Double(0.0)
    String => Value::String("")
    Bytes => Value::Bytes(b"")
  }
}

///|
fn default_value_for_field(f : @ast.FieldSchema) -> Value {
  match f.default_value {
    Bool(b) => Value::Bool(b)
    Int(i) => Value::Int(i)
    Uint(u) => Value::Uint(u)
    Double(d) => Value::Double(d)
    String(s) => Value::String(s)
    Bytes(b) => Value::Bytes(b)
    Zero =>
      match f.kind {
        Scalar(sk) => default_scalar_value(sk)
        Wrapper(_) => Value::Null
        Repeated(_) => Value::List([])
        Map(_, _) => Value::Map([])
        Message("google.protobuf.Timestamp") =>
          Value::Timestamp(@chrono.Timestamp::new(0L, 0).unwrap())
        Message("google.protobuf.Duration") =>
          Value::Duration(@chrono.Duration::new(0L, 0).unwrap())
        Message("google.protobuf.Struct") | Message("google.protobuf.Empty") =>
          Value::Map([])
        Message("google.protobuf.ListValue") => Value::List([])
        Message("google.protobuf.Value")
        | Message("google.protobuf.NullValue")
        | Message("google.protobuf.Any") => Value::Null
        Message("google.protobuf.FieldMask") =>
          Value::Object("google.protobuf.FieldMask", [
            (MapKey::String("paths"), Value::List([])),
          ])
        Message(nested_name) => Value::Object(nested_name, [])
      }
  }
}

///|
fn is_scalar_zero(sk : @ast.ScalarKind, v : Value) -> Bool {
  match (sk, v) {
    (Bool, Value::Bool(b)) => !b
    (
      Int32
      | Int64
      | Sint32
      | Sint64
      | Sfixed32
      | Sfixed64
      | Enum(_),
      Value::Int(i),
    ) => i == 0L
    (Uint32 | Uint64 | Fixed32 | Fixed64, Value::Uint(u)) => u == 0UL
    (Float | Double, Value::Double(d)) => d == 0.0
    (String, Value::String(s)) => s.is_empty()
    (Bytes, Value::Bytes(b)) => b.length() == 0
    (_, Value::Null) => true
    _ => false
  }
}

///|
fn is_message_field_present(
  f : @ast.FieldSchema,
  entries : Array[(MapKey, Value)],
) -> Bool {
  match map_get(entries, MapKey::String(f.name)) {
    None => false
    Some(v) =>
      match f.presence {
        Explicit => true
        Implicit =>
          match f.kind {
            Scalar(sk) => !is_scalar_zero(sk, v)
            Message("google.protobuf.NullValue") => false
            _ => true
          }
        Collection =>
          match v {
            Value::List(xs) => !xs.is_empty()
            Value::Map(ms) => !ms.is_empty()
            _ => false
          }
      }
  }
}

///|
fn is_message_zero(
  schema : @ast.MessageSchema,
  entries : Array[(MapKey, Value)],
) -> Bool {
  for _, f in schema.fields {
    if is_message_field_present(f, entries) {
      return false
    }
  }
  entries.is_empty()
}

///|
fn validate_scalar_value(
  sk : @ast.ScalarKind,
  val : Value,
  field_name : String,
) -> Result[Value, RuntimeError] {
  match (sk, val) {
    (Bool, Value::Bool(b)) => Ok(Value::Bool(b))
    (Int32 | Sint32 | Sfixed32 | Enum(_), Value::Int(i)) =>
      if i < -2147483648L || i > 2147483647L {
        Err(IntOverflow("field '\{field_name}' out of 32-bit signed range"))
      } else {
        Ok(Value::Int(i))
      }
    (Int64 | Sint64 | Sfixed64, Value::Int(i)) => Ok(Value::Int(i))
    (Uint32 | Fixed32, Value::Uint(u)) =>
      if u > 4294967295UL {
        Err(IntOverflow("field '\{field_name}' out of 32-bit unsigned range"))
      } else {
        Ok(Value::Uint(u))
      }
    (Uint64 | Fixed64, Value::Uint(u)) => Ok(Value::Uint(u))
    (Float, Value::Double(d)) =>
      Ok(Value::Double(Float::from_double(d).to_double()))
    (Float, Value::Int(i)) =>
      Ok(Value::Double(Float::from_double(i.to_double()).to_double()))
    (Double, Value::Double(d)) => Ok(Value::Double(d))
    (Double, Value::Int(i)) => Ok(Value::Double(i.to_double()))
    (String, Value::String(s)) => Ok(Value::String(s))
    (Bytes, Value::Bytes(b)) => Ok(Value::Bytes(b))
    _ =>
      Err(
        TypeMismatch(
          "field '\{field_name}' type mismatch, got \{val.cel_type().display()}",
        ),
      )
  }
}

///|
fn value_to_pb_json_value(v : Value) -> Result[Value, RuntimeError] {
  match v {
    Value::Null => Ok(Value::Null)
    Value::Bool(b) => Ok(Value::Bool(b))
    Value::Int(i) =>
      if i >= -9007199254740991L && i <= 9007199254740991L {
        Ok(Value::Double(i.to_double()))
      } else {
        Ok(Value::String(i.to_string()))
      }
    Value::Uint(u) =>
      if u <= 9007199254740991UL {
        Ok(Value::Double(u.to_double()))
      } else {
        Ok(Value::String(u.to_string()))
      }
    Value::Double(d) =>
      if d.is_nan() {
        Ok(Value::String("NaN"))
      } else if d == @double.infinity {
        Ok(Value::String("Infinity"))
      } else if d == @double.neg_infinity {
        Ok(Value::String("-Infinity"))
      } else {
        Ok(Value::Double(d))
      }
    Value::String(s) => Ok(Value::String(s))
    Value::Bytes(b) => Ok(Value::String(base64_encode(b[:])))
    Value::Timestamp(ts) => Ok(Value::String(ts.format()))
    Value::Duration(d) => Ok(Value::String(d.format()))
    Value::List(xs) => {
      let out : Array[Value] = []
      for item in xs {
        match value_to_pb_json_value(item) {
          Ok(cv) => out.push(cv)
          Err(e) => return Err(e)
        }
      }
      Ok(Value::List(out))
    }
    Value::Map(entries) => {
      let out : Array[(MapKey, Value)] = []
      for pair in entries {
        match pair.0 {
          MapKey::String(_) =>
            match value_to_pb_json_value(pair.1) {
              Ok(cv) => map_set(out, pair.0, cv)
              Err(e) => return Err(e)
            }
          _ =>
            return Err(
              TypeMismatch("google.protobuf.Struct keys must be string"),
            )
        }
      }
      Ok(Value::Map(out))
    }
    Value::Object("google.protobuf.FieldMask", entries) =>
      match map_get(entries, MapKey::String("paths")) {
        Some(Value::List(xs)) => {
          let parts : Array[String] = []
          for item in xs {
            match item {
              Value::String(s) => parts.push(s)
              _ => return Err(TypeMismatch("FieldMask.paths must be strings"))
            }
          }
          Ok(Value::String(parts.join(",")))
        }
        _ => Ok(Value::String(""))
      }
    Value::Object("google.protobuf.Empty", _) => Ok(Value::Map([]))
    Value::Object(_, entries) => {
      let out : Array[(MapKey, Value)] = []
      for pair in entries {
        match value_to_pb_json_value(pair.1) {
          Ok(cv) => map_set(out, pair.0, cv)
          Err(e) => return Err(e)
        }
      }
      Ok(Value::Map(out))
    }
    other =>
      Err(
        TypeMismatch(
          "cannot convert \{other.cel_type().display()} to google.protobuf.Value",
        ),
      )
  }
}

///|
fn write_varint_u64(buf : @buffer.Buffer, v_in : UInt64) -> Unit {
  let mut v = v_in
  while v >= 0x80UL {
    buf.write_byte(((v & 0x7fUL) | 0x80UL).to_byte())
    v = v >> 7
  }
  buf.write_byte((v & 0x7fUL).to_byte())
}

///|
fn write_varint_i64(buf : @buffer.Buffer, v : Int64) -> Unit {
  write_varint_u64(buf, v.reinterpret_as_uint64())
}

///|
fn write_tag(
  buf : @buffer.Buffer,
  field_num : Int32,
  wire_type : Int32,
) -> Unit {
  let tag = (field_num.to_int64() << 3) | wire_type.to_int64()
  write_varint_u64(buf, tag.reinterpret_as_uint64())
}

///|
fn write_fixed32(buf : @buffer.Buffer, v : UInt32) -> Unit {
  buf.write_byte((v & 0xffU).to_byte())
  buf.write_byte(((v >> 8) & 0xffU).to_byte())
  buf.write_byte(((v >> 16) & 0xffU).to_byte())
  buf.write_byte(((v >> 24) & 0xffU).to_byte())
}

///|
fn write_fixed64(buf : @buffer.Buffer, v : UInt64) -> Unit {
  for i in 0..<8 {
    buf.write_byte(((v >> (i * 8)) & 0xffUL).to_byte())
  }
}

///|
fn zigzag32(n : Int64) -> UInt64 {
  let x = n.to_int()
  ((x << 1) ^ (x >> 31)).reinterpret_as_uint().to_uint64()
}

///|
fn zigzag64(n : Int64) -> UInt64 {
  ((n << 1) ^ (n >> 63)).reinterpret_as_uint64()
}

///|
fn unzigzag32(u : UInt64) -> Int64 {
  let x = u.to_uint()
  let signed = (x >> 1).reinterpret_as_int() ^ -(x & 1U).reinterpret_as_int()
  signed.to_int64()
}

///|
fn unzigzag64(u : UInt64) -> Int64 {
  let shifted = (u >> 1).reinterpret_as_int64()
  let mask = -(u & 1UL).reinterpret_as_int64()
  shifted ^ mask
}

///|
fn read_varint(
  bytes : Bytes,
  pos : Int32,
) -> Result[(UInt64, Int32), RuntimeError] {
  let mut p = pos
  let mut res = 0UL
  let mut shift = 0
  while p < bytes.length() {
    let b = bytes[p].to_int()
    p = p + 1
    res = res | ((b & 0x7f).to_uint64() << shift)
    if (b & 0x80) == 0 {
      return Ok((res, p))
    }
    shift = shift + 7
    if shift >= 64 {
      return Err(InvalidArgument("malformed protobuf varint"))
    }
  }
  Err(InvalidArgument("truncated protobuf varint"))
}

///|
fn read_fixed32(
  bytes : Bytes,
  pos : Int32,
) -> Result[(UInt32, Int32), RuntimeError] {
  if pos + 4 > bytes.length() {
    return Err(InvalidArgument("truncated protobuf fixed32"))
  }
  let mut v = 0U
  for i in 0..<4 {
    v = v | (bytes[pos + i].to_int().reinterpret_as_uint() << (i * 8))
  }
  Ok((v, pos + 4))
}

///|
fn read_fixed64(
  bytes : Bytes,
  pos : Int32,
) -> Result[(UInt64, Int32), RuntimeError] {
  if pos + 8 > bytes.length() {
    return Err(InvalidArgument("truncated protobuf fixed64"))
  }
  let mut v = 0UL
  for i in 0..<8 {
    v = v | (bytes[pos + i].to_uint64() << (i * 8))
  }
  Ok((v, pos + 8))
}

///|
fn bytes_slice(bytes : Bytes, start : Int32, end : Int32) -> Bytes {
  let buf = @buffer.Buffer(capacity=end - start)
  buf.write_bytesview(bytes[start:end])
  buf.to_bytes()
}

///|
fn encode_scalar_field(
  buf : @buffer.Buffer,
  sk : @ast.ScalarKind,
  v : Value,
) -> Result[Unit, RuntimeError] {
  match (sk, v) {
    (Bool, Value::Bool(b)) => write_varint_u64(buf, if b { 1UL } else { 0UL })
    (Int32 | Int64 | Enum(_), Value::Int(i)) => write_varint_i64(buf, i)
    (Sint32, Value::Int(i)) => write_varint_u64(buf, zigzag32(i))
    (Sint64, Value::Int(i)) => write_varint_u64(buf, zigzag64(i))
    (Uint32 | Uint64, Value::Uint(u)) => write_varint_u64(buf, u)
    (Fixed32, Value::Uint(u)) => write_fixed32(buf, u.to_uint())
    (Sfixed32, Value::Int(i)) =>
      write_fixed32(buf, i.to_int().reinterpret_as_uint())
    (Float, Value::Double(d)) =>
      write_fixed32(buf, Float::from_double(d).reinterpret_as_uint())
    (Fixed64, Value::Uint(u)) => write_fixed64(buf, u)
    (Sfixed64, Value::Int(i)) => write_fixed64(buf, i.reinterpret_as_uint64())
    (Double, Value::Double(d)) => write_fixed64(buf, d.reinterpret_as_uint64())
    (String, Value::String(s)) => {
      let sb = @utf8.encode(s[:])
      write_varint_u64(buf, sb.length().to_uint64())
      buf.write_bytesview(sb[:])
    }
    (Bytes, Value::Bytes(b)) => {
      write_varint_u64(buf, b.length().to_uint64())
      buf.write_bytesview(b[:])
    }
    _ => return Err(TypeMismatch("cannot encode scalar field"))
  }
  Ok(())
}

///|
fn encode_pb_json_value(v : Value) -> Result[Bytes, RuntimeError] {
  let buf = @buffer.Buffer(capacity=32)
  match v {
    Value::Null => {
      write_tag(buf, 1, 0)
      write_varint_u64(buf, 0UL)
    }
    Value::Double(d) => {
      write_tag(buf, 2, 1)
      write_fixed64(buf, d.reinterpret_as_uint64())
    }
    Value::Int(i) =>
      if i >= -9007199254740991L && i <= 9007199254740991L {
        write_tag(buf, 2, 1)
        write_fixed64(buf, i.to_double().reinterpret_as_uint64())
      } else {
        let sb = @utf8.encode(i.to_string()[:])
        write_tag(buf, 3, 2)
        write_varint_u64(buf, sb.length().to_uint64())
        buf.write_bytesview(sb[:])
      }
    Value::Uint(u) =>
      if u <= 9007199254740991UL {
        write_tag(buf, 2, 1)
        write_fixed64(buf, u.to_double().reinterpret_as_uint64())
      } else {
        let sb = @utf8.encode(u.to_string()[:])
        write_tag(buf, 3, 2)
        write_varint_u64(buf, sb.length().to_uint64())
        buf.write_bytesview(sb[:])
      }
    Value::String(s) => {
      let sb = @utf8.encode(s[:])
      write_tag(buf, 3, 2)
      write_varint_u64(buf, sb.length().to_uint64())
      buf.write_bytesview(sb[:])
    }
    Value::Bool(b) => {
      write_tag(buf, 4, 0)
      write_varint_u64(buf, if b { 1UL } else { 0UL })
    }
    Value::Map(entries) => {
      let sub = match encode_pb_struct(entries) {
        Ok(b) => b
        Err(e) => return Err(e)
      }
      write_tag(buf, 5, 2)
      write_varint_u64(buf, sub.length().to_uint64())
      buf.write_bytesview(sub[:])
    }
    Value::List(xs) => {
      let sub = match encode_pb_list_value(xs) {
        Ok(b) => b
        Err(e) => return Err(e)
      }
      write_tag(buf, 6, 2)
      write_varint_u64(buf, sub.length().to_uint64())
      buf.write_bytesview(sub[:])
    }
    other =>
      match value_to_pb_json_value(other) {
        Ok(cv) => return encode_pb_json_value(cv)
        Err(e) => return Err(e)
      }
  }
  Ok(buf.to_bytes())
}

///|
fn encode_pb_list_value(xs : Array[Value]) -> Result[Bytes, RuntimeError] {
  let buf = @buffer.Buffer(capacity=32)
  for item in xs {
    let eb = match encode_pb_json_value(item) {
      Ok(b) => b
      Err(e) => return Err(e)
    }
    write_tag(buf, 1, 2)
    write_varint_u64(buf, eb.length().to_uint64())
    buf.write_bytesview(eb[:])
  }
  Ok(buf.to_bytes())
}

///|
fn encode_pb_struct(
  entries : Array[(MapKey, Value)],
) -> Result[Bytes, RuntimeError] {
  let buf = @buffer.Buffer(capacity=32)
  for pair in entries {
    let kstr = match pair.0 {
      MapKey::String(s) => s
      _ => return Err(TypeMismatch("Struct keys must be string"))
    }
    let entry_buf = @buffer.Buffer(capacity=32)
    let kb = @utf8.encode(kstr[:])
    write_tag(entry_buf, 1, 2)
    write_varint_u64(entry_buf, kb.length().to_uint64())
    entry_buf.write_bytesview(kb[:])
    let vb = match encode_pb_json_value(pair.1) {
      Ok(b) => b
      Err(e) => return Err(e)
    }
    write_tag(entry_buf, 2, 2)
    write_varint_u64(entry_buf, vb.length().to_uint64())
    entry_buf.write_bytesview(vb[:])
    let eb = entry_buf.to_bytes()
    write_tag(buf, 1, 2)
    write_varint_u64(buf, eb.length().to_uint64())
    buf.write_bytesview(eb[:])
  }
  Ok(buf.to_bytes())
}

///|
fn encode_message_wire(
  type_name : String,
  entries : Array[(MapKey, Value)],
  registry : @ast.SchemaRegistry,
) -> Result[Bytes, RuntimeError] {
  let clean = strip_leading_dot(type_name)
  let schema = match registry.messages.get(clean) {
    Some(s) => s
    None =>
      return Err(
        InvalidArgument("cannot serialize unregistered message '\{clean}'"),
      )
  }
  let buf = @buffer.Buffer(capacity=64)
  for pair in entries {
    let fname = match pair.0 {
      MapKey::String(s) => s
      _ => continue
    }
    let f = match schema.fields.get(fname) {
      Some(fs) => fs
      None => continue
    }
    if f.number <= 0 {
      continue
    }
    match f.kind {
      Scalar(sk) => {
        write_tag(buf, f.number, sk.wire_type())
        match encode_scalar_field(buf, sk, pair.1) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      Wrapper(sk) => {
        let sub = @buffer.Buffer(capacity=16)
        write_tag(sub, 1, sk.wire_type())
        match encode_scalar_field(sub, sk, pair.1) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        let sb = sub.to_bytes()
        write_tag(buf, f.number, 2)
        write_varint_u64(buf, sb.length().to_uint64())
        buf.write_bytesview(sb[:])
      }
      Message(mname) => {
        let sub_res = match (mname, pair.1) {
          ("google.protobuf.Timestamp", Value::Timestamp(ts)) => {
            let sub = @buffer.Buffer(capacity=16)
            if ts.seconds != 0L {
              write_tag(sub, 1, 0)
              write_varint_i64(sub, ts.seconds)
            }
            if ts.nanos != 0 {
              write_tag(sub, 2, 0)
              write_varint_i64(sub, ts.nanos.to_int64())
            }
            Ok(sub.to_bytes())
          }
          ("google.protobuf.Duration", Value::Duration(d)) => {
            let sub = @buffer.Buffer(capacity=16)
            if d.seconds != 0L {
              write_tag(sub, 1, 0)
              write_varint_i64(sub, d.seconds)
            }
            if d.nanos != 0 {
              write_tag(sub, 2, 0)
              write_varint_i64(sub, d.nanos.to_int64())
            }
            Ok(sub.to_bytes())
          }
          ("google.protobuf.Value", v) => encode_pb_json_value(v)
          ("google.protobuf.Struct", Value::Map(m)) => encode_pb_struct(m)
          ("google.protobuf.ListValue", Value::List(xs)) =>
            encode_pb_list_value(xs)
          ("google.protobuf.Any", Value::Object("google.protobuf.Any", ae)) => {
            let sub = @buffer.Buffer(capacity=32)
            match map_get(ae, MapKey::String("type_url")) {
              Some(Value::String(tu)) if !tu.is_empty() => {
                let tb = @utf8.encode(tu[:])
                write_tag(sub, 1, 2)
                write_varint_u64(sub, tb.length().to_uint64())
                sub.write_bytesview(tb[:])
              }
              _ => ()
            }
            match map_get(ae, MapKey::String("value")) {
              Some(Value::Bytes(vb)) if vb.length() > 0 => {
                write_tag(sub, 2, 2)
                write_varint_u64(sub, vb.length().to_uint64())
                sub.write_bytesview(vb[:])
              }
              _ => ()
            }
            Ok(sub.to_bytes())
          }
          (_, Value::Object(oname, oentries)) =>
            encode_message_wire(oname, oentries, registry)
          _ => Err(TypeMismatch("cannot encode message field '\{fname}'"))
        }
        match sub_res {
          Ok(sb) => {
            write_tag(buf, f.number, 2)
            write_varint_u64(buf, sb.length().to_uint64())
            buf.write_bytesview(sb[:])
          }
          Err(e) => return Err(e)
        }
      }
      Repeated(_) | Map(_, _) => ()
    }
  }
  Ok(buf.to_bytes())
}

///|
fn pack_any_value(
  val : Value,
  registry : @ast.SchemaRegistry,
) -> Result[Value, RuntimeError] {
  match val {
    Value::Object("google.protobuf.Any", _) => Ok(val)
    Value::Bool(b) => {
      let buf = @buffer.Buffer(capacity=4)
      if b {
        write_tag(buf, 1, 0)
        write_varint_u64(buf, 1UL)
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.BoolValue"),
          ),
          (MapKey::String("value"), Value::Bytes(buf.to_bytes())),
        ]),
      )
    }
    Value::Int(i) => {
      let buf = @buffer.Buffer(capacity=12)
      if i != 0L {
        write_tag(buf, 1, 0)
        write_varint_i64(buf, i)
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.Int64Value"),
          ),
          (MapKey::String("value"), Value::Bytes(buf.to_bytes())),
        ]),
      )
    }
    Value::Uint(u) => {
      let buf = @buffer.Buffer(capacity=12)
      if u != 0UL {
        write_tag(buf, 1, 0)
        write_varint_u64(buf, u)
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.UInt64Value"),
          ),
          (MapKey::String("value"), Value::Bytes(buf.to_bytes())),
        ]),
      )
    }
    Value::Double(d) => {
      let buf = @buffer.Buffer(capacity=10)
      if d != 0.0 {
        write_tag(buf, 1, 1)
        write_fixed64(buf, d.reinterpret_as_uint64())
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.DoubleValue"),
          ),
          (MapKey::String("value"), Value::Bytes(buf.to_bytes())),
        ]),
      )
    }
    Value::String(s) => {
      let buf = @buffer.Buffer(capacity=s.length() + 4)
      if !s.is_empty() {
        write_tag(buf, 1, 2)
        let sb = @utf8.encode(s[:])
        write_varint_u64(buf, sb.length().to_uint64())
        buf.write_bytesview(sb[:])
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.StringValue"),
          ),
          (MapKey::String("value"), Value::Bytes(buf.to_bytes())),
        ]),
      )
    }
    Value::Bytes(b) => {
      let buf = @buffer.Buffer(capacity=b.length() + 4)
      if b.length() > 0 {
        write_tag(buf, 1, 2)
        write_varint_u64(buf, b.length().to_uint64())
        buf.write_bytesview(b[:])
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.BytesValue"),
          ),
          (MapKey::String("value"), Value::Bytes(buf.to_bytes())),
        ]),
      )
    }
    Value::Null => {
      let vb = match encode_pb_json_value(Value::Null) {
        Ok(b) => b
        Err(e) => return Err(e)
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.Value"),
          ),
          (MapKey::String("value"), Value::Bytes(vb)),
        ]),
      )
    }
    Value::List(xs) => {
      let vb = match encode_pb_list_value(xs) {
        Ok(b) => b
        Err(e) => return Err(e)
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.ListValue"),
          ),
          (MapKey::String("value"), Value::Bytes(vb)),
        ]),
      )
    }
    Value::Map(m) => {
      let vb = match encode_pb_struct(m) {
        Ok(b) => b
        Err(e) => return Err(e)
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.Struct"),
          ),
          (MapKey::String("value"), Value::Bytes(vb)),
        ]),
      )
    }
    Value::Timestamp(ts) => {
      let buf = @buffer.Buffer(capacity=16)
      if ts.seconds != 0L {
        write_tag(buf, 1, 0)
        write_varint_i64(buf, ts.seconds)
      }
      if ts.nanos != 0 {
        write_tag(buf, 2, 0)
        write_varint_i64(buf, ts.nanos.to_int64())
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.Timestamp"),
          ),
          (MapKey::String("value"), Value::Bytes(buf.to_bytes())),
        ]),
      )
    }
    Value::Duration(d) => {
      let buf = @buffer.Buffer(capacity=16)
      if d.seconds != 0L {
        write_tag(buf, 1, 0)
        write_varint_i64(buf, d.seconds)
      }
      if d.nanos != 0 {
        write_tag(buf, 2, 0)
        write_varint_i64(buf, d.nanos.to_int64())
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/google.protobuf.Duration"),
          ),
          (MapKey::String("value"), Value::Bytes(buf.to_bytes())),
        ]),
      )
    }
    Value::Object(name, entries) => {
      let clean = strip_leading_dot(name)
      let wb = match encode_message_wire(clean, entries, registry) {
        Ok(b) => b
        Err(e) => return Err(e)
      }
      Ok(
        Value::Object("google.protobuf.Any", [
          (
            MapKey::String("type_url"),
            Value::String("type.googleapis.com/" + clean),
          ),
          (MapKey::String("value"), Value::Bytes(wb)),
        ]),
      )
    }
    other =>
      Err(
        TypeMismatch(
          "cannot pack \{other.cel_type().display()} into google.protobuf.Any",
        ),
      )
  }
}

///|
fn decode_scalar_wire(
  sk : @ast.ScalarKind,
  wire_type : Int32,
  bytes : Bytes,
  pos : Int32,
) -> Result[(Value, Int32), RuntimeError] {
  match (sk, wire_type) {
    (Bool, 0) =>
      match read_varint(bytes, pos) {
        Ok((u, np)) => Ok((Value::Bool(u != 0UL), np))
        Err(e) => Err(e)
      }
    (Int32 | Enum(_), 0) =>
      match read_varint(bytes, pos) {
        Ok((u, np)) =>
          Ok((Value::Int(u.reinterpret_as_int64().to_int().to_int64()), np))
        Err(e) => Err(e)
      }
    (Int64, 0) =>
      match read_varint(bytes, pos) {
        Ok((u, np)) => Ok((Value::Int(u.reinterpret_as_int64()), np))
        Err(e) => Err(e)
      }
    (Sint32, 0) =>
      match read_varint(bytes, pos) {
        Ok((u, np)) => Ok((Value::Int(unzigzag32(u)), np))
        Err(e) => Err(e)
      }
    (Sint64, 0) =>
      match read_varint(bytes, pos) {
        Ok((u, np)) => Ok((Value::Int(unzigzag64(u)), np))
        Err(e) => Err(e)
      }
    (Uint32, 0) =>
      match read_varint(bytes, pos) {
        Ok((u, np)) => Ok((Value::Uint(u & 0xffffffffUL), np))
        Err(e) => Err(e)
      }
    (Uint64, 0) =>
      match read_varint(bytes, pos) {
        Ok((u, np)) => Ok((Value::Uint(u), np))
        Err(e) => Err(e)
      }
    (Fixed32, 5) =>
      match read_fixed32(bytes, pos) {
        Ok((u, np)) => Ok((Value::Uint(u.to_uint64()), np))
        Err(e) => Err(e)
      }
    (Sfixed32, 5) =>
      match read_fixed32(bytes, pos) {
        Ok((u, np)) => Ok((Value::Int(u.reinterpret_as_int().to_int64()), np))
        Err(e) => Err(e)
      }
    (Float, 5) =>
      match read_fixed32(bytes, pos) {
        Ok((u, np)) =>
          Ok((Value::Double(Float::reinterpret_from_uint(u).to_double()), np))
        Err(e) => Err(e)
      }
    (Fixed64, 1) =>
      match read_fixed64(bytes, pos) {
        Ok((u, np)) => Ok((Value::Uint(u), np))
        Err(e) => Err(e)
      }
    (Sfixed64, 1) =>
      match read_fixed64(bytes, pos) {
        Ok((u, np)) => Ok((Value::Int(u.reinterpret_as_int64()), np))
        Err(e) => Err(e)
      }
    (Double, 1) =>
      match read_fixed64(bytes, pos) {
        Ok((u, np)) => Ok((Value::Double(u.reinterpret_as_double()), np))
        Err(e) => Err(e)
      }
    (String, 2) =>
      match read_varint(bytes, pos) {
        Ok((len_u, np)) => {
          let len = len_u.to_int()
          if len < 0 || np + len > bytes.length() {
            return Err(InvalidArgument("truncated protobuf string"))
          }
          let slice = bytes_slice(bytes, np, np + len)
          let s = @utf8.decode(slice[:]) catch {
            _ => return Err(InvalidArgument("invalid UTF-8 in protobuf string"))
          }
          Ok((Value::String(s), np + len))
        }
        Err(e) => Err(e)
      }
    (Bytes, 2) =>
      match read_varint(bytes, pos) {
        Ok((len_u, np)) => {
          let len = len_u.to_int()
          if len < 0 || np + len > bytes.length() {
            return Err(InvalidArgument("truncated protobuf bytes"))
          }
          Ok((Value::Bytes(bytes_slice(bytes, np, np + len)), np + len))
        }
        Err(e) => Err(e)
      }
    _ => Err(InvalidArgument("unexpected protobuf wire type"))
  }
}

///|
fn skip_wire_field(
  wire_type : Int32,
  bytes : Bytes,
  pos : Int32,
) -> Result[Int32, RuntimeError] {
  match wire_type {
    0 =>
      match read_varint(bytes, pos) {
        Ok((_, np)) => Ok(np)
        Err(e) => Err(e)
      }
    1 =>
      if pos + 8 > bytes.length() {
        Err(InvalidArgument("truncated protobuf 64-bit field"))
      } else {
        Ok(pos + 8)
      }
    2 =>
      match read_varint(bytes, pos) {
        Ok((len_u, np)) => {
          let len = len_u.to_int()
          if len < 0 || np + len > bytes.length() {
            Err(InvalidArgument("truncated protobuf length-delimited field"))
          } else {
            Ok(np + len)
          }
        }
        Err(e) => Err(e)
      }
    5 =>
      if pos + 4 > bytes.length() {
        Err(InvalidArgument("truncated protobuf 32-bit field"))
      } else {
        Ok(pos + 4)
      }
    _ => Err(InvalidArgument("unsupported protobuf wire type"))
  }
}

///|
fn decode_pb_json_value(bytes : Bytes) -> Result[Value, RuntimeError] {
  let mut pos = 0
  let mut out = Value::Null
  while pos < bytes.length() {
    let (tag, np) = match read_varint(bytes, pos) {
      Ok(x) => x
      Err(e) => return Err(e)
    }
    pos = np
    let fnum = (tag >> 3).to_int()
    let wt = (tag & 7UL).to_int()
    match fnum {
      1 => {
        let (_, np2) = match read_varint(bytes, pos) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        pos = np2
        out = Value::Null
      }
      2 => {
        let (v, np2) = match decode_scalar_wire(Double, wt, bytes, pos) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        pos = np2
        out = v
      }
      3 => {
        let (v, np2) = match decode_scalar_wire(String, wt, bytes, pos) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        pos = np2
        out = v
      }
      4 => {
        let (v, np2) = match decode_scalar_wire(Bool, wt, bytes, pos) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        pos = np2
        out = v
      }
      5 if wt == 2 => {
        let (len_u, np2) = match read_varint(bytes, pos) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let len = len_u.to_int()
        if len < 0 || np2 + len > bytes.length() {
          return Err(InvalidArgument("truncated Value.struct_value"))
        }
        let sub = bytes_slice(bytes, np2, np2 + len)
        pos = np2 + len
        match decode_pb_struct(sub) {
          Ok(m) => out = m
          Err(e) => return Err(e)
        }
      }
      6 if wt == 2 => {
        let (len_u, np2) = match read_varint(bytes, pos) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        let len = len_u.to_int()
        if len < 0 || np2 + len > bytes.length() {
          return Err(InvalidArgument("truncated Value.list_value"))
        }
        let sub = bytes_slice(bytes, np2, np2 + len)
        pos = np2 + len
        match decode_pb_list_value(sub) {
          Ok(xs) => out = xs
          Err(e) => return Err(e)
        }
      }
      _ =>
        match skip_wire_field(wt, bytes, pos) {
          Ok(np2) => pos = np2
          Err(e) => return Err(e)
        }
    }
  }
  Ok(out)
}

///|
fn decode_pb_list_value(bytes : Bytes) -> Result[Value, RuntimeError] {
  let out : Array[Value] = []
  let mut pos = 0
  while pos < bytes.length() {
    let (tag, np) = match read_varint(bytes, pos) {
      Ok(x) => x
      Err(e) => return Err(e)
    }
    pos = np
    let fnum = (tag >> 3).to_int()
    let wt = (tag & 7UL).to_int()
    if fnum == 1 && wt == 2 {
      let (len_u, np2) = match read_varint(bytes, pos) {
        Ok(x) => x
        Err(e) => return Err(e)
      }
      let len = len_u.to_int()
      if len < 0 || np2 + len > bytes.length() {
        return Err(InvalidArgument("truncated ListValue element"))
      }
      let sub = bytes_slice(bytes, np2, np2 + len)
      pos = np2 + len
      match decode_pb_json_value(sub) {
        Ok(v) => out.push(v)
        Err(e) => return Err(e)
      }
    } else {
      match skip_wire_field(wt, bytes, pos) {
        Ok(np2) => pos = np2
        Err(e) => return Err(e)
      }
    }
  }
  Ok(Value::List(out))
}

///|
fn decode_pb_struct(bytes : Bytes) -> Result[Value, RuntimeError] {
  let out : Array[(MapKey, Value)] = []
  let mut pos = 0
  while pos < bytes.length() {
    let (tag, np) = match read_varint(bytes, pos) {
      Ok(x) => x
      Err(e) => return Err(e)
    }
    pos = np
    let fnum = (tag >> 3).to_int()
    let wt = (tag & 7UL).to_int()
    if fnum == 1 && wt == 2 {
      let (len_u, np2) = match read_varint(bytes, pos) {
        Ok(x) => x
        Err(e) => return Err(e)
      }
      let len = len_u.to_int()
      if len < 0 || np2 + len > bytes.length() {
        return Err(InvalidArgument("truncated Struct entry"))
      }
      let sub = bytes_slice(bytes, np2, np2 + len)
      pos = np2 + len
      let mut spos = 0
      let mut k = ""
      let mut v = Value::Null
      while spos < sub.length() {
        let (stag, snp) = match read_varint(sub, spos) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        spos = snp
        let sf = (stag >> 3).to_int()
        let swt = (stag & 7UL).to_int()
        if sf == 1 {
          match decode_scalar_wire(String, swt, sub, spos) {
            Ok((Value::String(ks), snp2)) => {
              k = ks
              spos = snp2
            }
            Ok(_) => return Err(InvalidArgument("bad Struct key"))
            Err(e) => return Err(e)
          }
        } else if sf == 2 && swt == 2 {
          let (vlen_u, snp2) = match read_varint(sub, spos) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          let vlen = vlen_u.to_int()
          if vlen < 0 || snp2 + vlen > sub.length() {
            return Err(InvalidArgument("truncated Struct value"))
          }
          let vsub = bytes_slice(sub, snp2, snp2 + vlen)
          spos = snp2 + vlen
          match decode_pb_json_value(vsub) {
            Ok(dv) => v = dv
            Err(e) => return Err(e)
          }
        } else {
          match skip_wire_field(swt, sub, spos) {
            Ok(snp2) => spos = snp2
            Err(e) => return Err(e)
          }
        }
      }
      map_set(out, MapKey::String(k), v)
    } else {
      match skip_wire_field(wt, bytes, pos) {
        Ok(np2) => pos = np2
        Err(e) => return Err(e)
      }
    }
  }
  Ok(Value::Map(out))
}

///|
fn decode_wrapper_wire(
  sk : @ast.ScalarKind,
  bytes : Bytes,
) -> Result[Value, RuntimeError] {
  let mut out = default_scalar_value(sk)
  let mut pos = 0
  while pos < bytes.length() {
    let (tag, np) = match read_varint(bytes, pos) {
      Ok(x) => x
      Err(e) => return Err(e)
    }
    pos = np
    let fnum = (tag >> 3).to_int()
    let wt = (tag & 7UL).to_int()
    if fnum == 1 {
      match decode_scalar_wire(sk, wt, bytes, pos) {
        Ok((v, np2)) => {
          out = v
          pos = np2
        }
        Err(e) => return Err(e)
      }
    } else {
      match skip_wire_field(wt, bytes, pos) {
        Ok(np2) => pos = np2
        Err(e) => return Err(e)
      }
    }
  }
  Ok(out)
}

///|
fn decode_raw_any_wire(bytes : Bytes) -> Result[(String, Bytes), RuntimeError] {
  let mut pos = 0
  let mut type_url = ""
  let mut val_bytes = b""
  while pos < bytes.length() {
    let (tag, np) = match read_varint(bytes, pos) {
      Ok(x) => x
      Err(e) => return Err(e)
    }
    pos = np
    let fnum = (tag >> 3).to_int()
    let wt = (tag & 7UL).to_int()
    if fnum == 1 {
      match decode_scalar_wire(String, wt, bytes, pos) {
        Ok((Value::String(s), np2)) => {
          type_url = s
          pos = np2
        }
        Ok(_) => return Err(InvalidArgument("bad Any.type_url"))
        Err(e) => return Err(e)
      }
    } else if fnum == 2 {
      match decode_scalar_wire(Bytes, wt, bytes, pos) {
        Ok((Value::Bytes(b), np2)) => {
          val_bytes = b
          pos = np2
        }
        Ok(_) => return Err(InvalidArgument("bad Any.value"))
        Err(e) => return Err(e)
      }
    } else {
      match skip_wire_field(wt, bytes, pos) {
        Ok(np2) => pos = np2
        Err(e) => return Err(e)
      }
    }
  }
  Ok((type_url, val_bytes))
}

///|
fn decode_message_wire(
  type_name : String,
  bytes : Bytes,
  registry : @ast.SchemaRegistry,
  depth : Int32,
) -> Result[Value, RuntimeError] {
  if depth > 64 {
    return Err(DepthLimitExceeded("protobuf wire recursion depth exceeded"))
  }
  let clean = strip_leading_dot(type_name)
  match clean {
    "google.protobuf.BoolValue" => return decode_wrapper_wire(Bool, bytes)
    "google.protobuf.Int32Value" => return decode_wrapper_wire(Int32, bytes)
    "google.protobuf.Int64Value" => return decode_wrapper_wire(Int64, bytes)
    "google.protobuf.UInt32Value" => return decode_wrapper_wire(Uint32, bytes)
    "google.protobuf.UInt64Value" => return decode_wrapper_wire(Uint64, bytes)
    "google.protobuf.FloatValue" => return decode_wrapper_wire(Float, bytes)
    "google.protobuf.DoubleValue" => return decode_wrapper_wire(Double, bytes)
    "google.protobuf.StringValue" => return decode_wrapper_wire(String, bytes)
    "google.protobuf.BytesValue" => return decode_wrapper_wire(Bytes, bytes)
    "google.protobuf.Value" => return decode_pb_json_value(bytes)
    "google.protobuf.ListValue" => return decode_pb_list_value(bytes)
    "google.protobuf.Struct" => return decode_pb_struct(bytes)
    "google.protobuf.Empty" => return Ok(Value::Map([]))
    "google.protobuf.Timestamp" => {
      let mut secs = 0L
      let mut nanos = 0
      let mut pos = 0
      while pos < bytes.length() {
        let (tag, np) = match read_varint(bytes, pos) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        pos = np
        let fnum = (tag >> 3).to_int()
        let wt = (tag & 7UL).to_int()
        if fnum == 1 && wt == 0 {
          let (v, np2) = match read_varint(bytes, pos) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          secs = v.reinterpret_as_int64()
          pos = np2
        } else if fnum == 2 && wt == 0 {
          let (v, np2) = match read_varint(bytes, pos) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          nanos = v.reinterpret_as_int64().to_int()
          pos = np2
        } else {
          match skip_wire_field(wt, bytes, pos) {
            Ok(np2) => pos = np2
            Err(e) => return Err(e)
          }
        }
      }
      return match @chrono.Timestamp::new_strict(secs, nanos) {
        Ok(ts) => Ok(Value::Timestamp(ts))
        Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
      }
    }
    "google.protobuf.Duration" => {
      let mut secs = 0L
      let mut nanos = 0
      let mut pos = 0
      while pos < bytes.length() {
        let (tag, np) = match read_varint(bytes, pos) {
          Ok(x) => x
          Err(e) => return Err(e)
        }
        pos = np
        let fnum = (tag >> 3).to_int()
        let wt = (tag & 7UL).to_int()
        if fnum == 1 && wt == 0 {
          let (v, np2) = match read_varint(bytes, pos) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          secs = v.reinterpret_as_int64()
          pos = np2
        } else if fnum == 2 && wt == 0 {
          let (v, np2) = match read_varint(bytes, pos) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          nanos = v.reinterpret_as_int64().to_int()
          pos = np2
        } else {
          match skip_wire_field(wt, bytes, pos) {
            Ok(np2) => pos = np2
            Err(e) => return Err(e)
          }
        }
      }
      return match @chrono.Duration::new_strict(secs, nanos) {
        Ok(d) => Ok(Value::Duration(d))
        Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
      }
    }
    "google.protobuf.Any" =>
      return match decode_raw_any_wire(bytes) {
        Ok((tu, vb)) =>
          Ok(
            Value::Object("google.protobuf.Any", [
              (MapKey::String("type_url"), Value::String(tu)),
              (MapKey::String("value"), Value::Bytes(vb)),
            ]),
          )
        Err(e) => Err(e)
      }
    _ => ()
  }
  let schema = match registry.messages.get(clean) {
    Some(s) => s
    None =>
      return Err(InvalidArgument("cannot unpack unregistered type '\{clean}'"))
  }
  let out : Array[(MapKey, Value)] = []
  let mut pos = 0
  while pos < bytes.length() {
    let (tag, np) = match read_varint(bytes, pos) {
      Ok(x) => x
      Err(e) => return Err(e)
    }
    pos = np
    let fnum = (tag >> 3).to_int()
    let wt = (tag & 7UL).to_int()
    match schema.fields_by_number.get(fnum) {
      None =>
        match skip_wire_field(wt, bytes, pos) {
          Ok(np2) => pos = np2
          Err(e) => return Err(e)
        }
      Some(f) =>
        match f.kind {
          Scalar(sk) => {
            let (v, np2) = match decode_scalar_wire(sk, wt, bytes, pos) {
              Ok(x) => x
              Err(e) => return Err(e)
            }
            pos = np2
            match assign_message_field(schema, out, f.name, v, registry) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
          Wrapper(sk) if wt == 2 => {
            let (len_u, np2) = match read_varint(bytes, pos) {
              Ok(x) => x
              Err(e) => return Err(e)
            }
            let len = len_u.to_int()
            if len < 0 || np2 + len > bytes.length() {
              return Err(InvalidArgument("truncated wrapper field"))
            }
            let sub = bytes_slice(bytes, np2, np2 + len)
            pos = np2 + len
            let v = match decode_wrapper_wire(sk, sub) {
              Ok(x) => x
              Err(e) => return Err(e)
            }
            match assign_message_field(schema, out, f.name, v, registry) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
          Message(mname) if wt == 2 => {
            let (len_u, np2) = match read_varint(bytes, pos) {
              Ok(x) => x
              Err(e) => return Err(e)
            }
            let len = len_u.to_int()
            if len < 0 || np2 + len > bytes.length() {
              return Err(InvalidArgument("truncated message field"))
            }
            let sub = bytes_slice(bytes, np2, np2 + len)
            pos = np2 + len
            let v = match decode_message_wire(mname, sub, registry, depth + 1) {
              Ok(x) => x
              Err(e) => return Err(e)
            }
            // Note: assign raw Any directly if mname == "google.protobuf.Any"
            if mname == "google.protobuf.Any" {
              map_set(out, MapKey::String(f.name), v)
            } else {
              match assign_message_field(schema, out, f.name, v, registry) {
                Ok(_) => ()
                Err(e) => return Err(e)
              }
            }
          }
          Repeated(Scalar(sk)) => {
            let cur = match map_get(out, MapKey::String(f.name)) {
              Some(Value::List(xs)) => xs
              _ => []
            }
            if wt == 2 && sk.wire_type() != 2 {
              let (len_u, np2) = match read_varint(bytes, pos) {
                Ok(x) => x
                Err(e) => return Err(e)
              }
              let len = len_u.to_int()
              if len < 0 || np2 + len > bytes.length() {
                return Err(InvalidArgument("truncated packed repeated"))
              }
              let end = np2 + len
              let mut ppos = np2
              while ppos < end {
                let (v, npp) = match
                  decode_scalar_wire(sk, sk.wire_type(), bytes, ppos) {
                  Ok(x) => x
                  Err(e) => return Err(e)
                }
                cur.push(v)
                ppos = npp
              }
              pos = end
            } else {
              let (v, np2) = match decode_scalar_wire(sk, wt, bytes, pos) {
                Ok(x) => x
                Err(e) => return Err(e)
              }
              cur.push(v)
              pos = np2
            }
            map_set(out, MapKey::String(f.name), Value::List(cur))
          }
          _ =>
            match skip_wire_field(wt, bytes, pos) {
              Ok(np2) => pos = np2
              Err(e) => return Err(e)
            }
        }
    }
  }
  Ok(Value::Object(clean, out))
}

///|
fn extract_type_name_from_url(url : String) -> String {
  match url.rev_find("/") {
    Some(idx) => url[idx + 1:].to_owned()
    None => strip_leading_dot(url)
  }
}

///|
fn unpack_any_object(
  entries : Array[(MapKey, Value)],
  registry : @ast.SchemaRegistry,
) -> Result[Value, RuntimeError] {
  let type_url = match map_get(entries, MapKey::String("type_url")) {
    Some(Value::String(s)) => s
    _ => ""
  }
  if type_url.is_empty() {
    return Err(InvalidArgument("Any conversion requires non-empty type_url"))
  }
  let val_bytes = match map_get(entries, MapKey::String("value")) {
    Some(Value::Bytes(b)) => b
    _ => b""
  }
  let msg_name = extract_type_name_from_url(type_url)
  decode_message_wire(msg_name, val_bytes, registry, 0)
}

///|
fn normalize_field_value(
  kind : @ast.FieldKind,
  val : Value,
  field_name : String,
  registry : @ast.SchemaRegistry,
) -> Result[Value, RuntimeError] {
  match kind {
    Scalar(sk) => validate_scalar_value(sk, val, field_name)
    Wrapper(sk) => validate_scalar_value(sk, val, field_name)
    Message("google.protobuf.Any") => pack_any_value(val, registry)
    Message("google.protobuf.Value") => value_to_pb_json_value(val)
    Message("google.protobuf.NullValue") =>
      match val {
        Value::Null | Value::Int(0L) => Ok(Value::Null)
        _ => Err(TypeMismatch("NullValue field expects null or 0"))
      }
    Message("google.protobuf.Timestamp") =>
      match val {
        Value::Timestamp(_) => Ok(val)
        _ => Err(TypeMismatch("field '\{field_name}' expects Timestamp"))
      }
    Message("google.protobuf.Duration") =>
      match val {
        Value::Duration(_) => Ok(val)
        _ => Err(TypeMismatch("field '\{field_name}' expects Duration"))
      }
    Message("google.protobuf.Struct") =>
      match val {
        Value::Map(m) => value_to_pb_json_value(Value::Map(m))
        _ => Err(TypeMismatch("field '\{field_name}' expects map"))
      }
    Message("google.protobuf.ListValue") =>
      match val {
        Value::List(xs) => value_to_pb_json_value(Value::List(xs))
        _ => Err(TypeMismatch("field '\{field_name}' expects list"))
      }
    Message("google.protobuf.Empty") =>
      match val {
        Value::Map(m) if m.is_empty() => Ok(Value::Map([]))
        Value::Object("google.protobuf.Empty", m) if m.is_empty() =>
          Ok(Value::Map([]))
        _ => Err(TypeMismatch("field '\{field_name}' expects Empty"))
      }
    Message(mname) =>
      match val {
        Value::Object(oname, _) if strip_leading_dot(oname) == mname => Ok(val)
        _ =>
          Err(
            TypeMismatch(
              "field '\{field_name}' expects \{mname}, got \{val.cel_type().display()}",
            ),
          )
      }
    Repeated(elem_kind) =>
      match val {
        Value::List(xs) => {
          let out : Array[Value] = []
          for item in xs {
            if item == Value::Null {
              match elem_kind {
                Message("google.protobuf.Any") =>
                  match pack_any_value(Value::Null, registry) {
                    Ok(nv) => out.push(nv)
                    Err(e) => return Err(e)
                  }
                Message("google.protobuf.Value") => out.push(Value::Null)
                _ if elem_kind.is_nullable() => continue
                _ =>
                  return Err(
                    TypeMismatch(
                      "cannot assign null to element of repeated '\{field_name}'",
                    ),
                  )
              }
            } else {
              match
                normalize_field_value(elem_kind, item, field_name, registry) {
                Ok(nv) => out.push(nv)
                Err(e) => return Err(e)
              }
            }
          }
          Ok(Value::List(out))
        }
        _ => Err(TypeMismatch("field '\{field_name}' expects list"))
      }
    Map(kk, vk) =>
      match val {
        Value::Map(ms) => {
          let out : Array[(MapKey, Value)] = []
          for pair in ms {
            let kval = match pair.0 {
              MapKey::Bool(b) => Value::Bool(b)
              MapKey::Int(i) => Value::Int(i)
              MapKey::Uint(u) => Value::Uint(u)
              MapKey::String(s) => Value::String(s)
            }
            let nk = match validate_scalar_value(kk, kval, field_name) {
              Ok(v) =>
                match v.as_map_key() {
                  Ok(mk) => mk
                  Err(e) => return Err(e)
                }
              Err(e) => return Err(e)
            }
            if pair.1 == Value::Null {
              match vk {
                Message("google.protobuf.Any") =>
                  match pack_any_value(Value::Null, registry) {
                    Ok(nv) => map_set(out, nk, nv)
                    Err(e) => return Err(e)
                  }
                Message("google.protobuf.Value") =>
                  map_set(out, nk, Value::Null)
                _ if vk.is_nullable() => continue
                _ =>
                  return Err(
                    TypeMismatch(
                      "cannot assign null to value of map '\{field_name}'",
                    ),
                  )
              }
            } else {
              let nv = match
                normalize_field_value(vk, pair.1, field_name, registry) {
                Ok(v) => v
                Err(e) => return Err(e)
              }
              map_set(out, nk, nv)
            }
          }
          Ok(Value::Map(out))
        }
        _ => Err(TypeMismatch("field '\{field_name}' expects map"))
      }
  }
}

///|
fn unpack_field_value(
  kind : @ast.FieldKind,
  val : Value,
  registry : @ast.SchemaRegistry,
) -> Result[Value, RuntimeError] {
  match (kind, val) {
    (
      @ast.FieldKind::Message("google.protobuf.Any"),
      Value::Object("google.protobuf.Any", ae),
    ) => unpack_any_object(ae, registry)
    (@ast.FieldKind::Repeated(elem_kind), Value::List(xs)) =>
      match elem_kind {
        @ast.FieldKind::Message("google.protobuf.Any") => {
          let out : Array[Value] = []
          for item in xs {
            match item {
              Value::Object("google.protobuf.Any", ae) =>
                match unpack_any_object(ae, registry) {
                  Ok(u) => out.push(u)
                  Err(e) => return Err(e)
                }
              _ => out.push(item)
            }
          }
          Ok(Value::List(out))
        }
        _ => Ok(val)
      }
    (@ast.FieldKind::Map(_, val_kind), Value::Map(entries)) =>
      match val_kind {
        @ast.FieldKind::Message("google.protobuf.Any") => {
          let out : Array[(MapKey, Value)] = []
          for pair in entries {
            match pair.1 {
              Value::Object("google.protobuf.Any", ae) =>
                match unpack_any_object(ae, registry) {
                  Ok(u) => out.push((pair.0, u))
                  Err(e) => return Err(e)
                }
              _ => out.push(pair)
            }
          }
          Ok(Value::Map(out))
        }
        _ => Ok(val)
      }
    _ => Ok(val)
  }
}

///|
fn remove_map_key(entries : Array[(MapKey, Value)], key : MapKey) -> Unit {
  let mut idx = -1
  for i in 0..<entries.length() {
    if entries[i].0 == key {
      idx = i
      break
    }
  }
  if idx >= 0 {
    ignore(entries.remove(idx))
  }
}

///|
fn assign_message_field(
  schema : @ast.MessageSchema,
  out : Array[(MapKey, Value)],
  field_name : String,
  val : Value,
  registry : @ast.SchemaRegistry,
) -> Result[Unit, RuntimeError] {
  let f = match schema.fields.get(field_name) {
    Some(fs) => fs
    None =>
      return Err(
        NoSuchField("type '\{schema.name}' has no field '\{field_name}'"),
      )
  }
  match f.oneof_group {
    Some(group) =>
      match schema.oneofs.get(group) {
        Some(members) =>
          for m in members {
            if m != field_name {
              remove_map_key(out, MapKey::String(m))
            }
          }
        None => ()
      }
    None => ()
  }
  if val == Value::Null {
    match f.kind {
      Message("google.protobuf.Value") => {
        map_set(out, MapKey::String(field_name), Value::Null)
        return Ok(())
      }
      Message("google.protobuf.NullValue") => {
        match f.presence {
          Explicit => map_set(out, MapKey::String(field_name), Value::Null)
          _ => remove_map_key(out, MapKey::String(field_name))
        }
        return Ok(())
      }
      _ =>
        if f.kind.is_nullable() {
          remove_map_key(out, MapKey::String(field_name))
          return Ok(())
        } else {
          return Err(
            TypeMismatch(
              "cannot assign null to unsupported field type '\{field_name}'",
            ),
          )
        }
    }
  }
  let normalized = match
    normalize_field_value(f.kind, val, field_name, registry) {
    Ok(nv) => nv
    Err(e) => return Err(e)
  }
  match f.presence {
    Implicit =>
      match f.kind {
        Scalar(sk) if is_scalar_zero(sk, normalized) =>
          remove_map_key(out, MapKey::String(field_name))
        Message("google.protobuf.NullValue") =>
          remove_map_key(out, MapKey::String(field_name))
        _ => map_set(out, MapKey::String(field_name), normalized)
      }
    Collection =>
      match normalized {
        Value::List(xs) if xs.is_empty() =>
          remove_map_key(out, MapKey::String(field_name))
        Value::Map(ms) if ms.is_empty() =>
          remove_map_key(out, MapKey::String(field_name))
        _ => map_set(out, MapKey::String(field_name), normalized)
      }
    Explicit => map_set(out, MapKey::String(field_name), normalized)
  }
  Ok(())
}
