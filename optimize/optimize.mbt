///|
/// Summary statistics reported by the CEL AST optimizer.
#derive(Eq, Debug)
pub(all) struct OptimizeStats {
  folded_nodes : Int32
  eliminated_branches : Int32
}

///|
/// Result of optimizing a CEL AST.
#derive(Eq, Debug)
pub(all) struct OptimizedExpr {
  expr : @ast.Expr
  stats : OptimizeStats
}

///|
let max_folded_string_units : Int32 = 524_288

///|
let max_cumulative_folded_units : Int32 = 2_097_152

///|
let max_opt_depth : Int32 = 128

///|
let max_opt_visits : Int32 = 65_536

///|
priv struct OptCtx {
  mut folded : Int32
  mut eliminated : Int32
  mut folded_str_units : Int32
  mut visited : Int32
  memo : Map[Int32, (@ast.Expr, @ast.Expr)]
}

///|
fn is_definitely_bool(expr : @ast.Expr) -> Bool {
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
fn checked_add_i64(a : Int64, b : Int64) -> Int64? {
  if (b > 0L && a > 9223372036854775807L - b) ||
    (b < 0L && a < -9223372036854775808L - b) {
    None
  } else {
    Some(a + b)
  }
}

///|
fn checked_sub_i64(a : Int64, b : Int64) -> Int64? {
  if (b < 0L && a > 9223372036854775807L + b) ||
    (b > 0L && a < -9223372036854775808L + b) {
    None
  } else {
    Some(a - b)
  }
}

///|
fn checked_mul_i64(a : Int64, b : Int64) -> Int64? {
  if a == 0L || b == 0L {
    return Some(0L)
  }
  if (a == -1L && b == -9223372036854775808L) ||
    (b == -1L && a == -9223372036854775808L) {
    return None
  }
  let prod = a * b
  if prod / a != b {
    None
  } else {
    Some(prod)
  }
}

///|
fn OptCtx::opt(self : OptCtx, expr : @ast.Expr, depth : Int32) -> @ast.Expr {
  if depth > max_opt_depth || self.visited >= max_opt_visits {
    return expr
  }
  match self.memo.get(expr.id) {
    Some((orig, cached)) if physical_equal(orig, expr) => return cached
    _ => ()
  }
  self.visited = self.visited + 1
  let out = self.opt_inner(expr, depth + 1)
  self.memo[expr.id] = (expr, out)
  out
}

///|
fn OptCtx::opt_inner(
  self : OptCtx,
  expr : @ast.Expr,
  depth : Int32,
) -> @ast.Expr {
  match expr.kind {
    @ast.Literal(_) | @ast.Ident(_) => expr
    @ast.Unary(op, inner) => {
      let o = self.opt(inner, depth)
      match (op, o.kind) {
        (@ast.Not, @ast.Literal(@ast.Literal::Bool(b))) => {
          self.folded = self.folded + 1
          @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(!b)),
            expr.span,
          )
        }
        (@ast.Neg, @ast.Literal(@ast.Literal::Int(n))) if n !=
          -9223372036854775808L => {
          self.folded = self.folded + 1
          @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Int(-n)),
            expr.span,
          )
        }
        (@ast.Neg, @ast.Literal(@ast.Literal::Double(d))) => {
          self.folded = self.folded + 1
          @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Double(-d)),
            expr.span,
          )
        }
        _ => @ast.Expr::new(expr.id, @ast.Unary(op, o), expr.span)
      }
    }
    @ast.Binary(op, lhs, rhs) => {
      let ol = self.opt(lhs, depth)
      let or_ = self.opt(rhs, depth)
      // Sound Kleene dead-branch elimination
      match op {
        @ast.And =>
          match (ol.kind, or_.kind) {
            (@ast.Literal(@ast.Literal::Bool(false)), _) if is_definitely_bool(
                or_,
              ) => {
              self.eliminated = self.eliminated + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Bool(false)),
                expr.span,
              )
            }
            (_, @ast.Literal(@ast.Literal::Bool(false))) if is_definitely_bool(
                ol,
              ) => {
              self.eliminated = self.eliminated + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Bool(false)),
                expr.span,
              )
            }
            (@ast.Literal(@ast.Literal::Bool(true)), _) if is_definitely_bool(
                or_,
              ) => {
              self.eliminated = self.eliminated + 1
              return or_
            }
            (_, @ast.Literal(@ast.Literal::Bool(true))) if is_definitely_bool(
                ol,
              ) => {
              self.eliminated = self.eliminated + 1
              return ol
            }
            _ => ()
          }
        @ast.Or =>
          match (ol.kind, or_.kind) {
            (@ast.Literal(@ast.Literal::Bool(true)), _) if is_definitely_bool(
                or_,
              ) => {
              self.eliminated = self.eliminated + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Bool(true)),
                expr.span,
              )
            }
            (_, @ast.Literal(@ast.Literal::Bool(true))) if is_definitely_bool(
                ol,
              ) => {
              self.eliminated = self.eliminated + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Bool(true)),
                expr.span,
              )
            }
            (@ast.Literal(@ast.Literal::Bool(false)), _) if is_definitely_bool(
                or_,
              ) => {
              self.eliminated = self.eliminated + 1
              return or_
            }
            (_, @ast.Literal(@ast.Literal::Bool(false))) if is_definitely_bool(
                ol,
              ) => {
              self.eliminated = self.eliminated + 1
              return ol
            }
            _ => ()
          }
        _ => ()
      }
      // Constant folding on safe pure literal pairs
      match (op, ol.kind, or_.kind) {
        (
          @ast.Add,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) =>
          match checked_add_i64(a, b) {
            Some(v) => {
              self.folded = self.folded + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Int(v)),
                expr.span,
              )
            }
            None => ()
          }
        (
          @ast.Sub,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) =>
          match checked_sub_i64(a, b) {
            Some(v) => {
              self.folded = self.folded + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Int(v)),
                expr.span,
              )
            }
            None => ()
          }
        (
          @ast.Mul,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) =>
          match checked_mul_i64(a, b) {
            Some(v) => {
              self.folded = self.folded + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Int(v)),
                expr.span,
              )
            }
            None => ()
          }
        (
          @ast.Div,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) if b != 0L && !(a == -9223372036854775808L && b == -1L) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Int(a / b)),
            expr.span,
          )
        }
        (
          @ast.Mod,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) if b != 0L && !(a == -9223372036854775808L && b == -1L) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Int(a % b)),
            expr.span,
          )
        }
        (
          @ast.Add,
          @ast.Literal(@ast.Literal::String(a)),
          @ast.Literal(@ast.Literal::String(b)),
        ) if a.length() <= max_folded_string_units &&
          b.length() <= max_folded_string_units - a.length() &&
          a.length() + b.length() <=
          max_cumulative_folded_units - self.folded_str_units => {
          self.folded = self.folded + 1
          self.folded_str_units = self.folded_str_units +
            a.length() +
            b.length()
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::String(a + b)),
            expr.span,
          )
        }
        (
          @ast.Eq,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(a == b)),
            expr.span,
          )
        }
        (
          @ast.Ne,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(a != b)),
            expr.span,
          )
        }
        (
          @ast.Lt,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(a < b)),
            expr.span,
          )
        }
        (
          @ast.Le,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(a <= b)),
            expr.span,
          )
        }
        (
          @ast.Gt,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(a > b)),
            expr.span,
          )
        }
        (
          @ast.Ge,
          @ast.Literal(@ast.Literal::Int(a)),
          @ast.Literal(@ast.Literal::Int(b)),
        ) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(a >= b)),
            expr.span,
          )
        }
        (
          @ast.Eq,
          @ast.Literal(@ast.Literal::String(a)),
          @ast.Literal(@ast.Literal::String(b)),
        ) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(a == b)),
            expr.span,
          )
        }
        (
          @ast.Ne,
          @ast.Literal(@ast.Literal::String(a)),
          @ast.Literal(@ast.Literal::String(b)),
        ) => {
          self.folded = self.folded + 1
          return @ast.Expr::new(
            expr.id,
            @ast.Literal(@ast.Literal::Bool(a != b)),
            expr.span,
          )
        }
        _ => ()
      }
      @ast.Expr::new(expr.id, @ast.Binary(op, ol, or_), expr.span)
    }
    @ast.Ternary(cond, t, f) => {
      let oc = self.opt(cond, depth)
      match oc.kind {
        @ast.Literal(@ast.Literal::Bool(true)) => {
          self.eliminated = self.eliminated + 1
          self.opt(t, depth)
        }
        @ast.Literal(@ast.Literal::Bool(false)) => {
          self.eliminated = self.eliminated + 1
          self.opt(f, depth)
        }
        _ =>
          @ast.Expr::new(
            expr.id,
            @ast.Ternary(oc, self.opt(t, depth), self.opt(f, depth)),
            expr.span,
          )
      }
    }
    @ast.Select(target, field, test_only) =>
      @ast.Expr::new(
        expr.id,
        @ast.Select(self.opt(target, depth), field, test_only),
        expr.span,
      )
    @ast.SelectOpt(target, field) =>
      @ast.Expr::new(
        expr.id,
        @ast.SelectOpt(self.opt(target, depth), field),
        expr.span,
      )
    @ast.Index(target, idx) =>
      @ast.Expr::new(
        expr.id,
        @ast.Index(self.opt(target, depth), self.opt(idx, depth)),
        expr.span,
      )
    @ast.IndexOpt(target, idx) =>
      @ast.Expr::new(
        expr.id,
        @ast.IndexOpt(self.opt(target, depth), self.opt(idx, depth)),
        expr.span,
      )
    @ast.List(elems) =>
      @ast.Expr::new(
        expr.id,
        @ast.List(elems.map(fn(e) { self.opt(e, depth) })),
        expr.span,
      )
    @ast.OptList(elems) =>
      @ast.Expr::new(
        expr.id,
        @ast.OptList(elems.map(fn(p) { (p.0, self.opt(p.1, depth)) })),
        expr.span,
      )
    @ast.Map(entries) =>
      @ast.Expr::new(
        expr.id,
        @ast.Map(
          entries.map(fn(p) { (self.opt(p.0, depth), self.opt(p.1, depth)) }),
        ),
        expr.span,
      )
    @ast.OptMap(entries) =>
      @ast.Expr::new(
        expr.id,
        @ast.OptMap(
          entries.map(fn(p) {
            (p.0, self.opt(p.1, depth), self.opt(p.2, depth))
          }),
        ),
        expr.span,
      )
    @ast.Struct(name, fields) =>
      @ast.Expr::new(
        expr.id,
        @ast.Struct(name, fields.map(fn(p) { (p.0, self.opt(p.1, depth)) })),
        expr.span,
      )
    @ast.OptStruct(name, fields) =>
      @ast.Expr::new(
        expr.id,
        @ast.OptStruct(
          name,
          fields.map(fn(p) { (p.0, p.1, self.opt(p.2, depth)) }),
        ),
        expr.span,
      )
    @ast.Call(recv_opt, name, args) => {
      let o_recv = match recv_opt {
        Some(r) => Some(self.opt(r, depth))
        None => None
      }
      let o_args = args.map(fn(a) { self.opt(a, depth) })
      match (o_recv, name) {
        (Some(r), "contains") if o_args.length() == 1 =>
          match (r.kind, o_args[0].kind) {
            (
              @ast.Literal(@ast.Literal::String(s)),
              @ast.Literal(@ast.Literal::String(sub)),
            ) => {
              self.folded = self.folded + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Bool(s.contains(sub))),
                expr.span,
              )
            }
            _ => ()
          }
        (Some(r), "startsWith") if o_args.length() == 1 =>
          match (r.kind, o_args[0].kind) {
            (
              @ast.Literal(@ast.Literal::String(s)),
              @ast.Literal(@ast.Literal::String(pre)),
            ) => {
              self.folded = self.folded + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Bool(s.has_prefix(pre))),
                expr.span,
              )
            }
            _ => ()
          }
        (Some(r), "endsWith") if o_args.length() == 1 =>
          match (r.kind, o_args[0].kind) {
            (
              @ast.Literal(@ast.Literal::String(s)),
              @ast.Literal(@ast.Literal::String(suf)),
            ) => {
              self.folded = self.folded + 1
              return @ast.Expr::new(
                expr.id,
                @ast.Literal(@ast.Literal::Bool(s.has_suffix(suf))),
                expr.span,
              )
            }
            _ => ()
          }
        _ => ()
      }
      @ast.Expr::new(expr.id, @ast.Call(o_recv, name, o_args), expr.span)
    }
    @ast.Comprehension(c) =>
      @ast.Expr::new(
        expr.id,
        @ast.Comprehension({
          iter_var: c.iter_var,
          iter_range: self.opt(c.iter_range, depth),
          accu_var: c.accu_var,
          accu_init: self.opt(c.accu_init, depth),
          loop_condition: self.opt(c.loop_condition, depth),
          loop_step: self.opt(c.loop_step, depth),
          result: self.opt(c.result, depth),
        }),
        expr.span,
      )
    @ast.Comprehension2(c) =>
      @ast.Expr::new(
        expr.id,
        @ast.Comprehension2({
          iter_var: c.iter_var,
          iter_var2: c.iter_var2,
          iter_range: self.opt(c.iter_range, depth),
          accu_var: c.accu_var,
          accu_init: self.opt(c.accu_init, depth),
          loop_condition: self.opt(c.loop_condition, depth),
          loop_step: self.opt(c.loop_step, depth),
          result: self.opt(c.result, depth),
        }),
        expr.span,
      )
  }
}

///|
/// Optimizes a CEL AST using semantically sound constant folding and
/// Kleene dead-branch elimination without swallowing runtime overflow/division errors.
pub fn optimize(expr : @ast.Expr) -> OptimizedExpr {
  let ctx : OptCtx = {
    folded: 0,
    eliminated: 0,
    folded_str_units: 0,
    visited: 0,
    memo: Map([]),
  }
  let optimized = ctx.opt(expr, 0)
  {
    expr: optimized,
    stats: { folded_nodes: ctx.folded, eliminated_branches: ctx.eliminated, },
  }
}
