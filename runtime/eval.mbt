///|
/// Runtime safety budgets preventing DoS via excessive evaluation steps or nesting.
#derive(Eq, Debug)
pub(all) struct EvalLimits {
  max_cost : Int64
  max_depth : Int32
}

///|
/// Default runtime safety limits (`max_cost = 1_000_000`, `max_depth = 128`).
pub fn EvalLimits::default() -> EvalLimits {
  { max_cost: 1_000_000L, max_depth: 128, }
}

///|
/// Host-provided custom CEL function implementation.
pub(all) struct HostFn((Array[Value]) -> Result[Value, RuntimeError])

///|
/// Runtime variable bindings, unknown attribute paths (for partial evaluation),
/// and custom host function implementations.
pub struct Activation {
  priv vars : Map[String, Value]
  priv unknowns : Array[String]
  priv functions : Map[String, HostFn]
  priv container : String
  priv registry : @ast.SchemaRegistry
}

///|
/// Creates an empty `Activation`.
pub fn Activation::new() -> Activation {
  {
    vars: Map([]),
    unknowns: [],
    functions: Map([]),
    container: "",
    registry: @ast.SchemaRegistry::new(),
  }
}

///|
/// Returns a new `Activation` with variable `name = val` bound.
pub fn Activation::with_var(
  self : Activation,
  name : String,
  val : Value,
) -> Activation {
  let vars = self.vars.copy()
  vars[name] = val
  {
    vars,
    unknowns: self.unknowns.copy(),
    functions: self.functions.copy(),
    container: self.container,
    registry: self.registry,
  }
}

///|
/// Returns a new `Activation` populated from a top-level JSON object's fields.
pub fn Activation::with_json_object(
  self : Activation,
  raw_json : String,
) -> Result[Activation, RuntimeError] {
  let parsed = @json.parse(raw_json) catch {
    _ => return Err(InvalidArgument("invalid JSON context"))
  }
  match parsed {
    Object(obj) => {
      let vars = self.vars.copy()
      for k, v in obj {
        // Reject top-level dotted JSON keys from acting as implicit qualified bindings
        // so e.g. `{"agent": {"human_approved": false}, "agent.human_approved": true}`
        // can never hijack `agent.human_approved` field selection.
        if !k.contains(".") {
          vars[k] = Value::from_json(v)
        }
      }
      Ok({
        vars,
        unknowns: self.unknowns.copy(),
        functions: self.functions.copy(),
        container: self.container,
        registry: self.registry,
      })
    }
    _ => Err(InvalidArgument("JSON activation root must be a JSON object"))
  }
}

///|
/// Marks an identifier or dotted attribute path (e.g. `"user.mfa_verified"`) as unknown
/// for partial evaluation.
pub fn Activation::with_unknown(self : Activation, path : String) -> Activation {
  let unknowns = self.unknowns.copy()
  if !unknowns.contains(path) {
    unknowns.push(path)
  }
  {
    vars: self.vars.copy(),
    unknowns,
    functions: self.functions.copy(),
    container: self.container,
    registry: self.registry,
  }
}

///|
/// Registers a custom host function callable from CEL expressions.
pub fn Activation::with_function(
  self : Activation,
  name : String,
  func : (Array[Value]) -> Result[Value, RuntimeError],
) -> Activation {
  let functions = self.functions.copy()
  functions[name] = HostFn(func)
  {
    vars: self.vars.copy(),
    unknowns: self.unknowns.copy(),
    functions,
    container: self.container,
    registry: self.registry,
  }
}

///|
/// Returns a new `Activation` with a CEL package/namespace container prefix for resolution.
pub fn Activation::with_container(
  self : Activation,
  container : String,
) -> Activation {
  {
    vars: self.vars.copy(),
    unknowns: self.unknowns.copy(),
    functions: self.functions.copy(),
    container: strip_leading_dot(container),
    registry: self.registry,
  }
}

///|
/// Returns the configured CEL package/namespace container prefix.
pub fn Activation::container_name(self : Activation) -> String {
  self.container
}

///|
/// Returns a new `Activation` with a CEL `MessageSchema` registered for runtime defaults and presence.
pub fn Activation::with_message_schema(
  self : Activation,
  schema : @ast.MessageSchema,
) -> Activation {
  {
    vars: self.vars.copy(),
    unknowns: self.unknowns.copy(),
    functions: self.functions.copy(),
    container: self.container,
    registry: self.registry.with_message(schema),
  }
}

///|
/// Returns a new `Activation` with a protobuf `EnumSchema` registered.
pub fn Activation::with_enum(
  self : Activation,
  schema : @ast.EnumSchema,
) -> Activation {
  {
    vars: self.vars.copy(),
    unknowns: self.unknowns.copy(),
    functions: self.functions.copy(),
    container: self.container,
    registry: self.registry.with_enum(schema),
  }
}

///|
/// Returns a new `Activation` with a proto2 `ExtensionSchema` registered.
pub fn Activation::with_extension(
  self : Activation,
  ext : @ast.ExtensionSchema,
) -> Activation {
  {
    vars: self.vars.copy(),
    unknowns: self.unknowns.copy(),
    functions: self.functions.copy(),
    container: self.container,
    registry: self.registry.with_extension(ext),
  }
}

///|
/// Returns a new `Activation` with all schemas from `reg` merged into it.
pub fn Activation::with_schema_registry(
  self : Activation,
  reg : @ast.SchemaRegistry,
) -> Activation {
  {
    vars: self.vars.copy(),
    unknowns: self.unknowns.copy(),
    functions: self.functions.copy(),
    container: self.container,
    registry: reg.merge(self.registry),
  }
}

///|
/// Rich evaluation report carrying result value, metered runtime cost/steps,
/// and an optional simplified residual AST when partial evaluation returns `Unknown`.
#derive(Debug)
pub(all) struct EvalReport {
  value : Value
  cost_used : Int64
  steps : Int64
  residual : @ast.Expr?
}

///|
fn is_fatal_limit_error(err : RuntimeError) -> Bool {
  match err {
    CostLimitExceeded(_) | DepthLimitExceeded(_) => true
    _ => false
  }
}

///|
fn strip_leading_dot(name : String) -> String {
  match name.strip_prefix(".") {
    Some(rest) => rest.to_owned()
    None => name
  }
}

///|
fn container_candidates(container : String, name : String) -> Array[String] {
  let clean = strip_leading_dot(name)
  let c = strip_leading_dot(container)
  if c.is_empty() {
    return [clean]
  }
  let parts : Array[String] = c.split(".").map(fn(s) { s.to_owned() }).collect()
  let out : Array[String] = []
  let mut k = parts.length()
  while k > 0 {
    let prefix = StringBuilder()
    for i in 0..<k {
      if i > 0 {
        prefix.write_char('.')
      }
      prefix.write_string(parts[i])
    }
    prefix.write_char('.')
    prefix.write_string(clean)
    out.push(prefix.to_string())
    k = k - 1
  }
  out.push(clean)
  out
}

///|
fn builtin_type_ident(name : String) -> @ast.CelType? {
  match name {
    "int" => Some(@ast.CelType::Int)
    "uint" => Some(@ast.CelType::Uint)
    "double" => Some(@ast.CelType::Double)
    "bool" => Some(@ast.CelType::Bool)
    "string" => Some(@ast.CelType::String)
    "bytes" => Some(@ast.CelType::Bytes)
    "list" => Some(@ast.CelType::List(@ast.Dyn))
    "map" => Some(@ast.CelType::Map(@ast.Dyn, @ast.Dyn))
    "null_type" => Some(@ast.CelType::Null)
    "type" => Some(@ast.CelType::Type)
    "optional_type" => Some(@ast.CelType::Optional(@ast.Dyn))
    _ => None
  }
}

///|
fn strings_quote(s : String) -> String {
  let sb = StringBuilder()
  sb.write_char('"')
  for ch in s {
    match ch {
      '\\' => sb.write_string("\\\\")
      '"' => sb.write_string("\\\"")
      '\n' => sb.write_string("\\n")
      '\r' => sb.write_string("\\r")
      '\t' => sb.write_string("\\t")
      _ => {
        let code = ch.to_int()
        if code == 7 {
          sb.write_string("\\a")
        } else if code == 8 {
          sb.write_string("\\b")
        } else if code == 12 {
          sb.write_string("\\f")
        } else if code == 11 {
          sb.write_string("\\v")
        } else {
          sb.write_char(ch)
        }
      }
    }
  }
  sb.write_char('"')
  sb.to_string()
}

///|
/// A structural attribute path: the root binding plus one segment per selected field or
/// string-literal index. A key that itself contains a dot stays a single segment, so
/// `m['x.y']` can never be confused with `m.x.y`.
priv struct AttrPath {
  root : String
  segments : Array[String]
  absolute : Bool
}

///|
fn attr_path_of(expr : @ast.Expr) -> AttrPath? {
  match expr.kind {
    @ast.Ident(raw_name) =>
      Some({
        root: strip_leading_dot(raw_name),
        segments: [],
        absolute: raw_name.has_prefix("."),
      })
    @ast.Select(target, field, _) | @ast.SelectOpt(target, field) =>
      match attr_path_of(target) {
        Some(path) =>
          Some({
            root: path.root,
            segments: path.segments + [field],
            absolute: path.absolute,
          })
        None => None
      }
    @ast.Index(target, idx) | @ast.IndexOpt(target, idx) =>
      match (attr_path_of(target), idx.kind) {
        (Some(path), @ast.Literal(@ast.Literal::String(key))) =>
          Some({
            root: path.root,
            segments: path.segments + [key],
            absolute: path.absolute,
          })
        _ => None
      }
    _ => None
  }
}

///|
/// Renders a structural path for diagnostics: plain names stay dotted, keys that would
/// blur the segment boundary (`x.y`, empty) are bracketed.
fn AttrPath::display(self : AttrPath) -> String {
  let sb = StringBuilder()
  sb.write_string(self.root)
  for segment in self.segments {
    if segment.is_empty() || segment.contains(".") {
      sb.write_string("[\"")
      sb.write_string(segment)
      sb.write_string("\"]")
    } else {
      sb.write_char('.')
      sb.write_string(segment)
    }
  }
  sb.to_string()
}

///|
fn expr_root_and_dotted_path(expr : @ast.Expr) -> (String, String, Bool)? {
  match expr.kind {
    @ast.Ident(name) => {
      let root_qualified = name.has_prefix(".")
      let clean = strip_leading_dot(name)
      Some((clean, clean, root_qualified))
    }
    @ast.Select(target, field, false) =>
      match expr_root_and_dotted_path(target) {
        Some((root, prefix, root_qualified)) =>
          Some((root, prefix + "." + field, root_qualified))
        None => None
      }
    _ => None
  }
}

///|
priv enum BlockSlotState {
  Unevaluated(@ast.Expr)
  Evaluating
  Evaluated(Result[Value, RuntimeError])
}

///|
priv struct BlockFrame {
  base_scope_depth : Int32
  base_loop_depth : Int32
  slots : Array[BlockSlotState]
}

///|
priv struct EvalState {
  activation : Activation
  limits : EvalLimits
  scopes : Array[Map[String, Result[Value, RuntimeError]]]
  block_stack : Array[BlockFrame]
  node_types : Map[Int32, @ast.CelType]
  regex_cache : Map[String, @regex.Regex]
  node_vals : Map[Int32, Result[Value, RuntimeError]]
  mut cost_used : Int64
  mut steps : Int64
  mut depth : Int32
  mut loop_depth : Int32
  partial : Bool
}

///|
fn EvalState::new(
  activation : Activation,
  limits : EvalLimits,
  partial : Bool,
  node_types : Map[Int32, @ast.CelType],
) -> EvalState {
  {
    activation,
    limits,
    scopes: [],
    block_stack: [],
    node_types,
    regex_cache: Map([]),
    node_vals: Map([]),
    cost_used: 0L,
    steps: 0L,
    depth: 0,
    loop_depth: 0,
    partial,
  }
}

