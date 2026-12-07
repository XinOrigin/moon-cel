///|
/// Declared custom function signature in a CEL `TypeEnv`.
#derive(Eq, Debug)
pub(all) struct FuncSignature {
  params : Array[@ast.CelType]
  result : @ast.CelType
}

///|
/// Declared structured object/message schema for static field checking.
#derive(Eq, Debug)
pub(all) struct ObjectSchema {
  name : String
  fields : Map[String, @ast.CelType]
}

///|
/// Static cost bounds estimated for a CEL expression (Kubernetes CEL cost-budget style).
#derive(Eq, Debug)
pub(all) struct CostEstimate {
  min_cost : Int64
  max_cost : Int64
  max_comprehension_depth : Int32
}

///|
/// Output of static type checking and cost estimation.
#derive(Eq, Debug)
pub(all) struct CheckedExpr {
  expr : @ast.Expr
  result_type : @ast.CelType
  node_types : Map[Int32, @ast.CelType]
  diagnostics : Array[@ast.Diagnostic]
  cost : CostEstimate
}

///|
/// Returns `true` if static type checking produced zero diagnostics.
pub fn CheckedExpr::is_ok(self : CheckedExpr) -> Bool {
  self.diagnostics.is_empty()
}

///|
/// Type environment holding variable declarations, object schemas, and custom function overloads.
pub struct TypeEnv {
  priv vars : Map[String, @ast.CelType]
  priv schemas : Map[String, ObjectSchema]
  priv functions : Map[String, Array[FuncSignature]]
  priv allow_undeclared_vars : Bool
}

///|
/// Creates an empty strict `TypeEnv` (undeclared variables are rejected statically).
pub fn TypeEnv::new(allow_undeclared_vars~ : Bool = false) -> TypeEnv {
  {
    vars: Map([]),
    schemas: Map([]),
    functions: Map([]),
    allow_undeclared_vars,
  }
}

///|
/// Returns a new `TypeEnv` with variable `name : ty` declared.
pub fn TypeEnv::with_var(
  self : TypeEnv,
  name : String,
  ty : @ast.CelType,
) -> TypeEnv {
  let vars = self.vars.copy()
  vars[name] = ty
  {
    vars,
    schemas: self.schemas.copy(),
    functions: self.functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
  }
}

///|
/// Returns a new `TypeEnv` with an object/message schema registered for static field validation.
pub fn TypeEnv::with_schema(
  self : TypeEnv,
  name : String,
  fields : Array[(String, @ast.CelType)],
) -> TypeEnv {
  let schemas = self.schemas.copy()
  let field_map : Map[String, @ast.CelType] = Map([])
  for pair in fields {
    field_map[pair.0] = pair.1
  }
  schemas[name] = { name, fields: field_map, }
  {
    vars: self.vars.copy(),
    schemas,
    functions: self.functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
  }
}

///|
/// Returns a new `TypeEnv` with a custom top-level function overload registered.
pub fn TypeEnv::with_function(
  self : TypeEnv,
  name : String,
  params : Array[@ast.CelType],
  result : @ast.CelType,
) -> TypeEnv {
  let functions = self.functions.copy()
  let sigs = match functions.get(name) {
    Some(arr) => arr.copy()
    None => []
  }
  sigs.push({ params, result, })
  functions[name] = sigs
  {
    vars: self.vars.copy(),
    schemas: self.schemas.copy(),
    functions,
    allow_undeclared_vars: self.allow_undeclared_vars,
  }
}

///|
fn is_assignable(actual : @ast.CelType, expected : @ast.CelType) -> Bool {
  if actual == @ast.Dyn || expected == @ast.Dyn || actual == expected {
    return true
  }
  match (actual, expected) {
    (@ast.List(a), @ast.List(b)) => is_assignable(a, b)
    (@ast.Map(ak, av), @ast.Map(bk, bv)) =>
      is_assignable(ak, bk) && is_assignable(av, bv)
    (@ast.Optional(a), @ast.Optional(b)) => is_assignable(a, b)
    _ => false
  }
}

///|
fn unify_types(a : @ast.CelType, b : @ast.CelType) -> @ast.CelType {
  if a == b {
    return a
  }
  match (a, b) {
    (@ast.List(@ast.Dyn), @ast.List(eb)) => @ast.List(eb)
    (@ast.List(ea), @ast.List(@ast.Dyn)) => @ast.List(ea)
    (@ast.List(ea), @ast.List(eb)) => @ast.List(unify_types(ea, eb))
    (@ast.Map(@ast.Dyn, @ast.Dyn), @ast.Map(kb, vb)) => @ast.Map(kb, vb)
    (@ast.Map(ka, va), @ast.Map(@ast.Dyn, @ast.Dyn)) => @ast.Map(ka, va)
    (@ast.Map(ka, va), @ast.Map(kb, vb)) =>
      @ast.Map(unify_types(ka, kb), unify_types(va, vb))
    (@ast.Optional(@ast.Dyn), @ast.Optional(b)) => @ast.Optional(b)
    (@ast.Optional(a), @ast.Optional(@ast.Dyn)) => @ast.Optional(a)
    (@ast.Optional(a), @ast.Optional(b)) => @ast.Optional(unify_types(a, b))
    _ => @ast.Dyn
  }
}

///|
fn is_ordered_type(t : @ast.CelType) -> Bool {
  match t {
    @ast.Int
    | @ast.Uint
    | @ast.Double
    | @ast.Bool
    | @ast.String
    | @ast.Bytes
    | @ast.Timestamp
    | @ast.Duration
    | @ast.Dyn => true
    _ => false
  }
}

///|
fn is_builtin_type_name(name : String) -> Bool {
  match name {
    "int"
    | "uint"
    | "double"
    | "bool"
    | "string"
    | "bytes"
    | "list"
    | "map"
    | "null_type"
    | "type" => true
    _ => false
  }
}

