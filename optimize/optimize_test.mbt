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
