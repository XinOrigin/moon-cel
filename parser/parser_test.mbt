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

///|
test "parser guards unary recursion and binary/postfix chains against depth bombs" {
  let bombs = [
    "!".repeat(2000) + "true",
    "-".repeat(5000) + "1",
    "1" + " + 1".repeat(300),
    "a" + " || a".repeat(300),
    "a" + " && a".repeat(300),
    "1" + " == 1".repeat(300),
    "1" + " * 1".repeat(300),
    "x" + ".a".repeat(300),
    "x" + "[0]".repeat(300),
    "x" + ".f()".repeat(300),
    "-9223372036854775808" + ".a".repeat(300),
  ]
  for src in bombs {
    match @parser.parse(src) {
      Err(d) => assert_eq(d.code, "PARSE_DEPTH_EXCEEDED")
      Ok(_) => fail("expected PARSE_DEPTH_EXCEEDED")
    }
  }
  // Wide non-nested sibling expressions must not accumulate chain depth
  let wide_list = "[" + "x.a, ".repeat(300) + "x.a]"
  assert_true(@parser.parse(wide_list) is Ok(_))
}

///|
test "parser supports postfix member/index/call on Int64::MIN and preserves unary precedence" {
  let min_sel = @parser.parse("-9223372036854775808.foo").unwrap()
  match min_sel.kind {
    @ast.Select(target, "foo", false) =>
      assert_eq(target.kind, @ast.Literal(@ast.Int(-9223372036854775808L)))
    _ => fail("expected Select on Int64::MIN")
  }
  assert_eq(min_sel.pretty(), "(-9223372036854775808).foo")

  let min_idx = @parser.parse("-9223372036854775808[0]").unwrap()
  match min_idx.kind {
    @ast.Index(target, idx) => {
      assert_eq(target.kind, @ast.Literal(@ast.Int(-9223372036854775808L)))
      assert_eq(idx.kind, @ast.Literal(@ast.Int(0L)))
    }
    _ => fail("expected Index on Int64::MIN")
  }
  assert_eq(min_idx.pretty(), "(-9223372036854775808)[0]")

  let min_call = @parser.parse("-9223372036854775808.toString()").unwrap()
  match min_call.kind {
    @ast.Call(Some(target), "toString", args) => {
      assert_eq(target.kind, @ast.Literal(@ast.Int(-9223372036854775808L)))
      assert_eq(args.length(), 0)
    }
    _ => fail("expected Call on Int64::MIN")
  }
  assert_eq(min_call.pretty(), "(-9223372036854775808).toString()")

  let min_hex_idx = @parser.parse("-0x8000000000000000[0]").unwrap()
  assert_eq(min_hex_idx.pretty(), "(-9223372036854775808)[0]")

  assert_eq(@parser.parse("(-x)[0]").unwrap().pretty(), "(-x)[0]")
  assert_eq(@parser.parse("-x[0]").unwrap().pretty(), "-x[0]")
}