///|
priv struct CheckerState {
  env : TypeEnv
  scopes : Array[Map[String, @ast.CelType]]
  node_types : Map[Int32, @ast.CelType]
  diagnostics : Array[@ast.Diagnostic]
}

///|
fn CheckerState::error(
  self : CheckerState,
  code : String,
  message : String,
  span : @ast.Span,
) -> Unit {
  self.diagnostics.push(@ast.Diagnostic::new(code, message, span))
}

///|
fn CheckerState::lookup_var(
  self : CheckerState,
  name : String,
) -> @ast.CelType? {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    match self.scopes[i].get(name) {
      Some(ty) => return Some(ty)
      None => i = i - 1
    }
  }
  self.env.vars.get(name)
}

///|
fn CheckerState::check_expr(
  self : CheckerState,
  expr : @ast.Expr,
) -> @ast.CelType {
  let ty = match expr.kind {
    @ast.Literal(lit) =>
      match lit {
        @ast.Literal::Null => @ast.CelType::Null
        @ast.Literal::Bool(_) => @ast.CelType::Bool
        @ast.Literal::Int(_) => @ast.CelType::Int
        @ast.Literal::Uint(_) => @ast.CelType::Uint
        @ast.Literal::Double(_) => @ast.CelType::Double
        @ast.Literal::String(_) => @ast.CelType::String
        @ast.Literal::Bytes(_) => @ast.CelType::Bytes
      }
    @ast.Ident(name) => {
      let clean = match name.strip_prefix(".") {
        Some(rest) => rest.to_owned()
        None => name
      }
      match self.lookup_var(clean) {
        Some(t) => t
        None =>
          if is_builtin_type_name(clean) {
            @ast.Type
          } else if clean == "math" ||
            clean == "base64" ||
            clean == "strings" ||
            clean == "optional" {
            @ast.Object("__namespace__." + clean)
          } else if self.env.allow_undeclared_vars {
            @ast.Dyn
          } else {
            self.error(
              "TYPE_UNDECLARED_IDENT",
              "undeclared reference to '\{name}'",
              expr.span,
            )
            @ast.Dyn
          }
      }
    }
    @ast.Unary(op, inner) => {
      let it = self.check_expr(inner)
      match op {
        @ast.Not => {
          if !is_assignable(it, @ast.Bool) {
            self.error(
              "TYPE_MISMATCH",
              "operator '!' requires bool, got \{it.display()}",
              expr.span,
            )
          }
          @ast.Bool
        }
        @ast.Neg =>
          match it {
            @ast.Int => @ast.Int
            @ast.Double => @ast.Double
            @ast.Dyn => @ast.Dyn
            _ => {
              self.error(
                "TYPE_MISMATCH",
                "unary '-' requires int or double, got \{it.display()}",
                expr.span,
              )
              @ast.Dyn
            }
          }
      }
    }
    @ast.Binary(op, lhs, rhs) => self.check_binary(op, lhs, rhs, expr.span)
    @ast.Ternary(cond, then_e, else_e) => {
      let ct = self.check_expr(cond)
      if !is_assignable(ct, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "ternary condition requires bool, got \{ct.display()}",
          cond.span,
        )
      }
      let tt = self.check_expr(then_e)
      let ft = self.check_expr(else_e)
      if tt != @ast.Dyn &&
        ft != @ast.Dyn &&
        tt != ft &&
        !is_assignable(tt, ft) &&
        !is_assignable(ft, tt) {
        self.error(
          "TYPE_MISMATCH",
          "ternary branches have incompatible types: \{tt.display()} vs \{ft.display()}",
          expr.span,
        )
        @ast.Dyn
      } else {
        unify_types(tt, ft)
      }
    }
    @ast.Select(target, field, test_only) => {
      let tt = self.check_expr(target)
      match tt {
        @ast.Object(schema_name) =>
          match self.env.schemas.get(schema_name) {
            Some(schema) =>
              match schema.fields.get(field) {
                Some(ft) => if test_only { @ast.Bool } else { ft }
                None => {
                  self.error(
                    "TYPE_UNKNOWN_FIELD",
                    "type '\{schema_name}' has no field '\{field}'",
                    expr.span,
                  )
                  if test_only {
                    @ast.Bool
                  } else {
                    @ast.Dyn
                  }
                }
              }
            None => {
              if !schema_name.has_prefix("__namespace__.") &&
                !self.env.allow_undeclared_vars {
                self.error(
                  "TYPE_UNKNOWN_SCHEMA",
                  "unregistered object schema '\{schema_name}'",
                  expr.span,
                )
              }
              if test_only {
                @ast.Bool
              } else {
                @ast.Dyn
              }
            }
          }
        @ast.Map(k_ty, val_ty) => {
          if k_ty != @ast.String && k_ty != @ast.Dyn {
            self.error(
              "TYPE_MISMATCH",
              "field selection requires string map keys, got map<\{k_ty.display()}, ...>",
              expr.span,
            )
          }
          if test_only {
            @ast.Bool
          } else {
            val_ty
          }
        }
        @ast.Dyn => if test_only { @ast.Bool } else { @ast.Dyn }
        _ => {
          self.error(
            "TYPE_INVALID_SELECT",
            "cannot select field '\{field}' on type \{tt.display()}",
            expr.span,
          )
          if test_only {
            @ast.Bool
          } else {
            @ast.Dyn
          }
        }
      }
    }
    @ast.SelectOpt(target, field) => {
      let raw_tt = self.check_expr(target)
      let tt = match raw_tt {
        @ast.Optional(inner) => inner
        other => other
      }
      match tt {
        @ast.Object(schema_name) =>
          match self.env.schemas.get(schema_name) {
            Some(schema) =>
              match schema.fields.get(field) {
                Some(ft) => @ast.Optional(ft)
                None => {
                  self.error(
                    "TYPE_UNKNOWN_FIELD",
                    "type '\{schema_name}' has no field '\{field}'",
                    expr.span,
                  )
                  @ast.Optional(@ast.Dyn)
                }
              }
            None => @ast.Optional(@ast.Dyn)
          }
        @ast.Map(k_ty, val_ty) => {
          if k_ty != @ast.String && k_ty != @ast.Dyn {
            self.error(
              "TYPE_MISMATCH",
              "optional field selection requires string map keys, got map<\{k_ty.display()}, ...>",
              expr.span,
            )
          }
          @ast.Optional(val_ty)
        }
        @ast.Dyn => @ast.Optional(@ast.Dyn)
        _ => {
          self.error(
            "TYPE_INVALID_SELECT",
            "cannot optional-select field '\{field}' on type \{raw_tt.display()}",
            expr.span,
          )
          @ast.Optional(@ast.Dyn)
        }
      }
    }
    @ast.Index(target, idx) => {
      let tt = self.check_expr(target)
      let it = self.check_expr(idx)
      match tt {
        @ast.List(elem) => {
          if it != @ast.Int && it != @ast.Uint && it != @ast.Dyn {
            self.error(
              "TYPE_MISMATCH",
              "list index must be int or uint, got \{it.display()}",
              idx.span,
            )
          }
          elem
        }
        @ast.Map(k, v) => {
          let cross_int_key = (it == @ast.Int && k == @ast.Uint) ||
            (it == @ast.Uint && k == @ast.Int)
          if !is_assignable(it, k) && !is_assignable(k, it) && !cross_int_key {
            self.error(
              "TYPE_MISMATCH",
              "map key type mismatch: expected \{k.display()}, got \{it.display()}",
              idx.span,
            )
          }
          v
        }
        @ast.Dyn => @ast.Dyn
        _ => {
          self.error(
            "TYPE_INVALID_INDEX",
            "cannot index into type \{tt.display()}",
            expr.span,
          )
          @ast.Dyn
        }
      }
    }
    @ast.IndexOpt(target, idx) => {
      let raw_tt = self.check_expr(target)
      let tt = match raw_tt {
        @ast.Optional(inner) => inner
        other => other
      }
      let it = self.check_expr(idx)
      match tt {
        @ast.List(elem) => {
          if it != @ast.Int && it != @ast.Uint && it != @ast.Dyn {
            self.error(
              "TYPE_MISMATCH",
              "optional list index must be int or uint, got \{it.display()}",
              idx.span,
            )
          }
          @ast.Optional(elem)
        }
        @ast.Map(k, v) => {
          let cross_int_key = (it == @ast.Int && k == @ast.Uint) ||
            (it == @ast.Uint && k == @ast.Int)
          if !is_assignable(it, k) && !is_assignable(k, it) && !cross_int_key {
            self.error(
              "TYPE_MISMATCH",
              "optional map key type mismatch: expected \{k.display()}, got \{it.display()}",
              idx.span,
            )
          }
          @ast.Optional(v)
        }
        @ast.Dyn => @ast.Optional(@ast.Dyn)
        _ => {
          self.error(
            "TYPE_INVALID_INDEX",
            "cannot optional-index into type \{raw_tt.display()}",
            expr.span,
          )
          @ast.Optional(@ast.Dyn)
        }
      }
    }
    @ast.List(elems) =>
      if elems.is_empty() {
        @ast.List(@ast.Dyn)
      } else {
        let mut elem_ty = self.check_expr(elems[0])
        for i in 1..<elems.length() {
          let next_ty = self.check_expr(elems[i])
          elem_ty = unify_types(elem_ty, next_ty)
        }
        @ast.List(elem_ty)
      }
    @ast.Map(entries) =>
      if entries.is_empty() {
        @ast.Map(@ast.Dyn, @ast.Dyn)
      } else {
        let mut k_ty = self.check_expr(entries[0].0)
        if !k_ty.is_map_key() {
          self.error(
            "TYPE_INVALID_MAP_KEY",
            "illegal CEL map key type: \{k_ty.display()}",
            entries[0].0.span,
          )
        }
        let mut v_ty = self.check_expr(entries[0].1)
        for i in 1..<entries.length() {
          let nk = self.check_expr(entries[i].0)
          if !nk.is_map_key() {
            self.error(
              "TYPE_INVALID_MAP_KEY",
              "illegal CEL map key type: \{nk.display()}",
              entries[i].0.span,
            )
          }
          let nv = self.check_expr(entries[i].1)
          k_ty = unify_types(k_ty, nk)
          v_ty = unify_types(v_ty, nv)
        }
        @ast.Map(k_ty, v_ty)
      }
    @ast.Struct(type_name, fields) =>
      match self.env.schemas.get(type_name) {
        Some(schema) => {
          for pair in fields {
            let v_ty = self.check_expr(pair.1)
            match schema.fields.get(pair.0) {
              Some(expected) =>
                if !is_assignable(v_ty, expected) {
                  self.error(
                    "TYPE_MISMATCH",
                    "field '\{pair.0}' of '\{type_name}' expects \{expected.display()}, got \{v_ty.display()}",
                    pair.1.span,
                  )
                }
              None =>
                self.error(
                  "TYPE_UNKNOWN_FIELD",
                  "type '\{type_name}' has no field '\{pair.0}'",
                  pair.1.span,
                )
            }
          }
          @ast.Object(type_name)
        }
        None => {
          for pair in fields {
            ignore(self.check_expr(pair.1))
          }
          @ast.Object(type_name)
        }
      }
    @ast.Call(recv_opt, name, args) =>
      self.check_call(recv_opt, name, args, expr.span)
    @ast.Comprehension(comp) => {
      let range_ty = self.check_expr(comp.iter_range)
      let iter_ty = match range_ty {
        @ast.List(elem) => elem
        @ast.Map(k, _) => k
        @ast.Dyn => @ast.Dyn
        _ => {
          self.error(
            "TYPE_MISMATCH",
            "comprehension target must be list or map, got \{range_ty.display()}",
            comp.iter_range.span,
          )
          @ast.Dyn
        }
      }
      let accu_ty = self.check_expr(comp.accu_init)
      let accu_scope : Map[String, @ast.CelType] = Map([])
      accu_scope[comp.accu_var] = accu_ty
      self.scopes.push(accu_scope)
      let cond_ty = self.check_expr(comp.loop_condition)
      if !is_assignable(cond_ty, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "comprehension loop condition must be bool, got \{cond_ty.display()}",
          comp.loop_condition.span,
        )
      }
      let iter_scope : Map[String, @ast.CelType] = Map([])
      iter_scope[comp.iter_var] = iter_ty
      self.scopes.push(iter_scope)
      let step_ty = self.check_expr(comp.loop_step)
      ignore(self.scopes.pop())
      // Update accumulator scope type if refined (e.g. list<dyn> + list<int> -> list<int>)
      let refined_accu : @ast.CelType = match (accu_ty, step_ty) {
        (@ast.CelType::List(@ast.Dyn), @ast.CelType::List(elem)) =>
          @ast.CelType::List(elem)
        _ => {
          if !is_assignable(step_ty, accu_ty) &&
            !is_assignable(accu_ty, step_ty) {
            self.error(
              "TYPE_MISMATCH",
              "comprehension step type \{step_ty.display()} incompatible with accumulator type \{accu_ty.display()}",
              comp.loop_step.span,
            )
          }
          accu_ty
        }
      }
      accu_scope[comp.accu_var] = refined_accu
      let res_ty = self.check_expr(comp.result)
      ignore(self.scopes.pop())
      res_ty
    }
  }
  self.node_types[expr.id] = ty
  ty
}

