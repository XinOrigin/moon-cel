///|
fn is_comparable_value(v : Value) -> Bool {
  match v {
    Bool(_)
    | Int(_)
    | Uint(_)
    | Double(_)
    | String(_)
    | Bytes(_)
    | Timestamp(_)
    | Duration(_) => true
    _ => false
  }
}

///|
fn cel_compare_maybe_metered(
  state : EvalState?,
  a : Value,
  b : Value,
) -> Result[Int32?, RuntimeError] {
  match state {
    Some(st) => st.cel_compare_metered(a, b)
    None => cel_compare(a, b)
  }
}

///|
fn validate_sortable_keys(
  keys : Array[Value],
  state : EvalState?,
) -> Result[Unit, RuntimeError] {
  if keys.is_empty() {
    return Ok(())
  }
  for k in keys {
    if !is_comparable_value(k) {
      return Err(
        InvalidArgument(
          "cannot sort incomparable element of type \{k.cel_type().display()}",
        ),
      )
    }
    match k {
      Double(d) if d != d =>
        return Err(InvalidArgument("cannot sort NaN values"))
      _ => ()
    }
  }
  let first = keys[0]
  for i in 1..<keys.length() {
    match cel_compare_maybe_metered(state, first, keys[i]) {
      Ok(Some(_)) => ()
      Ok(None) => return Err(InvalidArgument("cannot sort unordered values"))
      Err(e) if is_fatal_limit_error(e) => return Err(e)
      Err(_) =>
        return Err(
          InvalidArgument(
            "cannot sort list with mixed element types: \{first.cel_type().display()} and \{keys[i].cel_type().display()}",
          ),
        )
    }
  }
  Ok(())
}

///|
fn merge_sort_pairs(
  pairs : Array[(Value, Value)],
  state : EvalState?,
) -> Result[Array[(Value, Value)], RuntimeError] {
  let n = pairs.length()
  if n <= 1 {
    return Ok(pairs)
  }
  let mid = n / 2
  let left : Array[(Value, Value)] = Array(capacity=mid)
  let right : Array[(Value, Value)] = Array(capacity=n - mid)
  for i in 0..<mid {
    left.push(pairs[i])
  }
  for i in mid..<n {
    right.push(pairs[i])
  }
  let sl = match merge_sort_pairs(left, state) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let sr = match merge_sort_pairs(right, state) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let out : Array[(Value, Value)] = Array(capacity=n)
  let mut li = 0
  let mut ri = 0
  while li < sl.length() && ri < sr.length() {
    let cmp = match cel_compare_maybe_metered(state, sl[li].0, sr[ri].0) {
      Ok(Some(c)) => c
      Ok(None) => 0
      Err(e) => return Err(e)
    }
    if cmp <= 0 {
      out.push(sl[li])
      li = li + 1
    } else {
      out.push(sr[ri])
      ri = ri + 1
    }
  }
  while li < sl.length() {
    out.push(sl[li])
    li = li + 1
  }
  while ri < sr.length() {
    out.push(sr[ri])
    ri = ri + 1
  }
  Ok(out)
}

///|
fn eval_list_sort_inner(
  xs : Array[Value],
  state : EvalState?,
) -> Result[Value, RuntimeError] {
  match validate_sortable_keys(xs, state) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let pairs = xs.map(fn(x) { (x, x) })
  let sorted = match merge_sort_pairs(pairs, state) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  Ok(List(sorted.map(fn(p) { p.1 })))
}

///|
fn eval_list_sort(xs : Array[Value]) -> Result[Value, RuntimeError] {
  eval_list_sort_inner(xs, None)
}

///|
fn EvalState::eval_list_sort_metered(
  self : EvalState,
  xs : Array[Value],
) -> Result[Value, RuntimeError] {
  eval_list_sort_inner(xs, Some(self))
}

///|
fn EvalState::eval_list_sort_pairs_metered(
  self : EvalState,
  pairs : Array[(Value, Value)],
) -> Result[Value, RuntimeError] {
  let keys = pairs.map(fn(p) { p.0 })
  match validate_sortable_keys(keys, Some(self)) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let sorted = match merge_sort_pairs(pairs, Some(self)) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  Ok(List(sorted.map(fn(p) { p.1 })))
}

///|
fn sort_cost_i64(n : Int32) -> Int64 {
  if n <= 1 {
    return 1L
  }
  let mut lg = 1L
  let mut k = n
  while k > 1 {
    k = k >> 1
    lg = lg + 1L
  }
  n.to_int64() * lg
}

