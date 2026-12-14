///|
fn eval_v02(src : String) -> @runtime.Value {
  let prog = @moon_cel.compile(src).unwrap()
  prog.eval(@moon_cel.activation()).unwrap().value
}

///|
test "v0.2.0: string.format() full spec (banker rounding, scientific, radix, lists, maps, errors)" {
  assert_eq(
    eval_v02("\"no substitution\".format([])"),
    @moon_cel.val_string("no substitution"),
  )
  assert_eq(
    eval_v02("\"%%escaped %s%%\".format([\"percent\"])"),
    @moon_cel.val_string("%escaped percent%"),
  )
  // IEEE round-half-to-even (banker's rounding) per cel-spec v0.26.0
  assert_eq(
    eval_v02("\"%.3f\".format([1.2345])"),
    @moon_cel.val_string("1.234"),
  )
  assert_eq(eval_v02("\"%.0f\".format([1.5])"), @moon_cel.val_string("2"))
  assert_eq(eval_v02("\"%.0f\".format([2.5])"), @moon_cel.val_string("2"))
  assert_eq(
    eval_v02("\"%.3f\".format([-123.4999])"),
    @moon_cel.val_string("-123.500"),
  )
  assert_eq(
    eval_v02("\"%.6e\".format([1052.032911275])"),
    @moon_cel.val_string("1.052033e+03"),
  )
  assert_eq(
    eval_v02("\"%e\".format([2.71828])"),
    @moon_cel.val_string("2.718280e+00"),
  )
  assert_eq(
    eval_v02(
      "\"%f %e %d\".format([double(\"NaN\"), double(\"Infinity\"), double(\"-Infinity\")])",
    ),
    @moon_cel.val_string("NaN Infinity -Infinity"),
  )
  assert_eq(
    eval_v02("\"%b %o %x %X\".format([5, 11, 30, 30])"),
    @moon_cel.val_string("101 13 1e 1E"),
  )
  assert_eq(
    eval_v02("\"%x %X\".format([\"Hi\", b\"Hi\"])"),
    @moon_cel.val_string("4869 4869"),
  )
  assert_eq(
    eval_v02("\"%s\".format([[\"abc\", 3.14, null, [9, 8]]])"),
    @moon_cel.val_string("[abc, 3.14, null, [9, 8]]"),
  )
  assert_eq(
    eval_v02(
      "\"%s\".format([{1: \"v1\", uint(2): \"v2\", true: double(\"NaN\")}])",
    ),
    @moon_cel.val_string("{1: v1, 2: v2, true: NaN}"),
  )
  // Format errors: invalid clause, OOB arg, wrong type, non-WKT object
  for
    bad in [
      "\"%a\".format([1])", "\"%d %d\".format([1])", "\"%b\".format([\"abc\"])",
      "\"%s\".format([pkg.CustomObj{}])",
    ] {
    let p = @moon_cel.compile(bad).unwrap()
    assert_true(p.eval(@moon_cel.activation()) is Err(_))
  }
}

///|
test "v0.2.0: complete optionals (optMap, optFlatMap, chaining, optional entries, optional_type)" {
  assert_eq(
    eval_v02("optional.of(42).optMap(y, y + 1).value()"),
    @moon_cel.val_int(43L),
  )
  assert_eq(
    eval_v02("optional.none().optMap(y, y + 1).hasValue()"),
    @moon_cel.val_bool(false),
  )
  assert_eq(
    eval_v02(
      "{'key': {'subkey': 'subvalue'}}.?key.optFlatMap(k, k.?subkey).value()",
    ),
    @moon_cel.val_string("subvalue"),
  )
  assert_eq(
    eval_v02(
      "optional.of({'c': {'index': 'goodbye'}}).c.index.orValue('fallback')",
    ),
    @moon_cel.val_string("goodbye"),
  )
  assert_eq(
    eval_v02(
      "optional.of({'c': {}}).c.missing.or(optional.of(['list-value'])[0]).orValue('fallback')",
    ),
    @moon_cel.val_string("list-value"),
  )
  assert_eq(
    eval_v02("has({'x': {'y': 'z'}}.?x.y) && !has({}.?x.y)"),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "type(optional.none()) == optional_type && type(optional.of(1)) == optional_type",
    ),
    @moon_cel.val_bool(true),
  )
  // Optional list & map entries
  assert_eq(
    eval_v02("[?{}.?c, ?optional.of(42), ?optional.none()] == [42]"),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "{?'a': optional.none(), ?'b': optional.of(7), 'c': 9} == {'b': 7, 'c': 9}",
    ),
    @moon_cel.val_bool(true),
  )
  // Numeric double lookup on optional map index
  assert_eq(
    eval_v02("{1u: 1.0, 2: 2.0, 3u: 3.0}[?3.0].value() == 3.0"),
    @moon_cel.val_bool(true),
  )
  // Negative check: selecting field on Optional(Some(null)) must error
  let bad_sel = @moon_cel.compile("{'k': dyn(null)}.?k.invalid.hasValue()").unwrap()
  assert_true(bad_sel.eval(@moon_cel.activation()) is Err(_))
}