///|
fn CheckerState::check_binary(
  self : CheckerState,
  op : @ast.BinaryOp,
  lhs : @ast.Expr,
  rhs : @ast.Expr,
  span : @ast.Span,
) -> @ast.CelType {
  let lt = self.check_expr(lhs)
  let rt = self.check_expr(rhs)
  match op {
    @ast.And | @ast.Or => {
      if !is_assignable(lt, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' left operand requires bool, got \{lt.display()}",
          lhs.span,
        )
      }
      if !is_assignable(rt, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' right operand requires bool, got \{rt.display()}",
          rhs.span,
        )
      }
      @ast.Bool
    }
    @ast.Eq | @ast.Ne => {
      let ok_eq = lt == rt ||
        lt == @ast.Dyn ||
        rt == @ast.Dyn ||
        (lt.is_numeric() && rt.is_numeric()) ||
        (lt == @ast.Null && rt is @ast.Object(_)) ||
        (rt == @ast.Null && lt is @ast.Object(_)) ||
        (lt is @ast.List(_) && rt is @ast.List(_)) ||
        (lt is @ast.Map(_, _) && rt is @ast.Map(_, _)) ||
        (lt is @ast.Optional(_) && rt is @ast.Optional(_))
      if !ok_eq {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' cannot compare \{lt.display()} with \{rt.display()}",
          span,
        )
      }
      @ast.Bool
    }
    @ast.Lt | @ast.Le | @ast.Gt | @ast.Ge => {
      if !is_ordered_type(lt) || !is_ordered_type(rt) {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' does not support \{lt.display()} and \{rt.display()}",
          span,
        )
      } else if lt != @ast.Dyn &&
        rt != @ast.Dyn &&
        lt != rt &&
        !(lt.is_numeric() && rt.is_numeric()) {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' cannot compare \{lt.display()} with \{rt.display()}",
          span,
        )
      }
      @ast.Bool
    }
    @ast.In => {
      match rt {
        @ast.List(_) | @ast.Map(_, _) | @ast.Dyn => ()
        _ =>
          self.error(
            "TYPE_MISMATCH",
            "operator 'in' requires list or map on right-hand side, got \{rt.display()}",
            rhs.span,
          )
      }
      @ast.Bool
    }
    @ast.Add =>
      match (lt, rt) {
        (@ast.Int, @ast.Int) => @ast.Int
        (@ast.Uint, @ast.Uint) => @ast.Uint
        (@ast.Double, @ast.Double) => @ast.Double
        (@ast.String, @ast.String) => @ast.String
        (@ast.Bytes, @ast.Bytes) => @ast.Bytes
        (@ast.List(a), @ast.List(b)) =>
          match (a, b) {
            (@ast.Dyn, other) => @ast.List(other)
            (other, @ast.Dyn) => @ast.List(other)
            _ => @ast.List(unify_types(a, b))
          }
        (@ast.Timestamp, @ast.Duration) | (@ast.Duration, @ast.Timestamp) =>
          @ast.Timestamp
        (@ast.Duration, @ast.Duration) => @ast.Duration
        (@ast.Dyn, _) | (_, @ast.Dyn) => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "no matching overload for '+' with (\{lt.display()}, \{rt.display()})",
            span,
          )
          @ast.Dyn
        }
      }
    @ast.Sub =>
      match (lt, rt) {
        (@ast.Int, @ast.Int) => @ast.Int
        (@ast.Uint, @ast.Uint) => @ast.Uint
        (@ast.Double, @ast.Double) => @ast.Double
        (@ast.Timestamp, @ast.Timestamp) => @ast.Duration
        (@ast.Timestamp, @ast.Duration) => @ast.Timestamp
        (@ast.Duration, @ast.Duration) => @ast.Duration
        (@ast.Dyn, _) | (_, @ast.Dyn) => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "no matching overload for '-' with (\{lt.display()}, \{rt.display()})",
            span,
          )
          @ast.Dyn
        }
      }
    @ast.Mul | @ast.Div =>
      match (lt, rt) {
        (@ast.Int, @ast.Int) => @ast.Int
        (@ast.Uint, @ast.Uint) => @ast.Uint
        (@ast.Double, @ast.Double) => @ast.Double
        (@ast.Dyn, _) | (_, @ast.Dyn) => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "no matching overload for '\{op.symbol()}' with (\{lt.display()}, \{rt.display()})",
            span,
          )
          @ast.Dyn
        }
      }
    @ast.Mod =>
      match (lt, rt) {
        (@ast.Int, @ast.Int) => @ast.Int
        (@ast.Uint, @ast.Uint) => @ast.Uint
        (@ast.Dyn, _) | (_, @ast.Dyn) => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "no matching overload for '%' with (\{lt.display()}, \{rt.display()})",
            span,
          )
          @ast.Dyn
        }
      }
  }
}