///|
fn EvalState::list_contains_cel_metered(
  self : EvalState,
  hay : Array[Value],
  needle : Value,
) -> Result[Bool, RuntimeError] {
  for x in hay {
    match self.charge(1L) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
    match self.cel_eq_metered(x, needle) {
      Ok(true) => return Ok(true)
      Ok(false) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(false)
}

///|
fn EvalState::eval_sets_ext_metered(
  self : EvalState,
  name : String,
  args : Array[Value],
) -> Result[Value, RuntimeError] {
  if args.length() != 2 {
    return Err(NoSuchOverload("sets.\{name}() expects 2 list arguments"))
  }
  match (args[0], args[1]) {
    (List(a), List(b)) =>
      match name {
        "contains" => {
          for x in b {
            match self.charge(1L) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
            match self.list_contains_cel_metered(a, x) {
              Ok(true) => ()
              Ok(false) => return Ok(Bool(false))
              Err(e) => return Err(e)
            }
          }
          Ok(Bool(true))
        }
        "equivalent" => {
          for x in b {
            match self.charge(1L) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
            match self.list_contains_cel_metered(a, x) {
              Ok(true) => ()
              Ok(false) => return Ok(Bool(false))
              Err(e) => return Err(e)
            }
          }
          for x in a {
            match self.charge(1L) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
            match self.list_contains_cel_metered(b, x) {
              Ok(true) => ()
              Ok(false) => return Ok(Bool(false))
              Err(e) => return Err(e)
            }
          }
          Ok(Bool(true))
        }
        "intersects" => {
          for x in a {
            match self.charge(1L) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
            match self.list_contains_cel_metered(b, x) {
              Ok(true) => return Ok(Bool(true))
              Ok(false) => ()
              Err(e) => return Err(e)
            }
          }
          Ok(Bool(false))
        }
        _ => Err(NoSuchOverload("unknown sets function 'sets.\{name}'"))
      }
    _ => Err(NoSuchOverload("sets.\{name}() expects (list, list)"))
  }
}

///|
fn well_known_type_ident(full_name : String) -> @ast.CelType? {
  match strip_leading_dot(full_name) {
    "google.protobuf.Timestamp" => Some(@ast.CelType::Timestamp)
    "google.protobuf.Duration" => Some(@ast.CelType::Duration)
    "google.protobuf.BoolValue" => Some(@ast.CelType::Bool)
    "google.protobuf.Int32Value" | "google.protobuf.Int64Value" =>
      Some(@ast.CelType::Int)
    "google.protobuf.UInt32Value" | "google.protobuf.UInt64Value" =>
      Some(@ast.CelType::Uint)
    "google.protobuf.FloatValue" | "google.protobuf.DoubleValue" =>
      Some(@ast.CelType::Double)
    "google.protobuf.StringValue" => Some(@ast.CelType::String)
    "google.protobuf.BytesValue" => Some(@ast.CelType::Bytes)
    "google.protobuf.Value" => Some(@ast.CelType::Dyn)
    "google.protobuf.ListValue" => Some(@ast.CelType::List(@ast.Dyn))
    "google.protobuf.Struct" => Some(@ast.CelType::Map(@ast.String, @ast.Dyn))
    "google.protobuf.Empty" => Some(@ast.CelType::Map(@ast.String, @ast.Dyn))
    "google.protobuf.NullValue" => Some(@ast.CelType::Null)
    "google.protobuf.Any" => Some(@ast.CelType::Dyn)
    "google.protobuf.FieldMask" =>
      Some(@ast.CelType::Object("google.protobuf.FieldMask"))
    _ => None
  }
}

///|
fn find_struct_field(fields : Array[(String, Value)], name : String) -> Value? {
  let mut found : Value? = None
  for pair in fields {
    if pair.0 == name {
      found = Some(pair.1)
    }
  }
  found
}

///|
fn check_string_map_keys(
  entries : Array[(MapKey, Value)],
  ctx : String,
) -> Result[Unit, RuntimeError] {
  for p in entries {
    match p.0 {
      MapKey::String(_) => ()
      _ => return Err(TypeMismatch("\{ctx} map keys must be string"))
    }
  }
  Ok(())
}

///|
fn eval_well_known_struct(
  raw_type_name : String,
  fields : Array[(String, Value)],
) -> Result[Value?, RuntimeError] {
  let type_name = strip_leading_dot(raw_type_name)
  match type_name {
    "google.protobuf.BoolValue" => {
      for p in fields {
        if p.0 != "value" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "value") {
        None => Ok(Some(Value::Bool(false)))
        Some(Value::Bool(b)) => Ok(Some(Value::Bool(b)))
        Some(other) =>
          Err(
            TypeMismatch(
              "BoolValue.value expects bool, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    "google.protobuf.Int32Value" => {
      for p in fields {
        if p.0 != "value" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "value") {
        None => Ok(Some(Value::Int(0L)))
        Some(Value::Int(i)) =>
          if i < -2147483648L || i > 2147483647L {
            Err(IntOverflow("Int32Value out of 32-bit signed range"))
          } else {
            Ok(Some(Value::Int(i)))
          }
        Some(other) =>
          Err(
            TypeMismatch(
              "Int32Value.value expects int, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    "google.protobuf.Int64Value" => {
      for p in fields {
        if p.0 != "value" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "value") {
        None => Ok(Some(Value::Int(0L)))
        Some(Value::Int(i)) => Ok(Some(Value::Int(i)))
        Some(other) =>
          Err(
            TypeMismatch(
              "Int64Value.value expects int, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    "google.protobuf.UInt32Value" => {
      for p in fields {
        if p.0 != "value" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "value") {
        None => Ok(Some(Value::Uint(0UL)))
        Some(Value::Uint(u)) =>
          if u > 4294967295UL {
            Err(IntOverflow("UInt32Value out of 32-bit unsigned range"))
          } else {
            Ok(Some(Value::Uint(u)))
          }
        Some(other) =>
          Err(
            TypeMismatch(
              "UInt32Value.value expects uint, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    "google.protobuf.UInt64Value" => {
      for p in fields {
        if p.0 != "value" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "value") {
        None => Ok(Some(Value::Uint(0UL)))
        Some(Value::Uint(u)) => Ok(Some(Value::Uint(u)))
        Some(other) =>
          Err(
            TypeMismatch(
              "UInt64Value.value expects uint, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    "google.protobuf.FloatValue" => {
      for p in fields {
        if p.0 != "value" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "value") {
        None => Ok(Some(Value::Double(0.0)))
        Some(Value::Double(d)) =>
          Ok(Some(Value::Double(Float::from_double(d).to_double())))
        Some(other) =>
          Err(
            TypeMismatch(
              "\{type_name}.value expects double, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    "google.protobuf.DoubleValue" => {
      for p in fields {
        if p.0 != "value" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "value") {
        None => Ok(Some(Value::Double(0.0)))
        Some(Value::Double(d)) => Ok(Some(Value::Double(d)))
        Some(other) =>
          Err(
            TypeMismatch(
              "\{type_name}.value expects double, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    "google.protobuf.StringValue" => {
      for p in fields {
        if p.0 != "value" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "value") {
        None => Ok(Some(Value::String("")))
        Some(Value::String(s)) => Ok(Some(Value::String(s)))
        Some(other) =>
          Err(
            TypeMismatch(
              "StringValue.value expects string, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    "google.protobuf.BytesValue" => {
      for p in fields {
        if p.0 != "value" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "value") {
        None => Ok(Some(Value::Bytes(b"")))
        Some(Value::Bytes(b)) => Ok(Some(Value::Bytes(b)))
        Some(other) =>
          Err(
            TypeMismatch(
              "BytesValue.value expects bytes, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    "google.protobuf.Value" => {
      if fields.is_empty() {
        return Ok(Some(Value::Null))
      }
      if fields.length() > 1 {
        return Err(
          InvalidArgument(
            "google.protobuf.Value allows at most one oneof field",
          ),
        )
      }
      let p = fields[0]
      match p.0 {
        "null_value" =>
          match p.1 {
            Value::Null | Value::Int(0L) => Ok(Some(Value::Null))
            _ =>
              Err(TypeMismatch("Value.null_value expects null or NullValue(0)"))
          }
        "number_value" =>
          match p.1 {
            Value::Double(d) => Ok(Some(Value::Double(d)))
            Value::Int(i) => Ok(Some(Value::Double(i.to_double())))
            _ => Err(TypeMismatch("Value.number_value expects double"))
          }
        "string_value" =>
          match p.1 {
            Value::String(s) => Ok(Some(Value::String(s)))
            _ => Err(TypeMismatch("Value.string_value expects string"))
          }
        "bool_value" =>
          match p.1 {
            Value::Bool(b) => Ok(Some(Value::Bool(b)))
            _ => Err(TypeMismatch("Value.bool_value expects bool"))
          }
        "struct_value" =>
          match p.1 {
            Value::Map(m) =>
              match check_string_map_keys(m, "Value.struct_value") {
                Ok(_) => Ok(Some(Value::Map(m)))
                Err(e) => Err(e)
              }
            _ => Err(TypeMismatch("Value.struct_value expects map"))
          }
        "list_value" =>
          match p.1 {
            Value::List(xs) => Ok(Some(Value::List(xs)))
            _ => Err(TypeMismatch("Value.list_value expects list"))
          }
        other => Err(NoSuchField("unknown field '\{other}' on \{type_name}"))
      }
    }
    "google.protobuf.ListValue" => {
      for p in fields {
        if p.0 != "values" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "values") {
        None => Ok(Some(Value::List([])))
        Some(Value::List(xs)) => Ok(Some(Value::List(xs)))
        Some(_) => Err(TypeMismatch("ListValue.values expects list"))
      }
    }
    "google.protobuf.Struct" => {
      for p in fields {
        if p.0 != "fields" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "fields") {
        None => Ok(Some(Value::Map([])))
        Some(Value::Map(m)) =>
          match check_string_map_keys(m, "Struct.fields") {
            Ok(_) => Ok(Some(Value::Map(m)))
            Err(e) => Err(e)
          }
        Some(_) => Err(TypeMismatch("Struct.fields expects map"))
      }
    }
    "google.protobuf.Empty" => {
      if !fields.is_empty() {
        return Err(
          NoSuchField("unknown field '\{fields[0].0}' on \{type_name}"),
        )
      }
      Ok(Some(Value::Map([])))
    }
    "google.protobuf.Timestamp" => {
      let mut secs = 0L
      let mut nanos = 0
      for p in fields {
        match p.0 {
          "seconds" =>
            match p.1 {
              Value::Int(i) => secs = i
              _ => return Err(TypeMismatch("Timestamp.seconds expects int"))
            }
          "nanos" =>
            match p.1 {
              Value::Int(i) =>
                if i < -2147483648L || i > 2147483647L {
                  return Err(IntOverflow("Timestamp.nanos out of int32 range"))
                } else {
                  nanos = i.to_int()
                }
              _ => return Err(TypeMismatch("Timestamp.nanos expects int"))
            }
          other =>
            return Err(NoSuchField("unknown field '\{other}' on \{type_name}"))
        }
      }
      match @chrono.Timestamp::new_strict(secs, nanos) {
        Ok(ts) => Ok(Some(Value::Timestamp(ts)))
        Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
      }
    }
    "google.protobuf.Duration" => {
      let mut secs = 0L
      let mut nanos = 0
      for p in fields {
        match p.0 {
          "seconds" =>
            match p.1 {
              Value::Int(i) => secs = i
              _ => return Err(TypeMismatch("Duration.seconds expects int"))
            }
          "nanos" =>
            match p.1 {
              Value::Int(i) =>
                if i < -2147483648L || i > 2147483647L {
                  return Err(IntOverflow("Duration.nanos out of int32 range"))
                } else {
                  nanos = i.to_int()
                }
              _ => return Err(TypeMismatch("Duration.nanos expects int"))
            }
          other =>
            return Err(NoSuchField("unknown field '\{other}' on \{type_name}"))
        }
      }
      match @chrono.Duration::new_strict(secs, nanos) {
        Ok(d) => Ok(Some(Value::Duration(d)))
        Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
      }
    }
    "google.protobuf.FieldMask" => {
      for p in fields {
        if p.0 != "paths" {
          return Err(NoSuchField("unknown field '\{p.0}' on \{type_name}"))
        }
      }
      match find_struct_field(fields, "paths") {
        None =>
          Ok(
            Some(
              Value::Object("google.protobuf.FieldMask", [
                (MapKey::String("paths"), Value::List([])),
              ]),
            ),
          )
        Some(Value::List(xs)) => {
          for item in xs {
            match item {
              Value::String(_) => ()
              _ =>
                return Err(TypeMismatch("FieldMask.paths expects list<string>"))
            }
          }
          Ok(
            Some(
              Value::Object("google.protobuf.FieldMask", [
                (MapKey::String("paths"), Value::List(xs)),
              ]),
            ),
          )
        }
        Some(_) => Err(TypeMismatch("FieldMask.paths expects list<string>"))
      }
    }
    _ => Ok(None)
  }
}

///|
fn eval_well_known_struct_with_registry(
  raw_type_name : String,
  fields : Array[(String, Value)],
  registry : @ast.SchemaRegistry,
) -> Result[Value?, RuntimeError] {
  let type_name = strip_leading_dot(raw_type_name)
  if type_name == "google.protobuf.Any" {
    let mut type_url = ""
    let mut val_bytes = b""
    for p in fields {
      match p.0 {
        "type_url" =>
          match p.1 {
            Value::String(s) => type_url = s
            _ => return Err(TypeMismatch("Any.type_url expects string"))
          }
        "value" =>
          match p.1 {
            Value::Bytes(b) => val_bytes = b
            _ => return Err(TypeMismatch("Any.value expects bytes"))
          }
        other =>
          return Err(NoSuchField("unknown field '\{other}' on \{type_name}"))
      }
    }
    let entries : Array[(MapKey, Value)] = [
      (MapKey::String("type_url"), Value::String(type_url)),
      (MapKey::String("value"), Value::Bytes(val_bytes)),
    ]
    return match unpack_any_object(entries, registry) {
      Ok(v) => Ok(Some(v))
      Err(e) => Err(e)
    }
  }
  eval_well_known_struct(raw_type_name, fields)
}
