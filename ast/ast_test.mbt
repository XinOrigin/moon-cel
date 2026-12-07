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