///|
fn CheckerState::validate_const_regex(
  self : CheckerState,
  pat_expr : @ast.Expr,
) -> Unit {
  match pat_expr.kind {
    @ast.Literal(@ast.String(pat)) =>
      match @regex.Regex::compile(pat) {
        Ok(_) => ()
        Err(e) =>
          self.error(
            "TYPE_INVALID_REGEX",
            "invalid regex literal in matches(): \{Debug::to_repr(e).to_string()}",
            pat_expr.span,
          )
      }
    _ => ()
  }
}

///|
fn CheckerState::check_call(
  self : CheckerState,
  recv_opt : @ast.Expr?,
  name : String,
  args : Array[@ast.Expr],
  span : @ast.Span,
) -> @ast.CelType {
  let arg_types = args.map(fn(a) { self.check_expr(a) })
  match recv_opt {
    Some(recv) => {
      // Handle namespaced extension calls: math.<fn>(...) and base64.<fn>(...)
      match recv.kind {
        @ast.Ident("math") => return self.check_math_call(name, arg_types, span)
        @ast.Ident("base64") =>
          return self.check_base64_call(name, arg_types, span)
        @ast.Ident("strings") if name == "quote" && arg_types.length() == 1 => {
          if !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD", "strings.quote() expects string", span,
            )
          }
          return @ast.String
        }
        @ast.Ident("optional") =>
          match name {
            "of" | "ofNonZeroValue" if arg_types.length() == 1 =>
              return @ast.Optional(arg_types[0])
            "none" if arg_types.is_empty() => return @ast.Optional(@ast.Dyn)
            _ => {
              self.error(
                "TYPE_UNKNOWN_FUNCTION",
                "unknown optional function 'optional.\{name}'",
                span,
              )
              return @ast.Optional(@ast.Dyn)
            }
          }
        _ => ()
      }
      let rt = self.check_expr(recv)
      match name {
        "size" if arg_types.is_empty() => {
          match rt {
            @ast.String
            | @ast.Bytes
            | @ast.List(_)
            | @ast.Map(_, _)
            | @ast.Dyn => ()
            _ =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "size() not supported on \{rt.display()}",
                span,
              )
          }
          @ast.Int
        }
        "contains" | "startsWith" | "endsWith" if arg_types.length() == 1 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() expects (string, string), got (\{rt.display()}, \{arg_types[0].display()})",
              span,
            )
          }
          @ast.Bool
        }
        "matches" if arg_types.length() == 1 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD", "matches() expects (string, string)", span,
            )
          }
          self.validate_const_regex(args[0])
          @ast.Bool
        }
        // Timestamp & Duration accessors
        "getFullYear"
        | "getMonth"
        | "getDate"
        | "getDayOfMonth"
        | "getDayOfYear"
        | "getDayOfWeek" => {
          if !is_assignable(rt, @ast.Timestamp) || arg_types.length() > 1 {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() requires timestamp receiver and 0 or 1 timezone string",
              span,
            )
          } else if arg_types.length() == 1 &&
            !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_MISMATCH",
              "timezone argument must be string",
              args[0].span,
            )
          }
          @ast.Int
        }
        "getHours" | "getMinutes" | "getSeconds" | "getMilliseconds" => {
          let ok_recv = is_assignable(rt, @ast.Timestamp) ||
            is_assignable(rt, @ast.Duration)
          if !ok_recv || arg_types.length() > 1 {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() requires timestamp or duration receiver",
              span,
            )
          } else if arg_types.length() == 1 &&
            !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_MISMATCH",
              "timezone argument must be string",
              args[0].span,
            )
          }
          @ast.Int
        }
        // CEL strings extension methods
        "lowerAscii" | "upperAscii" | "trim" | "reverse" if arg_types.is_empty() => {
          if !is_assignable(rt, @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() requires string receiver",
              span,
            )
          }
          @ast.String
        }
        "charAt" if arg_types.length() == 1 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.Int) {
            self.error(
              "TYPE_NO_OVERLOAD", "charAt() expects string.charAt(int)", span,
            )
          }
          @ast.String
        }
        "indexOf" | "lastIndexOf" if arg_types.length() == 1 ||
          arg_types.length() == 2 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() expects string receiver and string needle",
              span,
            )
          }
          @ast.Int
        }
        "substring" if arg_types.length() == 1 || arg_types.length() == 2 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.Int) {
            self.error(
              "TYPE_NO_OVERLOAD", "substring() expects string receiver and int bounds",
              span,
            )
          }
          @ast.String
        }
        "replace" if arg_types.length() == 2 || arg_types.length() == 3 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) ||
            !is_assignable(arg_types[1], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD", "replace() expects string.replace(string, string[, int])",
              span,
            )
          }
          @ast.String
        }
        "split" if arg_types.length() == 1 || arg_types.length() == 2 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD", "split() expects string.split(string[, int])",
              span,
            )
          }
          @ast.List(@ast.String)
        }
        "join" if arg_types.length() <= 1 => {
          if !is_assignable(rt, @ast.List(@ast.String)) {
            self.error(
              "TYPE_NO_OVERLOAD", "join() requires list<string> receiver", span,
            )
          }
          @ast.String
        }
        // CEL optional extension methods
        "hasValue" if arg_types.is_empty() => {
          match rt {
            @ast.Optional(_) | @ast.Dyn => ()
            _ =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "hasValue() requires optional receiver, got \{rt.display()}",
                span,
              )
          }
          @ast.Bool
        }
        "value" if arg_types.is_empty() =>
          match rt {
            @ast.Optional(inner) => inner
            @ast.Dyn => @ast.Dyn
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD",
                "value() requires optional receiver, got \{rt.display()}",
                span,
              )
              @ast.Dyn
            }
          }
        "or" if arg_types.length() == 1 =>
          match (rt, arg_types[0]) {
            (@ast.Optional(a), @ast.Optional(b)) =>
              @ast.Optional(unify_types(a, b))
            (@ast.Optional(a), @ast.Dyn) | (@ast.Dyn, @ast.Optional(a)) =>
              @ast.Optional(a)
            (@ast.Dyn, @ast.Dyn) => @ast.Optional(@ast.Dyn)
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD", "or() requires (optional<T>, optional<T>)", span,
              )
              @ast.Optional(@ast.Dyn)
            }
          }
        "orValue" if arg_types.length() == 1 =>
          match rt {
            @ast.Optional(@ast.Dyn) => arg_types[0]
            @ast.Optional(inner) => unify_types(inner, arg_types[0])
            @ast.Dyn => arg_types[0]
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD",
                "orValue() requires optional receiver, got \{rt.display()}",
                span,
              )
              arg_types[0]
            }
          }
        _ => {
          self.error(
            "TYPE_UNKNOWN_FUNCTION",
            "unknown method '\{name}' on type \{rt.display()}",
            span,
          )
          @ast.Dyn
        }
      }
    }
    None =>
      match name {
        "__not_strictly_false__" if arg_types.length() == 1 => @ast.Bool
        "size" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.String
            | @ast.Bytes
            | @ast.List(_)
            | @ast.Map(_, _)
            | @ast.Dyn => ()
            _ =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "size() does not accept \{arg_types[0].display()}",
                span,
              )
          }
          @ast.Int
        }
        "matches" if arg_types.length() == 2 => {
          if !is_assignable(arg_types[0], @ast.String) ||
            !is_assignable(arg_types[1], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD", "matches(string, string) type mismatch", span,
            )
          }
          self.validate_const_regex(args[1])
          @ast.Bool
        }
        "int" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Int
            | @ast.Uint
            | @ast.Double
            | @ast.String
            | @ast.Timestamp
            | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "int() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Int
        }
        "uint" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Uint | @ast.Int | @ast.Double | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "uint() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Uint
        }
        "double" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Double | @ast.Int | @ast.Uint | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "double() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Double
        }
        "string" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.String
            | @ast.Bool
            | @ast.Int
            | @ast.Uint
            | @ast.Double
            | @ast.Bytes
            | @ast.Timestamp
            | @ast.Duration
            | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "string() does not accept \{other.display()}",
                span,
              )
          }
          @ast.String
        }
        "bytes" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Bytes | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "bytes() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Bytes
        }
        "bool" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Bool | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "bool() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Bool
        }
        "timestamp" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Timestamp | @ast.String | @ast.Int | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "timestamp() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Timestamp
        }
        "duration" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Duration | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "duration() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Duration
        }
        "type" if arg_types.length() == 1 => @ast.Type
        "dyn" if arg_types.length() == 1 => @ast.Dyn
        "strings.quote" if arg_types.length() == 1 => @ast.String
        _ =>
          match self.env.functions.get(name) {
            Some(sigs) => {
              for sig in sigs {
                if sig.params.length() == arg_types.length() {
                  let mut all_ok = true
                  for i in 0..<arg_types.length() {
                    if !is_assignable(arg_types[i], sig.params[i]) {
                      all_ok = false
                      break
                    }
                  }
                  if all_ok {
                    return sig.result
                  }
                }
              }
              self.error(
                "TYPE_NO_OVERLOAD",
                "no matching overload for custom function '\{name}'",
                span,
              )
              @ast.Dyn
            }
            None => {
              self.error(
                "TYPE_UNKNOWN_FUNCTION",
                "undeclared function '\{name}'",
                span,
              )
              @ast.Dyn
            }
          }
      }
  }
}

