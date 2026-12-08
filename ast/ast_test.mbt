///|
test "ast types display, spans, diagnostics, and pretty printing" {
  let s1 = @ast.Span::new(0, 5, 1, 1)
  let s2 = @ast.Span::new(6, 10, 1, 7)
  let merged = s1.merge(s2)
  assert_eq(merged.start, 0)
  assert_eq(merged.end, 10)
  assert_eq(merged.line, 1)
  assert_eq(merged.col, 1)

  let diag = @ast.Diagnostic::new("TYPE_MISMATCH", "expected bool", s2)
  assert_eq(diag.format(), "1:7 [TYPE_MISMATCH] expected bool")

  assert_eq(@ast.CelType::Int.display(), "int")
  assert_eq(@ast.CelType::List(@ast.CelType::String).display(), "list<string>")
  assert_eq(
    @ast.CelType::Map(@ast.CelType::String, @ast.CelType::Dyn).display(),
    "map<string, dyn>",
  )
  assert_true(@ast.CelType::Int.is_numeric())
  assert_true(@ast.CelType::Double.is_numeric())
  assert_false(@ast.CelType::String.is_numeric())
  assert_true(@ast.CelType::String.is_map_key())
  assert_false(@ast.CelType::Double.is_map_key())

  let e = @ast.Expr::new(
    3,
    @ast.ExprKind::Binary(
      @ast.BinaryOp::And,
      @ast.Expr::new(
        1,
        @ast.ExprKind::Select(
          @ast.Expr::new(0, @ast.ExprKind::Ident("req"), s1),
          "auth",
          true,
        ),
        s1,
      ),
      @ast.Expr::new(2, @ast.ExprKind::Literal(@ast.Literal::Uint(42UL)), s2),
    ),
    merged,
  )
  assert_eq(e.pretty(), "(has(req.auth) && 42u)")
}

///|
test "ast pretty-prints unary and negative literal receivers with parentheses" {
  let z = @ast.Span::zero()
  let x = @ast.Expr::new(1, @ast.ExprKind::Ident("x"), z)
  let zero = @ast.Expr::new(2, @ast.ExprKind::Literal(@ast.Literal::Int(0L)), z)
  let neg_x = @ast.Expr::new(3, @ast.ExprKind::Unary(@ast.UnaryOp::Neg, x), z)
  let not_x = @ast.Expr::new(4, @ast.ExprKind::Unary(@ast.UnaryOp::Not, x), z)
  let neg_int = @ast.Expr::new(
    5,
    @ast.ExprKind::Literal(@ast.Literal::Int(-5L)),
    z,
  )
  let min_int = @ast.Expr::new(
    6,
    @ast.ExprKind::Literal(@ast.Literal::Int(-9223372036854775808L)),
    z,
  )
  let neg_dbl = @ast.Expr::new(
    7,
    @ast.ExprKind::Literal(@ast.Literal::Double(-1.5)),
    z,
  )
  let pos_int = @ast.Expr::new(
    8,
    @ast.ExprKind::Literal(@ast.Literal::Int(5L)),
    z,
  )
  let pos_dbl = @ast.Expr::new(
    9,
    @ast.ExprKind::Literal(@ast.Literal::Double(1.5)),
    z,
  )

  assert_eq(
    @ast.Expr::new(10, @ast.ExprKind::Index(neg_x, zero), z).pretty(),
    "(-x)[0]",
  )
  assert_eq(
    @ast.Expr::new(11, @ast.ExprKind::Select(neg_x, "a", false), z).pretty(),
    "(-x).a",
  )
  assert_eq(
    @ast.Expr::new(12, @ast.ExprKind::Index(not_x, zero), z).pretty(),
    "(!x)[0]",
  )
  assert_eq(
    @ast.Expr::new(13, @ast.ExprKind::Index(neg_int, zero), z).pretty(),
    "(-5)[0]",
  )
  assert_eq(
    @ast.Expr::new(14, @ast.ExprKind::Select(min_int, "a", false), z).pretty(),
    "(-9223372036854775808).a",
  )
  assert_eq(
    @ast.Expr::new(15, @ast.ExprKind::Index(neg_dbl, zero), z).pretty(),
    "(-1.5)[0]",
  )
  assert_eq(
    @ast.Expr::new(16, @ast.ExprKind::Call(Some(neg_dbl), "f", []), z).pretty(),
    "(-1.5).f()",
  )
  assert_eq(
    @ast.Expr::new(
      17,
      @ast.ExprKind::Unary(
        @ast.UnaryOp::Neg,
        @ast.Expr::new(18, @ast.ExprKind::Index(x, zero), z),
      ),
      z,
    ).pretty(),
    "-x[0]",
  )
  assert_eq(
    @ast.Expr::new(19, @ast.ExprKind::Index(pos_int, zero), z).pretty(),
    "5[0]",
  )
  assert_eq(
    @ast.Expr::new(20, @ast.ExprKind::Select(pos_dbl, "a", false), z).pretty(),
    "1.5.a",
  )
}