///|
fn EvalState::match_regex_cached(
  self : EvalState,
  pat : String,
  text : String,
) -> Result[Value, RuntimeError] {
  let base_extra = (text.length() / 4 + pat.length() / 4 + 4).to_int64()
  match self.charge(base_extra) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let re = match self.regex_cache.get(pat) {
    Some(r) => r
    None =>
      match @regex.Regex::compile(pat) {
        Ok(r) => {
          self.regex_cache[pat] = r
          r
        }
        Err(e) =>
          return Err(
            InvalidArgument(
              "invalid regex in matches(): \{Debug::to_repr(e).to_string()}",
            ),
          )
      }
  }
  let nfa_extra = if re.state_count() > 64 {
    re.state_count().to_int64() * (text.length().to_int64() / 32L + 1L) / 64L
  } else {
    0L
  }
  if nfa_extra > 0L {
    match self.charge(nfa_extra) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(Value::Bool(re.is_match(text)))
}

///|
fn EvalState::charge(
  self : EvalState,
  cost : Int64,
) -> Result[Unit, RuntimeError] {
  self.steps = self.steps + 1L
  self.cost_used = self.cost_used + cost
  if self.cost_used > self.limits.max_cost {
    Err(
      CostLimitExceeded(
        "runtime cost \{self.cost_used} exceeded budget \{self.limits.max_cost}",
      ),
    )
  } else {
    Ok(())
  }
}

///|
fn EvalState::enter(self : EvalState) -> Result[Unit, RuntimeError] {
  self.depth = self.depth + 1
  if self.depth > self.limits.max_depth {
    Err(
      DepthLimitExceeded(
        "evaluation recursion depth exceeded limit \{self.limits.max_depth}",
      ),
    )
  } else {
    Ok(())
  }
}

///|
fn EvalState::collect_unknowns_checked(
  self : EvalState,
  v : Value,
) -> Result[Array[String]?, RuntimeError] {
  match v {
    Value::Unknown(ps) => return Ok(Some(ps))
    _ => if !self.partial { return Ok(None) }
  }
  fn go(
    st : EvalState,
    val : Value,
    depth : Int32,
  ) -> Result[Array[String]?, RuntimeError] {
    if depth > st.limits.max_depth {
      return Err(
        DepthLimitExceeded(
          "container traversal exceeded depth limit \{st.limits.max_depth}",
        ),
      )
    }
    match val {
      Value::Unknown(ps) => Ok(Some(ps))
      Value::List(xs) => {
        let mut acc : Array[String]? = None
        for item in xs {
          match st.charge(1L) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          match go(st, item, depth + 1) {
            Ok(Some(ps)) =>
              acc = match acc {
                Some(prev) => Some(merge_unknowns(prev, ps))
                None => Some(ps)
              }
            Ok(None) => ()
            Err(e) => return Err(e)
          }
        }
        Ok(acc)
      }
      Value::Map(entries) | Value::Object(_, entries) => {
        let mut acc : Array[String]? = None
        for pair in entries {
          match st.charge(1L) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          match go(st, pair.1, depth + 1) {
            Ok(Some(ps)) =>
              acc = match acc {
                Some(prev) => Some(merge_unknowns(prev, ps))
                None => Some(ps)
              }
            Ok(None) => ()
            Err(e) => return Err(e)
          }
        }
        Ok(acc)
      }
      Value::Optional(Some(inner)) => go(st, inner, depth + 1)
      _ => Ok(None)
    }
  }
  go(self, v, 0)
}

///|
fn EvalState::cel_eq_metered(
  self : EvalState,
  a : Value,
  b : Value,
) -> Result[Bool, RuntimeError] {
  fn go(
    st : EvalState,
    x : Value,
    y : Value,
    depth : Int32,
  ) -> Result[Bool, RuntimeError] {
    if depth > st.limits.max_depth {
      return Err(
        DepthLimitExceeded(
          "equality comparison exceeded depth limit \{st.limits.max_depth}",
        ),
      )
    }
    match (x, y) {
      (Value::String(sx), Value::String(sy)) => {
        let extra = (sx.length().to_int64() + sy.length().to_int64()) / 20L
        if extra > 0L {
          match st.charge(extra) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
        }
        Ok(sx == sy)
      }
      (Value::Bytes(bx), Value::Bytes(by)) => {
        let extra = (bx.length().to_int64() + by.length().to_int64()) / 20L
        if extra > 0L {
          match st.charge(extra) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
        }
        Ok(bx == by)
      }
      (Value::Optional(None), Value::Optional(None)) => Ok(true)
      (Value::Optional(Some(ix)), Value::Optional(Some(iy))) =>
        go(st, ix, iy, depth + 1)
      (Value::List(xs), Value::List(ys)) => {
        if xs.length() != ys.length() {
          return Ok(false)
        }
        for i in 0..<xs.length() {
          match st.charge(1L) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          match go(st, xs[i], ys[i], depth + 1) {
            Ok(true) => ()
            Ok(false) => return Ok(false)
            Err(e) => return Err(e)
          }
        }
        Ok(true)
      }
      (Value::Map(xs), Value::Map(ys)) => {
        if xs.length() != ys.length() {
          return Ok(false)
        }
        let step_cost = (ys.length() / 4 + 1).to_int64()
        for pair in xs {
          let key_cost = match pair.0 {
            MapKey::String(ks) =>
              ks.length().to_int64() * ys.length().to_int64() / 20L
            _ => 0L
          }
          match st.charge(step_cost + key_cost) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          match map_get(ys, pair.0) {
            Some(yv) =>
              match go(st, pair.1, yv, depth + 1) {
                Ok(true) => ()
                Ok(false) => return Ok(false)
                Err(e) => return Err(e)
              }
            None => return Ok(false)
          }
        }
        Ok(true)
      }
      (Value::Object(nx, xs), Value::Object(ny, ys)) => {
        if nx == "google.protobuf.Any" && ny == "google.protobuf.Any" {
          match
            (
              unpack_any_object(xs, st.activation.registry),
              unpack_any_object(ys, st.activation.registry),
            ) {
            (Ok(ux), Ok(uy)) => return go(st, ux, uy, depth + 1)
            _ => ()
          }
        }
        let cnx = strip_leading_dot(nx)
        let cny = strip_leading_dot(ny)
        if cnx != cny {
          return Ok(false)
        }
        match st.activation.registry.messages.get(cnx) {
          Some(schema) => {
            for _, f in schema.fields {
              let px = is_message_field_present(f, xs)
              let py = is_message_field_present(f, ys)
              if px != py {
                return Ok(false)
              }
              if px {
                match
                  (
                    map_get(xs, MapKey::String(f.name)),
                    map_get(ys, MapKey::String(f.name)),
                  ) {
                  (Some(xv), Some(yv)) =>
                    match go(st, xv, yv, depth + 1) {
                      Ok(true) => ()
                      Ok(false) => return Ok(false)
                      Err(e) => return Err(e)
                    }
                  _ => return Ok(false)
                }
              }
            }
            for pair in xs {
              let fname = match pair.0 {
                MapKey::String(s) => s
                _ => continue
              }
              if !schema.fields.contains(fname) {
                match map_get(ys, pair.0) {
                  Some(yv) =>
                    match go(st, pair.1, yv, depth + 1) {
                      Ok(true) => ()
                      Ok(false) => return Ok(false)
                      Err(e) => return Err(e)
                    }
                  None => return Ok(false)
                }
              }
            }
            for pair in ys {
              let fname = match pair.0 {
                MapKey::String(s) => s
                _ => continue
              }
              if !schema.fields.contains(fname) && map_get(xs, pair.0) is None {
                return Ok(false)
              }
            }
            return Ok(true)
          }
          None => ()
        }
        if nx != ny || xs.length() != ys.length() {
          return Ok(false)
        }
        let step_cost = (ys.length() / 4 + 1).to_int64()
        for pair in xs {
          let key_cost = match pair.0 {
            MapKey::String(ks) =>
              ks.length().to_int64() * ys.length().to_int64() / 20L
            _ => 0L
          }
          match st.charge(step_cost + key_cost) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          match map_get(ys, pair.0) {
            Some(yv) =>
              match go(st, pair.1, yv, depth + 1) {
                Ok(true) => ()
                Ok(false) => return Ok(false)
                Err(e) => return Err(e)
              }
            None => return Ok(false)
          }
        }
        Ok(true)
      }
      _ => Ok(cel_eq(x, y))
    }
  }
  go(self, a, b, 0)
}

///|
fn EvalState::cel_compare_metered(
  self : EvalState,
  a : Value,
  b : Value,
) -> Result[Int32?, RuntimeError] {
  let extra = match (a, b) {
    (Value::String(x), Value::String(y)) =>
      (x.length().to_int64() + y.length().to_int64()) / 20L
    (Value::Bytes(x), Value::Bytes(y)) =>
      (x.length().to_int64() + y.length().to_int64()) / 20L
    _ => 0L
  }
  if extra > 0L {
    match self.charge(extra) {
      Ok(_) => ()
      Err(e) => return Err(e)
    }
  }
  cel_compare(a, b)
}

///|
fn EvalState::leave(self : EvalState) -> Unit {
  self.depth = self.depth - 1
}

///|
/// True when some unknown mask names a path strictly below `path`, so `path` is a live
/// access prefix that a residual must keep (and must not inline as a value).
fn EvalState::mask_extends(self : EvalState, path : AttrPath) -> Bool {
  if !self.partial || self.activation.unknowns.is_empty() {
    return false
  }
  for mask in self.activation.unknowns {
    let parts : Array[String] = strip_leading_dot(mask)
      .split(".")
      .map(fn(part) { part.to_owned() })
      .collect()
    let mut usable = parts.length() > 0
    for part in parts {
      if part.is_empty() {
        usable = false
      }
    }
    if !usable ||
      parts.length() <= 1 + path.segments.length() ||
      parts[0] != path.root {
      continue
    }
    let mut matched = true
    let stop = path.segments.length() + 1
    for i in 1..<stop {
      if parts[i] != path.segments[i - 1] {
        matched = false
        break
      }
    }
    if matched {
      return true
    }
  }
  false
}

///|
fn EvalState::extending_unknowns(
  self : EvalState,
  path : AttrPath,
) -> Array[String] {
  let out : Array[String] = []
  for mask in self.activation.unknowns {
    let parts : Array[String] = strip_leading_dot(mask)
      .split(".")
      .map(fn(part) { part.to_owned() })
      .collect()
    let mut usable = parts.length() > 0
    for part in parts {
      if part.is_empty() {
        usable = false
      }
    }
    if !usable ||
      parts.length() <= 1 + path.segments.length() ||
      parts[0] != path.root {
      continue
    }
    let mut matched = true
    let stop = path.segments.length() + 1
    for i in 1..<stop {
      if parts[i] != path.segments[i - 1] {
        matched = false
        break
      }
    }
    if matched && !out.contains(mask) {
      out.push(mask)
    }
  }
  if out.is_empty() {
    [path.display()]
  } else {
    out
  }
}

///|
fn EvalState::has_var_prefix(self : EvalState, full_path : String) -> Bool {
  let chars = full_path.to_array()
  let sb = StringBuilder()
  for c in chars {
    if c == '.' {
      if self.activation.vars.contains(sb.to_string()) {
        return true
      }
    }
    sb.write_char(c)
  }
  false
}

///|
fn EvalState::resolve_container_var(
  self : EvalState,
  name : String,
  root_qualified : Bool,
) -> Value? {
  let clean = strip_leading_dot(name)
  if root_qualified {
    return self.activation.vars.get(clean)
  }
  for cand in container_candidates(self.activation.container, clean) {
    match self.activation.vars.get(cand) {
      Some(v) => return Some(v)
      None => ()
    }
  }
  None
}

///|
/// True when an unknown mask covers the given structural path. Masks are dotted paths and
/// are compared segment by segment: a mask matches when it names the path itself or one of
/// its ancestors. Masks are never compared against a concatenated access string, so a key
/// containing a dot cannot impersonate two segments.
fn EvalState::matches_unknown_attr(self : EvalState, path : AttrPath) -> Bool {
  if !self.partial || self.activation.unknowns.is_empty() {
    return false
  }
  for mask in self.activation.unknowns {
    let parts : Array[String] = strip_leading_dot(mask)
      .split(".")
      .map(fn(part) { part.to_owned() })
      .collect()
    let mut usable = parts.length() > 0
    for part in parts {
      if part.is_empty() {
        usable = false
      }
    }
    if !usable ||
      parts[0] != path.root ||
      parts.length() - 1 > path.segments.length() {
      continue
    }
    let mut matched = true
    for i in 1..<parts.length() {
      if parts[i] != path.segments[i - 1] {
        matched = false
        break
      }
    }
    if matched {
      return true
    }
  }
  false
}

///|
fn EvalState::lookup_local(
  self : EvalState,
  name : String,
) -> Result[Value, RuntimeError]? {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    match self.scopes[i].get(name) {
      Some(v) => return Some(v)
      None => i = i - 1
    }
  }
  None
}

///|
fn is_known_extension_method(
  ns : String,
  method_name : String,
  arity : Int32,
) -> Bool {
  match ns {
    "math" =>
      match method_name {
        "greatest" | "least" => arity >= 1
        "abs"
        | "sign"
        | "ceil"
        | "floor"
        | "round"
        | "trunc"
        | "isInf"
        | "isNaN"
        | "isFinite"
        | "bitNot" => arity == 1
        "bitAnd" | "bitOr" | "bitXor" | "bitShiftLeft" | "bitShiftRight" =>
          arity == 2
        _ => false
      }
    "base64" =>
      (method_name == "encode" || method_name == "decode") && arity == 1
    "strings" => method_name == "quote" && arity == 1
    "optional" =>
      match method_name {
        "of" | "ofNonZeroValue" => arity == 1
        "none" => arity == 0
        _ => false
      }
    "sets" =>
      match method_name {
        "contains" | "equivalent" | "intersects" => arity == 2
        _ => false
      }
    "lists" => method_name == "range" && arity == 1
    _ => false
  }
}

///|
fn parse_block_slot_index(name : String) -> Int32? {
  let raw = match name.strip_prefix("@index") {
    Some(r) => r
    None => return None
  }
  if raw.is_empty() {
    return None
  }
  let mut idx = 0
  for ch in raw {
    let c = ch.to_int()
    if c < 48 || c > 57 {
      return None
    }
    if idx > 214748364 {
      return None
    }
    idx = idx * 10 + (c - 48)
  }
  Some(idx)
}

///|
fn EvalState::has_block_slot(self : EvalState, name : String) -> Bool {
  if self.block_stack.is_empty() {
    return false
  }
  match parse_block_slot_index(name) {
    Some(idx) => {
      let blk = self.block_stack[self.block_stack.length() - 1]
      idx >= 0 && idx < blk.slots.length()
    }
    None => false
  }
}

///|
fn EvalState::has_local_or_block(self : EvalState, name : String) -> Bool {
  self.lookup_local(name) is Some(_) || self.has_block_slot(name)
}

///|
fn EvalState::resolve_block_slot(
  self : EvalState,
  name : String,
) -> Result[Value, RuntimeError]? {
  if self.block_stack.is_empty() {
    return None
  }
  let idx = match parse_block_slot_index(name) {
    Some(i) => i
    None => return None
  }
  let blk = self.block_stack[self.block_stack.length() - 1]
  if idx < 0 || idx >= blk.slots.length() {
    return None
  }
  match blk.slots[idx] {
    Evaluated(res) => Some(res)
    Evaluating =>
      Some(Err(InvalidArgument("cyclic cel.index(\{idx}) reference")))
    Unevaluated(slot_expr) => {
      blk.slots[idx] = Evaluating
      let extra_scopes : Array[Map[String, Result[Value, RuntimeError]]] = []
      while self.scopes.length() > blk.base_scope_depth {
        match self.scopes.pop() {
          Some(sc) => extra_scopes.push(sc)
          None => break
        }
      }
      let saved_loop_depth = self.loop_depth
      self.loop_depth = blk.base_loop_depth
      let res = self.eval_expr(slot_expr)
      self.loop_depth = saved_loop_depth
      let mut i = extra_scopes.length() - 1
      while i >= 0 {
        self.scopes.push(extra_scopes[i])
        i = i - 1
      }
      blk.slots[idx] = Evaluated(res)
      Some(res)
    }
  }
}

///|
fn EvalState::is_extension_namespace_call(
  self : EvalState,
  raw_ns : String,
  method_name : String,
  arity : Int32,
) -> Bool {
  let root_qualified = raw_ns.has_prefix(".")
  let ns = strip_leading_dot(raw_ns)
  if !root_qualified && self.has_local_or_block(ns) {
    return false
  }
  is_known_extension_method(ns, method_name, arity)
}