///|
fn CheckerState::check_math_call(
  self : CheckerState,
  name : String,
  arg_types : Array[@ast.CelType],
  span : @ast.Span,
) -> @ast.CelType {
  match name {
    "greatest" | "least" => {
      if arg_types.is_empty() {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires at least 1 argument",
          span,
        )
        return @ast.Dyn
      }
      if arg_types.length() == 1 {
        match arg_types[0] {
          @ast.List(elem) => return elem
          t if t.is_numeric() || t == @ast.Dyn => return t
          _ => {
            self.error(
              "TYPE_NO_OVERLOAD",
              "math.\{name}() requires numeric or list arguments",
              span,
            )
            return @ast.Dyn
          }
        }
      }
      let mut res = arg_types[0]
      for t in arg_types {
        if !t.is_numeric() && t != @ast.Dyn {
          self.error(
            "TYPE_NO_OVERLOAD",
            "math.\{name}() requires numeric arguments",
            span,
          )
        }
        res = unify_types(res, t)
      }
      res
    }
    "abs" | "sign" if arg_types.length() == 1 => {
      if !arg_types[0].is_numeric() && arg_types[0] != @ast.Dyn {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires numeric argument",
          span,
        )
      }
      arg_types[0]
    }
    "ceil" | "floor" | "round" | "trunc" if arg_types.length() == 1 => {
      if !is_assignable(arg_types[0], @ast.Double) {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires double argument",
          span,
        )
      }
      @ast.Double
    }
    "isInf" | "isNaN" | "isFinite" if arg_types.length() == 1 => {
      if !is_assignable(arg_types[0], @ast.Double) {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires double argument",
          span,
        )
      }
      @ast.Bool
    }
    "bitAnd" | "bitOr" | "bitXor" if arg_types.length() == 2 =>
      if arg_types[0] == @ast.Uint && arg_types[1] == @ast.Uint {
        @ast.Uint
      } else if is_assignable(arg_types[0], @ast.Int) &&
        is_assignable(arg_types[1], @ast.Int) {
        @ast.Int
      } else {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires (int, int) or (uint, uint)",
          span,
        )
        @ast.Dyn
      }
    "bitNot" if arg_types.length() == 1 =>
      if arg_types[0] == @ast.Uint {
        @ast.Uint
      } else if is_assignable(arg_types[0], @ast.Int) {
        @ast.Int
      } else {
        self.error(
          "TYPE_NO_OVERLOAD", "math.bitNot() requires int or uint", span,
        )
        @ast.Dyn
      }
    "bitShiftLeft" | "bitShiftRight" if arg_types.length() == 2 =>
      if (
          arg_types[0] == @ast.Int ||
          arg_types[0] == @ast.Uint ||
          arg_types[0] == @ast.Dyn
        ) &&
        is_assignable(arg_types[1], @ast.Int) {
        arg_types[0]
      } else {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires (int|uint, int)",
          span,
        )
        @ast.Dyn
      }
    _ => {
      self.error(
        "TYPE_UNKNOWN_FUNCTION",
        "unknown math extension function 'math.\{name}'",
        span,
      )
      @ast.Dyn
    }
  }
}

