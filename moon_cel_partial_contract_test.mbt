///|
/// Contract tests for partial-evaluation residuals (PE-01 / PE-02): a residual must keep
/// the type checks of the original expression, and must not smuggle in `dyn`.
///
/// `p && true`, `p || false` and an unknown-conditioned ternary all carry a bool
/// requirement on the unknown operand/condition. Dropping it would let a late non-bool
/// binding return a value that the original expression rejects.
test "PE-02: unknown operand keeps its bool guard in the residual" {
  for source in ["p && true", "p || false"] {
    let original = @moon_cel.compile(source).unwrap()
    let rep = original
      .eval_partial(@moon_cel.activation().with_unknown("p"))
      .unwrap()
    assert_eq(rep.value, @runtime.Value::Unknown(["p"]))
    let residual_src = rep.residual.unwrap().pretty()
    assert_true(
      residual_src.contains("p"),
      msg="residual keeps p: \{residual_src}",
    )
    let residual = @moon_cel.compile(residual_src).unwrap()
    for bound in [@moon_cel.val_bool(true), @moon_cel.val_bool(false)] {
      assert_eq(
        residual.eval(@moon_cel.activation().with_var("p", bound)).unwrap().value,
        original.eval(@moon_cel.activation().with_var("p", bound)).unwrap().value,
      )
    }
    // A late non-bool binding is rejected by the original and by the residual alike.
    assert_true(
      original.eval(@moon_cel.activation().with_var("p", @moon_cel.val_int(1L)))
      is Err(@runtime.TypeMismatch(_)),
    )
    assert_true(
      residual.eval(@moon_cel.activation().with_var("p", @moon_cel.val_int(1L)))
      is Err(@runtime.TypeMismatch(_)),
    )
  }
}

///|
test "PE-01: unknown-conditioned ternary keeps both branches and adds no dyn" {
  let original = @moon_cel.compile("flag ? 7 : 7").unwrap()
  let rep = original
    .eval_partial(@moon_cel.activation().with_unknown("flag"))
    .unwrap()
  assert_eq(rep.value, @runtime.Value::Unknown(["flag"]))
  let residual_src = rep.residual.unwrap().pretty()
  assert_true(
    !residual_src.contains("dyn("),
    msg="residual must not rewrap operands in dyn: \{residual_src}",
  )
  let residual = @moon_cel.compile(residual_src).unwrap()
  for bound in [@moon_cel.val_bool(true), @moon_cel.val_bool(false)] {
    assert_eq(
      residual.eval(@moon_cel.activation().with_var("flag", bound)).unwrap().value,
      @moon_cel.val_int(7L),
    )
  }
  // Both the original and the residual reject a non-bool condition.
  assert_true(
    original.eval(
      @moon_cel.activation().with_var("flag", @moon_cel.val_int(1L)),
    )
    is Err(@runtime.TypeMismatch(_)),
  )
  assert_true(
    residual.eval(
      @moon_cel.activation().with_var("flag", @moon_cel.val_int(1L)),
    )
    is Err(@runtime.TypeMismatch(_)),
  )
}

///|
test "PE-01: residual does not pay a dyn wrapper cost" {
  let act = @moon_cel.activation().with_unknown("u")
  let bare = @moon_cel.compile("u ? [1, 2, 3] : [1, 2, 3]")
    .unwrap()
    .eval_partial(act)
    .unwrap()
  let wrapped = @moon_cel.compile("u ? dyn([1, 2, 3]) : dyn([1, 2, 3])")
    .unwrap()
    .eval_partial(act)
    .unwrap()
  assert_eq(bare.value, @runtime.Value::Unknown(["u"]))
  assert_eq(wrapped.value, @runtime.Value::Unknown(["u"]))
  assert_true(!bare.residual.unwrap().pretty().contains("dyn("))
  // `dyn` is metered work: the residual must stay on the cheaper, unwrapped path.
  assert_true(
    wrapped.cost_used > bare.cost_used,
    msg="dyn wrappers must not be free",
  )
}

