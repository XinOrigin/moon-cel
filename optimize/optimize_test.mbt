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
  let half = make_repeated_a(262_144)
  let half_plus_one = make_repeated_a(262_145)

  // Exactly 1 MiB of UTF-16 (524_288 code units) still folds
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
    @ast.Literal(@ast.Literal::String(s)) => assert_eq(s.length(), 524_288)
    _ => assert_true(false)
  }

  // Exceeding 1 MiB of UTF-16 (524_289 code units) MUST NOT fold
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

  // Nested tree (200K + 200K) + (200K + 200K): inner pairs fold to 400K each, outer 800K does not
  let part = make_repeated_a(200_000)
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

///|
test "optimize: DAG memoization, cumulative 4 MiB cap, depth guard, and id==0 non-aliasing" {
  let span = @ast.Span::zero()

  // Depth-25 shared e + e string DAG finishes in O(D) with folded_nodes <= 25
  let mut str_dag = @ast.Expr::new(
    0,
    @ast.Literal(@ast.Literal::String("a")),
    span,
  )
  for i in 1..<=25 {
    str_dag = @ast.Expr::new(i, @ast.Binary(@ast.Add, str_dag, str_dag), span)
  }
  let o_str_dag = @optimize.optimize(str_dag)
  assert_true(o_str_dag.stats.folded_nodes <= 25)
  assert_eq(o_str_dag.stats.folded_nodes, 19)

  // Depth-25 shared integer DAG folds in O(D)
  let mut int_dag = @ast.Expr::new(0, @ast.Literal(@ast.Literal::Int(1L)), span)
  for i in 1..<=25 {
    int_dag = @ast.Expr::new(i, @ast.Binary(@ast.Add, int_dag, int_dag), span)
  }
  let o_int_dag = @optimize.optimize(int_dag)
  assert_eq(o_int_dag.stats.folded_nodes, 25)
  match o_int_dag.expr.kind {
    @ast.Literal(@ast.Literal::Int(v)) => assert_eq(v, 33_554_432L)
    _ => assert_true(false)
  }

  // 64 x 16 KiB (8192 UTF-16 code units) chain stops folding at 4 MiB cumulative budget
  let chunk = make_repeated_a(8_192)
  let mut chain = @ast.Expr::new(
    1,
    @ast.Literal(@ast.Literal::String(chunk)),
    span,
  )
  for i in 2..<=64 {
    let rhs = @ast.Expr::new(
      i * 2 + 1,
      @ast.Literal(@ast.Literal::String(chunk)),
      span,
    )
    chain = @ast.Expr::new(i * 2, @ast.Binary(@ast.Add, chain, rhs), span)
  }
  let o_chain = @optimize.optimize(chain)
  assert_true(o_chain.stats.folded_nodes > 0)
  assert_true(o_chain.stats.folded_nodes < 63)
  assert_true(o_chain.expr.kind is @ast.Binary(@ast.Add, _, _))

  // Depth > 128 AST returns safely without stack overflow
  let mut deep = @ast.Expr::new(0, @ast.Literal(@ast.Literal::Bool(true)), span)
  for i in 1..<=300 {
    deep = @ast.Expr::new(i, @ast.Unary(@ast.Not, deep), span)
  }
  let o_deep = @optimize.optimize(deep)
  assert_true(o_deep.stats.folded_nodes <= 128)

  // Distinct nodes sharing expr.id == 0 MUST NOT alias in memo
  let n1 = @ast.Expr::new(
    0,
    @ast.Binary(
      @ast.Add,
      @ast.Expr::new(0, @ast.Literal(@ast.Literal::Int(1L)), span),
      @ast.Expr::new(0, @ast.Literal(@ast.Literal::Int(2L)), span),
    ),
    span,
  )
  let n2 = @ast.Expr::new(
    0,
    @ast.Binary(
      @ast.Add,
      @ast.Expr::new(0, @ast.Literal(@ast.Literal::Int(3L)), span),
      @ast.Expr::new(0, @ast.Literal(@ast.Literal::Int(4L)), span),
    ),
    span,
  )
  let pair_list = @ast.Expr::new(0, @ast.List([n1, n2]), span)
  let o_pair = @optimize.optimize(pair_list)
  assert_eq(o_pair.expr.pretty(), "[3, 7]")
}