///|
fn CheckerState::check_base64_call(
  self : CheckerState,
  name : String,
  arg_types : Array[@ast.CelType],
  span : @ast.Span,
) -> @ast.CelType {
  match name {
    "encode" if arg_types.length() == 1 => {
      if !is_assignable(arg_types[0], @ast.Bytes) {
        self.error(
          "TYPE_MISMATCH", "base64.encode() requires bytes argument", span,
        )
      }
      @ast.String
    }
    "decode" if arg_types.length() == 1 => {
      if !is_assignable(arg_types[0], @ast.String) {
        self.error(
          "TYPE_MISMATCH", "base64.decode() requires string argument", span,
        )
      }
      @ast.Bytes
    }
    _ => {
      self.error(
        "TYPE_UNKNOWN_FUNCTION",
        "unknown base64 extension function 'base64.\{name}'",
        span,
      )
      @ast.Dyn
    }
  }
}

///|
fn sat_add(a : Int64, b : Int64) -> Int64 {
  let limit = 1000000000000L
  if a >= limit || b >= limit || a > limit - b {
    limit
  } else {
    a + b
  }
}

///|
fn sat_mul(a : Int64, b : Int64) -> Int64 {
  let limit = 1000000000000L
  if a <= 0L || b <= 0L {
    0L
  } else if a >= limit / b {
    limit
  } else {
    a * b
  }
}

