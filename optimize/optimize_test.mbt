///|
test "optimizer folds safe constants and eliminates dead branches while preserving runtime errors" {
  let e1 = @parser.parse("(1 + 2 * 3 == 7) && (x > 10)").unwrap()
  let o1 = @optimize.optimize(e1)
  assert_eq(o1.expr.pretty(), "(x > 10)")
  assert_true(o1.stats.folded_nodes >= 3)
  assert_eq(o1.stats.eliminated_branches, 1)

  // Kleene absorption: (1 / 0 == 0) && false -> false
  let e2 = @parser.parse("(1 / 0 == 0) && false").unwrap()
  let o2 = @optimize.optimize(e2)
  assert_eq(o2.expr.pretty(), "false")

  // Division by zero MUST NOT be folded when not absorbed
  let e3 = @parser.parse("1 / 0").unwrap()
  let o3 = @optimize.optimize(e3)
  assert_eq(o3.expr.pretty(), "(1 / 0)")
  assert_eq(o3.stats.folded_nodes, 0)

  // Ternary dead branch elimination
  let e4 = @parser.parse("'prod-api'.startsWith('prod') ? req.token : 'guest'").unwrap()
  let o4 = @optimize.optimize(e4)
  assert_eq(o4.expr.pretty(), "req.token")
}

///|
test "optimize: preserves non-bool type errors in Kleene dead-branch checks" {
  let e = @parser.parse("123 && false").unwrap()
  let o = @optimize.optimize(e)
  assert_eq(o.stats.eliminated_branches, 0)
}

///|
test "optimize: eliminates dead ternary branch and folds arithmetic safely" {
  let e = @parser.parse("(2 + 3 == 5) ? ('a' + 'b') : 'dead'").unwrap()
  let o = @optimize.optimize(e)
  assert_eq(o.expr.pretty(), "\"ab\"")
  assert_true(o.stats.folded_nodes >= 3)
  assert_true(o.stats.eliminated_branches >= 1)
}

///|
test "optimize: traverses SelectOpt and IndexOpt children safely" {
  let e = @parser.parse("cfg.?items[?(1 + 1)]").unwrap()
  let o = @optimize.optimize(e)
  assert_eq(o.expr.pretty(), "cfg.?items[?2]")
  assert_eq(o.stats.folded_nodes, 1)
}

///|
fn make_repeated_a(n : Int32) -> String {
  let sb = StringBuilder()
  let chunk = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let full = n / 32
  let rem = n % 32
  for _ in 0..<full {
    sb.write_string(chunk)
  }
  for _ in 0..<rem {
    sb.write_char('a')
  }
  sb.to_string()
}

///|
test "optimize: caps constant-folded string concatenation at 1 MiB" {
  let span = @ast.Span::zero()
  let half = make_repeated_a(524_288)
  let half_plus_one = make_repeated_a(524_289)

  // Exactly 1 MiB (1_048_576) still folds
  let exact_ast = @ast.Expr::new(
    3,
    @ast.Binary(
      @ast.Add,
      @ast.Expr::new(1, @ast.Literal(@ast.Literal::String(half)), span),
      @ast.Expr::new(2, @ast.Literal(@ast.Literal::String(half)), span),
    ),
    span,
  )
  let o_exact = @optimize.optimize(exact_ast)
  assert_eq(o_exact.stats.folded_nodes, 1)
  match o_exact.expr.kind {
    @ast.Literal(@ast.Literal::String(s)) => assert_eq(s.length(), 1_048_576)
    _ => assert_true(false)
  }

  // Exceeding 1 MiB (1_048_577) MUST NOT fold
  let over_ast = @ast.Expr::new(
    6,
    @ast.Binary(
      @ast.Add,
      @ast.Expr::new(4, @ast.Literal(@ast.Literal::String(half)), span),
      @ast.Expr::new(5, @ast.Literal(@ast.Literal::String(half_plus_one)), span),
    ),
    span,
  )
  let o_over = @optimize.optimize(over_ast)
  assert_eq(o_over.stats.folded_nodes, 0)
  assert_true(o_over.expr.kind is @ast.Binary(@ast.Add, _, _))

  // Nested tree (400K + 400K) + (400K + 400K): inner pairs fold to 800K, outer 1.6M does not
  let part = make_repeated_a(400_000)
  let left = @ast.Expr::new(
    9,
    @ast.Binary(
      @ast.Add,
      @ast.Expr::new(7, @ast.Literal(@ast.Literal::String(part)), span),
      @ast.Expr::new(8, @ast.Literal(@ast.Literal::String(part)), span),
    ),
    span,
  )
  let right = @ast.Expr::new(
    12,
    @ast.Binary(
      @ast.Add,
      @ast.Expr::new(10, @ast.Literal(@ast.Literal::String(part)), span),
      @ast.Expr::new(11, @ast.Literal(@ast.Literal::String(part)), span),
    ),
    span,
  )
  let tree = @ast.Expr::new(13, @ast.Binary(@ast.Add, left, right), span)
  let o_tree = @optimize.optimize(tree)
  assert_eq(o_tree.stats.folded_nodes, 2)
  assert_true(o_tree.expr.kind is @ast.Binary(@ast.Add, _, _))
}
