///|
test "parser precedence, ternary associativity, Int64::MIN, lists, maps, and structs" {
  let e1 = @parser.parse("1 + 2 * 3 == 7 && !false || a ? b : c ? d : e").unwrap()
  assert_eq(
    e1.pretty(),
    "(((((1 + (2 * 3)) == 7) && !false) || a) ? b : (c ? d : e))",
  )

  let min_i64 = @parser.parse("-9223372036854775808").unwrap()
  assert_eq(min_i64.kind, @ast.Literal(@ast.Int(-9223372036854775808L)))
  assert_true(@parser.parse("9223372036854775808") is Err(_))

  let struct_e = @parser.parse(
    "pkg.Req{id: 1, tags: ['a', 'b',], meta: {'k': true,},}",
  ).unwrap()
  match struct_e.kind {
    @ast.Struct("pkg.Req", fields) => assert_eq(fields.length(), 3)
    _ => fail("expected Struct node")
  }
}

///|
test "parser expands all 6 standard CEL macros into canonical Select/Comprehension AST" {
  let h = @parser.parse("has(req.auth.user)").unwrap()
  assert_eq(h.pretty(), "has(req.auth.user)")
  match h.kind {
    @ast.Select(_, "user", true) => ()
    _ => fail("expected test_only Select for has()")
  }
  assert_true(@parser.parse("has(req)") is Err(_))

  for
    macro_src in [
      "[1, 2, 3].all(x, x > 0)", "[1, 2, 3].exists(x, x == 2)", "[1, 2, 3].exists_one(x, x == 2)",
      "[1, 2, 3].map(x, x * 2)", "[1, 2, 3].map(x, x > 1, x * 2)", "[1, 2, 3].filter(x, x > 1)",
    ] {
    let e = @parser.parse(macro_src).unwrap()
    match e.kind {
      @ast.Comprehension(_) => ()
      _ => fail("expected Comprehension expansion for \{macro_src}")
    }
  }
  // Depth guard prevents stack overflow on deeply nested parens
  let deep = "(".repeat(200) + "1" + ")".repeat(200)
  assert_true(@parser.parse(deep, max_depth=64) is Err(_))
}