///|
fn max_i64(a : Int64, b : Int64) -> Int64 {
  if a >= b {
    a
  } else {
    b
  }
}

///|
fn min_i64(a : Int64, b : Int64) -> Int64 {
  if a <= b {
    a
  } else {
    b
  }
}

///|
fn max_i32(a : Int32, b : Int32) -> Int32 {
  if a >= b {
    a
  } else {
    b
  }
}

///|
/// Estimates worst-case and best-case static execution cost of `expr`
/// (Kubernetes CEL CostBudget model: `max_list_size` bounds comprehension iterations).
pub fn estimate_cost(
  expr : @ast.Expr,
  max_list_size~ : Int64 = 100L,
  max_string_size~ : Int64 = 1024L,
) -> CostEstimate {
  match expr.kind {
    @ast.Literal(_) | @ast.Ident(_) =>
      { min_cost: 1L, max_cost: 1L, max_comprehension_depth: 0, }
    @ast.Unary(_, inner) => {
      let c = estimate_cost(inner, max_list_size~, max_string_size~)
      {
        min_cost: sat_add(c.min_cost, 1L),
        max_cost: sat_add(c.max_cost, 1L),
        max_comprehension_depth: c.max_comprehension_depth,
      }
    }
    @ast.Binary(op, lhs, rhs) => {
      let lc = estimate_cost(lhs, max_list_size~, max_string_size~)
      let rc = estimate_cost(rhs, max_list_size~, max_string_size~)
      let op_cost = if op == @ast.In { max_list_size / 10L + 1L } else { 1L }
      let min_c = match op {
        @ast.And | @ast.Or => sat_add(lc.min_cost, 1L)
        _ => sat_add(sat_add(lc.min_cost, rc.min_cost), 1L)
      }
      {
        min_cost: min_c,
        max_cost: sat_add(sat_add(lc.max_cost, rc.max_cost), op_cost),
        max_comprehension_depth: max_i32(
          lc.max_comprehension_depth,
          rc.max_comprehension_depth,
        ),
      }
    }
    @ast.Ternary(cond, t, f) => {
      let cc = estimate_cost(cond, max_list_size~, max_string_size~)
      let tc = estimate_cost(t, max_list_size~, max_string_size~)
      let fc = estimate_cost(f, max_list_size~, max_string_size~)
      {
        min_cost: sat_add(cc.min_cost, min_i64(tc.min_cost, fc.min_cost)),
        max_cost: sat_add(
          sat_add(cc.max_cost, max_i64(tc.max_cost, fc.max_cost)),
          1L,
        ),
        max_comprehension_depth: max_i32(
          cc.max_comprehension_depth,
          max_i32(tc.max_comprehension_depth, fc.max_comprehension_depth),
        ),
      }
    }
    @ast.Select(target, _, _) | @ast.SelectOpt(target, _) => {
      let tc = estimate_cost(target, max_list_size~, max_string_size~)
      {
        min_cost: sat_add(tc.min_cost, 1L),
        max_cost: sat_add(tc.max_cost, 1L),
        max_comprehension_depth: tc.max_comprehension_depth,
      }
    }
    @ast.Index(target, idx) | @ast.IndexOpt(target, idx) => {
      let tc = estimate_cost(target, max_list_size~, max_string_size~)
      let ic = estimate_cost(idx, max_list_size~, max_string_size~)
      {
        min_cost: sat_add(sat_add(tc.min_cost, ic.min_cost), 1L),
        max_cost: sat_add(sat_add(tc.max_cost, ic.max_cost), 1L),
        max_comprehension_depth: max_i32(
          tc.max_comprehension_depth,
          ic.max_comprehension_depth,
        ),
      }
    }
    @ast.List(elems) => {
      let mut mn = 10L
      let mut mx = 10L
      let mut dep = 0
      for e in elems {
        let c = estimate_cost(e, max_list_size~, max_string_size~)
        mn = sat_add(mn, c.min_cost)
        mx = sat_add(mx, c.max_cost)
        dep = max_i32(dep, c.max_comprehension_depth)
      }
      { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, }
    }
    @ast.Map(entries) => {
      let mut mn = 30L
      let mut mx = 30L
      let mut dep = 0
      for p in entries {
        let kc = estimate_cost(p.0, max_list_size~, max_string_size~)
        let vc = estimate_cost(p.1, max_list_size~, max_string_size~)
        mn = sat_add(mn, sat_add(kc.min_cost, vc.min_cost))
        mx = sat_add(mx, sat_add(kc.max_cost, vc.max_cost))
        dep = max_i32(
          dep,
          max_i32(kc.max_comprehension_depth, vc.max_comprehension_depth),
        )
      }
      { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, }
    }
    @ast.Struct(_, fields) => {
      let mut mn = 40L
      let mut mx = 40L
      let mut dep = 0
      for p in fields {
        let vc = estimate_cost(p.1, max_list_size~, max_string_size~)
        mn = sat_add(mn, vc.min_cost)
        mx = sat_add(mx, vc.max_cost)
        dep = max_i32(dep, vc.max_comprehension_depth)
      }
      { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, }
    }
    @ast.Call(recv_opt, name, args) => {
      let mut mn = 1L
      let mut mx = match name {
        "matches" => sat_add(1L, max_string_size / 10L)
        "contains" | "split" | "replace" | "join" =>
          sat_add(1L, max_string_size / 32L)
        _ => 1L
      }
      let mut dep = 0
      match recv_opt {
        Some(r) => {
          let rc = estimate_cost(r, max_list_size~, max_string_size~)
          mn = sat_add(mn, rc.min_cost)
          mx = sat_add(mx, rc.max_cost)
          dep = max_i32(dep, rc.max_comprehension_depth)
        }
        None => ()
      }
      for a in args {
        let ac = estimate_cost(a, max_list_size~, max_string_size~)
        mn = sat_add(mn, ac.min_cost)
        mx = sat_add(mx, ac.max_cost)
        dep = max_i32(dep, ac.max_comprehension_depth)
      }
      { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, }
    }
    @ast.Comprehension(comp) => {
      let range_c = estimate_cost(
        comp.iter_range,
        max_list_size~,
        max_string_size~,
      )
      let init_c = estimate_cost(
        comp.accu_init,
        max_list_size~,
        max_string_size~,
      )
      let cond_c = estimate_cost(
        comp.loop_condition,
        max_list_size~,
        max_string_size~,
      )
      let step_c = estimate_cost(
        comp.loop_step,
        max_list_size~,
        max_string_size~,
      )
      let res_c = estimate_cost(comp.result, max_list_size~, max_string_size~)
      let bound = match comp.iter_range.kind {
        @ast.List(elems) => elems.length().to_int64()
        @ast.Map(entries) => entries.length().to_int64()
        _ => max_list_size
      }
      let per_iter_max = sat_add(cond_c.max_cost, step_c.max_cost)
      let total_max = sat_add(
        sat_add(sat_add(range_c.max_cost, init_c.max_cost), res_c.max_cost),
        sat_mul(bound, per_iter_max),
      )
      let inner_dep = max_i32(
        cond_c.max_comprehension_depth,
        step_c.max_comprehension_depth,
      )
      {
        min_cost: sat_add(
          sat_add(range_c.min_cost, init_c.min_cost),
          res_c.min_cost,
        ),
        max_cost: total_max,
        max_comprehension_depth: if bound == 0L {
          max_i32(
            max_i32(
              range_c.max_comprehension_depth,
              init_c.max_comprehension_depth,
            ),
            res_c.max_comprehension_depth,
          )
        } else {
          max_i32(
            max_i32(
              range_c.max_comprehension_depth,
              init_c.max_comprehension_depth,
            ),
            max_i32(res_c.max_comprehension_depth, inner_dep + 1),
          )
        },
      }
    }
  }
}

///|
/// Statically type-checks `expr` under `env` and estimates worst-case execution cost.
pub fn check(
  expr : @ast.Expr,
  env : TypeEnv,
  max_list_size~ : Int64 = 100L,
  max_string_size~ : Int64 = 1024L,
) -> CheckedExpr {
  let state : CheckerState = {
    env,
    scopes: [],
    node_types: Map([]),
    diagnostics: [],
  }
  let result_type = state.check_expr(expr)
  let cost = estimate_cost(expr, max_list_size~, max_string_size~)
  {
    expr,
    result_type,
    node_types: state.node_types,
    diagnostics: state.diagnostics,
    cost,
  }
}
