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

///|
/// PE-04: a residual must recompile. Inlining a branch value as a literal can change its
/// static type (`dyn(1)` becomes `1`, `x` becomes `1`), which turns an unknown-conditioned
/// `flag ? dyn(1) : "fallback"` into an int/string ternary the checker rejects.
test "PE-04: dyn-typed ternary branch stays resolvable in the residual" {
  let original = @moon_cel.compile("flag ? dyn(1) : 'fallback'").unwrap()
  let rep = original
    .eval_partial(@moon_cel.activation().with_unknown("flag"))
    .unwrap()
  assert_true(rep.value is @runtime.Value::Unknown(_))
  let residual_src = rep.residual.unwrap().pretty()
  // The explicit type erasure has to survive, otherwise the branch is just `1`.
  assert_true(residual_src.contains("dyn("), msg="residual: \{residual_src}")
  let compiled = @moon_cel.compile(residual_src)
  assert_true(
    compiled is Ok(_),
    msg="residual must recompile, got \{residual_src}",
  )
  let residual = compiled.unwrap()
  for bound in [@moon_cel.val_bool(true), @moon_cel.val_bool(false)] {
    let act = @moon_cel.activation().with_var("flag", bound)
    assert_eq(
      residual.eval(act).unwrap().value,
      original.eval(act).unwrap().value,
    )
  }
}

///|
test "PE-04: bound branch values are captured, replay needs only the condition" {
  // Scalar, list and map branches. `Value::cel_type` is shallow, so the container cases
  // only work if the branch comparison descends into the container.
  check_captured_branches(
    @moon_cel.val_int(1L),
    @moon_cel.val_string("fallback"),
    "scalar",
  )
  check_captured_branches(
    @moon_cel.val_list([@moon_cel.val_int(1L)]),
    @moon_cel.val_list([@moon_cel.val_string("fallback")]),
    "list",
  )
  check_captured_branches(
    @moon_cel.val_map([(@runtime.MapKey::String("a"), @moon_cel.val_int(1L))]),
    @moon_cel.val_map([
      (@runtime.MapKey::String("a"), @moon_cel.val_string("s")),
    ]),
    "map",
  )
}

///|
test "PE-04: same-type branches still simplify, rejected forms stay rejected" {
  // Same value type on both branches keeps the previous pruning behaviour, and the residual
  // replays with only the condition.
  let same = @moon_cel.compile("flag ? 1 : 2").unwrap()
  let rep = same
    .eval_partial(@moon_cel.activation().with_unknown("flag"))
    .unwrap()
  let same_src = rep.residual.unwrap().pretty()
  let same_residual = @moon_cel.compile(same_src).unwrap()
  for bound in [@moon_cel.val_bool(true), @moon_cel.val_bool(false)] {
    assert_eq(
      same_residual
      .eval(@moon_cel.activation().with_var("flag", bound))
      .unwrap().value,
      same.eval(@moon_cel.activation().with_var("flag", bound)).unwrap().value,
    )
  }
  // A statically ill-typed ternary is still rejected: the checker is not relaxed.
  assert_true(@moon_cel.compile("flag ? 1 : 'a'") is Err(_))
  // An empty container stays compatible with a populated one, but the residual must still
  // recompile.
  for source in ["flag ? [] : [1]", "flag ? {} : {'a': 1}"] {
    let empty = @moon_cel.compile(source).unwrap()
    let rep_empty = empty
      .eval_partial(@moon_cel.activation().with_unknown("flag"))
      .unwrap()
    let empty_src = rep_empty.residual.unwrap().pretty()
    assert_true(
      @moon_cel.compile(empty_src) is Ok(_),
      msg="residual must recompile: \{empty_src}",
    )
  }
  // dyn on both sides is valid and keeps a resolvable residual.
  let dyn_both = @moon_cel.compile("flag ? dyn(1) : dyn('a')").unwrap()
  let rep_both = dyn_both
    .eval_partial(@moon_cel.activation().with_unknown("flag"))
    .unwrap()
  let both_src = rep_both.residual.unwrap().pretty()
  assert_true(@moon_cel.compile(both_src) is Ok(_))
  // A non-bool condition is still rejected by the residual.
  let dyn_residual_src = @moon_cel.compile("flag ? dyn(1) : 'fallback'")
    .unwrap()
    .eval_partial(@moon_cel.activation().with_unknown("flag"))
    .unwrap().residual
    .unwrap()
    .pretty()
  assert_true(
    @moon_cel.compile(dyn_residual_src)
    .unwrap()
    .eval(@moon_cel.activation().with_var("flag", @moon_cel.val_int(1L)))
    is Err(@runtime.TypeMismatch(_)),
  )
}