///|
test "v0.2.0: sets_ext, lists_ext, and macros2 (2-variable comprehensions)" {
  // sets_ext
  assert_eq(
    eval_v02(
      "sets.contains([1, 2.0, 3u], [1.0, 2u, 3]) && !sets.contains([double('NaN')], [double('NaN')])",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "sets.equivalent([1, 1, 2], [2u, 2.0, 1]) && sets.intersects([1, 2], [2.0, 9])",
    ),
    @moon_cel.val_bool(true),
  )
  // lists_ext
  assert_eq(
    eval_v02(
      "lists.range(4) == [0, 1, 2, 3] && [1, 2, 3, 4].slice(1, 3) == [2, 3]",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "[1, [2, [3, [4]]]].flatten(2) == [1, 2, 3, [4]] && [1, 2, 2, 3].distinct() == [1, 2, 3]",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "[3, 1, 2].reverse() == [2, 1, 3] && [3, 1, 2].sort() == [1, 2, 3]",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02("[-3, 1, -5, -2, 4].sortBy(e, -(e * e)) == [-5, 4, -3, -2, 1]"),
    @moon_cel.val_bool(true),
  )
  assert_true(
    @moon_cel.compile("[1, 'b'].sort()").unwrap().eval(@moon_cel.activation())
    is Err(_),
  )
  assert_true(
    @moon_cel.compile("lists.range(1000001)")
    .unwrap()
    .eval(@moon_cel.activation())
    is Err(_),
  )
  // macros2
  assert_eq(
    eval_v02(
      "[1, 2, 3].all(i, v, v == i + 1) && [1, 2, 3].exists(i, v, i == 1 && v == 2)",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "{6: 'six', 7: 'seven', 8: 'eight'}.existsOne(k, v, k % 5 == 2 && v == 'seven')",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02("[2, 4, 6].transformList(i, v, i != 1, v / 2 + i) == [1, 5]"),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "{'a': 'x', 'b': 'y'}.transformMap(k, v, k != 'b', k + ':' + v) == {'a': 'a:x'}",
    ),
    @moon_cel.val_bool(true),
  )
}

///|
test "v0.2.0: WKT wrappers, backtick selectors, qualified idents, IANA DST, trim, round, base64" {
  // Well-known wrapper constructors & strict Timestamp/Duration bounds
  assert_eq(
    eval_v02(
      "google.protobuf.BoolValue{value: true} == true && google.protobuf.Int64Value{} == 0 && google.protobuf.Int64Value{} != null",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "dyn(google.protobuf.Value{}) == null && google.protobuf.Timestamp == type(timestamp('2026-01-01T00:00:00Z'))",
    ),
    @moon_cel.val_bool(true),
  )
  assert_true(
    @moon_cel.compile("google.protobuf.Duration{seconds: 1, nanos: -1}")
    .unwrap()
    .eval(@moon_cel.activation())
    is Err(_),
  )
  assert_true(
    @moon_cel.compile("google.protobuf.Timestamp{seconds: -1, nanos: -1}")
    .unwrap()
    .eval(@moon_cel.activation())
    is Err(_),
  )
  // Backtick-escaped selectors (CEP-348)
  assert_eq(
    eval_v02(
      "{'/api/v1': true, 'content-type': 'json'}.`/api/v1` && has({'foo.txt': 1}.`foo.txt`)",
    ),
    @moon_cel.val_bool(true),
  )
  // Longest-prefix qualified identifier resolution
  let qenv = @moon_cel.type_env()
    .with_var("a.b.c", @ast.CelType::String)
    .with_var(
      "a.b",
      @ast.CelType::Map(@ast.CelType::String, @ast.CelType::String),
    )
  let qact = @moon_cel.activation()
    .with_var("a.b.c", @moon_cel.val_string("longest"))
    .with_var(
      "a.b",
      @runtime.Value::Map([
        (@runtime.MapKey::String("c"), @moon_cel.val_string("shorter")),
      ]),
    )
  let qprog = @moon_cel.compile("a.b.c", env=qenv).unwrap()
  assert_eq(qprog.eval(qact).unwrap().value, @moon_cel.val_string("longest"))
  // IANA DST timezones & unsigned fixed offset
  assert_eq(
    eval_v02(
      "timestamp('2009-02-13T23:31:30Z').getDate('Australia/Sydney') == 14 && timestamp('2009-07-13T13:30:00Z').getHours('Australia/Sydney') == 23",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "timestamp('2009-02-13T23:31:30Z').getDayOfMonth('US/Central') == 12 && timestamp('2009-07-13T23:31:30Z').getHours('US/Central') == 18",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "timestamp('2009-02-13T23:31:30Z').getMinutes('Asia/Kathmandu') == 16 && timestamp('2009-02-13T23:31:30Z').getHours('02:00') == 1",
    ),
    @moon_cel.val_bool(true),
  )
  // Unicode trim, half-away-from-zero round, unpadded base64, double indexing, -0.0 in map
  assert_eq(
    eval_v02("'\\u0085\\u00a0\\u2000text\\u3000\\f\\v'.trim() == 'text'"),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "math.round(-1.5) == -2.0 && math.round(1.5) == 2.0 && string(base64.decode('aGVsbG8')) == 'hello'",
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_v02(
      "[7, 8, 9][dyn(0.0)] == 7 && dyn(-0.0) in {0: 'a'} && 3.0 in {3u: 'ok'}",
    ),
    @moon_cel.val_bool(true),
  )
  assert_true(@moon_cel.compile("[7, 8, 9][0.0]") is Err(_))
  // int(-2^63 as double) out of range per cel-spec
  assert_true(
    @moon_cel.compile("int(-9223372036854775808.0)")
    .unwrap()
    .eval(@moon_cel.activation())
    is Err(_),
  )
}

///|
test "v0.2.0: namespace variable shadowing hygiene" {
  let env = @moon_cel.type_env()
    .with_var("math", @ast.CelType::List(@ast.CelType::Int))
    .with_var("optional", @ast.CelType::String)
    .with_var(
      "sets",
      @ast.CelType::Map(@ast.CelType::String, @ast.CelType::Int),
    )
  let act = @moon_cel.activation()
    .with_var(
      "math",
      @moon_cel.val_list([@moon_cel.val_int(10L), @moon_cel.val_int(20L)]),
    )
    .with_var("optional", @moon_cel.val_string("hello-shadow"))
    .with_var(
      "sets",
      @runtime.Value::Map([
        (@runtime.MapKey::String("count"), @moon_cel.val_int(3L)),
      ]),
    )
  let prog = @moon_cel.compile(
    "math.size() == 2 && optional.startsWith('hello') && sets.count == 3",
    env~,
  ).unwrap()
  assert_eq(prog.eval(act).unwrap().value, @moon_cel.val_bool(true))
}

///|
test "v0.2.0: partial-eval element-level container unknowns & macro residual round-trip equivalence" {
  let partial_act = @moon_cel.activation()
    .with_var("x", @moon_cel.val_int(5L))
    .with_unknown("u")
  let full_act = @moon_cel.activation()
    .with_var("x", @moon_cel.val_int(5L))
    .with_var("u", @moon_cel.val_int(7L))
  let env = @moon_cel.type_env()
    .with_var("x", @ast.CelType::Int)
    .with_var("u", @ast.CelType::Int)

  // Element-level unknown inside list/map does NOT poison unrelated concrete siblings
  assert_eq(
    @moon_cel.compile("[0, u].all(e, e > 0)", env~)
    .unwrap()
    .eval_partial(partial_act)
    .unwrap().value,
    @moon_cel.val_bool(false),
  )
  assert_eq(
    @moon_cel.compile("[1, u].exists(e, e == 1)", env~)
    .unwrap()
    .eval_partial(partial_act)
    .unwrap().value,
    @moon_cel.val_bool(true),
  )
  assert_eq(
    @moon_cel.compile("[10, u][0]", env~)
    .unwrap()
    .eval_partial(partial_act)
    .unwrap().value,
    @moon_cel.val_int(10L),
  )
  assert_eq(
    @moon_cel.compile("size([10, u])", env~)
    .unwrap()
    .eval_partial(partial_act)
    .unwrap().value,
    @moon_cel.val_int(2L),
  )
  assert_eq(
    @moon_cel.compile("{'a': 42, 'b': u}.a", env~)
    .unwrap()
    .eval_partial(partial_act)
    .unwrap().value,
    @moon_cel.val_int(42L),
  )

  // Round-trip invariant: every macro residual MUST pretty-print as valid CEL (no __comprehension__)
  // and re-compile + evaluate to the exact same value on full context!
  let macro_cases = [
    "([1, 2] + [3]).all(e, e < u)", "([1, 2] + [3]).exists(e, e == u)", "[1, 2, 7].exists_one(e, e == u)",
    "[1, 2].map(e, e + u)", "[1, 2, 10].filter(e, e < u)", "cel.bind(n, x + 2, [1, 2].all(e, e < n + u))",
    "([1, 2] + [3]).all(i, v, i + v < u)", "[1, 2].transformList(i, v, i + v + u)",
    "{'k': 1}.transformMap(k, v, v + u)", "optional.of(u).optMap(v, v + x).orValue(0)",
    "[x + 1, u]",
  ]
  for src in macro_cases {
    let orig = @moon_cel.compile(src, env~).unwrap()
    let rep = orig.eval_partial(partial_act).unwrap()
    assert_true(rep.value is @runtime.Value::Unknown(_))
    let res_ast = rep.residual.unwrap()
    let res_src = res_ast.pretty()
    assert_true(!res_src.contains("__comprehension__"))
    let recompiled = @moon_cel.compile(res_src, env~).unwrap()
    let expected = orig.eval(full_act).unwrap().value
    let actual = recompiled.eval(full_act).unwrap().value
    assert_eq(actual, expected)
  }
}

///|
test "v0.2.0: red-team cost metering on sets, lists, sort, format & cel.bind DAG bombs" {
  let tight : @runtime.EvalLimits = { max_cost: 1000L, max_depth: 64, }
  let empty = @moon_cel.activation()
  let quadratic_bombs = [
    "sets.contains(lists.range(200), lists.range(200))", "sets.equivalent(lists.range(200), lists.range(200))",
    "sets.intersects(lists.range(200), lists.range(200).map(x, x + 500))", "lists.range(200).distinct()",
    "lists.range(200).sort()", "lists.range(200).sortBy(x, -x)",
  ]
  for expr in quadratic_bombs {
    let prog = @moon_cel.compile(expr).unwrap()
    let res = prog.eval(empty, limits=tight)
    assert_true(res is Err(@runtime.CostLimitExceeded(_)))
  }
  // 25-level cel.bind DAG amplification bomb (2^25 = 33,554,432 logical leaves!)
  // Must fail cleanly with CostLimitExceeded in <1ms across flatten(), format(), and ==!
  let dag_prefix = "cel.bind(a, [1, 2], cel.bind(b, [a, a], cel.bind(c, [b, b], cel.bind(d, [c, c], cel.bind(e, [d, d], cel.bind(f, [e, e], cel.bind(g, [f, f], cel.bind(h, [g, g], cel.bind(i, [h, h], cel.bind(j, [i, i], cel.bind(k, [j, j], cel.bind(l, [k, k], cel.bind(m, [l, l], cel.bind(n, [m, m], cel.bind(o, [n, n], cel.bind(p, [o, o], cel.bind(q, [p, p], cel.bind(r, [q, q], cel.bind(s, [r, r], cel.bind(t, [s, s], "
  let dag_suffix = "))))))))))))))))))))"
  let dag_bombs = [
    dag_prefix + "t.flatten(25)" + dag_suffix,
    dag_prefix + "'%s'.format([t])" + dag_suffix,
    dag_prefix + "t == t" + dag_suffix,
  ]
  let dag_limits : @runtime.EvalLimits = { max_cost: 5000L, max_depth: 64, }
  for expr in dag_bombs {
    let prog = @moon_cel.compile(expr).unwrap()
    let res = prog.eval(empty, limits=dag_limits)
    assert_true(res is Err(@runtime.CostLimitExceeded(_)))
    // Also verify partial evaluation cannot hang in container unknown traversal!
    let p_act = @moon_cel.activation().with_unknown("u")
    let p_res = prog.eval_partial(p_act, limits=dag_limits)
    assert_true(p_res is Err(@runtime.CostLimitExceeded(_)))
  }
}

///|
test "v0.2.1: C1-C2 frontend & pretty-printer P0 fixes (escapes, depth bombs, (-x)[0], constant-false comprehensions)" {
  // C1: invalid Unicode escapes (\U80000000, surrogates, >0x10FFFF) rejected without panic
  for
    bad_esc in [
      "\"\\U80000000\"", "\"\\UFFFFFFFF\"", "\"\\U00110000\"", "\"\\U0000D800\"",
      "\"\\uDFFF\"",
    ] {
    match @moon_cel.compile(bad_esc) {
      Err(@moon_cel.ParseError(d)) => assert_eq(d.code, "LEX_INVALID_ESCAPE")
      _ => fail("expected LEX_INVALID_ESCAPE for \{bad_esc}")
    }
  }
  assert_eq(
    @moon_cel.val_as_string(@moon_cel.eval_expr("\"\\U0001F600\"").unwrap()),
    Some("😀"),
  )

  // C1: unary & binary/postfix chain depth bombs rejected with PARSE_DEPTH_EXCEEDED
  let depth_bombs = [
    "!".repeat(2000) + "true",
    "-".repeat(5000) + "1",
    "1" + " + 1".repeat(300),
    "x" + ".a".repeat(300),
    "x" + "[0]".repeat(300),
    "-9223372036854775808" + ".a".repeat(300),
  ]
  for bomb in depth_bombs {
    match @moon_cel.compile(bomb) {
      Err(@moon_cel.ParseError(d)) => assert_eq(d.code, "PARSE_DEPTH_EXCEEDED")
      _ => fail("expected PARSE_DEPTH_EXCEEDED")
    }
  }

  // C2: (-x)[0], (-x).a, -x[0], -(-9223372036854775808) pretty round-trip preserves precedence
  for expr in ["(-x)[0]", "(-x).a", "-x[0]", "-(-9223372036854775808)"] {
    let prog = @moon_cel.compile(expr).unwrap()
    let pretty = prog.pretty_optimized()
    assert_eq(pretty, expr)
    let reparsed = @moon_cel.compile(pretty).unwrap()
    assert_eq(reparsed.pretty_optimized(), expr)
  }
  // C2: (-9223372036854775808)[0] preserves precedence in parse/optimize/pretty round-trip,
  // while static type-checking properly rejects indexing into int.
  let min_idx_expr = "(-9223372036854775808)[0]"
  let min_idx_ast = @moon_cel.parse(min_idx_expr).unwrap()
  let min_idx_pretty = @moon_cel.optimize_ast(min_idx_ast).expr.pretty()
  assert_eq(min_idx_pretty, min_idx_expr)
  let min_idx_reparsed = @moon_cel.parse(min_idx_pretty).unwrap()
  assert_eq(
    @moon_cel.optimize_ast(min_idx_reparsed).expr.pretty(),
    min_idx_expr,
  )
  match @moon_cel.compile(min_idx_expr) {
    Err(@moon_cel.TypeErrors(ds)) => {
      assert_true(ds.length() > 0)
      assert_eq(ds[0].code, "TYPE_INVALID_INDEX")
    }
    _ => fail("expected TYPE_INVALID_INDEX for \{min_idx_expr}")
  }

  // C2: constant-false filter & transformList pretty-print & partial-eval round-trip without __comprehension__
  let f_prog = @moon_cel.compile("xs.filter(x, 1 > 2)").unwrap()
  let f_pretty = f_prog.pretty_optimized()
  assert_eq(f_pretty, "xs.filter(x, false)")
  assert_true(!f_pretty.contains("__comprehension"))
  let f_partial = f_prog
    .eval_partial(@moon_cel.activation().with_unknown("xs"))
    .unwrap()
  let f_res = f_partial.residual.unwrap().pretty()
  assert_true(!f_res.contains("__comprehension"))
  assert_eq(
    @moon_cel.compile(f_res).unwrap().eval_json("{\"xs\": [1, 2, 3]}").unwrap().value,
    @moon_cel.val_list([]),
  )

  let tl_prog = @moon_cel.compile("xs.transformList(i, v, 1 > 2, i + v)").unwrap()
  let tl_pretty = tl_prog.pretty_optimized()
  assert_eq(tl_pretty, "xs.transformList(i, v, false, v)")
  assert_true(!tl_pretty.contains("__comprehension"))
  let tl_partial = tl_prog
    .eval_partial(@moon_cel.activation().with_unknown("xs"))
    .unwrap()
  let tl_res = tl_partial.residual.unwrap().pretty()
  assert_true(!tl_res.contains("__comprehension"))
  assert_eq(
    @moon_cel.compile(tl_res).unwrap().eval_json("{\"xs\": [1, 2, 3]}").unwrap().value,
    @moon_cel.val_list([]),
  )
}

///|
test "v0.2.1: C3-C5 checker, partial-eval soundness, format, math, chrono, and regex P0 fixes" {
  // C3: JSON payload keys named after extension namespaces (lists, strings, math)
  let ns_prog = @moon_cel.compile(
    "lists.size() == 3 && lists[1] == 20 && strings.contains('cel') && math + 1 == 42",
  ).unwrap()
  assert_eq(
    ns_prog
    .eval_json(
      "{\"lists\": [10, 20, 30], \"strings\": \"moon-cel\", \"math\": 41}",
    )
    .unwrap().value,
    @moon_cel.val_bool(true),
  )
  // Unshadowed extension calls continue working in default mode
  assert_eq(
    @moon_cel.eval_expr(
      "lists.range(3).size() == 3 && strings.quote('hi') == '\"hi\"' && math.greatest(1, 5) == 5",
    ).unwrap(),
    @moon_cel.val_bool(true),
  )

  // C4: cel.bind partial-eval retains binding when var still referenced, strips when dead
  let u_act = @moon_cel.activation().with_unknown("u")
  let bind_prog = @moon_cel.compile(
    "cel.bind(ts, timestamp('2026-01-01T00:00:00Z'), ts + duration(u))",
  ).unwrap()
  let bind_rep = bind_prog.eval_partial(u_act).unwrap()
  assert_eq(@moon_cel.val_as_unknown(bind_rep.value), Some(["u"]))
  let bind_res_src = bind_rep.residual.unwrap().pretty()
  let bind_full = @moon_cel.activation().with_var(
    "u",
    @moon_cel.val_string("1h"),
  )
  assert_eq(
    @moon_cel.compile(bind_res_src).unwrap().eval(bind_full).unwrap().value,
    @moon_cel.val_timestamp(
      @moon_cel.parse_timestamp("2026-01-01T01:00:00Z").unwrap(),
    ),
  )
  let dead_bind = @moon_cel.compile("cel.bind(x, 1 + 2, x == 3 && u)")
    .unwrap()
    .eval_partial(u_act)
    .unwrap()
  assert_eq(dead_bind.residual.unwrap().pretty(), "(true && u)")

  // C4: comprehension/cel.bind loop variable not hijacked by activation unknown("x.y")
  let hijack_act = @moon_cel.activation().with_unknown("x.y")
  assert_eq(
    @moon_cel.compile(
      "[{'y': 10}].all(x, x.y == 10 && has(x.y) && x.?y.orValue(0) == 10)",
    )
    .unwrap()
    .eval_partial(hijack_act)
    .unwrap().value,
    @moon_cel.val_bool(true),
  )
  assert_eq(
    @moon_cel.compile("cel.bind(x, {'y': 10}, x.y == 10 && has(x.y))")
    .unwrap()
    .eval_partial(hijack_act)
    .unwrap().value,
    @moon_cel.val_bool(true),
  )
  assert_eq(
    @moon_cel.compile("has(x.y)").unwrap().eval_partial(hijack_act).unwrap().value,
    @runtime.Value::Unknown(["x.y"]),
  )

  // C4: [1, u] in [[1, 2]] returns Unknown(["u"]), not false
  assert_eq(
    @moon_cel.compile("[1, u] in [[1, 2]]")
    .unwrap()
    .eval_partial(u_act)
    .unwrap().value,
    @runtime.Value::Unknown(["u"]),
  )
  assert_eq(
    @moon_cel.compile("1 in [u, 1]").unwrap().eval_partial(u_act).unwrap().value,
    @moon_cel.val_bool(true),
  )

  // C5: u ? dag : dag hits CostLimitExceeded cleanly in partial evaluation
  let dag_prefix = "cel.bind(a, [1, 2], cel.bind(b, [a, a], cel.bind(c, [b, b], cel.bind(d, [c, c], cel.bind(e, [d, d], cel.bind(f, [e, e], cel.bind(g, [f, f], cel.bind(h, [g, g], cel.bind(i, [h, h], cel.bind(j, [i, i], cel.bind(k, [j, j], cel.bind(l, [k, k], cel.bind(m, [l, l], cel.bind(n, [m, m], cel.bind(o, [n, n], cel.bind(p, [o, o], cel.bind(q, [p, p], cel.bind(r, [q, q], cel.bind(s, [r, r], cel.bind(t, [s, s], "
  let dag_suffix = "))))))))))))))))))))"
  let dag_prog = @moon_cel.compile(dag_prefix + "u ? t : t" + dag_suffix).unwrap()
  assert_true(
    dag_prog.eval_partial(u_act, limits=@moon_cel.eval_limits(5000L, 64))
    is Err(@runtime.CostLimitExceeded(_)),
  )

  // C5: "%f".format([1e20]) & math.abs(-0.0)
  assert_eq(
    eval_v02("\"%f\".format([1e20])"),
    @moon_cel.val_string("100000000000000000000.000000"),
  )
  assert_eq(eval_v02("1.0 / math.abs(-0.0) > 0.0"), @moon_cel.val_bool(true))
  assert_eq(
    eval_v02("\"%.1f\".format([math.abs(-0.0)])"),
    @moon_cel.val_string("0.0"),
  )

  // C5: Asia/Almaty fixed UTC+5 year-round
  assert_eq(
    eval_v02(
      "timestamp('2025-01-15T00:00:00Z').getHours('Asia/Almaty') == 5 && timestamp('2025-07-01T00:00:00Z').getHours('Asia/Almaty') == 5",
    ),
    @moon_cel.val_bool(true),
  )

  // C5: regex \p{L} works per RE2; unsupported property \p{Invalid_Prop} rejected at compile time, runtime, and direct regex_is_match
  assert_eq(@moon_cel.regex_is_match("\\p{L}", "é"), Ok(true))
  assert_eq(eval_v02("'é'.matches('^\\\\p{L}$')"), @moon_cel.val_bool(true))
  assert_true(@moon_cel.regex_is_match("\\p{Invalid_Prop}", "a") is Err(_))
  assert_true(
    @moon_cel.compile("'a'.matches('\\\\p{Invalid_Prop}')")
    is Err(@moon_cel.TypeErrors(_)),
  )
  assert_true(
    @moon_cel.compile("s.matches(p)")
    .unwrap()
    .eval_json("{\"s\": \"a\", \"p\": \"\\\\p{Invalid_Prop}\"}")
    is Err(_),
  )
}

///|
test "v0.2.1: true single-import root API (val_map, key_*, chrono, object, t_null/t_type, val_as_*)" {
  let ts : @moon_cel.Timestamp = @moon_cel.parse_timestamp(
    "2026-12-07T08:00:00Z",
  ).unwrap()
  let dur : @moon_cel.Duration = @moon_cel.parse_duration("1h30m").unwrap()
  let bad_dur : Result[@moon_cel.Duration, @moon_cel.ChronoError] = @moon_cel.parse_duration(
    "not-a-duration",
  )
  assert_true(bad_dur is Err(_))

  let schema : @moon_cel.ObjectSchema = {
    name: "AuditEvent",
    fields: Map([
      ("ts", @moon_cel.t_timestamp()),
      ("dur", @moon_cel.t_duration()),
      ("tag", @moon_cel.t_string()),
    ]),
  }
  assert_eq(schema.name, "AuditEvent")

  let env = @moon_cel.type_env()
    .with_schema("AuditEvent", [
      ("ts", @moon_cel.t_timestamp()),
      ("dur", @moon_cel.t_duration()),
      ("tag", @moon_cel.t_string()),
    ])
    .with_var("ev", @moon_cel.t_object("AuditEvent"))
    .with_var("bag", @moon_cel.t_map(@moon_cel.t_dyn(), @moon_cel.t_dyn()))
    .with_var("nil", @moon_cel.t_null())

  let bag = @moon_cel.val_map([
    (@moon_cel.key_string("k"), @moon_cel.val_int(7L)),
    (@moon_cel.key_int(1L), @moon_cel.val_uint(9UL)),
    (@moon_cel.key_uint(2UL), @moon_cel.val_double(2.5)),
    (@moon_cel.key_bool(true), @moon_cel.val_string("yes")),
  ])
  let ev = @moon_cel.val_object("AuditEvent", [
    ("ts", @moon_cel.val_timestamp(ts)),
    ("dur", @moon_cel.val_duration(dur)),
    ("tag", @moon_cel.val_string("deploy")),
  ])
  let act = @moon_cel.activation()
    .with_var("bag", bag)
    .with_var("ev", ev)
    .with_var("nil", @moon_cel.val_null())

  let p_bool = @moon_cel.compile(
    "nil == null && (ev.ts + ev.dur).getHours() == 9 && (ev.ts + ev.dur).getMinutes() == 30 && bag['k'] == 7 && bag[1] == 9u && bag[2u] == 2.5 && bag[true] == 'yes' && type(ev.tag) == string",
    env~,
  ).unwrap()
  assert_eq(@moon_cel.val_as_bool(p_bool.eval(act).unwrap().value), Some(true))
  assert_eq(
    @moon_cel.compile("nil", env~).unwrap().result_type(),
    @moon_cel.t_null(),
  )
  assert_eq(
    @moon_cel.compile("type(ev.tag)", env~).unwrap().result_type(),
    @moon_cel.t_type(),
  )

  assert_eq(
    @moon_cel.val_as_int(
      @moon_cel.compile("bag['k']", env~).unwrap().eval(act).unwrap().value,
    ),
    Some(7L),
  )
  assert_eq(
    @moon_cel.val_as_uint(
      @moon_cel.compile("bag[1]", env~).unwrap().eval(act).unwrap().value,
    ),
    Some(9UL),
  )
  assert_eq(
    @moon_cel.val_as_double(
      @moon_cel.compile("bag[2u]", env~).unwrap().eval(act).unwrap().value,
    ),
    Some(2.5),
  )
  assert_eq(
    @moon_cel.val_as_string(
      @moon_cel.compile("ev.tag", env~).unwrap().eval(act).unwrap().value,
    ),
    Some("deploy"),
  )
  match
    @moon_cel.val_as_list(
      @moon_cel.compile("[1, 2]", env~).unwrap().eval(act).unwrap().value,
    ) {
    Some(xs) => {
      assert_eq(xs.length(), 2)
      assert_eq(@moon_cel.val_as_int(xs[0]), Some(1L))
    }
    None => fail("expected list value")
  }
  assert_eq(
    @moon_cel.val_as_unknown(
      @moon_cel.compile("u && true")
      .unwrap()
      .eval_partial(@moon_cel.activation().with_unknown("u"))
      .unwrap().value,
    ),
    Some(["u"]),
  )
}

///|
test "v0.2.1: A06-05 pub using OptimizedExpr/RegexError and complete val_is_null/val_as_* extractors" {
  // Single-import type annotations for newly exported OptimizedExpr and RegexError
  let parsed = @moon_cel.parse("1 + 2").unwrap()
  let opt : @moon_cel.OptimizedExpr = @moon_cel.optimize_ast(parsed)
  assert_eq(opt.stats.folded_nodes, 1)
  assert_eq(opt.expr.pretty(), "3")

  let rx_err : Result[Bool, @moon_cel.RegexError] = @moon_cel.regex_is_match(
    "[unclosed", "a",
  )
  assert_true(rx_err is Err(_))

  // val_is_null
  assert_true(@moon_cel.val_is_null(@moon_cel.val_null()))
  assert_false(@moon_cel.val_is_null(@moon_cel.val_int(0L)))

  // val_as_bytes
  assert_eq(@moon_cel.val_as_bytes(@moon_cel.val_bytes(b"cel")), Some(b"cel"))
  assert_eq(@moon_cel.val_as_bytes(@moon_cel.val_string("cel")), None)

  // val_as_map
  let bag = @moon_cel.val_map([
    (@moon_cel.key_string("k"), @moon_cel.val_int(7L)),
    (@moon_cel.key_bool(true), @moon_cel.val_string("yes")),
  ])
  match @moon_cel.val_as_map(bag) {
    Some(entries) => {
      assert_eq(entries.length(), 2)
      assert_eq(entries[0].0, @moon_cel.key_string("k"))
      assert_eq(@moon_cel.val_as_int(entries[0].1), Some(7L))
    }
    None => fail("expected map value")
  }
  assert_eq(@moon_cel.val_as_map(@moon_cel.val_list([])), None)

  // val_as_optional: distinguishes Some(Some(v)), Some(None), and None
  assert_eq(
    @moon_cel.val_as_optional(
      @moon_cel.val_optional(Some(@moon_cel.val_int(42L))),
    ),
    Some(Some(@moon_cel.val_int(42L))),
  )
  assert_eq(@moon_cel.val_as_optional(@moon_cel.val_optional(None)), Some(None))
  assert_eq(@moon_cel.val_as_optional(@moon_cel.val_null()), None)

  // val_as_timestamp & val_as_duration
  let ts : @moon_cel.Timestamp = @moon_cel.parse_timestamp(
    "2026-12-07T08:00:00Z",
  ).unwrap()
  let dur : @moon_cel.Duration = @moon_cel.parse_duration("1h30m").unwrap()
  assert_eq(@moon_cel.val_as_timestamp(@moon_cel.val_timestamp(ts)), Some(ts))
  assert_eq(@moon_cel.val_as_timestamp(@moon_cel.val_int(0L)), None)
  assert_eq(@moon_cel.val_as_duration(@moon_cel.val_duration(dur)), Some(dur))
  assert_eq(@moon_cel.val_as_duration(@moon_cel.val_int(0L)), None)

  // val_as_type
  let type_val = @moon_cel.eval_expr("type('hello')").unwrap()
  assert_eq(@moon_cel.val_as_type(type_val), Some(@moon_cel.t_string()))
  assert_eq(@moon_cel.val_as_type(@moon_cel.val_string("string")), None)

  // val_as_object
  let obj = @moon_cel.val_object("AuditEvent", [
    ("tag", @moon_cel.val_string("deploy")),
    ("ts", @moon_cel.val_timestamp(ts)),
  ])
  match @moon_cel.val_as_object(obj) {
    Some((name, fields)) => {
      assert_eq(name, "AuditEvent")
      assert_eq(fields.length(), 2)
      assert_eq(fields[0].0, "tag")
      assert_eq(@moon_cel.val_as_string(fields[0].1), Some("deploy"))
      assert_eq(fields[1].0, "ts")
      assert_eq(@moon_cel.val_as_timestamp(fields[1].1), Some(ts))
    }
    None => fail("expected object value")
  }
  assert_eq(@moon_cel.val_as_object(bag), None)
}