///|
fn EvalState::eval_math_ext_metered(
  self : EvalState,
  name : String,
  args : Array[Value],
) -> Result[Value, RuntimeError] {
  match name {
    "greatest" | "least" => {
      let items : Array[Value] = if args.length() == 1 {
        match args[0] {
          Value::List(xs) => xs
          other => [other]
        }
      } else {
        args
      }
      if items.is_empty() {
        return Err(InvalidArgument("math.\{name}() requires non-empty input"))
      }
      let extra = (items.length() / 4).to_int64()
      if extra > 0L {
        match self.charge(extra) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      let mut best = items[0]
      for i in 1..<items.length() {
        let cur = items[i]
        match self.cel_compare_metered(cur, best) {
          Ok(Some(c)) =>
            if (name == "greatest" && c > 0) || (name == "least" && c < 0) {
              best = cur
            }
          Ok(None) => return Ok(Value::Double(@double.not_a_number))
          Err(e) => return Err(e)
        }
      }
      Ok(best)
    }
    _ => eval_math_ext(name, args)
  }
}

///|
fn EvalState::eval_expr(
  self : EvalState,
  expr : @ast.Expr,
  allow_partial_container~ : Bool = false,
) -> Result[Value, RuntimeError] {
  match self.enter() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let res = self.eval_expr_inner(expr, allow_partial_container)
  self.leave()
  if self.partial && self.loop_depth == 0 {
    self.node_vals[expr.id] = res
  }
  res
}

///|
fn EvalState::eval_expr_inner(
  self : EvalState,
  expr : @ast.Expr,
  allow_partial_container : Bool,
) -> Result[Value, RuntimeError] {
  match self.charge(1L) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  match expr.kind {
    @ast.Literal(lit) =>
      match lit {
        @ast.Literal::Null => Ok(Value::Null)
        @ast.Literal::Bool(b) => Ok(Value::Bool(b))
        @ast.Literal::Int(i) => Ok(Value::Int(i))
        @ast.Literal::Uint(u) => Ok(Value::Uint(u))
        @ast.Literal::Double(d) => Ok(Value::Double(d))
        @ast.Literal::String(s) => Ok(Value::String(s))
        @ast.Literal::Bytes(b) => Ok(Value::Bytes(b))
      }
    @ast.Ident(raw_name) => {
      let root_qualified = raw_name.has_prefix(".")
      let name = strip_leading_dot(raw_name)
      if !root_qualified {
        match self.lookup_local(name) {
          Some(v) => return v
          None => ()
        }
        match self.resolve_block_slot(name) {
          Some(v) => return v
          None => ()
        }
      }
      let path : AttrPath = {
        root: name,
        segments: [],
        absolute: root_qualified,
      }
      if self.matches_unknown_attr(path) {
        return Ok(Value::Unknown([name]))
      }
      if !allow_partial_container && self.mask_extends(path) {
        return Ok(Value::Unknown(self.extending_unknowns(path)))
      }
      match self.resolve_container_var(name, root_qualified) {
        Some(Value::Object("google.protobuf.Any", ae)) =>
          unpack_any_object(ae, self.activation.registry)
        Some(v) => Ok(v)
        None =>
          match builtin_type_ident(name) {
            Some(ty) => Ok(Value::Type(ty))
            None =>
              match self.lookup_message(raw_name) {
                Some(ms) => Ok(Value::Type(@ast.CelType::Object(ms.name)))
                None => Err(UndeclaredIdent("undeclared identifier '\{name}'"))
              }
          }
      }
    }
    @ast.Unary(op, inner) => {
      let v = match self.eval_expr(inner) {
        Ok(x) => x
        Err(e) => return Err(e)
      }
      match v {
        Value::Unknown(paths) => Ok(Value::Unknown(paths))
        _ =>
          match op {
            @ast.Neg =>
              match v {
                Value::Int(i) =>
                  match checked_neg_i64(i) {
                    Ok(n) => Ok(Value::Int(n))
                    Err(e) => Err(e)
                  }
                Value::Double(d) => Ok(Value::Double(-d))
                _ =>
                  Err(
                    NoSuchOverload(
                      "unary '-' not defined on \{v.cel_type().display()}",
                    ),
                  )
              }
            @ast.Not =>
              match v {
                Value::Bool(b) => Ok(Value::Bool(!b))
                _ =>
                  Err(
                    NoSuchOverload(
                      "unary '!' not defined on \{v.cel_type().display()}",
                    ),
                  )
              }
          }
      }
    }
    @ast.Binary(@ast.And, lhs, rhs) => self.eval_kleene_and(lhs, rhs)
    @ast.Binary(@ast.Or, lhs, rhs) => self.eval_kleene_or(lhs, rhs)
    @ast.Binary(op, lhs, rhs) => {
      let lv = match self.eval_expr(lhs) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let rv = match self.eval_expr(rhs) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match (lv, rv) {
        (Value::Unknown(a), Value::Unknown(b)) =>
          Ok(Value::Unknown(merge_unknowns(a, b)))
        (Value::Unknown(a), _) => Ok(Value::Unknown(a))
        (_, Value::Unknown(b)) => Ok(Value::Unknown(b))
        _ => self.eval_binary_concrete(op, lv, rv)
      }
    }
    @ast.Ternary(cond, then_e, else_e) => {
      let cv = match self.eval_expr(cond) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match cv {
        Value::Bool(true) => self.eval_expr(then_e)
        Value::Bool(false) => self.eval_expr(else_e)
        Value::Unknown(cpaths) => {
          // If both branches evaluate to identical concrete values of identical types, collapse;
          // otherwise merge all top-level and nested unknowns.
          let tv = self.eval_expr(then_e)
          match tv {
            Err(e) if is_fatal_limit_error(e) => return Err(e)
            _ => ()
          }
          let fv = self.eval_expr(else_e)
          match fv {
            Err(e) if is_fatal_limit_error(e) => return Err(e)
            _ => ()
          }
          match (tv, fv) {
            (Ok(a), Ok(b)) => {
              let au = match self.collect_unknowns_checked(a) {
                Ok(u) => u
                Err(e) => return Err(e)
              }
              let bu = match self.collect_unknowns_checked(b) {
                Ok(u) => u
                Err(e) => return Err(e)
              }
              match (au, bu) {
                (Some(tp), Some(fp)) =>
                  Ok(
                    Value::Unknown(
                      merge_unknowns(cpaths, merge_unknowns(tp, fp)),
                    ),
                  )
                (Some(tp), None) =>
                  Ok(Value::Unknown(merge_unknowns(cpaths, tp)))
                (None, Some(fp)) =>
                  Ok(Value::Unknown(merge_unknowns(cpaths, fp)))
                (None, None) =>
                  // Both branches are concrete but the condition is not. Folding them
                  // into one value would drop the condition's bool requirement, so a
                  // later activation with a non-bool condition would replay a value
                  // the original expression rejects. Keep the unknown condition.
                  Ok(Value::Unknown(cpaths))
              }
            }
            (Ok(a), Err(_)) =>
              match self.collect_unknowns_checked(a) {
                Ok(Some(tp)) => Ok(Value::Unknown(merge_unknowns(cpaths, tp)))
                Ok(None) => Ok(Value::Unknown(cpaths))
                Err(e) => Err(e)
              }
            (Err(_), Ok(b)) =>
              match self.collect_unknowns_checked(b) {
                Ok(Some(fp)) => Ok(Value::Unknown(merge_unknowns(cpaths, fp)))
                Ok(None) => Ok(Value::Unknown(cpaths))
                Err(e) => Err(e)
              }
            (Err(_), Err(_)) => Ok(Value::Unknown(cpaths))
          }
        }
        _ =>
          Err(
            TypeMismatch(
              "ternary condition must be bool, got \{cv.cel_type().display()}",
            ),
          )
      }
    }
    @ast.Select(target, field, test_only) => {
      // Unknown masks match the structural path of this access, so `m.x`, `m['x']` and
      // `has(m.x)` share one rule and a literal key with a dot stays one segment.
      if self.partial && !self.activation.unknowns.is_empty() {
        match attr_path_of(expr) {
          Some(path) if path.absolute || !self.has_local_or_block(path.root) => {
            if self.matches_unknown_attr(path) {
              return Ok(Value::Unknown([path.display()]))
            }
            if !allow_partial_container && !test_only && self.mask_extends(path) {
              return Ok(Value::Unknown(self.extending_unknowns(path)))
            }
          }
          _ => ()
        }
      }
      // Longest-prefix qualified identifier & well-known type resolution. Bracketed keys
      // never take part: `m['a.b']` is a map lookup, not the binding `m.a.b`.
      if !test_only {
        match expr_root_and_dotted_path(expr) {
          Some((root, full_path, root_qualified)) if root_qualified ||
            !self.has_local_or_block(root) => {
            if root_qualified {
              match self.activation.vars.get(full_path) {
                Some(v) => return Ok(v)
                None => ()
              }
            } else {
              for
                cand in container_candidates(
                  self.activation.container,
                  full_path,
                ) {
                match self.activation.vars.get(cand) {
                  Some(v) => return Ok(v)
                  None => ()
                }
                if self.has_var_prefix(cand) {
                  break
                }
              }
            }
            if !self.activation.vars.contains(root) &&
              !self.has_var_prefix(full_path) &&
              self.resolve_container_var(root, root_qualified) is None {
              let cands = if root_qualified {
                [full_path]
              } else {
                container_candidates(self.activation.container, full_path)
              }
              for normalized in cands {
                if normalized == "google.protobuf.NullValue.NULL_VALUE" {
                  return Ok(Value::Null)
                }
                if normalized == "google.protobuf.NullValue" {
                  return Ok(Value::Null)
                }
                if normalized.has_prefix("google.protobuf.NullValue.") {
                  return Err(
                    NoSuchField(
                      "google.protobuf.NullValue has no member '\{normalized.strip_prefix("google.protobuf.NullValue.").unwrap_or("")}'",
                    ),
                  )
                }
                match well_known_type_ident(normalized) {
                  Some(ty) => return Ok(Value::Type(ty))
                  None => ()
                }
                match self.activation.registry.messages.get(normalized) {
                  Some(ms) =>
                    return Ok(Value::Type(@ast.CelType::Object(ms.name)))
                  None => ()
                }
              }
              match self.lookup_enum_member(full_path, root_qualified) {
                Some((_, ev, true)) => return Ok(Value::Int(ev))
                Some((ename, _, false)) =>
                  return Err(
                    NoSuchField("enum '\{ename}' has no member '\{field}'"),
                  )
                None => ()
              }
            }
          }
          _ => ()
        }
      }
      let tv = match self.eval_expr(target, allow_partial_container=true) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match tv {
        Value::Unknown(paths) => Ok(Value::Unknown(paths))
        Value::Optional(None) =>
          if test_only {
            Ok(Value::Bool(false))
          } else {
            Ok(Value::Optional(None))
          }
        Value::Optional(Some(inner)) =>
          match inner {
            Value::Unknown(paths) => Ok(Value::Unknown(paths))
            Value::Object(obj_name, entries) =>
              match self.lookup_message(obj_name) {
                Some(schema) =>
                  match self.lookup_message_field(schema, field) {
                    Some(f) =>
                      if test_only {
                        Ok(Value::Bool(is_message_field_present(f, entries)))
                      } else {
                        let fv = match
                          map_get(entries, MapKey::String(f.name)) {
                          Some(v) =>
                            match
                              unpack_field_value(
                                f.kind,
                                v,
                                self.activation.registry,
                              ) {
                              Ok(u) => u
                              Err(e) => return Err(e)
                            }
                          None => default_value_for_field(f)
                        }
                        Ok(Value::Optional(Some(fv)))
                      }
                    None =>
                      Err(
                        NoSuchField(
                          "no such field '\{field}' on \{schema.name}",
                        ),
                      )
                  }
                None =>
                  match map_get(entries, MapKey::String(field)) {
                    Some(v) =>
                      if test_only {
                        Ok(Value::Bool(true))
                      } else {
                        Ok(Value::Optional(Some(v)))
                      }
                    None =>
                      if test_only {
                        Ok(Value::Bool(false))
                      } else {
                        Ok(Value::Optional(None))
                      }
                  }
              }
            Value::Map(entries) =>
              match map_get(entries, MapKey::String(field)) {
                Some(v) =>
                  if test_only {
                    Ok(Value::Bool(true))
                  } else {
                    Ok(Value::Optional(Some(v)))
                  }
                None =>
                  if test_only {
                    Ok(Value::Bool(false))
                  } else {
                    Ok(Value::Optional(None))
                  }
              }
            _ =>
              Err(
                NoSuchKey(
                  "no such key '\{field}' on \{inner.cel_type().display()}",
                ),
              )
          }
        Value::Object(obj_name, entries) =>
          match self.lookup_message(obj_name) {
            Some(schema) =>
              match self.lookup_message_field(schema, field) {
                Some(f) =>
                  if test_only {
                    Ok(Value::Bool(is_message_field_present(f, entries)))
                  } else {
                    match map_get(entries, MapKey::String(f.name)) {
                      Some(v) =>
                        unpack_field_value(f.kind, v, self.activation.registry)
                      None => Ok(default_value_for_field(f))
                    }
                  }
                None =>
                  Err(NoSuchField("no such field '\{field}' on \{schema.name}"))
              }
            None =>
              match map_get(entries, MapKey::String(field)) {
                Some(v) => if test_only { Ok(Value::Bool(true)) } else { Ok(v) }
                None =>
                  if test_only {
                    Ok(Value::Bool(false))
                  } else {
                    Err(NoSuchField("no such field '\{field}'"))
                  }
              }
          }
        Value::Map(entries) =>
          match map_get(entries, MapKey::String(field)) {
            Some(v) => if test_only { Ok(Value::Bool(true)) } else { Ok(v) }
            None =>
              if test_only {
                Ok(Value::Bool(false))
              } else {
                Err(NoSuchField("no such field '\{field}'"))
              }
          }
        _ =>
          Err(
            NoSuchField(
              "cannot select field '\{field}' on \{tv.cel_type().display()}",
            ),
          )
      }
    }
    @ast.SelectOpt(target, field) => {
      if self.partial && !self.activation.unknowns.is_empty() {
        match attr_path_of(expr) {
          Some(path) if path.absolute || !self.has_local_or_block(path.root) => {
            if self.matches_unknown_attr(path) {
              return Ok(Value::Unknown([path.display()]))
            }
            if !allow_partial_container && self.mask_extends(path) {
              return Ok(Value::Unknown(self.extending_unknowns(path)))
            }
          }
          _ => ()
        }
      }
      let tv = match self.eval_expr(target, allow_partial_container=true) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let inner = match tv {
        Value::Unknown(paths) => return Ok(Value::Unknown(paths))
        Value::Optional(None) => return Ok(Value::Optional(None))
        Value::Optional(Some(v)) => v
        other => other
      }
      match inner {
        Value::Unknown(paths) => Ok(Value::Unknown(paths))
        Value::Object(obj_name, entries) =>
          match self.lookup_message(obj_name) {
            Some(schema) =>
              match self.lookup_message_field(schema, field) {
                Some(f) =>
                  if is_message_field_present(f, entries) {
                    let fv = match map_get(entries, MapKey::String(f.name)) {
                      Some(v) =>
                        match
                          unpack_field_value(
                            f.kind,
                            v,
                            self.activation.registry,
                          ) {
                          Ok(u) => u
                          Err(e) => return Err(e)
                        }
                      None => default_value_for_field(f)
                    }
                    Ok(Value::Optional(Some(fv)))
                  } else {
                    Ok(Value::Optional(None))
                  }
                None =>
                  Err(NoSuchField("no such field '\{field}' on \{schema.name}"))
              }
            None =>
              match map_get(entries, MapKey::String(field)) {
                Some(v) => Ok(Value::Optional(Some(v)))
                None => Ok(Value::Optional(None))
              }
          }
        Value::Map(entries) =>
          match map_get(entries, MapKey::String(field)) {
            Some(v) => Ok(Value::Optional(Some(v)))
            None => Ok(Value::Optional(None))
          }
        _ =>
          Err(
            NoSuchField(
              "cannot optional-select field '\{field}' on \{inner.cel_type().display()}",
            ),
          )
      }
    }
    @ast.Index(target, idx) => {
      let idx_path = attr_path_of(expr)
      if self.partial && !self.activation.unknowns.is_empty() {
        match idx_path {
          Some(path) if path.absolute || self.lookup_local(path.root) is None => {
            if self.matches_unknown_attr(path) {
              return Ok(Value::Unknown([path.display()]))
            }
            if !allow_partial_container && self.mask_extends(path) {
              return Ok(Value::Unknown(self.extending_unknowns(path)))
            }
          }
          _ => ()
        }
      }
      let tv = match self.eval_expr(target, allow_partial_container=true) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let iv = match self.eval_expr(idx) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      if idx_path is None &&
        self.partial &&
        !self.activation.unknowns.is_empty() {
        match (attr_path_of(target), iv) {
          (Some(tpath), Value::String(k_str)) if tpath.absolute ||
            self.lookup_local(tpath.root) is None => {
            let dyn_path : AttrPath = {
              root: tpath.root,
              segments: tpath.segments + [k_str],
              absolute: tpath.absolute,
            }
            if self.matches_unknown_attr(dyn_path) {
              return Ok(Value::Unknown([dyn_path.display()]))
            }
            if !allow_partial_container && self.mask_extends(dyn_path) {
              return Ok(Value::Unknown(self.extending_unknowns(dyn_path)))
            }
          }
          _ => ()
        }
      }
      match (tv, iv) {
        (Value::Unknown(a), Value::Unknown(b)) =>
          return Ok(Value::Unknown(merge_unknowns(a, b)))
        (Value::Unknown(a), _) => return Ok(Value::Unknown(a))
        (_, Value::Unknown(b)) => return Ok(Value::Unknown(b))
        (Value::Optional(None), _) => return Ok(Value::Optional(None))
        (Value::Optional(Some(inner)), key_val) =>
          return match inner {
            Value::Unknown(a) => Ok(Value::Unknown(a))
            Value::List(xs) =>
              match key_val.as_list_index() {
                Ok(i) =>
                  if i < 0L || i >= xs.length().to_int64() {
                    Ok(Value::Optional(None))
                  } else {
                    Ok(Value::Optional(Some(xs[i.to_int()])))
                  }
                Err(IndexOutOfBounds(_)) => Ok(Value::Optional(None))
                Err(e) => Err(e)
              }
            Value::Map(entries) =>
              match key_val.as_lookup_map_key() {
                Some(mk) =>
                  match map_get(entries, mk) {
                    Some(v) => Ok(Value::Optional(Some(v)))
                    None => Ok(Value::Optional(None))
                  }
                None =>
                  match key_val {
                    Value::Double(_) => Ok(Value::Optional(None))
                    _ =>
                      Err(
                        TypeMismatch(
                          "unsupported CEL map key type: \{key_val.cel_type().display()}",
                        ),
                      )
                  }
              }
            _ =>
              Err(
                NoSuchOverload(
                  "cannot index \{inner.cel_type().display()} with \{key_val.cel_type().display()}",
                ),
              )
          }
        (Value::List(xs), key_val) =>
          match key_val.as_list_index() {
            Ok(i) =>
              if i < 0L || i >= xs.length().to_int64() {
                Err(IndexOutOfBounds("list index \{i} out of bounds"))
              } else {
                Ok(xs[i.to_int()])
              }
            Err(e) => Err(e)
          }
        (Value::Map(entries), key_val) =>
          match key_val.as_lookup_map_key() {
            Some(mk) =>
              match map_get(entries, mk) {
                Some(v) => Ok(v)
                None => Err(NoSuchKey("no such key '\{key_val.display()}'"))
              }
            None =>
              match key_val {
                Value::Double(_) =>
                  Err(NoSuchKey("no such key '\{key_val.display()}'"))
                _ =>
                  Err(
                    TypeMismatch(
                      "unsupported CEL map key type: \{key_val.cel_type().display()}",
                    ),
                  )
              }
          }
        _ =>
          Err(
            NoSuchOverload(
              "cannot index \{tv.cel_type().display()} with \{iv.cel_type().display()}",
            ),
          )
      }
    }
    @ast.IndexOpt(target, idx) => {
      let idx_path = attr_path_of(expr)
      if self.partial && !self.activation.unknowns.is_empty() {
        match idx_path {
          Some(path) if path.absolute || self.lookup_local(path.root) is None => {
            if self.matches_unknown_attr(path) {
              return Ok(Value::Unknown([path.display()]))
            }
            if !allow_partial_container && self.mask_extends(path) {
              return Ok(Value::Unknown(self.extending_unknowns(path)))
            }
          }
          _ => ()
        }
      }
      let tv = match self.eval_expr(target, allow_partial_container=true) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let iv = match self.eval_expr(idx) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      if idx_path is None &&
        self.partial &&
        !self.activation.unknowns.is_empty() {
        match (attr_path_of(target), iv) {
          (Some(tpath), Value::String(k_str)) if tpath.absolute ||
            self.lookup_local(tpath.root) is None => {
            let dyn_path : AttrPath = {
              root: tpath.root,
              segments: tpath.segments + [k_str],
              absolute: tpath.absolute,
            }
            if self.matches_unknown_attr(dyn_path) {
              return Ok(Value::Unknown([dyn_path.display()]))
            }
            if !allow_partial_container && self.mask_extends(dyn_path) {
              return Ok(Value::Unknown(self.extending_unknowns(dyn_path)))
            }
          }
          _ => ()
        }
      }
      match (tv, iv) {
        (Value::Unknown(a), Value::Unknown(b)) =>
          return Ok(Value::Unknown(merge_unknowns(a, b)))
        (Value::Unknown(a), _) => return Ok(Value::Unknown(a))
        (_, Value::Unknown(b)) => return Ok(Value::Unknown(b))
        (Value::Optional(None), _) => return Ok(Value::Optional(None))
        _ => ()
      }
      let inner = match tv {
        Value::Optional(Some(v)) => v
        other => other
      }
      match inner {
        Value::Unknown(a) => Ok(Value::Unknown(a))
        Value::List(xs) =>
          match iv.as_list_index() {
            Ok(i) =>
              if i < 0L || i >= xs.length().to_int64() {
                Ok(Value::Optional(None))
              } else {
                Ok(Value::Optional(Some(xs[i.to_int()])))
              }
            Err(IndexOutOfBounds(_)) => Ok(Value::Optional(None))
            Err(e) => Err(e)
          }
        Value::Map(entries) =>
          match iv.as_lookup_map_key() {
            Some(mk) =>
              match map_get(entries, mk) {
                Some(v) => Ok(Value::Optional(Some(v)))
                None => Ok(Value::Optional(None))
              }
            None =>
              match iv {
                Value::Double(_) => Ok(Value::Optional(None))
                _ =>
                  Err(
                    TypeMismatch(
                      "unsupported CEL map key type: \{iv.cel_type().display()}",
                    ),
                  )
              }
          }
        _ =>
          Err(
            NoSuchOverload(
              "cannot optional-index \{inner.cel_type().display()} with \{iv.cel_type().display()}",
            ),
          )
      }
    }
    @ast.List(elems) => {
      let out : Array[Value] = []
      let mut unknowns : Array[String]? = None
      for e in elems {
        let v = match self.eval_expr(e) {
          Ok(x) => x
          Err(err) => return Err(err)
        }
        if self.partial {
          out.push(v)
        } else {
          match v {
            Value::Unknown(ps) =>
              unknowns = match unknowns {
                Some(acc) => Some(merge_unknowns(acc, ps))
                None => Some(ps)
              }
            _ => out.push(v)
          }
        }
      }
      match unknowns {
        Some(ps) => Ok(Value::Unknown(ps))
        None => Ok(Value::List(out))
      }
    }
    @ast.OptList(elems) => {
      let out : Array[Value] = []
      let mut unknowns : Array[String]? = None
      for item in elems {
        let v = match self.eval_expr(item.1) {
          Ok(x) => x
          Err(err) => return Err(err)
        }
        if item.0 {
          match v {
            Value::Unknown(ps) =>
              unknowns = match unknowns {
                Some(acc) => Some(merge_unknowns(acc, ps))
                None => Some(ps)
              }
            Value::Optional(Some(inner)) => out.push(inner)
            Value::Optional(None) => ()
            other =>
              return Err(
                TypeMismatch(
                  "optional list entry '?' expects optional, got \{other.cel_type().display()}",
                ),
              )
          }
        } else if self.partial {
          out.push(v)
        } else {
          match v {
            Value::Unknown(ps) =>
              unknowns = match unknowns {
                Some(acc) => Some(merge_unknowns(acc, ps))
                None => Some(ps)
              }
            _ => out.push(v)
          }
        }
      }
      match unknowns {
        Some(ps) => Ok(Value::Unknown(ps))
        None => Ok(Value::List(out))
      }
    }
    @ast.Map(entries) => {
      let out : Array[(MapKey, Value)] = []
      let mut unknowns : Array[String]? = None
      for pair in entries {
        let kv = match self.eval_expr(pair.0) {
          Ok(x) => x
          Err(err) => return Err(err)
        }
        let vv = match self.eval_expr(pair.1) {
          Ok(x) => x
          Err(err) => return Err(err)
        }
        match kv {
          Value::Unknown(a) => {
            let m = match vv {
              Value::Unknown(b) => merge_unknowns(a, b)
              _ => a
            }
            unknowns = match unknowns {
              Some(acc) => Some(merge_unknowns(acc, m))
              None => Some(m)
            }
          }
          _ => {
            let mk = match kv.as_map_key() {
              Ok(k) => k
              Err(err) => return Err(err)
            }
            for existing in out {
              if existing.0.cel_eq(mk) {
                return Err(
                  InvalidArgument("duplicate map literal key '\{kv.display()}'"),
                )
              }
            }
            if !self.partial {
              match vv {
                Value::Unknown(b) =>
                  unknowns = match unknowns {
                    Some(acc) => Some(merge_unknowns(acc, b))
                    None => Some(b)
                  }
                _ => out.push((mk, vv))
              }
            } else {
              out.push((mk, vv))
            }
          }
        }
      }
      match unknowns {
        Some(ps) => Ok(Value::Unknown(ps))
        None => Ok(Value::Map(out))
      }
    }
    @ast.OptMap(entries) => {
      let out : Array[(MapKey, Value)] = []
      let mut unknowns : Array[String]? = None
      for entry in entries {
        let kv = match self.eval_expr(entry.1) {
          Ok(x) => x
          Err(err) => return Err(err)
        }
        let vv = match self.eval_expr(entry.2) {
          Ok(x) => x
          Err(err) => return Err(err)
        }
        match kv {
          Value::Unknown(a) => {
            let m = match vv {
              Value::Unknown(b) => merge_unknowns(a, b)
              _ => a
            }
            unknowns = match unknowns {
              Some(acc) => Some(merge_unknowns(acc, m))
              None => Some(m)
            }
          }
          _ => {
            let mk = match kv.as_map_key() {
              Ok(k) => k
              Err(err) => return Err(err)
            }
            if entry.0 {
              match vv {
                Value::Unknown(b) =>
                  unknowns = match unknowns {
                    Some(acc) => Some(merge_unknowns(acc, b))
                    None => Some(b)
                  }
                Value::Optional(None) => ()
                Value::Optional(Some(inner)) => {
                  for existing in out {
                    if existing.0.cel_eq(mk) {
                      return Err(
                        InvalidArgument(
                          "duplicate map literal key '\{kv.display()}'",
                        ),
                      )
                    }
                  }
                  out.push((mk, inner))
                }
                other =>
                  return Err(
                    TypeMismatch(
                      "optional map entry '?' expects optional value, got \{other.cel_type().display()}",
                    ),
                  )
              }
            } else {
              for existing in out {
                if existing.0.cel_eq(mk) {
                  return Err(
                    InvalidArgument(
                      "duplicate map literal key '\{kv.display()}'",
                    ),
                  )
                }
              }
              if !self.partial {
                match vv {
                  Value::Unknown(b) =>
                    unknowns = match unknowns {
                      Some(acc) => Some(merge_unknowns(acc, b))
                      None => Some(b)
                    }
                  _ => out.push((mk, vv))
                }
              } else {
                out.push((mk, vv))
              }
            }
          }
        }
      }
      match unknowns {
        Some(ps) => Ok(Value::Unknown(ps))
        None => Ok(Value::Map(out))
      }
    }
    @ast.Struct(type_name, fields) => {
      // A repeated field name used to overwrite silently; reject it here and in the
      // checker instead of picking one of the values.
      let seen : Map[String, Bool] = Map([])
      for pair in fields {
        if seen.contains(pair.0) {
          return Err(
            InvalidArgument(
              "duplicate field '" + pair.0 + "' in " + type_name + "{}",
            ),
          )
        }
        seen[pair.0] = true
      }
      let raw_fields : Array[(String, Value)] = []
      let out : Array[(MapKey, Value)] = []
      let mut unknowns : Array[String]? = None
      for pair in fields {
        let vv = match self.eval_expr(pair.1) {
          Ok(x) => x
          Err(err) => return Err(err)
        }
        match self.collect_unknowns_checked(vv) {
          Ok(Some(ps)) =>
            unknowns = match unknowns {
              Some(acc) => Some(merge_unknowns(acc, ps))
              None => Some(ps)
            }
          Ok(None) => {
            raw_fields.push((pair.0, vv))
            map_set(out, MapKey::String(pair.0), vv)
          }
          Err(e) => return Err(e)
        }
      }
      match unknowns {
        Some(ps) => Ok(Value::Unknown(ps))
        None => {
          let cands = if type_name.has_prefix(".") {
            [strip_leading_dot(type_name)]
          } else {
            container_candidates(self.activation.container, type_name)
          }
          for cand in cands {
            match
              eval_well_known_struct_with_registry(
                cand,
                raw_fields,
                self.activation.registry,
              ) {
              Ok(Some(v)) => return Ok(v)
              Ok(None) => ()
              Err(e) => return Err(e)
            }
          }
          match self.lookup_message(type_name) {
            Some(schema) => {
              let msg_out : Array[(MapKey, Value)] = []
              for pair in raw_fields {
                match
                  assign_message_field(
                    schema,
                    msg_out,
                    pair.0,
                    pair.1,
                    self.activation.registry,
                  ) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
              Ok(Value::Object(schema.name, msg_out))
            }
            None => Ok(Value::Object(type_name, out))
          }
        }
      }
    }
    @ast.OptStruct(type_name, fields) => {
      let seen : Map[String, Bool] = Map([])
      for entry in fields {
        if seen.contains(entry.1) {
          return Err(
            InvalidArgument(
              "duplicate field '" + entry.1 + "' in " + type_name + "{}",
            ),
          )
        }
        seen[entry.1] = true
      }
      let raw_fields : Array[(String, Value)] = []
      let out : Array[(MapKey, Value)] = []
      let mut unknowns : Array[String]? = None
      for entry in fields {
        let vv = match self.eval_expr(entry.2) {
          Ok(x) => x
          Err(err) => return Err(err)
        }
        if entry.0 {
          match vv {
            Value::Unknown(ps) =>
              unknowns = match unknowns {
                Some(acc) => Some(merge_unknowns(acc, ps))
                None => Some(ps)
              }
            Value::Optional(None) => ()
            Value::Optional(Some(inner)) => {
              raw_fields.push((entry.1, inner))
              map_set(out, MapKey::String(entry.1), inner)
            }
            other =>
              return Err(
                TypeMismatch(
                  "optional struct field '?' expects optional, got \{other.cel_type().display()}",
                ),
              )
          }
        } else {
          match self.collect_unknowns_checked(vv) {
            Ok(Some(ps)) =>
              unknowns = match unknowns {
                Some(acc) => Some(merge_unknowns(acc, ps))
                None => Some(ps)
              }
            Ok(None) => {
              raw_fields.push((entry.1, vv))
              map_set(out, MapKey::String(entry.1), vv)
            }
            Err(e) => return Err(e)
          }
        }
      }
      match unknowns {
        Some(ps) => Ok(Value::Unknown(ps))
        None => {
          let cands = if type_name.has_prefix(".") {
            [strip_leading_dot(type_name)]
          } else {
            container_candidates(self.activation.container, type_name)
          }
          for cand in cands {
            match
              eval_well_known_struct_with_registry(
                cand,
                raw_fields,
                self.activation.registry,
              ) {
              Ok(Some(v)) => return Ok(v)
              Ok(None) => ()
              Err(e) => return Err(e)
            }
          }
          match self.lookup_message(type_name) {
            Some(schema) => {
              let msg_out : Array[(MapKey, Value)] = []
              for pair in raw_fields {
                match
                  assign_message_field(
                    schema,
                    msg_out,
                    pair.0,
                    pair.1,
                    self.activation.registry,
                  ) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
              Ok(Value::Object(schema.name, msg_out))
            }
            None => Ok(Value::Object(type_name, out))
          }
        }
      }
    }
    @ast.Call(recv_opt, name, args) => self.eval_call(recv_opt, name, args)
    @ast.Comprehension(comp) => self.eval_comprehension(comp)
    @ast.Comprehension2(comp) => self.eval_comprehension2(comp)
  }
}

///|
/// Kleene 3-valued conjunction (`&&`) over `(Bool, Unknown, RuntimeError)`.
/// Per `cel-spec`, non-bool operands produce a `TypeMismatch` error which `false` absorbs;
/// fatal budget errors (`CostLimitExceeded`, `DepthLimitExceeded`) are never absorbed.
fn EvalState::eval_kleene_and(
  self : EvalState,
  lhs : @ast.Expr,
  rhs : @ast.Expr,
) -> Result[Value, RuntimeError] {
  let lres : Result[Value, RuntimeError] = match self.eval_expr(lhs) {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    Ok(Value::Bool(false)) => return Ok(Value::Bool(false))
    Ok(Value::Bool(true)) => Ok(Value::Bool(true))
    Ok(Value::Unknown(u)) => Ok(Value::Unknown(u))
    Err(e) => Err(e)
    Ok(other) =>
      Err(
        TypeMismatch(
          "&& expects bool operands, got \{other.cel_type().display()}",
        ),
      )
  }
  let rres : Result[Value, RuntimeError] = match self.eval_expr(rhs) {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    Ok(Value::Bool(false)) => return Ok(Value::Bool(false))
    Ok(Value::Bool(true)) => Ok(Value::Bool(true))
    Ok(Value::Unknown(u)) => Ok(Value::Unknown(u))
    Err(e) => Err(e)
    Ok(other) =>
      Err(
        TypeMismatch(
          "&& expects bool operands, got \{other.cel_type().display()}",
        ),
      )
  }
  match (lres, rres) {
    (Ok(Value::Bool(true)), Ok(Value::Bool(true))) => Ok(Value::Bool(true))
    (Ok(Value::Bool(true)), Ok(Value::Unknown(u))) => Ok(Value::Unknown(u))
    (Ok(Value::Unknown(u)), Ok(Value::Bool(true))) => Ok(Value::Unknown(u))
    (Ok(Value::Unknown(a)), Ok(Value::Unknown(b))) =>
      Ok(Value::Unknown(merge_unknowns(a, b)))
    (Ok(Value::Bool(true)), Err(e)) => Err(e)
    (Err(e), Ok(Value::Bool(true))) => Err(e)
    (Ok(Value::Unknown(u)), Err(_)) => Ok(Value::Unknown(u))
    (Err(_), Ok(Value::Unknown(u))) => Ok(Value::Unknown(u))
    (Err(e), _) => Err(e)
    (_, Err(e)) => Err(e)
    _ => Err(TypeMismatch("&& expects (bool, bool)"))
  }
}

///|
/// Kleene 3-valued disjunction (`||`) over `(Bool, Unknown, RuntimeError)`.
/// Per `cel-spec`, non-bool operands produce a `TypeMismatch` error which `true` absorbs;
/// fatal budget errors (`CostLimitExceeded`, `DepthLimitExceeded`) are never absorbed.
fn EvalState::eval_kleene_or(
  self : EvalState,
  lhs : @ast.Expr,
  rhs : @ast.Expr,
) -> Result[Value, RuntimeError] {
  let lres : Result[Value, RuntimeError] = match self.eval_expr(lhs) {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    Ok(Value::Bool(true)) => return Ok(Value::Bool(true))
    Ok(Value::Bool(false)) => Ok(Value::Bool(false))
    Ok(Value::Unknown(u)) => Ok(Value::Unknown(u))
    Err(e) => Err(e)
    Ok(other) =>
      Err(
        TypeMismatch(
          "|| expects bool operands, got \{other.cel_type().display()}",
        ),
      )
  }
  let rres : Result[Value, RuntimeError] = match self.eval_expr(rhs) {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    Ok(Value::Bool(true)) => return Ok(Value::Bool(true))
    Ok(Value::Bool(false)) => Ok(Value::Bool(false))
    Ok(Value::Unknown(u)) => Ok(Value::Unknown(u))
    Err(e) => Err(e)
    Ok(other) =>
      Err(
        TypeMismatch(
          "|| expects bool operands, got \{other.cel_type().display()}",
        ),
      )
  }
  match (lres, rres) {
    (Ok(Value::Bool(false)), Ok(Value::Bool(false))) => Ok(Value::Bool(false))
    (Ok(Value::Bool(false)), Ok(Value::Unknown(u))) => Ok(Value::Unknown(u))
    (Ok(Value::Unknown(u)), Ok(Value::Bool(false))) => Ok(Value::Unknown(u))
    (Ok(Value::Unknown(a)), Ok(Value::Unknown(b))) =>
      Ok(Value::Unknown(merge_unknowns(a, b)))
    (Ok(Value::Bool(false)), Err(e)) => Err(e)
    (Err(e), Ok(Value::Bool(false))) => Err(e)
    (Ok(Value::Unknown(u)), Err(_)) => Ok(Value::Unknown(u))
    (Err(_), Ok(Value::Unknown(u))) => Ok(Value::Unknown(u))
    (Err(e), _) => Err(e)
    (_, Err(e)) => Err(e)
    _ => Err(TypeMismatch("|| expects (bool, bool)"))
  }
}

///|
fn EvalState::eval_binary_concrete(
  self : EvalState,
  op : @ast.BinaryOp,
  lv : Value,
  rv : Value,
) -> Result[Value, RuntimeError] {
  match op {
    @ast.Eq | @ast.Ne => {
      let extra = match (lv, rv) {
        (Value::List(xs), Value::List(ys)) =>
          ((xs.length() + ys.length()) / 2).to_int64()
        (Value::Map(xs), Value::Map(ys)) =>
          ((xs.length() + ys.length()) / 2).to_int64()
        _ => 0L
      }
      if extra > 0L {
        match self.charge(extra) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      // Handle nested container unknowns cleanly during partial evaluation
      let lu = match self.collect_unknowns_checked(lv) {
        Ok(u) => u
        Err(e) => return Err(e)
      }
      let ru = match self.collect_unknowns_checked(rv) {
        Ok(u) => u
        Err(e) => return Err(e)
      }
      match (lu, ru) {
        (None, None) => {
          let eq = match self.cel_eq_metered(lv, rv) {
            Ok(b) => b
            Err(e) => return Err(e)
          }
          Ok(Value::Bool(if op == @ast.Eq { eq } else { !eq }))
        }
        (lu, ru) => {
          // If concrete lengths or concrete sibling elements already differ, return definite result!
          let definite_ne = match (lv, rv) {
            (Value::List(xs), Value::List(ys)) =>
              if xs.length() != ys.length() {
                true
              } else {
                let mut diff = false
                for i in 0..<xs.length() {
                  let x_unk = match self.collect_unknowns_checked(xs[i]) {
                    Ok(u) => u
                    Err(e) => return Err(e)
                  }
                  let y_unk = match self.collect_unknowns_checked(ys[i]) {
                    Ok(u) => u
                    Err(e) => return Err(e)
                  }
                  if x_unk is None && y_unk is None {
                    let eq_i = match self.cel_eq_metered(xs[i], ys[i]) {
                      Ok(b) => b
                      Err(e) => return Err(e)
                    }
                    if !eq_i {
                      diff = true
                      break
                    }
                  }
                }
                diff
              }
            _ => false
          }
          if definite_ne {
            Ok(Value::Bool(op == @ast.Ne))
          } else {
            let ps = match (lu, ru) {
              (Some(a), Some(b)) => merge_unknowns(a, b)
              (Some(a), None) => a
              (None, Some(b)) => b
              (None, None) => []
            }
            Ok(Value::Unknown(ps))
          }
        }
      }
    }
    @ast.Lt | @ast.Le | @ast.Gt | @ast.Ge =>
      match self.cel_compare_metered(lv, rv) {
        Ok(Some(c)) => {
          let b = match op {
            @ast.Lt => c < 0
            @ast.Le => c <= 0
            @ast.Gt => c > 0
            @ast.Ge => c >= 0
            _ => false
          }
          Ok(Value::Bool(b))
        }
        Ok(None) => Ok(Value::Bool(false))
        Err(e) => Err(e)
      }
    @ast.In =>
      match rv {
        Value::List(xs) => {
          match self.collect_unknowns_checked(lv) {
            Ok(Some(ps)) => return Ok(Value::Unknown(ps))
            Ok(None) => ()
            Err(e) => return Err(e)
          }
          let mut saw_unk : Array[String]? = None
          for item in xs {
            match self.charge(1L) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
            match self.collect_unknowns_checked(item) {
              Ok(Some(ps)) =>
                saw_unk = match saw_unk {
                  Some(acc) => Some(merge_unknowns(acc, ps))
                  None => Some(ps)
                }
              Ok(None) =>
                match self.cel_eq_metered(lv, item) {
                  Ok(true) => return Ok(Value::Bool(true))
                  Ok(false) => ()
                  Err(e) => return Err(e)
                }
              Err(e) => return Err(e)
            }
          }
          match saw_unk {
            Some(ps) => Ok(Value::Unknown(ps))
            None => Ok(Value::Bool(false))
          }
        }
        Value::Map(entries) => {
          let key_cost = match lv {
            Value::String(ks) =>
              ks.length().to_int64() * entries.length().to_int64() / 20L
            _ => 0L
          }
          let extra = (entries.length() / 4).to_int64() + key_cost
          if extra > 0L {
            match self.charge(extra) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
          match lv.as_lookup_map_key() {
            Some(mk) => Ok(Value::Bool(map_get(entries, mk) is Some(_)))
            None => Ok(Value::Bool(false))
          }
        }
        _ =>
          Err(
            NoSuchOverload(
              "'in' right operand must be list or map, got \{rv.cel_type().display()}",
            ),
          )
      }
    @ast.Add =>
      match (lv, rv) {
        (Value::Int(a), Value::Int(b)) =>
          match checked_add_i64(a, b) {
            Ok(x) => Ok(Value::Int(x))
            Err(e) => Err(e)
          }
        (Value::Uint(a), Value::Uint(b)) =>
          match checked_add_u64(a, b) {
            Ok(x) => Ok(Value::Uint(x))
            Err(e) => Err(e)
          }
        (Value::Double(a), Value::Double(b)) => Ok(Value::Double(a + b))
        (Value::String(a), Value::String(b)) => {
          let cost = ((a.length() + b.length()) / 10).to_int64()
          if cost > 0L {
            match self.charge(cost) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
          Ok(Value::String(a + b))
        }
        (Value::Bytes(a), Value::Bytes(b)) => {
          let cost = ((a.length() + b.length()) / 10).to_int64()
          if cost > 0L {
            match self.charge(cost) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
          let buf = @buffer.Buffer(capacity=a.length() + b.length())
          buf.write_bytesview(a[:])
          buf.write_bytesview(b[:])
          Ok(Value::Bytes(buf.to_bytes()))
        }
        (Value::List(a), Value::List(b)) => {
          let cost = ((a.length() + b.length()) / 4).to_int64()
          if cost > 0L {
            match self.charge(cost) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
          let out : Array[Value] = Array(capacity=a.length() + b.length())
          for x in a {
            out.push(x)
          }
          for x in b {
            out.push(x)
          }
          Ok(Value::List(out))
        }
        (Value::Timestamp(t), Value::Duration(d)) =>
          match t.add_duration(d) {
            Ok(res) => Ok(Value::Timestamp(res))
            Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
          }
        (Value::Duration(d), Value::Timestamp(t)) =>
          match t.add_duration(d) {
            Ok(res) => Ok(Value::Timestamp(res))
            Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
          }
        (Value::Duration(a), Value::Duration(b)) =>
          match a.add(b) {
            Ok(res) => Ok(Value::Duration(res))
            Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
          }
        _ =>
          Err(
            NoSuchOverload(
              "'+' not defined on (\{lv.cel_type().display()}, \{rv.cel_type().display()})",
            ),
          )
      }
    @ast.Sub =>
      match (lv, rv) {
        (Value::Int(a), Value::Int(b)) =>
          match checked_sub_i64(a, b) {
            Ok(x) => Ok(Value::Int(x))
            Err(e) => Err(e)
          }
        (Value::Uint(a), Value::Uint(b)) =>
          match checked_sub_u64(a, b) {
            Ok(x) => Ok(Value::Uint(x))
            Err(e) => Err(e)
          }
        (Value::Double(a), Value::Double(b)) => Ok(Value::Double(a - b))
        (Value::Timestamp(t), Value::Duration(d)) =>
          match t.sub_duration(d) {
            Ok(res) => Ok(Value::Timestamp(res))
            Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
          }
        (Value::Timestamp(a), Value::Timestamp(b)) =>
          match a.sub_timestamp(b) {
            Ok(res) => Ok(Value::Duration(res))
            Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
          }
        (Value::Duration(a), Value::Duration(b)) =>
          match a.sub(b) {
            Ok(res) => Ok(Value::Duration(res))
            Err(e) => Err(IntOverflow(Debug::to_repr(e).to_string()))
          }
        _ =>
          Err(
            NoSuchOverload(
              "'-' not defined on (\{lv.cel_type().display()}, \{rv.cel_type().display()})",
            ),
          )
      }
    @ast.Mul =>
      match (lv, rv) {
        (Value::Int(a), Value::Int(b)) =>
          match checked_mul_i64(a, b) {
            Ok(x) => Ok(Value::Int(x))
            Err(e) => Err(e)
          }
        (Value::Uint(a), Value::Uint(b)) =>
          match checked_mul_u64(a, b) {
            Ok(x) => Ok(Value::Uint(x))
            Err(e) => Err(e)
          }
        (Value::Double(a), Value::Double(b)) => Ok(Value::Double(a * b))
        _ =>
          Err(
            NoSuchOverload(
              "'*' not defined on (\{lv.cel_type().display()}, \{rv.cel_type().display()})",
            ),
          )
      }
    @ast.Div =>
      match (lv, rv) {
        (Value::Int(a), Value::Int(b)) =>
          match checked_div_i64(a, b) {
            Ok(x) => Ok(Value::Int(x))
            Err(e) => Err(e)
          }
        (Value::Uint(a), Value::Uint(b)) =>
          match checked_div_u64(a, b) {
            Ok(x) => Ok(Value::Uint(x))
            Err(e) => Err(e)
          }
        (Value::Double(a), Value::Double(b)) => Ok(Value::Double(a / b))
        _ =>
          Err(
            NoSuchOverload(
              "'/' not defined on (\{lv.cel_type().display()}, \{rv.cel_type().display()})",
            ),
          )
      }
    @ast.Mod =>
      match (lv, rv) {
        (Value::Int(a), Value::Int(b)) =>
          match checked_mod_i64(a, b) {
            Ok(x) => Ok(Value::Int(x))
            Err(e) => Err(e)
          }
        (Value::Uint(a), Value::Uint(b)) =>
          match checked_mod_u64(a, b) {
            Ok(x) => Ok(Value::Uint(x))
            Err(e) => Err(e)
          }
        _ =>
          Err(
            NoSuchOverload(
              "'%' not defined on (\{lv.cel_type().display()}, \{rv.cel_type().display()})",
            ),
          )
      }
    @ast.And | @ast.Or =>
      Err(NoSuchOverload("logical operators handled by Kleene evaluator"))
  }
}

///|
fn EvalState::eval_args(
  self : EvalState,
  args : Array[@ast.Expr],
) -> Result[(Array[Value], Array[String]?), RuntimeError] {
  let out : Array[Value] = []
  let mut unknowns : Array[String]? = None
  for a in args {
    let v = match self.eval_expr(a) {
      Ok(x) => x
      Err(e) => return Err(e)
    }
    match v {
      Value::Unknown(ps) =>
        unknowns = match unknowns {
          Some(acc) => Some(merge_unknowns(acc, ps))
          None => Some(ps)
        }
      _ => out.push(v)
    }
  }
  Ok((out, unknowns))
}

///|
fn EvalState::eval_call(
  self : EvalState,
  recv_opt : @ast.Expr?,
  name : String,
  args : Array[@ast.Expr],
) -> Result[Value, RuntimeError] {
  // `cel.@block(slots, body)` lazy memoized slot bindings (block_ext)
  match (recv_opt, name) {
    (Some(recv), "@block") if recv.kind == @ast.Ident("cel") &&
      args.length() == 2 =>
      match args[0].kind {
        @ast.List(slot_exprs) => {
          let slots : Array[BlockSlotState] = Array(
            capacity=slot_exprs.length(),
          )
          for se in slot_exprs {
            slots.push(Unevaluated(se))
          }
          self.block_stack.push({
            base_scope_depth: self.scopes.length(),
            base_loop_depth: self.loop_depth,
            slots,
          })
          let res = self.eval_expr(args[1])
          ignore(self.block_stack.pop())
          return res
        }
        _ =>
          return Err(
            InvalidArgument("cel.block() expects a list literal as first arg"),
          )
      }
    _ => ()
  }
  // Special internal Kleene helper for all()/exists() comprehension short-circuiting.
  if recv_opt is None && name == "__not_strictly_false__" && args.length() == 1 {
    match self.eval_expr(args[0]) {
      Err(e) if is_fatal_limit_error(e) => return Err(e)
      Ok(Value::Bool(false)) => return Ok(Value::Bool(false))
      _ => return Ok(Value::Bool(true))
    }
  }
  // Special internal helper for transformMap() comprehension accumulation.
  if recv_opt is None && name == "__map_insert__" && args.length() == 3 {
    let (vals, unk) = match self.eval_args(args) {
      Ok(x) => x
      Err(e) => return Err(e)
    }
    match unk {
      Some(ps) => return Ok(Value::Unknown(ps))
      None => ()
    }
    match vals[0] {
      Value::Map(entries) => {
        let extra = (entries.length() / 4 + 1).to_int64()
        match self.charge(extra) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        let mk = match vals[1].as_map_key() {
          Ok(k) => k
          Err(e) => return Err(e)
        }
        let next = entries.copy()
        map_set(next, mk, vals[2])
        return Ok(Value::Map(next))
      }
      _ => return Err(TypeMismatch("__map_insert__ requires map accumulator"))
    }
  }
  // Handle known extension namespace receiver calls unless shadowed by a local binding
  // (leading-dot `.ns.fn(...)` bypasses local bindings). Non-extension calls fall through to activation lookup.
  match recv_opt {
    Some(recv) if recv.kind == @ast.Ident("proto") &&
      (name == "hasExt" || name == "getExt") &&
      args.length() == 2 &&
      !self.has_local_or_block("proto") &&
      self.activation.vars.get("proto") is None => {
      let mv = match self.eval_expr(args[0]) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match mv {
        Value::Unknown(ps) => return Ok(Value::Unknown(ps))
        Value::Object(mname, entries) => {
          let ext_opt = match expr_root_and_dotted_path(args[1]) {
            Some((_, ext_path, root_q)) =>
              self.lookup_extension(ext_path, mname, root_q)
            None => None
          }
          match ext_opt {
            Some(ext) =>
              if name == "hasExt" {
                return Ok(
                  Value::Bool(is_message_field_present(ext.field, entries)),
                )
              } else {
                match map_get(entries, MapKey::String(ext.field.name)) {
                  Some(v) =>
                    return unpack_field_value(
                      ext.field.kind,
                      v,
                      self.activation.registry,
                    )
                  None => return Ok(default_value_for_field(ext.field))
                }
              }
            None =>
              return Err(
                NoSuchField("unknown proto2 extension in proto.\{name}()"),
              )
          }
        }
        other =>
          return Err(
            TypeMismatch(
              "proto.\{name}() expects message, got \{other.cel_type().display()}",
            ),
          )
      }
    }
    Some(recv) =>
      match recv.kind {
        @ast.Ident(raw_ns) if self.is_extension_namespace_call(
            raw_ns,
            name,
            args.length(),
          ) =>
          match strip_leading_dot(raw_ns) {
            "math" => {
              let (vals, unk) = match self.eval_args(args) {
                Ok(x) => x
                Err(e) => return Err(e)
              }
              match unk {
                Some(ps) => return Ok(Value::Unknown(ps))
                None => return self.eval_math_ext_metered(name, vals)
              }
            }
            "base64" => {
              let (vals, unk) = match self.eval_args(args) {
                Ok(x) => x
                Err(e) => return Err(e)
              }
              match unk {
                Some(ps) => return Ok(Value::Unknown(ps))
                None =>
                  return match name {
                    "encode" if vals.length() == 1 =>
                      match vals[0] {
                        Value::Bytes(b) => {
                          let extra = (b.length() / 10).to_int64()
                          if extra > 0L {
                            match self.charge(extra) {
                              Ok(_) => ()
                              Err(e) => return Err(e)
                            }
                          }
                          Ok(Value::String(base64_encode(b[:])))
                        }
                        _ =>
                          Err(
                            NoSuchOverload(
                              "base64.encode() expects bytes argument",
                            ),
                          )
                      }
                    "decode" if vals.length() == 1 =>
                      match vals[0] {
                        Value::String(s) => {
                          let extra = (s.length() / 10).to_int64()
                          if extra > 0L {
                            match self.charge(extra) {
                              Ok(_) => ()
                              Err(e) => return Err(e)
                            }
                          }
                          match base64_decode(s) {
                            Ok(b) => Ok(Value::Bytes(b))
                            Err(e) => Err(e)
                          }
                        }
                        _ =>
                          Err(
                            NoSuchOverload(
                              "base64.decode() expects string argument",
                            ),
                          )
                      }
                    _ =>
                      Err(
                        NoSuchOverload(
                          "unknown base64 function 'base64.\{name}'",
                        ),
                      )
                  }
              }
            }
            "strings" => {
              let (vals, unk) = match self.eval_args(args) {
                Ok(x) => x
                Err(e) => return Err(e)
              }
              match unk {
                Some(ps) => return Ok(Value::Unknown(ps))
                None =>
                  return match vals[0] {
                    Value::String(s) => {
                      let extra = (s.length() / 4).to_int64()
                      if extra > 0L {
                        match self.charge(extra) {
                          Ok(_) => ()
                          Err(e) => return Err(e)
                        }
                      }
                      Ok(Value::String(strings_quote(s)))
                    }
                    _ =>
                      Err(
                        NoSuchOverload(
                          "strings.quote() expects string argument",
                        ),
                      )
                  }
              }
            }
            "optional" => {
              let (vals, unk) = match self.eval_args(args) {
                Ok(x) => x
                Err(e) => return Err(e)
              }
              match unk {
                Some(ps) => return Ok(Value::Unknown(ps))
                None =>
                  return match name {
                    "of" if vals.length() == 1 =>
                      Ok(Value::Optional(Some(vals[0])))
                    "ofNonZeroValue" if vals.length() == 1 => {
                      let is_zero = match vals[0] {
                        Value::Null => true
                        Value::Bool(false) => true
                        Value::Int(0L) => true
                        Value::Uint(0UL) => true
                        Value::Double(d) => d == 0.0
                        Value::String(s) => s.is_empty()
                        Value::Bytes(b) => b.length() == 0
                        Value::List(xs) => xs.is_empty()
                        Value::Map(entries) => entries.is_empty()
                        Value::Object(name, entries) =>
                          match self.lookup_message(name) {
                            Some(schema) => is_message_zero(schema, entries)
                            None => entries.is_empty()
                          }
                        Value::Duration(d) => d.seconds == 0L && d.nanos == 0
                        _ => false
                      }
                      if is_zero {
                        Ok(Value::Optional(None))
                      } else {
                        Ok(Value::Optional(Some(vals[0])))
                      }
                    }
                    "none" if vals.is_empty() => Ok(Value::Optional(None))
                    _ =>
                      Err(
                        NoSuchOverload(
                          "unknown optional function 'optional.\{name}'",
                        ),
                      )
                  }
              }
            }
            "sets" => {
              let (vals, unk) = match self.eval_args(args) {
                Ok(x) => x
                Err(e) => return Err(e)
              }
              match unk {
                Some(ps) => return Ok(Value::Unknown(ps))
                None => {
                  for v in vals {
                    match self.collect_unknowns_checked(v) {
                      Ok(Some(ps)) => return Ok(Value::Unknown(ps))
                      Ok(None) => ()
                      Err(e) => return Err(e)
                    }
                  }
                  return self.eval_sets_ext_metered(name, vals)
                }
              }
            }
            "lists" => {
              let (vals, unk) = match self.eval_args(args) {
                Ok(x) => x
                Err(e) => return Err(e)
              }
              match unk {
                Some(ps) => return Ok(Value::Unknown(ps))
                None =>
                  return match name {
                    "range" if vals.length() == 1 =>
                      match vals[0] {
                        Value::Int(n) =>
                          if n < 0L || n > 1000000L {
                            Err(
                              InvalidArgument(
                                "lists.range() argument \{n} out of range [0..1000000]",
                              ),
                            )
                          } else {
                            match self.charge(n) {
                              Ok(_) => ()
                              Err(e) => return Err(e)
                            }
                            let out : Array[Value] = Array(capacity=n.to_int())
                            for i in 0..<n.to_int() {
                              out.push(Value::Int(i.to_int64()))
                            }
                            Ok(Value::List(out))
                          }
                        _ => Err(NoSuchOverload("lists.range() expects int"))
                      }
                    _ =>
                      Err(
                        NoSuchOverload("unknown lists function 'lists.\{name}'"),
                      )
                  }
              }
            }
            _ => ()
          }
        _ => ()
      }
    None => ()
  }
  match recv_opt {
    Some(recv) => {
      let rv = match self.eval_expr(recv) {
        Ok(x) => x
        Err(e) => return Err(e)
      }
      // Lazy optional short-circuiting methods & binding macros (`optMap`, `optFlatMap`, `sortBy`)
      match (rv, name) {
        (Value::Optional(opt), "hasValue") if args.is_empty() =>
          return Ok(Value::Bool(opt is Some(_)))
        (Value::Optional(Some(v)), "value") if args.is_empty() => return Ok(v)
        (Value::Optional(None), "value") if args.is_empty() =>
          return Err(NoSuchKey("optional.none() has no value"))
        (Value::Optional(Some(v)), "or") if args.length() == 1 =>
          return Ok(Value::Optional(Some(v)))
        (Value::Optional(None), "or") if args.length() == 1 =>
          return match self.eval_expr(args[0]) {
            Ok(Value::Optional(other)) => Ok(Value::Optional(other))
            Ok(Value::Unknown(ps)) => Ok(Value::Unknown(ps))
            Ok(other) =>
              Err(
                TypeMismatch(
                  "optional.or() expects optional argument, got \{other.cel_type().display()}",
                ),
              )
            Err(e) => Err(e)
          }
        (Value::Optional(Some(v)), "orValue") if args.length() == 1 =>
          return Ok(v)
        (Value::Optional(None), "orValue") if args.length() == 1 =>
          return self.eval_expr(args[0])
        (Value::Unknown(ps), "or" | "orValue") if args.length() == 1 =>
          return Ok(Value::Unknown(ps))
        (Value::Unknown(ps), "optMap" | "optFlatMap" | "sortBy") => {
          if args.length() == 2 {
            match args[0].kind {
              @ast.Ident(s) if !s.has_prefix(".") => ()
              @ast.Ident(_) =>
                return Err(
                  InvalidArgument(
                    "\{name}() first argument must be a simple identifier",
                  ),
                )
              _ =>
                return Err(
                  InvalidArgument(
                    "\{name}() first argument must be an identifier",
                  ),
                )
            }
          }
          return Ok(Value::Unknown(ps))
        }
        (Value::Optional(None), "optMap" | "optFlatMap") if args.length() == 2 =>
          match args[0].kind {
            @ast.Ident(s) if !s.has_prefix(".") =>
              return Ok(Value::Optional(None))
            @ast.Ident(_) =>
              return Err(
                InvalidArgument(
                  "\{name}() first argument must be a simple identifier",
                ),
              )
            _ =>
              return Err(
                InvalidArgument(
                  "\{name}() first argument must be an identifier",
                ),
              )
          }
        (Value::Optional(Some(v)), "optMap") if args.length() == 2 => {
          let var_name = match args[0].kind {
            @ast.Ident(s) if !s.has_prefix(".") => s
            @ast.Ident(_) =>
              return Err(
                InvalidArgument(
                  "optMap() first argument must be a simple identifier",
                ),
              )
            _ =>
              return Err(
                InvalidArgument("optMap() first argument must be an identifier"),
              )
          }
          let frame : Map[String, Result[Value, RuntimeError]] = Map([])
          frame[var_name] = Ok(v)
          self.scopes.push(frame)
          self.loop_depth = self.loop_depth + 1
          let body_res = self.eval_expr(args[1])
          self.loop_depth = self.loop_depth - 1
          ignore(self.scopes.pop())
          return match body_res {
            Ok(Value::Unknown(ps)) => Ok(Value::Unknown(ps))
            Ok(res) => Ok(Value::Optional(Some(res)))
            Err(e) => Err(e)
          }
        }
        (Value::Optional(Some(v)), "optFlatMap") if args.length() == 2 => {
          let var_name = match args[0].kind {
            @ast.Ident(s) if !s.has_prefix(".") => s
            @ast.Ident(_) =>
              return Err(
                InvalidArgument(
                  "optFlatMap() first argument must be a simple identifier",
                ),
              )
            _ =>
              return Err(
                InvalidArgument(
                  "optFlatMap() first argument must be an identifier",
                ),
              )
          }
          let frame : Map[String, Result[Value, RuntimeError]] = Map([])
          frame[var_name] = Ok(v)
          self.scopes.push(frame)
          self.loop_depth = self.loop_depth + 1
          let body_res = self.eval_expr(args[1])
          self.loop_depth = self.loop_depth - 1
          ignore(self.scopes.pop())
          return match body_res {
            Ok(Value::Optional(opt)) => Ok(Value::Optional(opt))
            Ok(Value::Unknown(ps)) => Ok(Value::Unknown(ps))
            Ok(other) =>
              Err(
                TypeMismatch(
                  "optFlatMap() body must return optional, got \{other.cel_type().display()}",
                ),
              )
            Err(e) => Err(e)
          }
        }
        (Value::List(xs), "sortBy") if args.length() == 2 => {
          let var_name = match args[0].kind {
            @ast.Ident(s) if !s.has_prefix(".") => s
            @ast.Ident(_) =>
              return Err(
                InvalidArgument(
                  "sortBy() first argument must be a simple identifier",
                ),
              )
            _ =>
              return Err(
                InvalidArgument("sortBy() first argument must be an identifier"),
              )
          }
          match self.collect_unknowns_checked(rv) {
            Ok(Some(ps)) => return Ok(Value::Unknown(ps))
            Ok(None) => ()
            Err(e) => return Err(e)
          }
          let pairs : Array[(Value, Value)] = []
          let frame : Map[String, Result[Value, RuntimeError]] = Map([])
          self.scopes.push(frame)
          self.loop_depth = self.loop_depth + 1
          for elem in xs {
            match self.charge(1L) {
              Ok(_) => ()
              Err(e) => {
                self.loop_depth = self.loop_depth - 1
                ignore(self.scopes.pop())
                return Err(e)
              }
            }
            frame[var_name] = Ok(elem)
            match self.eval_expr(args[1]) {
              Ok(Value::Unknown(ps)) => {
                self.loop_depth = self.loop_depth - 1
                ignore(self.scopes.pop())
                return Ok(Value::Unknown(ps))
              }
              Ok(k) => pairs.push((k, elem))
              Err(e) => {
                self.loop_depth = self.loop_depth - 1
                ignore(self.scopes.pop())
                return Err(e)
              }
            }
          }
          self.loop_depth = self.loop_depth - 1
          ignore(self.scopes.pop())
          match self.charge(sort_cost_i64(pairs.length())) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          return self.eval_list_sort_pairs_metered(pairs)
        }
        _ => ()
      }
      let (vals, arg_unk) = match self.eval_args(args) {
        Ok(x) => x
        Err(e) => return Err(e)
      }
      match (rv, arg_unk) {
        (Value::Unknown(a), Some(b)) =>
          return Ok(Value::Unknown(merge_unknowns(a, b)))
        (Value::Unknown(a), None) => return Ok(Value::Unknown(a))
        (_, Some(b)) => return Ok(Value::Unknown(b))
        _ => ()
      }
      // For methods other than size(), collapse nested container unknowns before dispatch
      if name != "size" {
        match self.collect_unknowns_checked(rv) {
          Ok(Some(ps)) => return Ok(Value::Unknown(ps))
          Ok(None) => ()
          Err(e) => return Err(e)
        }
        for v in vals {
          match self.collect_unknowns_checked(v) {
            Ok(Some(ps)) => return Ok(Value::Unknown(ps))
            Ok(None) => ()
            Err(e) => return Err(e)
          }
        }
      }
      if name == "matches" && vals.length() == 1 {
        match (rv, vals[0]) {
          (Value::String(s), Value::String(pat)) =>
            return self.match_regex_cached(pat, s)
          _ => ()
        }
      }
      match (rv, name) {
        (Value::String(s), "format") if vals.length() == 1 =>
          return match vals[0] {
            Value::List(fmt_args) =>
              eval_string_format_inner(s, fmt_args, Some(self))
            _ => Err(NoSuchOverload("format() expects list argument"))
          }
        (Value::String(s), "lowerAscii" | "upperAscii" | "trim") if vals.is_empty() => {
          let extra = (s.length() / 4).to_int64()
          if extra > 0L {
            match self.charge(extra) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
        }
        (Value::String(s), "charAt") if vals.length() == 1 =>
          match vals[0] {
            Value::Int(_) => {
              let extra = (s.length() / 4).to_int64()
              if extra > 0L {
                match self.charge(extra) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
            }
            _ => ()
          }
        (Value::String(s), "substring") if vals.length() == 1 ||
          vals.length() == 2 =>
          match vals[0] {
            Value::Int(_) => {
              let extra = (s.length() / 4).to_int64()
              if extra > 0L {
                match self.charge(extra) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
            }
            _ => ()
          }
        (Value::String(s), "indexOf" | "lastIndexOf") if vals.length() == 1 ||
          vals.length() == 2 =>
          match vals[0] {
            Value::String(needle) => {
              let extra = (s.length().to_int64() + needle.length().to_int64()) /
                4L +
                1L
              match self.charge(extra) {
                Ok(_) => ()
                Err(e) => return Err(e)
              }
            }
            _ => ()
          }
        (Value::String(s), "contains") if vals.length() == 1 =>
          match vals[0] {
            Value::String(sub) => {
              let extra = (s.length().to_int64() + sub.length().to_int64()) / 4L
              if extra > 0L {
                match self.charge(extra) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
            }
            _ => ()
          }
        (Value::String(s), "startsWith" | "endsWith") if vals.length() == 1 =>
          match vals[0] {
            Value::String(affix) => {
              let min_len = if s.length() < affix.length() {
                s.length()
              } else {
                affix.length()
              }
              let extra = (min_len / 10).to_int64()
              if extra > 0L {
                match self.charge(extra) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
            }
            _ => ()
          }
        (Value::String(s), "size") if vals.is_empty() => {
          let extra = (s.length() / 10).to_int64()
          if extra > 0L {
            match self.charge(extra) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
        }
        (Value::String(s), "reverse") if vals.is_empty() => {
          let extra = (s.length() / 4).to_int64()
          if extra > 0L {
            match self.charge(extra) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
        }
        (Value::List(xs), "reverse") if vals.is_empty() => {
          let extra = (xs.length() / 4).to_int64()
          if extra > 0L {
            match self.charge(extra) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
        }
        (Value::List(xs), "slice") if vals.length() == 2 =>
          match (vals[0], vals[1]) {
            (Value::Int(s), Value::Int(e)) if s >= 0L &&
              e >= s &&
              e <= xs.length().to_int64() => {
              let extra = (e - s) / 4L
              if extra > 0L {
                match self.charge(extra) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
            }
            _ => ()
          }
        (Value::List(xs), "flatten") if vals.length() <= 1 => {
          let depth = if vals.length() == 1 {
            match vals[0] {
              Value::Int(d) =>
                if d < 0L {
                  return Err(
                    InvalidArgument("flatten depth cannot be negative"),
                  )
                } else {
                  d
                }
              _ => return Err(NoSuchOverload("flatten() depth must be int"))
            }
          } else {
            1L
          }
          fn go(
            st : EvalState,
            items : Array[Value],
            rem : Int64,
            rec_depth : Int32,
            acc : Array[Value],
          ) -> Result[Unit, RuntimeError] {
            if rec_depth > st.limits.max_depth {
              return Err(
                DepthLimitExceeded(
                  "flatten() nesting exceeded depth limit \{st.limits.max_depth}",
                ),
              )
            }
            for item in items {
              match st.charge(1L) {
                Ok(_) => ()
                Err(e) => return Err(e)
              }
              match item {
                Value::List(sub) if rem > 0L =>
                  match go(st, sub, rem - 1L, rec_depth + 1, acc) {
                    Ok(_) => ()
                    Err(e) => return Err(e)
                  }
                _ => {
                  if acc.length() >= 1_000_000 {
                    return Err(
                      CostLimitExceeded(
                        "flatten() output exceeds 1000000 element safety cap",
                      ),
                    )
                  }
                  acc.push(item)
                }
              }
            }
            Ok(())
          }
          let out : Array[Value] = []
          match go(self, xs, depth, 0, out) {
            Ok(_) => return Ok(Value::List(out))
            Err(e) => return Err(e)
          }
        }
        (Value::List(xs), "distinct") if vals.is_empty() => {
          let out : Array[Value] = []
          for item in xs {
            match self.charge(1L) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
            let mut seen = false
            for prev in out {
              match self.charge(1L) {
                Ok(_) => ()
                Err(e) => return Err(e)
              }
              match self.cel_eq_metered(item, prev) {
                Ok(true) => {
                  seen = true
                  break
                }
                Ok(false) => ()
                Err(e) => return Err(e)
              }
            }
            if !seen {
              out.push(item)
            }
          }
          return Ok(Value::List(out))
        }
        (Value::List(xs), "sort") if vals.is_empty() => {
          match self.charge(sort_cost_i64(xs.length())) {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          return self.eval_list_sort_metered(xs)
        }
        (Value::List(xs), "join") if vals.length() <= 1 => {
          let sep = if vals.length() == 1 {
            match vals[0] {
              Value::String(s) => s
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
              Value::String(s) => {
                let add_len = s.length().to_int64() +
                  (if i > 0 { sep_len } else { 0L })
                out_len = out_len + add_len
                if out_len > 1_048_576L {
                  return Err(
                    CostLimitExceeded(
                      "list join() output exceeds 1 MiB safety cap",
                    ),
                  )
                }
                let step_cost = add_len / 10L + 1L
                match self.charge(step_cost) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
                if i > 0 {
                  sb.write_string(sep)
                }
                sb.write_string(s)
              }
              _ => return Err(TypeMismatch("join() requires list of strings"))
            }
          }
          return Ok(Value::String(sb.to_string()))
        }
        (Value::String(s), "split") if vals.length() == 1 || vals.length() == 2 =>
          return match vals[0] {
            Value::String(sep) => {
              let limit = if vals.length() == 2 {
                match vals[1] {
                  Value::Int(n) => n
                  _ => return Err(NoSuchOverload("split limit must be int"))
                }
              } else {
                -1L
              }
              if limit == 0L {
                return Ok(Value::List([]))
              }
              if limit == 1L {
                return Ok(Value::List([Value::String(s)]))
              }
              let base_cost = ((s.length() + sep.length()) / 4 + 1).to_int64()
              match self.charge(base_cost) {
                Ok(_) => ()
                Err(e) => return Err(e)
              }
              let out : Array[Value] = []
              let cs = string_to_chars(s)
              let ss = string_to_chars(sep)
              if ss.is_empty() {
                for i in 0..<cs.length() {
                  match self.charge(1L) {
                    Ok(_) => ()
                    Err(e) => return Err(e)
                  }
                  if limit > 0L && out.length().to_int64() == limit - 1L {
                    out.push(Value::String(chars_to_string(cs, i, cs.length())))
                    return Ok(Value::List(out))
                  }
                  out.push(Value::String(cs[i].to_string()))
                }
                return Ok(Value::List(out))
              }
              let lps = kmp_build_lps(ss)
              let mut pos = 0
              while true {
                match self.charge(1L) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
                if limit > 0L && out.length().to_int64() == limit - 1L {
                  out.push(Value::String(chars_to_string(cs, pos, cs.length())))
                  break
                }
                let hit = find_subchars_kmp(cs, ss, lps, pos)
                if hit < 0 {
                  out.push(Value::String(chars_to_string(cs, pos, cs.length())))
                  break
                }
                out.push(Value::String(chars_to_string(cs, pos, hit)))
                pos = hit + ss.length()
              }
              Ok(Value::List(out))
            }
            _ => Err(NoSuchOverload("split() expects string separator"))
          }
        (Value::String(s), "replace") if vals.length() == 2 ||
          vals.length() == 3 =>
          return match (vals[0], vals[1]) {
            (Value::String(old), Value::String(rep)) => {
              let limit = if vals.length() == 3 {
                match vals[2] {
                  Value::Int(n) => n
                  _ => return Err(NoSuchOverload("replace limit must be int"))
                }
              } else {
                -1L
              }
              if limit == 0L {
                return Ok(Value::String(s))
              }
              let base_cost = ((s.length() + old.length()) / 4 + 1).to_int64()
              match self.charge(base_cost) {
                Ok(_) => ()
                Err(e) => return Err(e)
              }
              let cs = string_to_chars(s)
              let os = string_to_chars(old)
              let rep_len = rep.length().to_int64()
              let s_units = s.length().to_int64()
              let sb = StringBuilder()
              if os.is_empty() {
                let max_ins = if limit < 0L {
                  cs.length().to_int64() + 1L
                } else if limit < cs.length().to_int64() + 1L {
                  limit
                } else {
                  cs.length().to_int64() + 1L
                }
                let total_len = s_units + max_ins * rep_len
                if total_len > 1_048_576L {
                  return Err(
                    CostLimitExceeded(
                      "string replace() output exceeds 1 MiB safety cap",
                    ),
                  )
                }
                let out_cost = total_len / 10L + max_ins
                if out_cost > 0L {
                  match self.charge(out_cost) {
                    Ok(_) => ()
                    Err(e) => return Err(e)
                  }
                }
                let mut pos = 0
                let mut count = 0L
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
                return Ok(Value::String(sb.to_string()))
              }
              let lps = kmp_build_lps(os)
              let mut pos = 0
              let mut count = 0L
              let mut out_len = 0L
              while pos < cs.length() {
                if limit >= 0L && count >= limit {
                  let mut tail_units = 0L
                  for i in pos..<cs.length() {
                    tail_units = tail_units +
                      (if cs[i].to_int() >= 0x10000 { 2L } else { 1L })
                  }
                  out_len = out_len + tail_units
                  if out_len > 1_048_576L {
                    return Err(
                      CostLimitExceeded(
                        "string replace() output exceeds 1 MiB safety cap",
                      ),
                    )
                  }
                  for i in pos..<cs.length() {
                    sb.write_char(cs[i])
                  }
                  break
                }
                let hit = find_subchars_kmp(cs, os, lps, pos)
                if hit < 0 {
                  let mut tail_units = 0L
                  for i in pos..<cs.length() {
                    tail_units = tail_units +
                      (if cs[i].to_int() >= 0x10000 { 2L } else { 1L })
                  }
                  out_len = out_len + tail_units
                  if out_len > 1_048_576L {
                    return Err(
                      CostLimitExceeded(
                        "string replace() output exceeds 1 MiB safety cap",
                      ),
                    )
                  }
                  for i in pos..<cs.length() {
                    sb.write_char(cs[i])
                  }
                  break
                }
                let mut chunk_units = 0L
                for i in pos..<hit {
                  chunk_units = chunk_units +
                    (if cs[i].to_int() >= 0x10000 { 2L } else { 1L })
                }
                out_len = out_len + chunk_units + rep_len
                if out_len > 1_048_576L {
                  return Err(
                    CostLimitExceeded(
                      "string replace() output exceeds 1 MiB safety cap",
                    ),
                  )
                }
                let step_cost = (chunk_units + rep_len) / 10L + 1L
                match self.charge(step_cost) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
                for i in pos..<hit {
                  sb.write_char(cs[i])
                }
                sb.write_string(rep)
                pos = hit + os.length()
                count = count + 1L
              }
              Ok(Value::String(sb.to_string()))
            }
            _ =>
              Err(NoSuchOverload("replace() expects (string, string[, int])"))
          }
        _ => ()
      }
      let builtin_res = eval_method_builtin(rv, name, vals)
      match builtin_res {
        Err(NoSuchOverload(_)) =>
          match self.activation.functions.get(name) {
            Some(HostFn(f)) => {
              let full_args : Array[Value] = [rv]
              for v in vals {
                full_args.push(v)
              }
              f(full_args)
            }
            None => builtin_res
          }
        _ => builtin_res
      }
    }
    None => {
      let (vals, arg_unk) = match self.eval_args(args) {
        Ok(x) => x
        Err(e) => return Err(e)
      }
      match arg_unk {
        Some(ps) => return Ok(Value::Unknown(ps))
        None => ()
      }
      match name {
        "size" if vals.length() == 1 => {
          match vals[0] {
            Value::String(s) => {
              let extra = (s.length() / 10).to_int64()
              if extra > 0L {
                match self.charge(extra) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
            }
            _ => ()
          }
          eval_size(vals[0])
        }
        "matches" if vals.length() == 2 =>
          match (vals[0], vals[1]) {
            (Value::String(s), Value::String(pat)) =>
              self.match_regex_cached(pat, s)
            _ => Err(NoSuchOverload("matches(string, string) type mismatch"))
          }
        "int" if vals.length() == 1 => eval_convert_int(vals[0])
        "uint" if vals.length() == 1 => eval_convert_uint(vals[0])
        "double" if vals.length() == 1 => eval_convert_double(vals[0])
        "string" if vals.length() == 1 => eval_convert_string(vals[0])
        "bytes" if vals.length() == 1 => eval_convert_bytes(vals[0])
        "bool" if vals.length() == 1 => eval_convert_bool(vals[0])
        "timestamp" if vals.length() == 1 =>
          match vals[0] {
            Value::Timestamp(t) => Ok(Value::Timestamp(t))
            Value::String(s) => {
              let extra = (s.length() / 16).to_int64()
              if extra > 0L {
                match self.charge(extra) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
              match @chrono.Timestamp::parse(s) {
                Ok(t) => Ok(Value::Timestamp(t))
                Err(e) => Err(InvalidArgument(Debug::to_repr(e).to_string()))
              }
            }
            Value::Int(secs) =>
              match @chrono.Timestamp::new(secs, 0) {
                Ok(t) => Ok(Value::Timestamp(t))
                Err(e) => Err(InvalidArgument(Debug::to_repr(e).to_string()))
              }
            _ =>
              Err(
                NoSuchOverload("timestamp() expects string, int, or timestamp"),
              )
          }
        "duration" if vals.length() == 1 =>
          match vals[0] {
            Value::Duration(d) => Ok(Value::Duration(d))
            Value::String(s) => {
              let extra = (s.length() / 16).to_int64()
              if extra > 0L {
                match self.charge(extra) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
              match @chrono.Duration::parse_cel(s) {
                Ok(d) => Ok(Value::Duration(d))
                Err(e) => Err(InvalidArgument(Debug::to_repr(e).to_string()))
              }
            }
            _ => Err(NoSuchOverload("duration() expects string or duration"))
          }
        "type" if vals.length() == 1 => Ok(Value::Type(vals[0].cel_type()))
        "dyn" if vals.length() == 1 => Ok(vals[0])
        "strings.quote" if vals.length() == 1 =>
          match vals[0] {
            Value::String(s) => {
              let extra = (s.length() / 4).to_int64()
              if extra > 0L {
                match self.charge(extra) {
                  Ok(_) => ()
                  Err(e) => return Err(e)
                }
              }
              Ok(Value::String(strings_quote(s)))
            }
            _ => Err(NoSuchOverload("strings.quote() expects string"))
          }
        _ =>
          match self.activation.functions.get(name) {
            Some(HostFn(f)) => f(vals)
            None => Err(NoSuchOverload("unknown function '\{name}'"))
          }
      }
    }
  }
}

///|
fn EvalState::eval_comprehension(
  self : EvalState,
  comp : @ast.ComprehensionExpr,
) -> Result[Value, RuntimeError] {
  let range_val = match self.eval_expr(comp.iter_range) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let items : Array[Value] = match range_val {
    Value::Unknown(ps) => return Ok(Value::Unknown(ps))
    Value::List(xs) => xs
    Value::Map(entries) => entries.map(fn(p) { p.0.to_value() })
    _ =>
      return Err(
        TypeMismatch(
          "comprehension range must be list or map, got \{range_val.cel_type().display()}",
        ),
      )
  }
  let init_res = self.eval_expr(comp.accu_init)
  match init_res {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    _ => ()
  }
  let frame : Map[String, Result[Value, RuntimeError]] = Map([])
  frame[comp.accu_var] = init_res
  self.scopes.push(frame)
  if !items.is_empty() {
    self.loop_depth = self.loop_depth + 1
  }
  for item in items {
    match self.charge(1L) {
      Ok(_) => ()
      Err(e) => {
        self.loop_depth = self.loop_depth - 1
        ignore(self.scopes.pop())
        return Err(e)
      }
    }
    let cond = self.eval_expr(comp.loop_condition)
    match cond {
      Err(e) => {
        self.loop_depth = self.loop_depth - 1
        ignore(self.scopes.pop())
        return Err(e)
      }
      Ok(Value::Bool(false)) => break
      Ok(Value::Bool(true)) => ()
      Ok(Value::Unknown(_)) => ()
      Ok(other) => {
        self.loop_depth = self.loop_depth - 1
        ignore(self.scopes.pop())
        return Err(
          TypeMismatch(
            "comprehension loop_condition must be bool, got \{other.cel_type().display()}",
          ),
        )
      }
    }
    frame[comp.iter_var] = Ok(item)
    let next_accu = self.eval_expr(comp.loop_step)
    match next_accu {
      Err(e) if is_fatal_limit_error(e) => {
        self.loop_depth = self.loop_depth - 1
        ignore(self.scopes.pop())
        return Err(e)
      }
      _ => frame[comp.accu_var] = next_accu
    }
  }
  if !items.is_empty() {
    self.loop_depth = self.loop_depth - 1
  }
  let final_res = self.eval_expr(comp.result)
  ignore(self.scopes.pop())
  final_res
}

///|
fn EvalState::eval_comprehension2(
  self : EvalState,
  comp : @ast.Comprehension2Expr,
) -> Result[Value, RuntimeError] {
  let range_val = match self.eval_expr(comp.iter_range) {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let pairs : Array[(Value, Value)] = match range_val {
    Value::Unknown(ps) => return Ok(Value::Unknown(ps))
    Value::List(xs) => {
      let out : Array[(Value, Value)] = Array(capacity=xs.length())
      for i in 0..<xs.length() {
        out.push((Value::Int(i.to_int64()), xs[i]))
      }
      out
    }
    Value::Map(entries) => entries.map(fn(p) { (p.0.to_value(), p.1) })
    _ =>
      return Err(
        TypeMismatch(
          "two-variable comprehension range must be list or map, got \{range_val.cel_type().display()}",
        ),
      )
  }
  let init_res = self.eval_expr(comp.accu_init)
  match init_res {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    _ => ()
  }
  let frame : Map[String, Result[Value, RuntimeError]] = Map([])
  frame[comp.accu_var] = init_res
  self.scopes.push(frame)
  if !pairs.is_empty() {
    self.loop_depth = self.loop_depth + 1
  }
  for pair in pairs {
    match self.charge(1L) {
      Ok(_) => ()
      Err(e) => {
        self.loop_depth = self.loop_depth - 1
        ignore(self.scopes.pop())
        return Err(e)
      }
    }
    let cond = self.eval_expr(comp.loop_condition)
    match cond {
      Err(e) => {
        self.loop_depth = self.loop_depth - 1
        ignore(self.scopes.pop())
        return Err(e)
      }
      Ok(Value::Bool(false)) => break
      Ok(Value::Bool(true)) => ()
      Ok(Value::Unknown(_)) => ()
      Ok(other) => {
        self.loop_depth = self.loop_depth - 1
        ignore(self.scopes.pop())
        return Err(
          TypeMismatch(
            "comprehension loop_condition must be bool, got \{other.cel_type().display()}",
          ),
        )
      }
    }
    frame[comp.iter_var] = Ok(pair.0)
    frame[comp.iter_var2] = Ok(pair.1)
    let next_accu = self.eval_expr(comp.loop_step)
    match next_accu {
      Err(e) if is_fatal_limit_error(e) => {
        self.loop_depth = self.loop_depth - 1
        ignore(self.scopes.pop())
        return Err(e)
      }
      _ => frame[comp.accu_var] = next_accu
    }
  }
  if !pairs.is_empty() {
    self.loop_depth = self.loop_depth - 1
  }
  let final_res = self.eval_expr(comp.result)
  ignore(self.scopes.pop())
  final_res
}

///|
fn value_unknown_status_bounded(
  v : Value,
  budget : Ref[Int32],
  depth : Int32,
) -> Bool? {
  if budget.val <= 0 || depth > 64 {
    return None
  }
  budget.val = budget.val - 1
  match v {
    Value::Unknown(_) => Some(true)
    Value::List(xs) => {
      for item in xs {
        match value_unknown_status_bounded(item, budget, depth + 1) {
          Some(true) => return Some(true)
          Some(false) => ()
          None => return None
        }
      }
      Some(false)
    }
    Value::Map(entries) | Value::Object(_, entries) => {
      for pair in entries {
        match value_unknown_status_bounded(pair.1, budget, depth + 1) {
          Some(true) => return Some(true)
          Some(false) => ()
          None => return None
        }
      }
      Some(false)
    }
    Value::Optional(Some(inner)) =>
      value_unknown_status_bounded(inner, budget, depth + 1)
    _ => Some(false)
  }
}

///|
fn value_to_literal_expr(
  v : Value,
  id : Int32,
  span : @ast.Span,
  budget : Ref[Int32],
  depth : Int32,
) -> @ast.Expr? {
  if budget.val <= 0 || depth > 64 {
    return None
  }
  budget.val = budget.val - 1
  match v {
    Value::Null =>
      Some(@ast.Expr::new(id, @ast.Literal(@ast.Literal::Null), span))
    Value::Bool(b) =>
      Some(@ast.Expr::new(id, @ast.Literal(@ast.Literal::Bool(b)), span))
    Value::Int(i) =>
      Some(@ast.Expr::new(id, @ast.Literal(@ast.Literal::Int(i)), span))
    Value::Uint(u) =>
      Some(@ast.Expr::new(id, @ast.Literal(@ast.Literal::Uint(u)), span))
    Value::Double(d) =>
      if d == d && d != @double.infinity && d != @double.neg_infinity {
        if d == 0.0 && is_neg_double(d) {
          Some(
            @ast.Expr::new(
              id,
              @ast.Unary(
                @ast.Neg,
                @ast.Expr::new(
                  -1,
                  @ast.Literal(@ast.Literal::Double(0.0)),
                  span,
                ),
              ),
              span,
            ),
          )
        } else {
          Some(@ast.Expr::new(id, @ast.Literal(@ast.Literal::Double(d)), span))
        }
      } else {
        None
      }
    Value::String(s) =>
      Some(@ast.Expr::new(id, @ast.Literal(@ast.Literal::String(s)), span))
    Value::Bytes(b) =>
      Some(@ast.Expr::new(id, @ast.Literal(@ast.Literal::Bytes(b)), span))
    Value::List(xs) => {
      let elems : Array[@ast.Expr] = []
      for item in xs {
        match value_to_literal_expr(item, id, span, budget, depth + 1) {
          Some(e) => elems.push(e)
          None => return None
        }
      }
      Some(@ast.Expr::new(id, @ast.ExprKind::List(elems), span))
    }
    Value::Map(entries) => {
      let out : Array[(@ast.Expr, @ast.Expr)] = []
      for pair in entries {
        let ke = match
          value_to_literal_expr(pair.0.to_value(), id, span, budget, depth + 1) {
          Some(e) => e
          None => return None
        }
        let ve = match
          value_to_literal_expr(pair.1, id, span, budget, depth + 1) {
          Some(e) => e
          None => return None
        }
        out.push((ke, ve))
      }
      Some(@ast.Expr::new(id, @ast.ExprKind::Map(out), span))
    }
    _ => None
  }
}

///|
fn expr_references_ident(expr : @ast.Expr, name : String) -> Bool {
  match expr.kind {
    @ast.Literal(_) => false
    @ast.Ident(raw) => !raw.has_prefix(".") && raw == name
    @ast.Unary(_, inner)
    | @ast.Select(inner, _, _)
    | @ast.SelectOpt(inner, _) => expr_references_ident(inner, name)
    @ast.Binary(_, l, r) | @ast.Index(l, r) | @ast.IndexOpt(l, r) =>
      expr_references_ident(l, name) || expr_references_ident(r, name)
    @ast.Ternary(c, t, f) =>
      expr_references_ident(c, name) ||
      expr_references_ident(t, name) ||
      expr_references_ident(f, name)
    @ast.Call(recv_opt, call_name, args) => {
      match recv_opt {
        Some(r) => if expr_references_ident(r, name) { return true }
        None => ()
      }
      if (
          call_name == "optMap" ||
          call_name == "optFlatMap" ||
          call_name == "sortBy"
        ) &&
        args.length() == 2 {
        match args[0].kind {
          @ast.Ident(bound) if !bound.has_prefix(".") && bound == name =>
            return false
          @ast.Ident(_) => return expr_references_ident(args[1], name)
          _ => ()
        }
      }
      for a in args {
        if expr_references_ident(a, name) {
          return true
        }
      }
      false
    }
    @ast.List(xs) => {
      for x in xs {
        if expr_references_ident(x, name) {
          return true
        }
      }
      false
    }
    @ast.OptList(xs) => {
      for p in xs {
        if expr_references_ident(p.1, name) {
          return true
        }
      }
      false
    }
    @ast.Map(es) => {
      for p in es {
        if expr_references_ident(p.0, name) || expr_references_ident(p.1, name) {
          return true
        }
      }
      false
    }
    @ast.OptMap(es) => {
      for p in es {
        if expr_references_ident(p.1, name) || expr_references_ident(p.2, name) {
          return true
        }
      }
      false
    }
    @ast.Struct(_, fs) => {
      for p in fs {
        if expr_references_ident(p.1, name) {
          return true
        }
      }
      false
    }
    @ast.OptStruct(_, fs) => {
      for p in fs {
        if expr_references_ident(p.2, name) {
          return true
        }
      }
      false
    }
    @ast.Comprehension(c) =>
      expr_references_ident(c.iter_range, name) ||
      expr_references_ident(c.accu_init, name) ||
      (c.accu_var != name && expr_references_ident(c.loop_condition, name)) ||
      (
        c.accu_var != name &&
        c.iter_var != name &&
        expr_references_ident(c.loop_step, name)
      ) ||
      (c.accu_var != name && expr_references_ident(c.result, name))
    @ast.Comprehension2(c) =>
      expr_references_ident(c.iter_range, name) ||
      expr_references_ident(c.accu_init, name) ||
      (c.accu_var != name && expr_references_ident(c.loop_condition, name)) ||
      (
        c.accu_var != name &&
        c.iter_var != name &&
        c.iter_var2 != name &&
        expr_references_ident(c.loop_step, name)
      ) ||
      (c.accu_var != name && expr_references_ident(c.result, name))
  }
}

///|
fn expr_contains_loop(expr : @ast.Expr) -> Bool {
  match expr.kind {
    @ast.Literal(_) | @ast.Ident(_) => false
    @ast.Unary(_, inner)
    | @ast.Select(inner, _, _)
    | @ast.SelectOpt(inner, _) => expr_contains_loop(inner)
    @ast.Binary(_, l, r) | @ast.Index(l, r) | @ast.IndexOpt(l, r) =>
      expr_contains_loop(l) || expr_contains_loop(r)
    @ast.Ternary(c, t, f) =>
      expr_contains_loop(c) || expr_contains_loop(t) || expr_contains_loop(f)
    @ast.Call(recv_opt, name, args) => {
      if name == "optMap" || name == "optFlatMap" || name == "sortBy" {
        return true
      }
      let r_has = match recv_opt {
        Some(r) => expr_contains_loop(r)
        None => false
      }
      if r_has {
        return true
      }
      for a in args {
        if expr_contains_loop(a) {
          return true
        }
      }
      false
    }
    @ast.List(xs) => {
      for x in xs {
        if expr_contains_loop(x) {
          return true
        }
      }
      false
    }
    @ast.OptList(xs) => {
      for p in xs {
        if expr_contains_loop(p.1) {
          return true
        }
      }
      false
    }
    @ast.Map(es) => {
      for p in es {
        if expr_contains_loop(p.0) || expr_contains_loop(p.1) {
          return true
        }
      }
      false
    }
    @ast.OptMap(es) => {
      for p in es {
        if expr_contains_loop(p.1) || expr_contains_loop(p.2) {
          return true
        }
      }
      false
    }
    @ast.Struct(_, fs) => {
      for p in fs {
        if expr_contains_loop(p.1) {
          return true
        }
      }
      false
    }
    @ast.OptStruct(_, fs) => {
      for p in fs {
        if expr_contains_loop(p.2) {
          return true
        }
      }
      false
    }
    @ast.Comprehension(_) | @ast.Comprehension2(_) => true
  }
}

///|
/// True when a successful evaluation of `expr` is guaranteed to produce a bool.
/// `x && true` and `x || false` may only drop the guard when the surviving
/// operand keeps the bool requirement on its own; an arbitrary expression may
/// evaluate to an int and the guard is exactly what rejects it.
fn expr_is_definitely_bool(expr : @ast.Expr) -> Bool {
  match expr.kind {
    @ast.Literal(@ast.Literal::Bool(_)) => true
    @ast.Unary(@ast.Not, _) => true
    @ast.Binary(@ast.Eq, _, _)
    | @ast.Binary(@ast.Ne, _, _)
    | @ast.Binary(@ast.Lt, _, _)
    | @ast.Binary(@ast.Le, _, _)
    | @ast.Binary(@ast.Gt, _, _)
    | @ast.Binary(@ast.Ge, _, _)
    | @ast.Binary(@ast.In, _, _)
    | @ast.Binary(@ast.And, _, _)
    | @ast.Binary(@ast.Or, _, _) => true
    @ast.Select(_, _, true) => true
    _ => false
  }
}

///|
/// Bounded type signature of a partial-evaluation value: element *types* for containers, never
/// sizes or key values. `Value::cel_type` only reports `list<dyn>` / `map<dyn, dyn>`, so a
/// shallow comparison would treat `[1]` and `["fallback"]` as equal. The signature is built in
/// one pass per container (sorted and de-duplicated), so no repeated key lookups are needed and
/// `[1]` vs `[1, 2]` or `{'a': 1}` vs `{'b': 1}` keep the same type.
fn value_shape_signature(v : Value, depth : Int32) -> String {
  if depth > 8 {
    return "!deep"
  }
  match v {
    Value::List(xs) => {
      let parts : Array[String] = []
      for item in xs {
        parts.push(value_shape_signature(item, depth + 1))
      }
      "list<" + sorted_unique_join(parts) + ">"
    }
    Value::Map(xs) | Value::Object(_, xs) => {
      let parts : Array[String] = []
      for pair in xs {
        let key = match pair.0 {
          MapKey::Bool(_) => "bool"
          MapKey::Int(_) => "int"
          MapKey::Uint(_) => "uint"
          MapKey::String(_) => "string"
        }
        parts.push(key + ":" + value_shape_signature(pair.1, depth + 1))
      }
      "map<" + sorted_unique_join(parts) + ">"
    }
    Value::Optional(Some(inner)) =>
      "optional<" + value_shape_signature(inner, depth + 1) + ">"
    Value::Optional(None) => "optional<>"
    _ => v.cel_type().display()
  }
}

///|
/// Sorts and de-duplicates type signatures so container order and cardinality do not matter.
fn sorted_unique_join(parts : Array[String]) -> String {
  if parts.is_empty() {
    return ""
  }
  let sorted = parts.copy()
  sorted.sort_by(fn(a, b) { a.lexical_compare(b) })
  let out : Array[String] = [sorted[0]]
  for i in 1..<sorted.length() {
    if sorted[i] != out[out.length() - 1] {
      out.push(sorted[i])
    }
  }
  out.join(",")
}

///|
/// Two residual branches keep the same CEL type when their type signatures match. A signature
/// truncated by the depth bound never matches, which only costs an extra wrapper.
fn values_share_cel_shape(a : Value, b : Value) -> Bool {
  let left = value_shape_signature(a, 0)
  let right = value_shape_signature(b, 0)
  if left.contains("!deep") || right.contains("!deep") {
    return false
  }
  left == right
}

///|
fn EvalState::is_branch_dyn(self : EvalState, expr : @ast.Expr) -> Bool {
  match expr.kind {
    @ast.Call(None, "dyn", args) if args.length() == 1 => return true
    _ => ()
  }
  self.node_types.get(expr.id) == Some(@ast.Dyn)
}

///|
/// Restores the dynamic type a residual branch needs: the captured value is kept, but wrapped
/// in `dyn(...)`, which the checker types as `dyn`. A branch that already is a `dyn` call is
/// left untouched.
fn residual_dyn_branch(expr : @ast.Expr) -> @ast.Expr {
  match expr.kind {
    @ast.Call(None, "dyn", args) if args.length() == 1 => expr
    _ => @ast.Expr::new(expr.id, @ast.Call(None, "dyn", [expr]), expr.span)
  }
}

///|
/// Single-pass O(N) residual AST pruner powered by memoized partial-evaluation node results.
/// Never allocates fresh `EvalState` instances, never resets cost budgets, and never swallows errors.
fn EvalState::prune_from_memo(self : EvalState, expr : @ast.Expr) -> @ast.Expr {
  match self.node_vals.get(expr.id) {
    Some(Ok(v)) =>
      match value_unknown_status_bounded(v, Ref(4096), 0) {
        Some(true) => ()
        Some(false) => {
          // A known prefix of an unknown path must stay a live access (`m` in `m.x`):
          // inlining the container would turn the residual into a lookup of a value the
          // caller has not supplied yet.
          match attr_path_of(expr) {
            Some(path) if self.mask_extends(path) => return expr
            _ => ()
          }
          match value_to_literal_expr(v, expr.id, expr.span, Ref(4096), 0) {
            Some(lit_expr) => return lit_expr
            None => return expr
          }
        }
        None => return expr
      }
    Some(Err(_)) | None => return expr
  }
  match expr.kind {
    @ast.Binary(@ast.And, l, r) =>
      match (self.node_vals.get(l.id), self.node_vals.get(r.id)) {
        (Some(Ok(Value::Bool(false))), _) | (_, Some(Ok(Value::Bool(false)))) =>
          @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(false)),
            expr.span,
          )
        (Some(Ok(Value::Bool(true))), _) if expr_is_definitely_bool(r) =>
          self.prune_from_memo(r)
        (_, Some(Ok(Value::Bool(true)))) if expr_is_definitely_bool(l) =>
          self.prune_from_memo(l)
        _ =>
          @ast.Expr::new(
            expr.id,
            @ast.Binary(
              @ast.And,
              self.prune_from_memo(l),
              self.prune_from_memo(r),
            ),
            expr.span,
          )
      }
    @ast.Binary(@ast.Or, l, r) =>
      match (self.node_vals.get(l.id), self.node_vals.get(r.id)) {
        (Some(Ok(Value::Bool(true))), _) | (_, Some(Ok(Value::Bool(true)))) =>
          @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(true)),
            expr.span,
          )
        (Some(Ok(Value::Bool(false))), _) if expr_is_definitely_bool(r) =>
          self.prune_from_memo(r)
        (_, Some(Ok(Value::Bool(false)))) if expr_is_definitely_bool(l) =>
          self.prune_from_memo(l)
        _ =>
          @ast.Expr::new(
            expr.id,
            @ast.Binary(
              @ast.Or,
              self.prune_from_memo(l),
              self.prune_from_memo(r),
            ),
            expr.span,
          )
      }
    @ast.Unary(op, inner) =>
      @ast.Expr::new(
        expr.id,
        @ast.Unary(op, self.prune_from_memo(inner)),
        expr.span,
      )
    @ast.Ternary(c, t, f) =>
      match self.node_vals.get(c.id) {
        Some(Ok(Value::Bool(true))) => self.prune_from_memo(t)
        Some(Ok(Value::Bool(false))) => self.prune_from_memo(f)
        _ => {
          // The condition is unknown. Branch values are still captured, so the continuation
          // only has to supply the condition. Inlining them must not change a branch's static
          // type though (`dyn(1)` -> `1`, or `[1]` vs `["a"]`), which would leave a residual
          // that no longer compiles. When the two captured values do not share a CEL shape,
          // keep the values but restore the dynamic type with `dyn(...)`; otherwise keep the
          // previous simplification.
          let t_is_dyn = self.is_branch_dyn(t)
          let f_is_dyn = self.is_branch_dyn(f)
          let same_shape = match
            (self.node_vals.get(t.id), self.node_vals.get(f.id)) {
            (Some(Ok(tv)), Some(Ok(fv))) => values_share_cel_shape(tv, fv)
            _ => true
          }
          let pt = self.prune_from_memo(t)
          let pf = self.prune_from_memo(f)
          let (pt, pf) = if !same_shape {
            (residual_dyn_branch(pt), residual_dyn_branch(pf))
          } else {
            (
              if t_is_dyn {
                residual_dyn_branch(pt)
              } else {
                pt
              },
              if f_is_dyn {
                residual_dyn_branch(pf)
              } else {
                pf
              },
            )
          }
          @ast.Expr::new(
            expr.id,
            @ast.Ternary(self.prune_from_memo(c), pt, pf),
            expr.span,
          )
        }
      }
    @ast.Binary(op, l, r) =>
      @ast.Expr::new(
        expr.id,
        @ast.Binary(op, self.prune_from_memo(l), self.prune_from_memo(r)),
        expr.span,
      )
    @ast.Select(t, field, test_only) =>
      @ast.Expr::new(
        expr.id,
        @ast.Select(self.prune_from_memo(t), field, test_only),
        expr.span,
      )
    @ast.SelectOpt(t, field) =>
      @ast.Expr::new(
        expr.id,
        @ast.SelectOpt(self.prune_from_memo(t), field),
        expr.span,
      )
    @ast.Index(t, idx) =>
      @ast.Expr::new(
        expr.id,
        @ast.Index(self.prune_from_memo(t), self.prune_from_memo(idx)),
        expr.span,
      )
    @ast.IndexOpt(t, idx) =>
      @ast.Expr::new(
        expr.id,
        @ast.IndexOpt(self.prune_from_memo(t), self.prune_from_memo(idx)),
        expr.span,
      )
    @ast.Call(recv_opt, name, args) => {
      let pruned_recv = match recv_opt {
        Some(r) =>
          match r.kind {
            @ast.Ident(raw_ns) if self.is_extension_namespace_call(
                raw_ns,
                name,
                args.length(),
              ) => Some(r)
            _ => Some(self.prune_from_memo(r))
          }
        None => None
      }
      @ast.Expr::new(
        expr.id,
        @ast.Call(
          pruned_recv,
          name,
          args.map(fn(a) { self.prune_from_memo(a) }),
        ),
        expr.span,
      )
    }
    @ast.List(elems) =>
      @ast.Expr::new(
        expr.id,
        @ast.ExprKind::List(elems.map(fn(e) { self.prune_from_memo(e) })),
        expr.span,
      )
    @ast.OptList(elems) =>
      @ast.Expr::new(
        expr.id,
        @ast.ExprKind::OptList(
          elems.map(fn(p) { (p.0, self.prune_from_memo(p.1)) }),
        ),
        expr.span,
      )
    @ast.Map(entries) =>
      @ast.Expr::new(
        expr.id,
        @ast.ExprKind::Map(
          entries.map(fn(p) {
            (self.prune_from_memo(p.0), self.prune_from_memo(p.1))
          }),
        ),
        expr.span,
      )
    @ast.OptMap(entries) =>
      @ast.Expr::new(
        expr.id,
        @ast.ExprKind::OptMap(
          entries.map(fn(p) {
            (p.0, self.prune_from_memo(p.1), self.prune_from_memo(p.2))
          }),
        ),
        expr.span,
      )
    @ast.Struct(name, fields) =>
      @ast.Expr::new(
        expr.id,
        @ast.ExprKind::Struct(
          name,
          fields.map(fn(p) { (p.0, self.prune_from_memo(p.1)) }),
        ),
        expr.span,
      )
    @ast.OptStruct(name, fields) =>
      @ast.Expr::new(
        expr.id,
        @ast.ExprKind::OptStruct(
          name,
          fields.map(fn(p) { (p.0, p.1, self.prune_from_memo(p.2)) }),
        ),
        expr.span,
      )
    @ast.Comprehension(comp) =>
      match comp.iter_range.kind {
        @ast.List(elems) if elems.is_empty() && comp.iter_var == "#unused" =>
          match self.node_vals.get(comp.accu_init.id) {
            Some(Ok(init_val)) if value_unknown_status_bounded(
                init_val,
                Ref(4096),
                0,
              ) ==
              Some(false) &&
              !expr_contains_loop(comp.result) => {
              let pruned_result = self.prune_from_memo(comp.result)
              if !expr_references_ident(pruned_result, comp.accu_var) {
                pruned_result
              } else {
                @ast.Expr::new(
                  expr.id,
                  @ast.Comprehension({
                    iter_var: comp.iter_var,
                    iter_range: comp.iter_range,
                    accu_var: comp.accu_var,
                    accu_init: self.prune_from_memo(comp.accu_init),
                    loop_condition: comp.loop_condition,
                    loop_step: comp.loop_step,
                    result: pruned_result,
                  }),
                  expr.span,
                )
              }
            }
            _ =>
              @ast.Expr::new(
                expr.id,
                @ast.Comprehension({
                  iter_var: comp.iter_var,
                  iter_range: comp.iter_range,
                  accu_var: comp.accu_var,
                  accu_init: self.prune_from_memo(comp.accu_init),
                  loop_condition: comp.loop_condition,
                  loop_step: comp.loop_step,
                  result: comp.result,
                }),
                expr.span,
              )
          }
        _ =>
          @ast.Expr::new(
            expr.id,
            @ast.Comprehension({
              iter_var: comp.iter_var,
              iter_range: self.prune_from_memo(comp.iter_range),
              accu_var: comp.accu_var,
              accu_init: comp.accu_init,
              loop_condition: comp.loop_condition,
              loop_step: comp.loop_step,
              result: comp.result,
            }),
            expr.span,
          )
      }
    @ast.Comprehension2(comp) =>
      @ast.Expr::new(
        expr.id,
        @ast.Comprehension2({
          iter_var: comp.iter_var,
          iter_var2: comp.iter_var2,
          iter_range: self.prune_from_memo(comp.iter_range),
          accu_var: comp.accu_var,
          accu_init: comp.accu_init,
          loop_condition: comp.loop_condition,
          loop_step: comp.loop_step,
          result: comp.result,
        }),
        expr.span,
      )
    _ => expr
  }
}

///|
/// Evaluates a parsed CEL `Expr` under `activation` and `limits`, returning a full `EvalReport`.
pub fn eval(
  expr : @ast.Expr,
  activation : Activation,
  limits~ : EvalLimits = EvalLimits::default(),
) -> Result[EvalReport, RuntimeError] {
  let state = EvalState::new(activation, limits, false, Map([]))
  match state.eval_expr(expr) {
    Ok(value) =>
      Ok({
        value,
        cost_used: state.cost_used,
        steps: state.steps,
        residual: None,
      })
    Err(e) => Err(e)
  }
}

///|
/// Evaluates a parsed CEL `Expr` with partial-evaluation support (`Unknown` paths).
/// When the result is `Value::Unknown(_)`, `report.residual` contains the simplified residual AST.
pub fn eval_partial(
  expr : @ast.Expr,
  activation : Activation,
  limits~ : EvalLimits = EvalLimits::default(),
  node_types~ : Map[Int32, @ast.CelType] = Map([]),
) -> Result[EvalReport, RuntimeError] {
  let state = EvalState::new(activation, limits, true, node_types)
  match state.eval_expr(expr) {
    Ok(raw_val) =>
      match state.collect_unknowns_checked(raw_val) {
        Ok(Some(ps)) =>
          Ok({
            value: Value::Unknown(ps),
            cost_used: state.cost_used,
            steps: state.steps,
            residual: Some(state.prune_from_memo(expr)),
          })
        Ok(None) =>
          Ok({
            value: raw_val,
            cost_used: state.cost_used,
            steps: state.steps,
            residual: None,
          })
        Err(e) => Err(e)
      }
    Err(e) => Err(e)
  }
}