///|
test "ast pretty-prints constant-folded Comprehension and Comprehension2 without fallback" {
  let z = @ast.Span::zero()
  let xs = @ast.Expr::new(1, @ast.ExprKind::Ident("xs"), z)
  let m = @ast.Expr::new(2, @ast.ExprKind::Ident("m"), z)
  let accu = @ast.Expr::new(3, @ast.ExprKind::Ident("@result"), z)
  let lit_true = @ast.Expr::new(
    4,
    @ast.ExprKind::Literal(@ast.Literal::Bool(true)),
    z,
  )
  let lit_false = @ast.Expr::new(
    5,
    @ast.ExprKind::Literal(@ast.Literal::Bool(false)),
    z,
  )
  let lit_zero = @ast.Expr::new(
    6,
    @ast.ExprKind::Literal(@ast.Literal::Int(0L)),
    z,
  )
  let lit_one = @ast.Expr::new(
    7,
    @ast.ExprKind::Literal(@ast.Literal::Int(1L)),
    z,
  )
  let empty_list = @ast.Expr::new(8, @ast.ExprKind::List([]), z)
  let empty_map = @ast.Expr::new(9, @ast.ExprKind::Map([]), z)
  let accu_plus_one = @ast.Expr::new(
    10,
    @ast.ExprKind::Binary(@ast.BinaryOp::Add, accu, lit_one),
    z,
  )
  let accu_eq_one = @ast.Expr::new(
    11,
    @ast.ExprKind::Binary(@ast.BinaryOp::Eq, accu, lit_one),
    z,
  )

  // Constant-folded 1-var comprehensions
  let folded_filter = @ast.Expr::new(
    20,
    @ast.ExprKind::Comprehension({
      iter_var: "x",
      iter_range: xs,
      accu_var: "@result",
      accu_init: empty_list,
      loop_condition: lit_true,
      loop_step: accu,
      result: accu,
    }),
    z,
  )
  assert_eq(folded_filter.pretty(), "xs.filter(x, false)")

  let folded_exists_one_false = @ast.Expr::new(
    21,
    @ast.ExprKind::Comprehension({
      iter_var: "x",
      iter_range: xs,
      accu_var: "@result",
      accu_init: lit_zero,
      loop_condition: lit_true,
      loop_step: accu,
      result: accu_eq_one,
    }),
    z,
  )
  assert_eq(folded_exists_one_false.pretty(), "xs.exists_one(x, false)")

  let folded_exists_one_true = @ast.Expr::new(
    22,
    @ast.ExprKind::Comprehension({
      iter_var: "x",
      iter_range: xs,
      accu_var: "@result",
      accu_init: lit_zero,
      loop_condition: lit_true,
      loop_step: accu_plus_one,
      result: accu_eq_one,
    }),
    z,
  )
  assert_eq(folded_exists_one_true.pretty(), "xs.exists_one(x, true)")

  let folded_all_true = @ast.Expr::new(
    23,
    @ast.ExprKind::Comprehension({
      iter_var: "x",
      iter_range: xs,
      accu_var: "@result",
      accu_init: lit_true,
      loop_condition: lit_true,
      loop_step: accu,
      result: accu,
    }),
    z,
  )
  assert_eq(folded_all_true.pretty(), "xs.all(x, true)")

  let folded_exists_true = @ast.Expr::new(
    24,
    @ast.ExprKind::Comprehension({
      iter_var: "x",
      iter_range: xs,
      accu_var: "@result",
      accu_init: lit_false,
      loop_condition: lit_true,
      loop_step: lit_true,
      result: accu,
    }),
    z,
  )
  assert_eq(folded_exists_true.pretty(), "xs.exists(x, true)")

  // Constant-folded 2-var comprehensions
  let folded_tlist = @ast.Expr::new(
    30,
    @ast.ExprKind::Comprehension2({
      iter_var: "i",
      iter_var2: "v",
      iter_range: xs,
      accu_var: "@result",
      accu_init: empty_list,
      loop_condition: lit_true,
      loop_step: accu,
      result: accu,
    }),
    z,
  )
  assert_eq(folded_tlist.pretty(), "xs.transformList(i, v, false, v)")

  let folded_tmap = @ast.Expr::new(
    31,
    @ast.ExprKind::Comprehension2({
      iter_var: "k",
      iter_var2: "v",
      iter_range: m,
      accu_var: "@result",
      accu_init: empty_map,
      loop_condition: lit_true,
      loop_step: accu,
      result: accu,
    }),
    z,
  )
  assert_eq(folded_tmap.pretty(), "m.transformMap(k, v, false, v)")

  let folded_exists_one2_false = @ast.Expr::new(
    32,
    @ast.ExprKind::Comprehension2({
      iter_var: "i",
      iter_var2: "v",
      iter_range: xs,
      accu_var: "@result",
      accu_init: lit_zero,
      loop_condition: lit_true,
      loop_step: accu,
      result: accu_eq_one,
    }),
    z,
  )
  assert_eq(folded_exists_one2_false.pretty(), "xs.existsOne(i, v, false)")

  let folded_exists_one2_true = @ast.Expr::new(
    33,
    @ast.ExprKind::Comprehension2({
      iter_var: "i",
      iter_var2: "v",
      iter_range: xs,
      accu_var: "@result",
      accu_init: lit_zero,
      loop_condition: lit_true,
      loop_step: accu_plus_one,
      result: accu_eq_one,
    }),
    z,
  )
  assert_eq(folded_exists_one2_true.pretty(), "xs.existsOne(i, v, true)")

  for
    expr in [
      folded_filter, folded_exists_one_false, folded_exists_one_true, folded_all_true,
      folded_exists_true, folded_tlist, folded_tmap, folded_exists_one2_false, folded_exists_one2_true,
    ] {
    assert_true(!expr.pretty().contains("__comprehension"))
  }

  // Verify Expr::pretty() also handles custom/legacy accu_var names dynamically
  let legacy_accu = @ast.Expr::new(40, @ast.ExprKind::Ident("__legacy__"), z)
  let legacy_all = @ast.Expr::new(
    41,
    @ast.ExprKind::Comprehension({
      iter_var: "x",
      iter_range: xs,
      accu_var: "__legacy__",
      accu_init: lit_true,
      loop_condition: lit_true,
      loop_step: @ast.Expr::new(
        42,
        @ast.ExprKind::Binary(
          @ast.BinaryOp::And,
          legacy_accu,
          @ast.Expr::new(
            43,
            @ast.ExprKind::Binary(
              @ast.BinaryOp::Gt,
              @ast.Expr::new(44, @ast.ExprKind::Ident("x"), z),
              lit_zero,
            ),
            z,
          ),
        ),
        z,
      ),
      result: legacy_accu,
    }),
    z,
  )
  assert_eq(legacy_all.pretty(), "xs.all(x, (x > 0))")
}