///|
/// Partial-evaluates `flag ? x : y` with both branches bound, then replays the recompiled
/// residual with **only** `flag` and compares it with the original under the full activation.
fn check_captured_branches(
  x : @runtime.Value,
  y : @runtime.Value,
  label : String,
) -> Unit raise {
  let original = @moon_cel.compile("flag ? x : y").unwrap()
  let partial = @moon_cel.activation()
    .with_var("x", x)
    .with_var("y", y)
    .with_unknown("flag")
  let rep = original.eval_partial(partial).unwrap()
  assert_true(rep.value is @runtime.Value::Unknown(_), msg=label)
  let residual_src = rep.residual.unwrap().pretty()
  let compiled = @moon_cel.compile(residual_src)
  assert_true(
    compiled is Ok(_),
    msg="\{label}: residual must recompile: \{residual_src}",
  )
  let residual = compiled.unwrap()
  for bound in [@moon_cel.val_bool(true), @moon_cel.val_bool(false)] {
    // The continuation only supplies the condition; the branches come from the captured
    // values, so no `x`/`y` binding is needed here.
    let replay = @moon_cel.activation().with_var("flag", bound)
    let full = @moon_cel.activation()
      .with_var("x", x)
      .with_var("y", y)
      .with_var("flag", bound)
    assert_eq(
      residual.eval(replay).unwrap().value,
      original.eval(full).unwrap().value,
      msg="\{label}: replay disagrees for flag=\{bound.display()}",
    )
  }
  // Captured, not re-read: supplying different `x`/`y` must not change the replay.
  let swapped = @moon_cel.activation()
    .with_var("x", y)
    .with_var("y", x)
    .with_var("flag", @moon_cel.val_bool(true))
  assert_eq(
    residual.eval(swapped).unwrap().value,
    x,
    msg="\{label}: replay re-reads a bound identifier",
  )
}

///|
test "PE-04: late-bound operand inside a conversion stays resolvable" {
  let original = @moon_cel.compile("flag ? x : string(y)").unwrap()
  let partial = @moon_cel.activation()
    .with_var("x", @moon_cel.val_int(1L))
    .with_unknown("flag")
    .with_unknown("y")
  let rep = original.eval_partial(partial).unwrap()
  assert_true(rep.value is @runtime.Value::Unknown(_))
  let residual_src = rep.residual.unwrap().pretty()
  let compiled = @moon_cel.compile(residual_src)
  assert_true(compiled is Ok(_), msg="residual must recompile: \{residual_src}")
  let residual = compiled.unwrap()
  assert_eq(
    residual
    .eval(@moon_cel.activation().with_var("flag", @moon_cel.val_bool(true)))
    .unwrap().value,
    @moon_cel.val_int(1L),
  )
  assert_eq(
    residual
    .eval(
      @moon_cel.activation()
      .with_var("flag", @moon_cel.val_bool(false))
      .with_var("y", @moon_cel.val_int(5L)),
    )
    .unwrap().value,
    @moon_cel.val_string("5"),
  )
  assert_true(
    residual.eval(
      @moon_cel.activation().with_var("flag", @moon_cel.val_int(1L)),
    )
    is Err(@runtime.TypeMismatch(_)),
  )
}

///|
test "PE-04: container size and key values are not part of the branch type" {
  // Same element type, different length: no dyn wrapper, and it still recompiles.
  let list_case = @moon_cel.compile("flag ? [1, 2] : [3]").unwrap()
  let rep = list_case
    .eval_partial(@moon_cel.activation().with_unknown("flag"))
    .unwrap()
  let src = rep.residual.unwrap().pretty()
  assert_true(!src.contains("dyn("), msg="unexpected wrapper: \{src}")
  assert_true(@moon_cel.compile(src) is Ok(_))
  // Same key/value types, different keys: also no wrapper.
  let map_case = @moon_cel.compile("flag ? {'a': 1} : {'b': 2}").unwrap()
  let rep2 = map_case
    .eval_partial(@moon_cel.activation().with_unknown("flag"))
    .unwrap()
  let src2 = rep2.residual.unwrap().pretty()
  assert_true(!src2.contains("dyn("), msg="unexpected wrapper: \{src2}")
  assert_true(@moon_cel.compile(src2) is Ok(_))
}

///|
test "PE-04: dyn wrapping stays single and its metering is linear" {
  let one = @moon_cel.compile("1")
    .unwrap()
    .eval(@moon_cel.activation())
    .unwrap().cost_used
  let once = @moon_cel.compile("dyn(1)")
    .unwrap()
    .eval(@moon_cel.activation())
    .unwrap().cost_used
  let twice = @moon_cel.compile("dyn(dyn(1))")
    .unwrap()
    .eval(@moon_cel.activation())
    .unwrap().cost_used
  assert_true(once > one, msg="dyn must be metered")
  assert_eq(twice - once, once - one)
  let rep = @moon_cel.compile("flag ? dyn(1) : 'fallback'")
    .unwrap()
    .eval_partial(@moon_cel.activation().with_unknown("flag"))
    .unwrap()
  let src = rep.residual.unwrap().pretty()
  assert_true(!src.contains("dyn(dyn("), msg="double wrap: \{src}")
}