///|
test "PE-03: bracket and dot access share one unknown rule" {
  let ctx = "{\"m\": {\"x\": 1, \"y\": 2}}"
  for source in ["m.x", "m['x']", "m[?'x']", "has(m.x)"] {
    let rep = @moon_cel.compile(source)
      .unwrap()
      .eval_json_partial(ctx, ["m.x"])
      .unwrap()
    assert_eq(rep.value, @runtime.Value::Unknown(["m.x"]))
  }
  // The residual keeps a live access instead of inlining the known container.
  let dot = @moon_cel.compile("m.x")
    .unwrap()
    .eval_json_partial(ctx, ["m.x"])
    .unwrap()
  let dot_residual = dot.residual.unwrap().pretty()
  assert_eq(dot_residual, "m.x")
  assert_eq(
    @moon_cel.compile(dot_residual).unwrap().eval_json(ctx).unwrap().value,
    @moon_cel.val_int(1L),
  )
  let indexed = @moon_cel.compile("m['x']")
    .unwrap()
    .eval_json_partial(ctx, ["m.x"])
    .unwrap()
  assert_true(!indexed.residual.unwrap().pretty().contains("{"))
  // A sibling key is unaffected by the mask.
  assert_eq(
    @moon_cel.compile("m.y").unwrap().eval_json_partial(ctx, ["m.x"]).unwrap().value,
    @moon_cel.val_int(2L),
  )
}

///|
test "PE-03: a key containing a dot stays one segment" {
  let ctx = "{\"m\": {\"x.y\": 7, \"x\": {\"y\": 8}}}"
  // `m['x.y']` is one literal key and is not the unknown two-segment path `m.x.y`.
  assert_eq(
    @moon_cel.compile("m['x.y']")
    .unwrap()
    .eval_json_partial(ctx, ["m.x.y"])
    .unwrap().value,
    @moon_cel.val_int(7L),
  )
  assert_eq(
    @moon_cel.compile("m.x.y")
    .unwrap()
    .eval_json_partial(ctx, ["m.x.y"])
    .unwrap().value,
    @runtime.Value::Unknown(["m.x.y"]),
  )
}

///|
test "PE-03: qualified bindings and nested maps stay distinct" {
  let act = @runtime.Activation::new()
    .with_var("a.b", @runtime.Value::Int(5L))
    .with_json_object("{\"a\": {\"b\": 1}}")
    .unwrap()
  // Dotted access resolves the qualified binding; brackets index the nested map.
  assert_eq(
    @runtime.eval(@parser.parse("a.b").unwrap(), act).unwrap().value,
    @runtime.Value::Int(5L),
  )
  assert_eq(
    @runtime.eval(@parser.parse("a['b']").unwrap(), act).unwrap().value,
    @runtime.Value::Int(1L),
  )
}

///|
test "PE-03: local bindings shadow masks and explicit roots bypass them" {
  let act = @runtime.Activation::new()
    .with_json_object("{\"a\": {\"b\": 1}}")
    .unwrap()
    .with_unknown("a.b")
  // A local binding shadows the root, so no unknown leaks into the body.
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("cel.bind(a, {'b': 9}, a.b)").unwrap(),
      act,
    ).unwrap().value,
    @runtime.Value::Int(9L),
  )
  // An explicit root (leading dot) still reaches the top-level binding.
  assert_eq(
    @runtime.eval_partial(@parser.parse(".a.b").unwrap(), act).unwrap().value,
    @runtime.Value::Unknown(["a.b"]),
  )
  // A mask written with the explicit root normalizes to the same path.
  assert_eq(
    @runtime.eval_partial(
      @parser.parse("a.b").unwrap(),
      act.with_unknown(".a.b"),
    ).unwrap().value,
    @runtime.Value::Unknown(["a.b"]),
  )
}

///|
test "PE-03: numeric indexes are not string keys" {
  let act = @runtime.Activation::new()
    .with_json_object("{\"xs\": [10, 20]}")
    .unwrap()
    .with_unknown("xs.0")
  assert_eq(
    @runtime.eval_partial(@parser.parse("xs[0]").unwrap(), act).unwrap().value,
    @runtime.Value::Int(10L),
  )
}
