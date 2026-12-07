///|
fn main {
  println(
    "=== moon-cel v\{@moon_cel.library_version()} — Pure-MoonBit Google CEL Engine ===",
  )
  // 1. Static Type Checking + Cost Estimation + AST Constant Folding
  let env = @moon_cel.type_env()
    .with_schema("ToolCall", [
      ("name", @moon_cel.t_string()),
      ("estimated_cost_usd", @moon_cel.t_double()),
      ("paths", @moon_cel.t_list(@moon_cel.t_string())),
    ])
    .with_schema("AgentContext", [
      ("human_approved", @moon_cel.t_bool()),
      ("allowed_tools", @moon_cel.t_list(@moon_cel.t_string())),
    ])
    .with_var("tool", @moon_cel.t_object("ToolCall"))
    .with_var("agent", @moon_cel.t_object("AgentContext"))
  let policy_src = "(10 + 20 == 30) && tool.name in agent.allowed_tools && tool.paths.all(p, !p.matches(r'(?i)(\\.env|id_rsa|secret)')) && (tool.estimated_cost_usd <= 2.50 || agent.human_approved)"
  let prog = @moon_cel.compile(policy_src, env~).unwrap()
  let est = prog.cost_estimate()
  let stats = prog.optimize_stats()
  println("\n[1] Compile & Static Analysis")
  println("  Result Type    : \{prog.result_type().display()}")
  println(
    "  Cost Estimate  : min=\{est.min_cost}, max=\{est.max_cost}, loop_depth=\{est.max_comprehension_depth}",
  )
  println(
    "  AST Fold Stats : folded=\{stats.folded_nodes}, pruned_branches=\{stats.eliminated_branches}",
  )

  // 2. Kleene 3-Valued Logic & Comprehension Error Absorption
  println("\n[2] Kleene 3-Valued Logic & Comprehension Error Absorption")
  let kleene_cases = [
    "(1 / 0 == 0) && false", "(1 / 0 == 0) || true", "[0, 1].exists(x, 10 / x == 10)",
    "[0, -1].all(x, 10 / x > 0 && x > 0)",
  ]
  for src in kleene_cases {
    let val = @moon_cel.eval_expr(src).unwrap()
    println("  \{src}  =>  \{val.display()}")
  }

  // 3. cel.bind & Optional Safe Navigation (.? / [?] / .orValue)
  println("\n[3] cel.bind Macro & Optional Chaining")
  let opt_val = @moon_cel.eval_json(
    "cel.bind(email, user.?profile.?email.orValue('guest@local'), email.endsWith('@local') && items[?99].orValue(-1) == -1)",
    "{\"user\": {}, \"items\": [10, 20]}",
  ).unwrap()
  println("  cel.bind + .?  : \{opt_val.display()}")

  // 4. Partial Evaluation with UnknownSet & O(N) Residual AST Pruning
  println("\n[4] Partial Evaluation & Residual Policy Simplification")
  let partial_src = "request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && device.trusted && user.mfa_verified))"
  let partial_prog = @moon_cel.compile(partial_src).unwrap()
  let rep_u = partial_prog
    .eval_json_partial(
      "{\"request\":{\"env\":\"prod\"},\"user\":{\"role\":\"sre\",\"clearance\":4},\"device\":{}}",
      ["device.trusted", "user.mfa_verified"],
    )
    .unwrap()
  let res_str = match rep_u.residual {
    Some(r) => r.pretty()
    None => "<resolved>"
  }
  println("  Input Policy   : \{partial_src}")
  println("  Partial Result : \{rep_u.value.display()}")
  println("  Residual CEL   : \{res_str}")

  // 5. ReDoS-Proof Thompson NFA + Extensions (strings, math, base64, chrono)
  println("\n[5] ReDoS-Proof NFA Regex & Standard Extensions")
  let ext_src = "!'aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'.matches('^(a+)+b$') && string(base64.decode(base64.encode(b'moon-cel'))).upperAscii() == 'MOON-CEL' && math.greatest(7, 42, 13) == 42 && (timestamp('2026-12-07T14:00:00Z') + duration('1h30m')).getHours() == 15"
  let ext_val = @moon_cel.eval_expr(ext_src).unwrap()
  println("  Extensions+NFA : \{ext_val.display()}")

  // 6. Static Schema Type Error Detection
  println("\n[6] Compile-Time Schema Safety Check")
  let bad_env = @moon_cel.type_env().with_var("score", @moon_cel.t_int())
  match @moon_cel.compile("score + 'oops'", env=bad_env) {
    Ok(_) => println("  UNEXPECTED_OK")
    Err(e) => println("  Caught Static  : \{e.display()}")
  }
}
