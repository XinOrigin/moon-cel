///|
let accu_var_name : String = "@result"

///|
priv struct Parser {
  tokens : Array[@lexer.Token]
  mut pos : Int32
  mut next_id : Int32
  mut depth : Int32
  heights : Array[Int32]
  max_depth : Int32
  expand_macros : Bool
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
fn Parser::alloc_id(self : Parser) -> Int32 {
  let id = self.next_id
  self.next_id = self.next_id + 1
  id
}

///|
fn Parser::height_of(self : Parser, expr : @ast.Expr) -> Int32 {
  if expr.id >= 0 && expr.id < self.heights.length() {
    self.heights[expr.id]
  } else {
    1
  }
}

///|
fn Parser::compute_height(self : Parser, kind : @ast.ExprKind) -> Int32 {
  match kind {
    @ast.Literal(_) | @ast.Ident(_) => 1
    @ast.Unary(_, inner)
    | @ast.Select(inner, _, _)
    | @ast.SelectOpt(inner, _) => 1 + self.height_of(inner)
    @ast.Binary(_, l, r) | @ast.Index(l, r) | @ast.IndexOpt(l, r) =>
      1 + max_i32(self.height_of(l), self.height_of(r))
    @ast.Ternary(c, t, f) =>
      1 +
      max_i32(self.height_of(c), max_i32(self.height_of(t), self.height_of(f)))
    @ast.Call(recv_opt, _, args) => {
      let mut h : Int32 = match recv_opt {
        Some(recv) => self.height_of(recv)
        None => 0
      }
      for arg in args {
        h = max_i32(h, self.height_of(arg))
      }
      1 + h
    }
    @ast.List(elems) => {
      let mut h : Int32 = 0
      for e in elems {
        h = max_i32(h, self.height_of(e))
      }
      1 + h
    }
    @ast.OptList(elems) => {
      let mut h : Int32 = 0
      for p in elems {
        h = max_i32(h, self.height_of(p.1))
      }
      1 + h
    }
    @ast.Map(entries) => {
      let mut h : Int32 = 0
      for p in entries {
        h = max_i32(h, max_i32(self.height_of(p.0), self.height_of(p.1)))
      }
      1 + h
    }
    @ast.OptMap(entries) => {
      let mut h : Int32 = 0
      for p in entries {
        h = max_i32(h, max_i32(self.height_of(p.1), self.height_of(p.2)))
      }
      1 + h
    }
    @ast.Struct(_, fields) => {
      let mut h : Int32 = 0
      for p in fields {
        h = max_i32(h, self.height_of(p.1))
      }
      1 + h
    }
    @ast.OptStruct(_, fields) => {
      let mut h : Int32 = 0
      for p in fields {
        h = max_i32(h, self.height_of(p.2))
      }
      1 + h
    }
    @ast.Comprehension(c) => {
      let mut h = self.height_of(c.iter_range)
      h = max_i32(h, self.height_of(c.accu_init))
      h = max_i32(h, self.height_of(c.loop_condition))
      h = max_i32(h, self.height_of(c.loop_step))
      h = max_i32(h, self.height_of(c.result))
      1 + h
    }
    @ast.Comprehension2(c) => {
      let mut h = self.height_of(c.iter_range)
      h = max_i32(h, self.height_of(c.accu_init))
      h = max_i32(h, self.height_of(c.loop_condition))
      h = max_i32(h, self.height_of(c.loop_step))
      h = max_i32(h, self.height_of(c.result))
      1 + h
    }
  }
}

///|
fn Parser::mk(
  self : Parser,
  kind : @ast.ExprKind,
  span : @ast.Span,
) -> @ast.Expr {
  let id = self.alloc_id()
  let h = self.compute_height(kind)
  self.heights.push(h)
  @ast.Expr::new(id, kind, span)
}

///|
fn Parser::peek(self : Parser) -> @lexer.Token {
  if self.pos < self.tokens.length() {
    self.tokens[self.pos]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::advance(self : Parser) -> @lexer.Token {
  let tok = self.peek()
  if self.pos < self.tokens.length() - 1 {
    self.pos = self.pos + 1
  }
  tok
}

///|
fn Parser::enter(
  self : Parser,
  span : @ast.Span,
) -> Result[Unit, @ast.Diagnostic] {
  self.depth = self.depth + 1
  if self.depth > self.max_depth {
    self.depth = self.depth - 1
    return Err(
      @ast.Diagnostic::new(
        "PARSE_DEPTH_EXCEEDED",
        "expression nesting exceeds maximum depth (\{self.max_depth.to_string()})",
        span,
      ),
    )
  }
  Ok(())
}

///|
fn Parser::leave(self : Parser) -> Unit {
  self.depth = self.depth - 1
}

///|
fn Parser::check_height(
  self : Parser,
  expr : @ast.Expr,
  span : @ast.Span,
) -> Result[@ast.Expr, @ast.Diagnostic] {
  let limit : Int32 = if self.max_depth <= 0 { 0 } else { self.max_depth }
  if self.height_of(expr) > limit {
    return Err(
      @ast.Diagnostic::new(
        "PARSE_DEPTH_EXCEEDED",
        "expression AST height exceeds maximum depth (\{limit.to_string()})",
        span,
      ),
    )
  }
  Ok(expr)
}

///|
fn Parser::expect(
  self : Parser,
  expected : @lexer.TokenKind,
  label : String,
) -> Result[@lexer.Token, @ast.Diagnostic] {
  let tok = self.peek()
  if tok.kind == expected {
    Ok(self.advance())
  } else {
    Err(
      @ast.Diagnostic::new(
        "PARSE_UNEXPECTED_TOKEN",
        "expected \{label}, got \{Debug::to_repr(tok.kind).to_string()}",
        tok.span,
      ),
    )
  }
}

///|
fn is_plain_ident_segment(s : String) -> Bool {
  if s.is_empty() {
    return false
  }
  match s {
    "as"
    | "break"
    | "const"
    | "continue"
    | "else"
    | "for"
    | "function"
    | "if"
    | "import"
    | "in"
    | "let"
    | "loop"
    | "package"
    | "namespace"
    | "return"
    | "var"
    | "void"
    | "while"
    | "true"
    | "false"
    | "null" => return false
    _ => ()
  }
  let mut first = true
  for ch in s {
    let c = ch.to_int()
    let ok_start = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
    let ok_cont = ok_start || (c >= 48 && c <= 57)
    if first {
      if !ok_start {
        return false
      }
      first = false
    } else if !ok_cont {
      return false
    }
  }
  true
}

///|
fn strip_leading_dot(s : String) -> String {
  if !s.has_prefix(".") {
    return s
  }
  let sb = StringBuilder()
  let mut skipped = false
  for ch in s {
    if !skipped {
      skipped = true
    } else {
      sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
fn extract_qualified_name(expr : @ast.Expr) -> String? {
  match expr.kind {
    @ast.Ident(name) =>
      if is_plain_ident_segment(strip_leading_dot(name)) {
        Some(name)
      } else {
        None
      }
    @ast.Select(target, field, false) =>
      if !is_plain_ident_segment(field) {
        None
      } else {
        match extract_qualified_name(target) {
          Some(prefix) => Some(prefix + "." + field)
          None => None
        }
      }
    _ => None
  }
}

///|
fn is_ascii_digits(s : String) -> Bool {
  if s.is_empty() {
    return false
  }
  for ch in s {
    let c = ch.to_int()
    if c < 48 || c > 57 {
      return false
    }
  }
  true
}

///|
fn is_block_macro_var(s : String) -> Bool {
  let rest = match s.strip_prefix("@it:") {
    Some(r) => r
    None =>
      match s.strip_prefix("@ac:") {
        Some(r) => r
        None => return false
      }
  }
  let parts : Array[String] = rest
    .split(":")
    .map(fn(p) { p.to_owned() })
    .collect()
  parts.length() == 2 && is_ascii_digits(parts[0]) && is_ascii_digits(parts[1])
}

///|
fn extract_macro_ident(
  arg : @ast.Expr,
  macro_name : String,
  ordinal : String,
) -> Result[String, @ast.Diagnostic] {
  match arg.kind {
    @ast.Ident(v) if !v.has_prefix(".") &&
      (is_plain_ident_segment(v) || is_block_macro_var(v)) => Ok(v)
    _ =>
      Err(
        @ast.Diagnostic::new(
          "MACRO_INVALID_ARGS",
          "\{macro_name}() \{ordinal} argument must be a simple identifier",
          arg.span,
        ),
      )
  }
}

///|
fn check_distinct_binders(
  v1 : String,
  v2 : String,
  macro_name : String,
  span : @ast.Span,
) -> Result[Unit, @ast.Diagnostic] {
  if v1 == v2 {
    return Err(
      @ast.Diagnostic::new(
        "MACRO_INVALID_ARGS",
        "\{macro_name}() iteration variables must be distinct (duplicate '\{v1}')",
        span,
      ),
    )
  }
  Ok(())
}

///|
fn Parser::expand_macro(
  self : Parser,
  recv_opt : @ast.Expr?,
  name : String,
  args : Array[@ast.Expr],
  span : @ast.Span,
) -> Result[@ast.Expr?, @ast.Diagnostic] {
  if !self.expand_macros {
    return Ok(None)
  }
  match (recv_opt, name) {
    (None, "has") => {
      if args.length() != 1 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "has() expects exactly 1 argument", span,
          ),
        )
      }
      match args[0].kind {
        @ast.Select(target, field, false) =>
          Ok(Some(self.mk(@ast.Select(target, field, true), span)))
        _ =>
          Err(
            @ast.Diagnostic::new(
              "MACRO_INVALID_ARGS",
              "has() argument must be a field selection (e.g. has(a.b))",
              args[0].span,
            ),
          )
      }
    }
    (Some(range), "all") => {
      if args.length() != 2 && args.length() != 3 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "all() expects (ident, predicate) or (ident, ident, predicate)",
            span,
          ),
        )
      }
      let iter_var = match extract_macro_ident(args[0], "all", "first") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let accu_var = accu_var_name
      let accu_init = self.mk(@ast.Literal(@ast.Bool(true)), span)
      let accu_ref1 = self.mk(@ast.Ident(accu_var), span)
      let loop_condition = self.mk(
        @ast.Call(None, "__not_strictly_false__", [accu_ref1]),
        span,
      )
      let accu_ref2 = self.mk(@ast.Ident(accu_var), span)
      let result = self.mk(@ast.Ident(accu_var), span)
      if args.length() == 2 {
        let loop_step = self.mk(@ast.Binary(@ast.And, accu_ref2, args[1]), span)
        Ok(
          Some(
            self.mk(
              @ast.Comprehension({
                iter_var,
                iter_range: range,
                accu_var,
                accu_init,
                loop_condition,
                loop_step,
                result,
              }),
              span,
            ),
          ),
        )
      } else {
        let iter_var2 = match extract_macro_ident(args[1], "all", "second") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        match check_distinct_binders(iter_var, iter_var2, "all", args[1].span) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        let loop_step = self.mk(@ast.Binary(@ast.And, accu_ref2, args[2]), span)
        Ok(
          Some(
            self.mk(
              @ast.Comprehension2({
                iter_var,
                iter_var2,
                iter_range: range,
                accu_var,
                accu_init,
                loop_condition,
                loop_step,
                result,
              }),
              span,
            ),
          ),
        )
      }
    }
    (Some(range), "exists") => {
      if args.length() != 2 && args.length() != 3 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "exists() expects (ident, predicate) or (ident, ident, predicate)",
            span,
          ),
        )
      }
      let iter_var = match extract_macro_ident(args[0], "exists", "first") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let accu_var = accu_var_name
      let accu_init = self.mk(@ast.Literal(@ast.Bool(false)), span)
      let accu_ref1 = self.mk(@ast.Ident(accu_var), span)
      let not_accu = self.mk(@ast.Unary(@ast.Not, accu_ref1), span)
      let loop_condition = self.mk(
        @ast.Call(None, "__not_strictly_false__", [not_accu]),
        span,
      )
      let accu_ref2 = self.mk(@ast.Ident(accu_var), span)
      let result = self.mk(@ast.Ident(accu_var), span)
      if args.length() == 2 {
        let loop_step = self.mk(@ast.Binary(@ast.Or, accu_ref2, args[1]), span)
        Ok(
          Some(
            self.mk(
              @ast.Comprehension({
                iter_var,
                iter_range: range,
                accu_var,
                accu_init,
                loop_condition,
                loop_step,
                result,
              }),
              span,
            ),
          ),
        )
      } else {
        let iter_var2 = match extract_macro_ident(args[1], "exists", "second") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        match
          check_distinct_binders(iter_var, iter_var2, "exists", args[1].span) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        let loop_step = self.mk(@ast.Binary(@ast.Or, accu_ref2, args[2]), span)
        Ok(
          Some(
            self.mk(
              @ast.Comprehension2({
                iter_var,
                iter_var2,
                iter_range: range,
                accu_var,
                accu_init,
                loop_condition,
                loop_step,
                result,
              }),
              span,
            ),
          ),
        )
      }
    }
    (Some(range), "exists_one") | (Some(range), "existsOne") => {
      if args.length() != 2 && args.length() != 3 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS",
            "\{name}() expects (ident, predicate) or (ident, ident, predicate)",
            span,
          ),
        )
      }
      let iter_var = match extract_macro_ident(args[0], name, "first") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let accu_var = accu_var_name
      let accu_init = self.mk(@ast.Literal(@ast.Int(0L)), span)
      let loop_condition = self.mk(@ast.Literal(@ast.Bool(true)), span)
      let accu_plus_one = self.mk(
        @ast.Binary(
          @ast.Add,
          self.mk(@ast.Ident(accu_var), span),
          self.mk(@ast.Literal(@ast.Int(1L)), span),
        ),
        span,
      )
      let result = self.mk(
        @ast.Binary(
          @ast.Eq,
          self.mk(@ast.Ident(accu_var), span),
          self.mk(@ast.Literal(@ast.Int(1L)), span),
        ),
        span,
      )
      if args.length() == 2 {
        let loop_step = self.mk(
          @ast.Ternary(
            args[1],
            accu_plus_one,
            self.mk(@ast.Ident(accu_var), span),
          ),
          span,
        )
        Ok(
          Some(
            self.mk(
              @ast.Comprehension({
                iter_var,
                iter_range: range,
                accu_var,
                accu_init,
                loop_condition,
                loop_step,
                result,
              }),
              span,
            ),
          ),
        )
      } else {
        let iter_var2 = match extract_macro_ident(args[1], name, "second") {
          Ok(v) => v
          Err(e) => return Err(e)
        }
        match check_distinct_binders(iter_var, iter_var2, name, args[1].span) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        let loop_step = self.mk(
          @ast.Ternary(
            args[2],
            accu_plus_one,
            self.mk(@ast.Ident(accu_var), span),
          ),
          span,
        )
        Ok(
          Some(
            self.mk(
              @ast.Comprehension2({
                iter_var,
                iter_var2,
                iter_range: range,
                accu_var,
                accu_init,
                loop_condition,
                loop_step,
                result,
              }),
              span,
            ),
          ),
        )
      }
    }
    (Some(range), "transformList") => {
      if args.length() != 3 && args.length() != 4 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "transformList() expects (idx, val, [filter,] transform)",
            span,
          ),
        )
      }
      let iter_var = match
        extract_macro_ident(args[0], "transformList", "first") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let iter_var2 = match
        extract_macro_ident(args[1], "transformList", "second") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match
        check_distinct_binders(
          iter_var,
          iter_var2,
          "transformList",
          args[1].span,
        ) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      let accu_var = accu_var_name
      let accu_init = self.mk(@ast.List([]), span)
      let loop_condition = self.mk(@ast.Literal(@ast.Bool(true)), span)
      let transform = if args.length() == 3 { args[2] } else { args[3] }
      let appended = self.mk(
        @ast.Binary(
          @ast.Add,
          self.mk(@ast.Ident(accu_var), span),
          self.mk(@ast.List([transform]), span),
        ),
        span,
      )
      let loop_step = if args.length() == 3 {
        appended
      } else {
        self.mk(
          @ast.Ternary(args[2], appended, self.mk(@ast.Ident(accu_var), span)),
          span,
        )
      }
      let result = self.mk(@ast.Ident(accu_var), span)
      Ok(
        Some(
          self.mk(
            @ast.Comprehension2({
              iter_var,
              iter_var2,
              iter_range: range,
              accu_var,
              accu_init,
              loop_condition,
              loop_step,
              result,
            }),
            span,
          ),
        ),
      )
    }
    (Some(range), "transformMap") => {
      if args.length() != 3 && args.length() != 4 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "transformMap() expects (key, val, [filter,] transform)",
            span,
          ),
        )
      }
      let iter_var = match
        extract_macro_ident(args[0], "transformMap", "first") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let iter_var2 = match
        extract_macro_ident(args[1], "transformMap", "second") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      match
        check_distinct_binders(
          iter_var,
          iter_var2,
          "transformMap",
          args[1].span,
        ) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      let accu_var = accu_var_name
      let accu_init = self.mk(@ast.Map([]), span)
      let loop_condition = self.mk(@ast.Literal(@ast.Bool(true)), span)
      let transform = if args.length() == 3 { args[2] } else { args[3] }
      let inserted = self.mk(
        @ast.Call(None, "__map_insert__", [
          self.mk(@ast.Ident(accu_var), span),
          self.mk(@ast.Ident(iter_var), span),
          transform,
        ]),
        span,
      )
      let loop_step = if args.length() == 3 {
        inserted
      } else {
        self.mk(
          @ast.Ternary(args[2], inserted, self.mk(@ast.Ident(accu_var), span)),
          span,
        )
      }
      let result = self.mk(@ast.Ident(accu_var), span)
      Ok(
        Some(
          self.mk(
            @ast.Comprehension2({
              iter_var,
              iter_var2,
              iter_range: range,
              accu_var,
              accu_init,
              loop_condition,
              loop_step,
              result,
            }),
            span,
          ),
        ),
      )
    }
    (Some(range), "map") => {
      if args.length() != 2 && args.length() != 3 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "map() expects (ident, transform) or (ident, filter, transform)",
            span,
          ),
        )
      }
      let iter_var = match extract_macro_ident(args[0], "map", "first") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let accu_var = accu_var_name
      let accu_init = self.mk(@ast.List([]), span)
      let loop_condition = self.mk(@ast.Literal(@ast.Bool(true)), span)
      let transform = if args.length() == 2 { args[1] } else { args[2] }
      let appended = self.mk(
        @ast.Binary(
          @ast.Add,
          self.mk(@ast.Ident(accu_var), span),
          self.mk(@ast.List([transform]), span),
        ),
        span,
      )
      let loop_step = if args.length() == 2 {
        appended
      } else {
        self.mk(
          @ast.Ternary(args[1], appended, self.mk(@ast.Ident(accu_var), span)),
          span,
        )
      }
      let result = self.mk(@ast.Ident(accu_var), span)
      Ok(
        Some(
          self.mk(
            @ast.Comprehension({
              iter_var,
              iter_range: range,
              accu_var,
              accu_init,
              loop_condition,
              loop_step,
              result,
            }),
            span,
          ),
        ),
      )
    }
    (Some(range), "filter") => {
      if args.length() != 2 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "filter() expects (ident, predicate)", span,
          ),
        )
      }
      let iter_var = match extract_macro_ident(args[0], "filter", "first") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      let accu_var = accu_var_name
      let accu_init = self.mk(@ast.List([]), span)
      let loop_condition = self.mk(@ast.Literal(@ast.Bool(true)), span)
      let appended = self.mk(
        @ast.Binary(
          @ast.Add,
          self.mk(@ast.Ident(accu_var), span),
          self.mk(@ast.List([self.mk(@ast.Ident(iter_var), span)]), span),
        ),
        span,
      )
      let loop_step = self.mk(
        @ast.Ternary(args[1], appended, self.mk(@ast.Ident(accu_var), span)),
        span,
      )
      let result = self.mk(@ast.Ident(accu_var), span)
      Ok(
        Some(
          self.mk(
            @ast.Comprehension({
              iter_var,
              iter_range: range,
              accu_var,
              accu_init,
              loop_condition,
              loop_step,
              result,
            }),
            span,
          ),
        ),
      )
    }
    (Some(recv), "bind") if recv.kind == @ast.Ident("cel") => {
      if args.length() != 3 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "cel.bind() expects (ident, init_expr, body_expr)",
            span,
          ),
        )
      }
      let var_name = match extract_macro_ident(args[0], "cel.bind", "first") {
        Ok(v) => v
        Err(e) => return Err(e)
      }
      // Official cel-spec expansion: 0-iteration comprehension binding `var_name = args[1]` over `args[2]`.
      Ok(
        Some(
          self.mk(
            @ast.Comprehension({
              iter_var: "#unused",
              iter_range: self.mk(@ast.List([]), span),
              accu_var: var_name,
              accu_init: args[1],
              loop_condition: self.mk(@ast.Literal(@ast.Bool(false)), span),
              loop_step: self.mk(@ast.Ident(var_name), span),
              result: args[2],
            }),
            span,
          ),
        ),
      )
    }
    (Some(recv), "block") if recv.kind == @ast.Ident("cel") => {
      if args.length() != 2 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "cel.block() expects (list_expr, result_expr)",
            span,
          ),
        )
      }
      match args[0].kind {
        @ast.List(_) =>
          Ok(
            Some(
              self.mk(
                @ast.Call(Some(self.mk(@ast.Ident("cel"), span)), "@block", [
                  args[0],
                  args[1],
                ]),
                span,
              ),
            ),
          )
        _ =>
          Err(
            @ast.Diagnostic::new(
              "MACRO_INVALID_ARGS",
              "cel.block() first argument must be a list literal",
              args[0].span,
            ),
          )
      }
    }
    (Some(recv), "index") if recv.kind == @ast.Ident("cel") => {
      if args.length() != 1 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "cel.index() expects 1 integer literal argument",
            span,
          ),
        )
      }
      match args[0].kind {
        @ast.Literal(@ast.Literal::Int(idx)) if idx >= 0L =>
          Ok(Some(self.mk(@ast.Ident("@index" + idx.to_string()), span)))
        _ =>
          Err(
            @ast.Diagnostic::new(
              "MACRO_INVALID_ARGS",
              "cel.index() expects a non-negative integer literal",
              args[0].span,
            ),
          )
      }
    }
    (Some(recv), "iterVar") if recv.kind == @ast.Ident("cel") => {
      if args.length() != 2 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "cel.iterVar() expects 2 integer literal arguments",
            span,
          ),
        )
      }
      match (args[0].kind, args[1].kind) {
        (
          @ast.Literal(@ast.Literal::Int(depth)),
          @ast.Literal(@ast.Literal::Int(idx)),
        ) if depth >= 0L && idx >= 0L =>
          Ok(
            Some(
              self.mk(
                @ast.Ident("@it:" + depth.to_string() + ":" + idx.to_string()),
                span,
              ),
            ),
          )
        _ =>
          Err(
            @ast.Diagnostic::new(
              "MACRO_INVALID_ARGS", "cel.iterVar() expects non-negative integer literals",
              span,
            ),
          )
      }
    }
    (Some(recv), "accuVar") if recv.kind == @ast.Ident("cel") => {
      if args.length() != 2 {
        return Err(
          @ast.Diagnostic::new(
            "MACRO_INVALID_ARGS", "cel.accuVar() expects 2 integer literal arguments",
            span,
          ),
        )
      }
      match (args[0].kind, args[1].kind) {
        (
          @ast.Literal(@ast.Literal::Int(depth)),
          @ast.Literal(@ast.Literal::Int(idx)),
        ) if depth >= 0L && idx >= 0L =>
          Ok(
            Some(
              self.mk(
                @ast.Ident("@ac:" + depth.to_string() + ":" + idx.to_string()),
                span,
              ),
            ),
          )
        _ =>
          Err(
            @ast.Diagnostic::new(
              "MACRO_INVALID_ARGS", "cel.accuVar() expects non-negative integer literals",
              span,
            ),
          )
      }
    }
    _ => Ok(None)
  }
}

