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
}

///|
/// Creates an empty `Activation`.
pub fn Activation::new() -> Activation {
  { vars: Map([]), unknowns: [], functions: Map([]), }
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
  { vars, unknowns: self.unknowns.copy(), functions: self.functions.copy(), }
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
        vars[k] = Value::from_json(v)
      }
      Ok({
        vars,
        unknowns: self.unknowns.copy(),
        functions: self.functions.copy(),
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
  { vars: self.vars.copy(), unknowns, functions: self.functions.copy(), }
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
  { vars: self.vars.copy(), unknowns: self.unknowns.copy(), functions, }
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
fn expr_dotted_path(expr : @ast.Expr) -> String? {
  match expr.kind {
    @ast.Ident(name) => Some(strip_leading_dot(name))
    @ast.Select(target, field, false) | @ast.SelectOpt(target, field) =>
      match expr_dotted_path(target) {
        Some(prefix) => Some(prefix + "." + field)
        None => None
      }
    _ => None
  }
}

///|
priv struct EvalState {
  activation : Activation
  limits : EvalLimits
  scopes : Array[Map[String, Result[Value, RuntimeError]]]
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
) -> EvalState {
  {
    activation,
    limits,
    scopes: [],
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
  let extra = (text.length() / 4 + pat.length() / 4 + 4).to_int64()
  match self.charge(extra) {
    Ok(_) => ()
    Err(e) => return Err(e)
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
fn EvalState::leave(self : EvalState) -> Unit {
  self.depth = self.depth - 1
}

///|
fn EvalState::is_unknown_path(self : EvalState, path : String) -> Bool {
  if !self.partial || self.activation.unknowns.is_empty() {
    return false
  }
  for u in self.activation.unknowns {
    if path == u {
      return true
    }
    if path.has_prefix(u + ".") {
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
fn EvalState::eval_expr(
  self : EvalState,
  expr : @ast.Expr,
) -> Result[Value, RuntimeError] {
  match self.enter() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let res = self.eval_expr_inner(expr)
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
      let name = strip_leading_dot(raw_name)
      match self.lookup_local(name) {
        Some(v) => v
        None => {
          if self.is_unknown_path(name) {
            return Ok(Value::Unknown([name]))
          }
          match self.activation.vars.get(name) {
            Some(v) => Ok(v)
            None =>
              match builtin_type_ident(name) {
                Some(ty) => Ok(Value::Type(ty))
                None => Err(UndeclaredIdent("undeclared identifier '\{name}'"))
              }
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
          // If both branches evaluate to identical concrete values, collapse; otherwise merge unknowns.
          let tv = self.eval_expr(then_e)
          let fv = self.eval_expr(else_e)
          match (tv, fv) {
            (Err(e), _) if is_fatal_limit_error(e) => Err(e)
            (_, Err(e)) if is_fatal_limit_error(e) => Err(e)
            (Ok(Value::Unknown(tp)), Ok(Value::Unknown(fp))) =>
              Ok(Value::Unknown(merge_unknowns(cpaths, merge_unknowns(tp, fp))))
            (Ok(Value::Unknown(tp)), _) =>
              Ok(Value::Unknown(merge_unknowns(cpaths, tp)))
            (_, Ok(Value::Unknown(fp))) =>
              Ok(Value::Unknown(merge_unknowns(cpaths, fp)))
            (Ok(a), Ok(b)) if cel_eq(a, b) => Ok(a)
            _ => Ok(Value::Unknown(cpaths))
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
      if self.partial && !self.activation.unknowns.is_empty() {
        match expr_dotted_path(target) {
          Some(prefix) => {
            let full_path = prefix + "." + field
            if self.is_unknown_path(full_path) {
              return Ok(Value::Unknown([full_path]))
            }
          }
          None => ()
        }
      }
      let tv = match self.eval_expr(target) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match tv {
        Value::Unknown(paths) => Ok(Value::Unknown(paths))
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
        match expr_dotted_path(target) {
          Some(prefix) => {
            let full_path = prefix + "." + field
            if self.is_unknown_path(full_path) {
              return Ok(Value::Unknown([full_path]))
            }
          }
          None => ()
        }
      }
      let tv = match self.eval_expr(target) {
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
      let tv = match self.eval_expr(target) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let iv = match self.eval_expr(idx) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match (tv, iv) {
        (Value::Unknown(a), Value::Unknown(b)) =>
          Ok(Value::Unknown(merge_unknowns(a, b)))
        (Value::Unknown(a), _) => Ok(Value::Unknown(a))
        (_, Value::Unknown(b)) => Ok(Value::Unknown(b))
        (Value::List(xs), Value::Int(i)) =>
          if i < 0L || i >= xs.length().to_int64() {
            Err(IndexOutOfBounds("list index \{i} out of bounds"))
          } else {
            Ok(xs[i.to_int()])
          }
        (Value::List(xs), Value::Uint(u)) =>
          if u >= xs.length().to_uint64() {
            Err(IndexOutOfBounds("list index \{u} out of bounds"))
          } else {
            Ok(xs[u.to_int()])
          }
        (Value::Map(entries), key_val) => {
          let mk = match key_val.as_map_key() {
            Ok(k) => k
            Err(e) => return Err(e)
          }
          match map_get(entries, mk) {
            Some(v) => Ok(v)
            None => Err(NoSuchKey("no such key '\{key_val.display()}'"))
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
      let tv = match self.eval_expr(target) {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let iv = match self.eval_expr(idx) {
        Ok(v) => v
        Err(e) => return Err(e)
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
      match (inner, iv) {
        (Value::List(xs), Value::Int(i)) =>
          if i < 0L || i >= xs.length().to_int64() {
            Ok(Value::Optional(None))
          } else {
            Ok(Value::Optional(Some(xs[i.to_int()])))
          }
        (Value::List(xs), Value::Uint(u)) =>
          if u >= xs.length().to_uint64() {
            Ok(Value::Optional(None))
          } else {
            Ok(Value::Optional(Some(xs[u.to_int()])))
          }
        (Value::Map(entries), key_val) => {
          let mk = match key_val.as_map_key() {
            Ok(k) => k
            Err(e) => return Err(e)
          }
          match map_get(entries, mk) {
            Some(v) => Ok(Value::Optional(Some(v)))
            None => Ok(Value::Optional(None))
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
        match v {
          Value::Unknown(ps) =>
            unknowns = match unknowns {
              Some(acc) => Some(merge_unknowns(acc, ps))
              None => Some(ps)
            }
          _ => out.push(v)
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
        match (kv, vv) {
          (Value::Unknown(a), Value::Unknown(b)) => {
            let m = merge_unknowns(a, b)
            unknowns = match unknowns {
              Some(acc) => Some(merge_unknowns(acc, m))
              None => Some(m)
            }
          }
          (Value::Unknown(a), _) =>
            unknowns = match unknowns {
              Some(acc) => Some(merge_unknowns(acc, a))
              None => Some(a)
            }
          (_, Value::Unknown(b)) =>
            unknowns = match unknowns {
              Some(acc) => Some(merge_unknowns(acc, b))
              None => Some(b)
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
            out.push((mk, vv))
          }
        }
      }
      match unknowns {
        Some(ps) => Ok(Value::Unknown(ps))
        None => Ok(Value::Map(out))
      }
    }
    @ast.Struct(_type_name, fields) => {
      let out : Array[(MapKey, Value)] = []
      let mut unknowns : Array[String]? = None
      for pair in fields {
        let vv = match self.eval_expr(pair.1) {
          Ok(x) => x
          Err(err) => return Err(err)
        }
        match vv {
          Value::Unknown(ps) =>
            unknowns = match unknowns {
              Some(acc) => Some(merge_unknowns(acc, ps))
              None => Some(ps)
            }
          _ => map_set(out, MapKey::String(pair.0), vv)
        }
      }
      match unknowns {
        Some(ps) => Ok(Value::Unknown(ps))
        None => Ok(Value::Map(out))
      }
    }
    @ast.Call(recv_opt, name, args) => self.eval_call(recv_opt, name, args)
    @ast.Comprehension(comp) => self.eval_comprehension(comp)
  }
}

///|
/// Kleene 3-valued conjunction (`&&`) over `(Bool, Unknown, RuntimeError)`.
/// Fatal budget errors (`CostLimitExceeded`, `DepthLimitExceeded`) are never absorbed.
fn EvalState::eval_kleene_and(
  self : EvalState,
  lhs : @ast.Expr,
  rhs : @ast.Expr,
) -> Result[Value, RuntimeError] {
  let lres = self.eval_expr(lhs)
  match lres {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    Ok(Value::Bool(false)) => return Ok(Value::Bool(false))
    Ok(Value::Bool(true)) | Ok(Value::Unknown(_)) | Err(_) => ()
    Ok(other) =>
      return Err(
        TypeMismatch(
          "&& expects bool operands, got \{other.cel_type().display()}",
        ),
      )
  }
  let rres = self.eval_expr(rhs)
  match rres {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    Ok(Value::Bool(false)) => return Ok(Value::Bool(false))
    Ok(Value::Bool(true)) | Ok(Value::Unknown(_)) | Err(_) => ()
    Ok(other) =>
      return Err(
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
    (Err(e), Err(_)) => Err(e)
    (Err(e), Ok(_)) => Err(e)
    (Ok(a), Err(_)) =>
      Err(
        TypeMismatch("&& expects bool operands, got \{a.cel_type().display()}"),
      )
    (Ok(a), Ok(b)) =>
      Err(
        TypeMismatch(
          "&& expects (bool, bool), got (\{a.cel_type().display()}, \{b.cel_type().display()})",
        ),
      )
  }
}

///|
/// Kleene 3-valued disjunction (`||`) over `(Bool, Unknown, RuntimeError)`.
/// Fatal budget errors (`CostLimitExceeded`, `DepthLimitExceeded`) are never absorbed.
fn EvalState::eval_kleene_or(
  self : EvalState,
  lhs : @ast.Expr,
  rhs : @ast.Expr,
) -> Result[Value, RuntimeError] {
  let lres = self.eval_expr(lhs)
  match lres {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    Ok(Value::Bool(true)) => return Ok(Value::Bool(true))
    Ok(Value::Bool(false)) | Ok(Value::Unknown(_)) | Err(_) => ()
    Ok(other) =>
      return Err(
        TypeMismatch(
          "|| expects bool operands, got \{other.cel_type().display()}",
        ),
      )
  }
  let rres = self.eval_expr(rhs)
  match rres {
    Err(e) if is_fatal_limit_error(e) => return Err(e)
    Ok(Value::Bool(true)) => return Ok(Value::Bool(true))
    Ok(Value::Bool(false)) | Ok(Value::Unknown(_)) | Err(_) => ()
    Ok(other) =>
      return Err(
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
    (Err(e), Err(_)) => Err(e)
    (Err(e), Ok(_)) => Err(e)
    (Ok(a), Err(_)) =>
      Err(
        TypeMismatch("|| expects bool operands, got \{a.cel_type().display()}"),
      )
    (Ok(a), Ok(b)) =>
      Err(
        TypeMismatch(
          "|| expects (bool, bool), got (\{a.cel_type().display()}, \{b.cel_type().display()})",
        ),
      )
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
        (Value::String(a), Value::String(b)) =>
          ((a.length() + b.length()) / 20).to_int64()
        (Value::Bytes(a), Value::Bytes(b)) =>
          ((a.length() + b.length()) / 20).to_int64()
        _ => 0L
      }
      if extra > 0L {
        match self.charge(extra) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
      }
      let eq = cel_eq(lv, rv)
      Ok(Value::Bool(if op == @ast.Eq { eq } else { !eq }))
    }
    @ast.Lt | @ast.Le | @ast.Gt | @ast.Ge =>
      match cel_compare(lv, rv) {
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
          for item in xs {
            match self.charge(1L) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
            if cel_eq(lv, item) {
              return Ok(Value::Bool(true))
            }
          }
          Ok(Value::Bool(false))
        }
        Value::Map(entries) => {
          let extra = (entries.length() / 4).to_int64()
          if extra > 0L {
            match self.charge(extra) {
              Ok(_) => ()
              Err(e) => return Err(e)
            }
          }
          match lv.as_map_key() {
            Ok(mk) => Ok(Value::Bool(map_get(entries, mk) is Some(_)))
            Err(_) => Ok(Value::Bool(false))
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
  // Special internal Kleene helper for all()/exists() comprehension short-circuiting.
  if recv_opt is None && name == "__not_strictly_false__" && args.length() == 1 {
    match self.eval_expr(args[0]) {
      Err(e) if is_fatal_limit_error(e) => return Err(e)
      Ok(Value::Bool(false)) => return Ok(Value::Bool(false))
      _ => return Ok(Value::Bool(true))
    }
  }
  // Handle extension namespace receiver calls before evaluating the namespace ident.
  match recv_opt {
    Some(recv) =>
      match recv.kind {
        @ast.Ident("math") => {
          let (vals, unk) = match self.eval_args(args) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          match unk {
            Some(ps) => return Ok(Value::Unknown(ps))
            None => return eval_math_ext(name, vals)
          }
        }
        @ast.Ident("base64") => {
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
                        NoSuchOverload("base64.encode() expects bytes argument"),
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
                    NoSuchOverload("unknown base64 function 'base64.\{name}'"),
                  )
              }
          }
        }
        @ast.Ident("strings") if name == "quote" && args.length() == 1 => {
          let (vals, unk) = match self.eval_args(args) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          match unk {
            Some(ps) => return Ok(Value::Unknown(ps))
            None =>
              return match vals[0] {
                Value::String(s) => {
                  let extra = (s.length() / 10).to_int64()
                  if extra > 0L {
                    match self.charge(extra) {
                      Ok(_) => ()
                      Err(e) => return Err(e)
                    }
                  }
                  Ok(Value::String(strings_quote(s)))
                }
                _ =>
                  Err(NoSuchOverload("strings.quote() expects string argument"))
              }
          }
        }
        @ast.Ident("optional") => {
          let (vals, unk) = match self.eval_args(args) {
            Ok(x) => x
            Err(e) => return Err(e)
          }
          match unk {
            Some(ps) => return Ok(Value::Unknown(ps))
            None =>
              return match name {
                "of" if vals.length() == 1 => Ok(Value::Optional(Some(vals[0])))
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
      // Lazy optional short-circuiting methods per Google CEL optional spec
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
      if name == "matches" && vals.length() == 1 {
        match (rv, vals[0]) {
          (Value::String(s), Value::String(pat)) =>
            return self.match_regex_cached(pat, s)
          _ => ()
        }
      }
      eval_method_builtin(rv, name, vals)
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
        "size" if vals.length() == 1 => eval_size(vals[0])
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
            Value::String(s) =>
              match @chrono.Timestamp::parse(s) {
                Ok(t) => Ok(Value::Timestamp(t))
                Err(e) => Err(InvalidArgument(Debug::to_repr(e).to_string()))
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
            Value::String(s) =>
              match @chrono.Duration::parse(s) {
                Ok(d) => Ok(Value::Duration(d))
                Err(e) => Err(InvalidArgument(Debug::to_repr(e).to_string()))
              }
            _ => Err(NoSuchOverload("duration() expects string or duration"))
          }
        "type" if vals.length() == 1 => Ok(Value::Type(vals[0].cel_type()))
        "dyn" if vals.length() == 1 => Ok(vals[0])
        "strings.quote" if vals.length() == 1 =>
          match vals[0] {
            Value::String(s) => Ok(Value::String(strings_quote(s)))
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
fn value_to_literal_expr(v : Value, id : Int32, span : @ast.Span) -> @ast.Expr? {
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
        Some(@ast.Expr::new(id, @ast.Literal(@ast.Literal::Double(d)), span))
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
        match value_to_literal_expr(item, id, span) {
          Some(e) => elems.push(e)
          None => return None
        }
      }
      Some(@ast.Expr::new(id, @ast.ExprKind::List(elems), span))
    }
    Value::Map(entries) => {
      let out : Array[(@ast.Expr, @ast.Expr)] = []
      for pair in entries {
        let ke = match value_to_literal_expr(pair.0.to_value(), id, span) {
          Some(e) => e
          None => return None
        }
        let ve = match value_to_literal_expr(pair.1, id, span) {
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
/// Single-pass O(N) residual AST pruner powered by memoized partial-evaluation node results.
/// Never allocates fresh `EvalState` instances, never resets cost budgets, and never swallows errors.
fn EvalState::prune_from_memo(self : EvalState, expr : @ast.Expr) -> @ast.Expr {
  match self.node_vals.get(expr.id) {
    Some(Ok(Value::Unknown(_))) => ()
    Some(Ok(concrete)) =>
      match value_to_literal_expr(concrete, expr.id, expr.span) {
        Some(lit_expr) => return lit_expr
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
        (Some(Ok(Value::Bool(true))), _) => self.prune_from_memo(r)
        (_, Some(Ok(Value::Bool(true)))) => self.prune_from_memo(l)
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
        (Some(Ok(Value::Bool(false))), _) => self.prune_from_memo(r)
        (_, Some(Ok(Value::Bool(false)))) => self.prune_from_memo(l)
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
    @ast.Unary(@ast.Not, inner) => {
      let p = self.prune_from_memo(inner)
      match p.kind {
        @ast.Unary(@ast.Not, inner2) => inner2
        _ => @ast.Expr::new(expr.id, @ast.Unary(@ast.Not, p), expr.span)
      }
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
        _ =>
          @ast.Expr::new(
            expr.id,
            @ast.Ternary(
              self.prune_from_memo(c),
              self.prune_from_memo(t),
              self.prune_from_memo(f),
            ),
            expr.span,
          )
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
            @ast.Ident("math")
            | @ast.Ident("base64")
            | @ast.Ident("strings")
            | @ast.Ident("optional") => Some(r)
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
    @ast.Struct(name, fields) =>
      @ast.Expr::new(
        expr.id,
        @ast.ExprKind::Struct(
          name,
          fields.map(fn(p) { (p.0, self.prune_from_memo(p.1)) }),
        ),
        expr.span,
      )
    @ast.Comprehension(comp) =>
      match comp.iter_range.kind {
        @ast.List(elems) if elems.is_empty() =>
          match self.node_vals.get(comp.accu_init.id) {
            Some(Ok(Value::Unknown(_))) | Some(Err(_)) | None => expr
            Some(Ok(_)) => self.prune_from_memo(comp.result)
          }
        _ => expr
      }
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
  let state = EvalState::new(activation, limits, false)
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
) -> Result[EvalReport, RuntimeError] {
  let state = EvalState::new(activation, limits, true)
  match state.eval_expr(expr) {
    Ok(value) => {
      let residual = match value {
        Value::Unknown(_) => Some(state.prune_from_memo(expr))
        _ => None
      }
      Ok({ value, cost_used: state.cost_used, steps: state.steps, residual, })
    }
    Err(e) => Err(e)
  }
}
