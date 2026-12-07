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

///|
test "parser enforces exact AST height against multi-level, paren-reset, and macro bombs (A01-001)" {
  // 1. Zero-paren multi-level precedence stacking
  let prec_stack = "x" +
    ".a".repeat(20) +
    " * 1".repeat(20) +
    " + 1".repeat(20) +
    " == 1".repeat(20)
  let prec_stack_full = "x" +
    ".a".repeat(120) +
    " * 1".repeat(120) +
    " + 1".repeat(120) +
    " == 1".repeat(120) +
    " && true".repeat(120) +
    " || false".repeat(120)

  // 2. Paren-reset binary chain bomb
  let mut paren_add = "1"
  for _ in 0..<10 {
    paren_add = "(" + paren_add + ")" + "+1".repeat(60)
  }

  // 3. Paren-reset select-struct bomb
  let mut paren_sel = "a"
  for _ in 0..<60 {
    paren_sel = "(" + paren_sel + ")" + ".b".repeat(60)
  }
  paren_sel = paren_sel + "{}"

  // 4. Macro height bombs (both flat chained and nested transform amplification)
  let chained_macro = "[1]" + ".map(x, x)".repeat(65)
  let nested_macro = "[1].map(x, ".repeat(25) + "x" + ")".repeat(25)

  // 5. Unary wrapping deep binary expression
  let unary_wrap = "!" + "(1" + " + 1".repeat(63) + ")"

  for
    bomb in [
      prec_stack, prec_stack_full, paren_add, paren_sel, chained_macro, nested_macro,
      unary_wrap,
    ] {
    match @parser.parse(bomb, max_depth=64) {
      Err(d) => assert_eq(d.code, "PARSE_DEPTH_EXCEEDED")
      Ok(_) => fail("expected PARSE_DEPTH_EXCEEDED under max_depth=64")
    }
  }

  // Legitimate chains and wide siblings must still pass under max_depth=64
  let add_50 = "1" + " + 1".repeat(49)
  let or_50 = "req.role == 'a'" + " || req.role == 'a'".repeat(49)
  let wide_300 = "[" + "x.a, ".repeat(300) + "x.a]"
  assert_true(@parser.parse(add_50, max_depth=64) is Ok(_))
  assert_true(@parser.parse(or_50, max_depth=64) is Ok(_))
  assert_true(@parser.parse(wide_300, max_depth=64) is Ok(_))
}

///|
test "parser uses unwriteable @result accumulator and supports user __result__ identifiers (A01-002)" {
  let comp1_sources = [
    "[1, 2].all(x, x > 0)", "[1, 2].exists(x, x > 0)", "[1, 2].exists_one(x, x > 0)",
    "[1, 2].existsOne(x, x > 0)", "[1, 2].map(x, x + 1)", "[1, 2].map(x, x > 0, x + 1)",
    "[1, 2].filter(x, x > 0)",
  ]
  for src in comp1_sources {
    let e = @parser.parse(src).unwrap()
    match e.kind {
      @ast.Comprehension(c) => assert_eq(c.accu_var, "@result")
      _ => fail("expected Comprehension for \{src}")
    }
  }

  let comp2_sources = [
    "[1, 2].all(i, v, v > 0)", "[1, 2].exists(i, v, v > 0)", "[1, 2].exists_one(i, v, v > 0)",
    "[1, 2].existsOne(i, v, v > 0)", "[1, 2].transformList(i, v, v + 1)", "{'a': 1}.transformMap(k, v, v + 1)",
  ]
  for src in comp2_sources {
    let e = @parser.parse(src).unwrap()
    match e.kind {
      @ast.Comprehension2(c) => assert_eq(c.accu_var, "@result")
      _ => fail("expected Comprehension2 for \{src}")
    }
  }

  let user_result_cases = [
    (
      "[1, 2].all(__result__, __result__ > 0)", "[1, 2].all(__result__, (__result__ > 0))",
    ),
    (
      "[1, 2].map(__result__, __result__ + 1)", "[1, 2].map(__result__, (__result__ + 1))",
    ),
    (
      "cel.bind(__result__, 10, [1, 2].map(x, x + __result__))", "cel.bind(__result__, 10, [1, 2].map(x, (x + __result__)))",
    ),
  ]
  for pair in user_result_cases {
    let parsed = @parser.parse(pair.0).unwrap()
    let pretty = parsed.pretty()
    assert_true(!pretty.contains("__comprehension"))
    assert_eq(pretty, pair.1)
    let reparsed = @parser.parse(pretty).unwrap()
    assert_eq(reparsed.pretty(), pair.1)
  }
}

///|
test "parser enforces strict CEP-348 struct type-name syntax (A01-003)" {
  let invalid_structs = [
    "pkg.`foo-bar`{a: 1}", "pkg.`foo`{a: 1}", "pkg.`foo`.Bar{a: 1}", "(pkg.Req){a: 1}",
    "(pkg).Req{a: 1}", "((a).b).c{a: 1}", "pkg.Req{a: 1}{b: 2}",
  ]
  for src in invalid_structs {
    match @parser.parse(src) {
      Err(_) => ()
      Ok(_) => fail("expected parse error for invalid struct literal \{src}")
    }
  }

  let valid_structs = [
    "pkg.Req{a: 1}", ".pkg.Req{a: 1}", "pkg.Req{`foo-bar`: 1}", "pkg.Req{a: 1}.a",
  ]
  for src in valid_structs {
    let parsed = @parser.parse(src).unwrap()
    let pretty = parsed.pretty()
    assert_eq(pretty, src)
    let reparsed = @parser.parse(pretty).unwrap()
    assert_eq(reparsed.pretty(), src)
  }
}

///|
test "parser validates macro binders against duplicates and leading-dot identifiers (A01-005)" {
  let duplicate_binders = [
    "[1, 2].all(x, x, x > 0)", "[1, 2].exists(x, x, x > 0)", "[1, 2].existsOne(x, x, x > 0)",
    "[1, 2].exists_one(x, x, x > 0)", "[1, 2].transformList(x, x, x + 1)", "{'a': 1}.transformMap(x, x, x + 1)",
  ]
  for src in duplicate_binders {
    match @parser.parse(src) {
      Err(d) => assert_eq(d.code, "MACRO_INVALID_ARGS")
      Ok(_) =>
        fail("expected MACRO_INVALID_ARGS for duplicate binder in \{src}")
    }
  }

  let leading_dot_binders = [
    "[1, 2].all(.x, .x > 0)", "[1, 2].all(i, .v, i >= 0)", "[1, 2].exists(.x, true)",
    "[1, 2].exists(i, .v, true)", "[1, 2].exists_one(.x, true)", "[1, 2].existsOne(i, .v, true)",
    "[1, 2].map(.x, 1)", "[1, 2].filter(.x, true)", "[1, 2].transformList(.i, v, v)",
    "[1, 2].transformList(i, .v, v)", "{'a': 1}.transformMap(.k, v, k)", "{'a': 1}.transformMap(k, .v, k)",
    "cel.bind(.x, 1, .x + 1)",
  ]
  for src in leading_dot_binders {
    match @parser.parse(src) {
      Err(d) => assert_eq(d.code, "MACRO_INVALID_ARGS")
      Ok(_) =>
        fail("expected MACRO_INVALID_ARGS for leading-dot binder in \{src}")
    }
  }

  // Leading-dot identifiers remain valid inside macro predicates
  let ok_pred = @parser.parse("['compre'].exists(y, .y == 'y')").unwrap()
  assert_eq(ok_pred.pretty(), "[\"compre\"].exists(y, (.y == \"y\"))")
}