///|
fn Parser::parse_expr(self : Parser) -> Result[@ast.Expr, @ast.Diagnostic] {
  match self.enter(self.peek().span) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let cond = match self.parse_or() {
    Ok(e) => e
    Err(e) => {
      self.leave()
      return Err(e)
    }
  }
  let res = if self.peek().kind == @lexer.Question {
    ignore(self.advance())
    let then_branch = match self.parse_or() {
      Ok(e) => e
      Err(e) => {
        self.leave()
        return Err(e)
      }
    }
    match self.expect(@lexer.Colon, "':' in ternary expression") {
      Ok(_) => ()
      Err(e) => {
        self.leave()
        return Err(e)
      }
    }
    let else_branch = match self.parse_expr() {
      Ok(e) => e
      Err(e) => {
        self.leave()
        return Err(e)
      }
    }
    let span = cond.span.merge(else_branch.span)
    self.check_height(
      self.mk(@ast.Ternary(cond, then_branch, else_branch), span),
      span,
    )
  } else {
    Ok(cond)
  }
  self.leave()
  res
}

///|
fn Parser::parse_or(self : Parser) -> Result[@ast.Expr, @ast.Diagnostic] {
  let mut lhs = match self.parse_and() {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  while self.peek().kind == @lexer.OrOr {
    ignore(self.advance())
    let rhs = match self.parse_and() {
      Ok(e) => e
      Err(e) => return Err(e)
    }
    let span = lhs.span.merge(rhs.span)
    lhs = match
      self.check_height(self.mk(@ast.Binary(@ast.Or, lhs, rhs), span), span) {
      Ok(e) => e
      Err(e) => return Err(e)
    }
  }
  Ok(lhs)
}

///|
fn Parser::parse_and(self : Parser) -> Result[@ast.Expr, @ast.Diagnostic] {
  let mut lhs = match self.parse_relation() {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  while self.peek().kind == @lexer.AndAnd {
    ignore(self.advance())
    let rhs = match self.parse_relation() {
      Ok(e) => e
      Err(e) => return Err(e)
    }
    let span = lhs.span.merge(rhs.span)
    lhs = match
      self.check_height(self.mk(@ast.Binary(@ast.And, lhs, rhs), span), span) {
      Ok(e) => e
      Err(e) => return Err(e)
    }
  }
  Ok(lhs)
}

///|
fn Parser::parse_relation(self : Parser) -> Result[@ast.Expr, @ast.Diagnostic] {
  let mut lhs = match self.parse_addition() {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  while true {
    let op_opt : @ast.BinaryOp? = match self.peek().kind {
      @lexer.EqEq => Some(@ast.Eq)
      @lexer.BangEq => Some(@ast.Ne)
      @lexer.Lt => Some(@ast.Lt)
      @lexer.LtEq => Some(@ast.Le)
      @lexer.Gt => Some(@ast.Gt)
      @lexer.GtEq => Some(@ast.Ge)
      @lexer.In => Some(@ast.In)
      _ => None
    }
    match op_opt {
      None => break
      Some(op) => {
        ignore(self.advance())
        let rhs = match self.parse_addition() {
          Ok(e) => e
          Err(e) => return Err(e)
        }
        let span = lhs.span.merge(rhs.span)
        lhs = match
          self.check_height(self.mk(@ast.Binary(op, lhs, rhs), span), span) {
          Ok(e) => e
          Err(e) => return Err(e)
        }
      }
    }
  }
  Ok(lhs)
}

///|
fn Parser::parse_addition(self : Parser) -> Result[@ast.Expr, @ast.Diagnostic] {
  let mut lhs = match self.parse_multiplication() {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  while true {
    let op_opt : @ast.BinaryOp? = match self.peek().kind {
      @lexer.Plus => Some(@ast.Add)
      @lexer.Minus => Some(@ast.Sub)
      _ => None
    }
    match op_opt {
      None => break
      Some(op) => {
        ignore(self.advance())
        let rhs = match self.parse_multiplication() {
          Ok(e) => e
          Err(e) => return Err(e)
        }
        let span = lhs.span.merge(rhs.span)
        lhs = match
          self.check_height(self.mk(@ast.Binary(op, lhs, rhs), span), span) {
          Ok(e) => e
          Err(e) => return Err(e)
        }
      }
    }
  }
  Ok(lhs)
}

///|
fn Parser::parse_multiplication(
  self : Parser,
) -> Result[@ast.Expr, @ast.Diagnostic] {
  let mut lhs = match self.parse_unary() {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  while true {
    let op_opt : @ast.BinaryOp? = match self.peek().kind {
      @lexer.Star => Some(@ast.Mul)
      @lexer.Slash => Some(@ast.Div)
      @lexer.Percent => Some(@ast.Mod)
      _ => None
    }
    match op_opt {
      None => break
      Some(op) => {
        ignore(self.advance())
        let rhs = match self.parse_unary() {
          Ok(e) => e
          Err(e) => return Err(e)
        }
        let span = lhs.span.merge(rhs.span)
        lhs = match
          self.check_height(self.mk(@ast.Binary(op, lhs, rhs), span), span) {
          Ok(e) => e
          Err(e) => return Err(e)
        }
      }
    }
  }
  Ok(lhs)
}

///|
fn Parser::parse_unary(self : Parser) -> Result[@ast.Expr, @ast.Diagnostic] {
  let tok = self.peek()
  match tok.kind {
    @lexer.Bang => {
      match self.enter(tok.span) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      ignore(self.advance())
      let inner = match self.parse_unary() {
        Ok(e) => e
        Err(e) => {
          self.leave()
          return Err(e)
        }
      }
      self.leave()
      let span = tok.span.merge(inner.span)
      self.check_height(self.mk(@ast.Unary(@ast.Not, inner), span), span)
    }
    @lexer.Minus => {
      ignore(self.advance())
      // Fold `-9223372036854775808` directly into Int64::MIN per cel-spec,
      // then run the postfix member/index loop on the resulting literal.
      if self.peek().kind == @lexer.IntMinMagnitude {
        let num_tok = self.advance()
        let lit = self.mk(
          @ast.Literal(@ast.Int(-9223372036854775808L)),
          tok.span.merge(num_tok.span),
        )
        return self.parse_member_postfix_loop(lit, false)
      }
      match self.enter(tok.span) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
      let inner = match self.parse_unary() {
        Ok(e) => e
        Err(e) => {
          self.leave()
          return Err(e)
        }
      }
      self.leave()
      let span = tok.span.merge(inner.span)
      self.check_height(self.mk(@ast.Unary(@ast.Neg, inner), span), span)
    }
    _ => self.parse_member()
  }
}

///|
fn Parser::parse_expr_list(
  self : Parser,
  closing : @lexer.TokenKind,
) -> Result[Array[@ast.Expr], @ast.Diagnostic] {
  let out : Array[@ast.Expr] = []
  if self.peek().kind == closing {
    return Ok(out)
  }
  while true {
    match self.parse_expr() {
      Ok(e) => out.push(e)
      Err(e) => return Err(e)
    }
    if self.peek().kind == @lexer.Comma {
      ignore(self.advance())
      if self.peek().kind == closing {
        break
      }
    } else {
      break
    }
  }
  Ok(out)
}

///|
fn Parser::parse_member(self : Parser) -> Result[@ast.Expr, @ast.Diagnostic] {
  let start_kind = self.peek().kind
  let expr = match self.parse_primary() {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  let can_be_struct = match (start_kind, expr.kind) {
    (@lexer.Ident(_), @ast.Ident(_)) | (@lexer.Dot, @ast.Ident(_)) => true
    _ => false
  }
  self.parse_member_postfix_loop(expr, can_be_struct)
}

///|
fn Parser::parse_member_postfix_loop(
  self : Parser,
  initial : @ast.Expr,
  initial_can_be_struct_type : Bool,
) -> Result[@ast.Expr, @ast.Diagnostic] {
  let mut expr = initial
  let mut can_be_struct_type = initial_can_be_struct_type
  while true {
    match self.peek().kind {
      @lexer.Dot => {
        ignore(self.advance())
        let is_opt = if self.peek().kind == @lexer.Question {
          ignore(self.advance())
          true
        } else {
          false
        }
        let field_tok = self.peek()
        let (field, is_escaped) = match field_tok.kind {
          @lexer.Ident(name) | @lexer.ReservedIdent(name) => {
            ignore(self.advance())
            (name, false)
          }
          @lexer.EscapedIdent(name) => {
            ignore(self.advance())
            (name, true)
          }
          _ =>
            return Err(
              @ast.Diagnostic::new(
                "PARSE_EXPECTED_IDENT",
                "expected field or method name after '.'",
                field_tok.span,
              ),
            )
        }
        if is_opt {
          can_be_struct_type = false
          let span = expr.span.merge(field_tok.span)
          expr = match
            self.check_height(self.mk(@ast.SelectOpt(expr, field), span), span) {
            Ok(e) => e
            Err(e) => return Err(e)
          }
        } else if !is_escaped && self.peek().kind == @lexer.LParen {
          can_be_struct_type = false
          ignore(self.advance())
          let args = match self.parse_expr_list(@lexer.RParen) {
            Ok(a) => a
            Err(e) => return Err(e)
          }
          let close = match self.expect(@lexer.RParen, "')' after arguments") {
            Ok(t) => t
            Err(e) => return Err(e)
          }
          let span = expr.span.merge(close.span)
          let next = match self.expand_macro(Some(expr), field, args, span) {
            Ok(Some(expanded)) => expanded
            Ok(None) => self.mk(@ast.Call(Some(expr), field, args), span)
            Err(e) => return Err(e)
          }
          expr = match self.check_height(next, span) {
            Ok(e) => e
            Err(e) => return Err(e)
          }
        } else {
          if is_escaped {
            can_be_struct_type = false
          }
          let span = expr.span.merge(field_tok.span)
          expr = match
            self.check_height(
              self.mk(@ast.Select(expr, field, false), span),
              span,
            ) {
            Ok(e) => e
            Err(e) => return Err(e)
          }
        }
      }
      @lexer.LBracket => {
        can_be_struct_type = false
        ignore(self.advance())
        let is_opt = if self.peek().kind == @lexer.Question {
          ignore(self.advance())
          true
        } else {
          false
        }
        let idx = match self.parse_expr() {
          Ok(e) => e
          Err(e) => return Err(e)
        }
        let close = match self.expect(@lexer.RBracket, "']' after index") {
          Ok(t) => t
          Err(e) => return Err(e)
        }
        let span = expr.span.merge(close.span)
        let node = if is_opt {
          self.mk(@ast.IndexOpt(expr, idx), span)
        } else {
          self.mk(@ast.Index(expr, idx), span)
        }
        expr = match self.check_height(node, span) {
          Ok(e) => e
          Err(e) => return Err(e)
        }
      }
      @lexer.LBrace =>
        if !can_be_struct_type {
          break
        } else {
          match extract_qualified_name(expr) {
            Some(type_name) => {
              can_be_struct_type = false
              ignore(self.advance())
              let fields : Array[(Bool, String, @ast.Expr)] = []
              let mut has_opt = false
              if self.peek().kind != @lexer.RBrace {
                while true {
                  let f_opt = if self.peek().kind == @lexer.Question {
                    ignore(self.advance())
                    has_opt = true
                    true
                  } else {
                    false
                  }
                  let k_tok = self.peek()
                  let k_name = match k_tok.kind {
                    @lexer.Ident(s)
                    | @lexer.ReservedIdent(s)
                    | @lexer.EscapedIdent(s) => {
                      ignore(self.advance())
                      s
                    }
                    _ =>
                      return Err(
                        @ast.Diagnostic::new(
                          "PARSE_EXPECTED_IDENT",
                          "expected field identifier in struct literal",
                          k_tok.span,
                        ),
                      )
                  }
                  match self.expect(@lexer.Colon, "':' in struct literal") {
                    Ok(_) => ()
                    Err(e) => return Err(e)
                  }
                  let v_expr = match self.parse_expr() {
                    Ok(v) => v
                    Err(e) => return Err(e)
                  }
                  fields.push((f_opt, k_name, v_expr))
                  if self.peek().kind == @lexer.Comma {
                    ignore(self.advance())
                    if self.peek().kind == @lexer.RBrace {
                      break
                    }
                  } else {
                    break
                  }
                }
              }
              let close = match
                self.expect(@lexer.RBrace, "'}' after struct literal") {
                Ok(t) => t
                Err(e) => return Err(e)
              }
              let span = expr.span.merge(close.span)
              let node = if has_opt {
                self.mk(@ast.OptStruct(type_name, fields), span)
              } else {
                self.mk(
                  @ast.Struct(type_name, fields.map(fn(p) { (p.1, p.2) })),
                  span,
                )
              }
              expr = match self.check_height(node, span) {
                Ok(e) => e
                Err(e) => return Err(e)
              }
            }
            None => break
          }
        }
      _ => break
    }
  }
  Ok(expr)
}

///|
fn Parser::parse_primary(self : Parser) -> Result[@ast.Expr, @ast.Diagnostic] {
  let tok = self.peek()
  match tok.kind {
    @lexer.True => {
      ignore(self.advance())
      Ok(self.mk(@ast.Literal(@ast.Bool(true)), tok.span))
    }
    @lexer.False => {
      ignore(self.advance())
      Ok(self.mk(@ast.Literal(@ast.Bool(false)), tok.span))
    }
    @lexer.Null => {
      ignore(self.advance())
      Ok(self.mk(@ast.Literal(@ast.Null), tok.span))
    }
    @lexer.Int(n) => {
      ignore(self.advance())
      Ok(self.mk(@ast.Literal(@ast.Int(n)), tok.span))
    }
    @lexer.IntMinMagnitude =>
      Err(
        @ast.Diagnostic::new(
          "PARSE_INT_OVERFLOW",
          "9223372036854775808 exceeds signed 64-bit integer range without unary '-'",
          tok.span,
        ),
      )
    @lexer.Uint(u) => {
      ignore(self.advance())
      Ok(self.mk(@ast.Literal(@ast.Uint(u)), tok.span))
    }
    @lexer.Double(d) => {
      ignore(self.advance())
      Ok(self.mk(@ast.Literal(@ast.Double(d)), tok.span))
    }
    @lexer.String(s) => {
      ignore(self.advance())
      Ok(self.mk(@ast.Literal(@ast.String(s)), tok.span))
    }
    @lexer.Bytes(b) => {
      ignore(self.advance())
      Ok(self.mk(@ast.Literal(@ast.Bytes(b)), tok.span))
    }
    @lexer.Dot => {
      // Leading-dot global identifier: .foo
      ignore(self.advance())
      let id_tok = self.peek()
      match id_tok.kind {
        @lexer.Ident(name) => {
          ignore(self.advance())
          let qname = "." + name
          let span = tok.span.merge(id_tok.span)
          if self.peek().kind == @lexer.LParen {
            ignore(self.advance())
            let args = match self.parse_expr_list(@lexer.RParen) {
              Ok(a) => a
              Err(e) => return Err(e)
            }
            let close = match self.expect(@lexer.RParen, "')'") {
              Ok(t) => t
              Err(e) => return Err(e)
            }
            let call_span = span.merge(close.span)
            self.check_height(
              self.mk(@ast.Call(None, qname, args), call_span),
              call_span,
            )
          } else {
            Ok(self.mk(@ast.Ident(qname), span))
          }
        }
        _ =>
          Err(
            @ast.Diagnostic::new(
              "PARSE_EXPECTED_IDENT",
              "expected identifier after leading '.'",
              id_tok.span,
            ),
          )
      }
    }
    @lexer.Ident(name) => {
      ignore(self.advance())
      if self.peek().kind == @lexer.LParen {
        ignore(self.advance())
        let args = match self.parse_expr_list(@lexer.RParen) {
          Ok(a) => a
          Err(e) => return Err(e)
        }
        let close = match self.expect(@lexer.RParen, "')' after arguments") {
          Ok(t) => t
          Err(e) => return Err(e)
        }
        let span = tok.span.merge(close.span)
        let node = match self.expand_macro(None, name, args, span) {
          Ok(Some(expanded)) => expanded
          Ok(None) => self.mk(@ast.Call(None, name, args), span)
          Err(e) => return Err(e)
        }
        self.check_height(node, span)
      } else {
        Ok(self.mk(@ast.Ident(name), tok.span))
      }
    }
    @lexer.LParen => {
      ignore(self.advance())
      let inner = match self.parse_expr() {
        Ok(e) => e
        Err(e) => return Err(e)
      }
      match self.expect(@lexer.RParen, "')'") {
        Ok(_) => Ok(inner)
        Err(e) => Err(e)
      }
    }
    @lexer.LBracket => {
      ignore(self.advance())
      let items : Array[(Bool, @ast.Expr)] = []
      let mut has_opt = false
      if self.peek().kind != @lexer.RBracket {
        while true {
          let is_opt = if self.peek().kind == @lexer.Question {
            ignore(self.advance())
            has_opt = true
            true
          } else {
            false
          }
          match self.parse_expr() {
            Ok(e) => items.push((is_opt, e))
            Err(e) => return Err(e)
          }
          if self.peek().kind == @lexer.Comma {
            ignore(self.advance())
            if self.peek().kind == @lexer.RBracket {
              break
            }
          } else {
            break
          }
        }
      }
      let close = match self.expect(@lexer.RBracket, "']'") {
        Ok(t) => t
        Err(e) => return Err(e)
      }
      let span = tok.span.merge(close.span)
      let node = if has_opt {
        self.mk(@ast.OptList(items), span)
      } else {
        self.mk(@ast.List(items.map(fn(p) { p.1 })), span)
      }
      self.check_height(node, span)
    }
    @lexer.LBrace => {
      ignore(self.advance())
      let entries : Array[(Bool, @ast.Expr, @ast.Expr)] = []
      let mut has_opt = false
      if self.peek().kind != @lexer.RBrace {
        while true {
          let is_opt = if self.peek().kind == @lexer.Question {
            ignore(self.advance())
            has_opt = true
            true
          } else {
            false
          }
          let k = match self.parse_expr() {
            Ok(e) => e
            Err(e) => return Err(e)
          }
          match self.expect(@lexer.Colon, "':' in map literal") {
            Ok(_) => ()
            Err(e) => return Err(e)
          }
          let v = match self.parse_expr() {
            Ok(e) => e
            Err(e) => return Err(e)
          }
          entries.push((is_opt, k, v))
          if self.peek().kind == @lexer.Comma {
            ignore(self.advance())
            if self.peek().kind == @lexer.RBrace {
              break
            }
          } else {
            break
          }
        }
      }
      let close = match self.expect(@lexer.RBrace, "'}'") {
        Ok(t) => t
        Err(e) => return Err(e)
      }
      let span = tok.span.merge(close.span)
      let node = if has_opt {
        self.mk(@ast.OptMap(entries), span)
      } else {
        self.mk(@ast.Map(entries.map(fn(p) { (p.1, p.2) })), span)
      }
      self.check_height(node, span)
    }
    @lexer.ReservedIdent(w) =>
      Err(
        @ast.Diagnostic::new(
          "PARSE_RESERVED_WORD",
          "reserved word '\{w}' cannot be used as an identifier",
          tok.span,
        ),
      )
    _ =>
      Err(
        @ast.Diagnostic::new(
          "PARSE_UNEXPECTED_TOKEN",
          "unexpected token \{Debug::to_repr(tok.kind).to_string()}",
          tok.span,
        ),
      )
  }
}

///|
/// Parses a CEL expression string into an `@ast.Expr` tree with optional macro expansion
/// (`has`, `all`, `exists`, `exists_one`, `map`, `filter`) and nesting depth protection.
pub fn parse(
  src : StringView,
  expand_macros~ : Bool = true,
  max_depth~ : Int32 = 128,
) -> Result[@ast.Expr, @ast.Diagnostic] {
  let tokens = match @lexer.tokenize(src) {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  let p : Parser = {
    tokens,
    pos: 0,
    next_id: 1,
    depth: 0,
    heights: [0],
    max_depth,
    expand_macros,
  }
  let expr = match p.parse_expr() {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  let trailing = p.peek()
  if trailing.kind != @lexer.Eof {
    return Err(
      @ast.Diagnostic::new(
        "PARSE_TRAILING_TOKENS",
        "unexpected trailing token \{Debug::to_repr(trailing.kind).to_string()}",
        trailing.span,
      ),
    )
  }
  Ok(expr)
}
