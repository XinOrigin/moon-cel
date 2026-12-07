///|
/// Returns the current `moon-cel` library version string.
pub fn library_version() -> String {
  "0.1.0"
}

///|
/// Re-exported CEL AST & type system definitions.
pub type CelType = @ast.CelType

///|
pub type Diagnostic = @ast.Diagnostic

///|
pub type Expr = @ast.Expr

///|
pub type TypeEnv = @checker.TypeEnv

///|
pub type CostEstimate = @checker.CostEstimate

///|
pub type CheckedExpr = @checker.CheckedExpr

///|
pub type OptimizeStats = @optimize.OptimizeStats

///|
pub type Value = @runtime.Value

///|
pub type MapKey = @runtime.MapKey

///|
pub type Activation = @runtime.Activation

///|
pub type EvalLimits = @runtime.EvalLimits

///|
pub type EvalReport = @runtime.EvalReport

///|
pub type RuntimeError = @runtime.RuntimeError

///|
/// Compilation options controlling optimization, static cost budgeting, and parser depth.
#derive(Eq, Debug)
pub(all) struct CompileOptions {
  optimize : Bool
  max_static_cost : Int64?
  max_parse_depth : Int32
}

///|
/// Default compilation options (`optimize = true`, no static cost cap, `max_parse_depth = 64`).
pub fn CompileOptions::default() -> CompileOptions {
  { optimize: true, max_static_cost: None, max_parse_depth: 64, }
}

///|
/// Errors raised while parsing, statically checking, or cost-budgeting a CEL expression.
#derive(Eq, Debug)
pub(all) enum CompileError {
  ParseError(@ast.Diagnostic)
  TypeErrors(Array[@ast.Diagnostic])
  CostBudgetExceeded(@checker.CostEstimate, Int64)
}

///|
/// Formats a `CompileError` into a human-readable diagnostic summary.
pub fn CompileError::display(self : CompileError) -> String {
  match self {
    ParseError(d) => "parse error: \{d.format()}"
    TypeErrors(ds) => "type error: " + ds.map(fn(d) { d.format() }).join("; ")
    CostBudgetExceeded(est, limit) =>
      "static cost budget exceeded: max_cost=\{est.max_cost} > limit=\{limit}"
  }
}

///|
/// A compiled, type-checked, cost-estimated, and optionally constant-folded CEL program.
pub struct Program {
  source : String
  ast : @ast.Expr
  checked : @checker.CheckedExpr
  optimized_ast : @ast.Expr
  opt_stats : @optimize.OptimizeStats
}

///|
/// Returns the inferred static result type of the compiled program.
pub fn Program::result_type(self : Program) -> @ast.CelType {
  self.checked.result_type
}

///|
/// Returns the static Kubernetes-style min/max cost estimate of the compiled program.
pub fn Program::cost_estimate(self : Program) -> @checker.CostEstimate {
  self.checked.cost
}

///|
/// Renders the optimized AST back into readable CEL source syntax.
pub fn Program::pretty_optimized(self : Program) -> String {
  self.optimized_ast.pretty()
}

///|
/// Evaluates the compiled program against `activation` with metered runtime safety limits.
pub fn Program::eval(
  self : Program,
  activation : @runtime.Activation,
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.EvalReport, @runtime.RuntimeError] {
  @runtime.eval(self.optimized_ast, activation, limits~)
}

///|
/// Partially evaluates the compiled program against an `activation` containing unknown paths.
/// When the result is `Value::Unknown(_)`, `report.residual` contains the pruned residual AST.
pub fn Program::eval_partial(
  self : Program,
  activation : @runtime.Activation,
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.EvalReport, @runtime.RuntimeError] {
  @runtime.eval_partial(self.optimized_ast, activation, limits~)
}

///|
/// Evaluates the compiled program against a JSON object context string.
pub fn Program::eval_json(
  self : Program,
  json_context : String,
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.EvalReport, @runtime.RuntimeError] {
  let act = match @runtime.Activation::new().with_json_object(json_context) {
    Ok(a) => a
    Err(e) => return Err(e)
  }
  self.eval(act, limits~)
}

///|
/// Lexes and parses a CEL source expression with standard macro expansion enabled.
pub fn parse(
  source : String,
  max_depth~ : Int32 = 64,
) -> Result[@ast.Expr, @ast.Diagnostic] {
  @parser.parse(source, max_depth~)
}

///|
/// Runs static type checking and cost estimation on a parsed CEL `Expr`.
pub fn check(expr : @ast.Expr, env : @checker.TypeEnv) -> @checker.CheckedExpr {
  @checker.check(expr, env)
}

///|
/// Runs semantically sound constant folding and dead-branch elimination on an `Expr`.
pub fn optimize_ast(expr : @ast.Expr) -> @optimize.OptimizedExpr {
  @optimize.optimize(expr)
}

///|
/// Compiles a CEL expression end-to-end: lex → parse + macros → static type-check & cost → optimize.
pub fn compile(
  source : String,
  env~ : @checker.TypeEnv = @checker.TypeEnv::new(allow_undeclared_vars=true),
  options~ : CompileOptions = CompileOptions::default(),
) -> Result[Program, CompileError] {
  let ast = match @parser.parse(source, max_depth=options.max_parse_depth) {
    Ok(e) => e
    Err(d) => return Err(ParseError(d))
  }
  let checked = @checker.check(ast, env)
  if !checked.is_ok() {
    return Err(TypeErrors(checked.diagnostics))
  }
  match options.max_static_cost {
    Some(limit) =>
      if checked.cost.max_cost > limit {
        return Err(CostBudgetExceeded(checked.cost, limit))
      }
    None => ()
  }
  let (optimized_ast, opt_stats) = if options.optimize {
    let opt = @optimize.optimize(ast)
    (opt.expr, opt.stats)
  } else {
    (ast, { folded_nodes: 0, eliminated_branches: 0, })
  }
  Ok({ source, ast, checked, optimized_ast, opt_stats, })
}

///|
/// Convenience one-shot evaluation of a CEL source expression against an `Activation`.
pub fn eval_expr(
  source : String,
  activation~ : @runtime.Activation = @runtime.Activation::new(),
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.Value, String] {
  let prog = match compile(source) {
    Ok(p) => p
    Err(e) => return Err(e.display())
  }
  match prog.eval(activation, limits~) {
    Ok(rep) => Ok(rep.value)
    Err(e) => Err(Debug::to_repr(e).to_string())
  }
}

///|
/// Convenience one-shot evaluation of a CEL source expression against a JSON object context.
pub fn eval_json(
  source : String,
  json_context : String,
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.Value, String] {
  let act = match @runtime.Activation::new().with_json_object(json_context) {
    Ok(a) => a
    Err(e) => return Err(Debug::to_repr(e).to_string())
  }
  eval_expr(source, activation=act, limits~)
}

///|
/// Built-in typed schema & environment for AI Agent MCP Tool-Call Guardrail Policies.
pub fn agent_guardrail_env() -> @checker.TypeEnv {
  @checker.TypeEnv::new()
  .with_schema("ToolCall", [
    ("name", @ast.CelType::String),
    ("category", @ast.CelType::String),
    ("command", @ast.CelType::String),
    ("target_host", @ast.CelType::String),
    ("estimated_cost_usd", @ast.CelType::Double),
    ("paths", @ast.CelType::List(@ast.CelType::String)),
  ])
  .with_schema("AgentContext", [
    ("agent_id", @ast.CelType::String),
    ("env", @ast.CelType::String),
    ("trust_tier", @ast.CelType::Int),
    ("human_approved", @ast.CelType::Bool),
    ("allowed_tools", @ast.CelType::List(@ast.CelType::String)),
    ("timestamp", @ast.CelType::String),
  ])
  .with_var("tool", @ast.CelType::Object("ToolCall"))
  .with_var("agent", @ast.CelType::Object("AgentContext"))
}

///|
/// Curated AI Agent MCP & Kubernetes guardrail policy bundle (`(id, title, cel_expression)`).
pub fn sample_guardrail_policies() -> Array[(String, String, String)] {
  [
    (
      "mcp-no-destructive-shell", "Block destructive shell commands unless human-approved",
      "tool.category != 'shell' || (!tool.command.matches(r'(?i)(rm\\s+-rf|mkfs|dd\\s+if=|curl.*\\|\\s*sh)') && (agent.env != 'prod' || agent.human_approved))",
    ),
    (
      "mcp-no-secret-exfil", "Prevent reading credential files or exfiltrating to unapproved hosts",
      "tool.paths.all(p, !p.matches(r'(?i)(\\.env|id_rsa|credentials|secret|\\.aws/)')) && (tool.target_host == '' || tool.target_host.endsWith('.internal.corp') || tool.target_host == 'api.github.com')",
    ),
    (
      "mcp-budget-and-allowlist", "Enforce tool allowlist, trust tier, and per-call USD spend cap",
      "tool.name in agent.allowed_tools && (tool.estimated_cost_usd <= 2.50 || (agent.trust_tier >= 3 && agent.human_approved))",
    ),
    (
      "mcp-business-hours-prod", "Require human approval for production mutations outside 08:00-20:00 UTC",
      "agent.env != 'prod' || (timestamp(agent.timestamp).getHours() >= 8 && timestamp(agent.timestamp).getHours() < 20) || agent.human_approved",
    ),
  ]
}

///|
/// JSON-in / JSON-out entry point for interactive playgrounds, CLI tools, and JS/Wasm bridges.
/// Compiles (with static check + cost + optimization) and evaluates (partial if `unknowns_csv` non-empty).
pub fn evaluate_playground_json(
  expr_src : String,
  context_json : String,
  unknowns_csv : String,
  max_cost : Int64,
) -> String {
  let env = @checker.TypeEnv::new(allow_undeclared_vars=true)
  let prog = match compile(expr_src, env~) {
    Ok(p) => p
    Err(e) =>
      return Json::object(
        Map([("ok", Json::boolean(false)), ("error", Json::string(e.display()))]),
      ).stringify()
  }
  let base_act = if context_json.trim().is_empty() {
    @runtime.Activation::new()
  } else {
    match @runtime.Activation::new().with_json_object(context_json) {
      Ok(a) => a
      Err(e) =>
        return Json::object(
          Map([
            ("ok", Json::boolean(false)),
            ("static_type", Json::string(prog.result_type().display())),
            ("min_cost", Json::number(prog.checked.cost.min_cost.to_double())),
            ("max_cost", Json::number(prog.checked.cost.max_cost.to_double())),
            ("optimized_expr", Json::string(prog.pretty_optimized())),
            ("error", Json::string(Debug::to_repr(e).to_string())),
          ]),
        ).stringify()
    }
  }
  let mut act = base_act
  let mut has_unknowns = false
  if !unknowns_csv.trim().is_empty() {
    for raw_part in unknowns_csv.split(",") {
      let trimmed = raw_part.trim().to_owned()
      if !trimmed.is_empty() {
        act = act.with_unknown(trimmed)
        has_unknowns = true
      }
    }
  }
  let budget : @runtime.EvalLimits = {
    max_cost: if max_cost > 0L {
      max_cost
    } else {
      1_000_000L
    },
    max_depth: 128,
  }
  let eval_res = if has_unknowns {
    prog.eval_partial(act, limits=budget)
  } else {
    prog.eval(act, limits=budget)
  }
  match eval_res {
    Ok(rep) => {
      let residual_str = match rep.residual {
        Some(r) => r.pretty()
        None => ""
      }
      Json::object(
        Map([
          ("ok", Json::boolean(true)),
          ("static_type", Json::string(prog.result_type().display())),
          ("min_cost", Json::number(prog.checked.cost.min_cost.to_double())),
          ("max_cost", Json::number(prog.checked.cost.max_cost.to_double())),
          (
            "folded_nodes",
            Json::number(prog.opt_stats.folded_nodes.to_double()),
          ),
          (
            "eliminated_branches",
            Json::number(prog.opt_stats.eliminated_branches.to_double()),
          ),
          ("optimized_expr", Json::string(prog.pretty_optimized())),
          ("value_display", Json::string(rep.value.display())),
          ("value_json", rep.value.to_json()),
          ("cost_used", Json::number(rep.cost_used.to_double())),
          ("steps", Json::number(rep.steps.to_double())),
          ("residual", Json::string(residual_str)),
          ("error", Json::string("")),
        ]),
      ).stringify()
    }
    Err(e) =>
      Json::object(
        Map([
          ("ok", Json::boolean(false)),
          ("static_type", Json::string(prog.result_type().display())),
          ("min_cost", Json::number(prog.checked.cost.min_cost.to_double())),
          ("max_cost", Json::number(prog.checked.cost.max_cost.to_double())),
          (
            "folded_nodes",
            Json::number(prog.opt_stats.folded_nodes.to_double()),
          ),
          (
            "eliminated_branches",
            Json::number(prog.opt_stats.eliminated_branches.to_double()),
          ),
          ("optimized_expr", Json::string(prog.pretty_optimized())),
          ("error", Json::string(Debug::to_repr(e).to_string())),
        ]),
      ).stringify()
  }
}

///|
fn mix64(acc : Int64, x : Int64) -> Int64 {
  (acc ^ x) * 6364136223846793005L + 1442695040888963407L
}

///|
/// Deterministic, zero-I/O CEL benchmark workload runner shared across `WasmGC`, `Wasm 1.0`,
/// `JS`, and `Native` backends for bit-exact cross-backend performance verification.
///
/// Workload IDs:
/// - `0`: Full compile pipeline (lex + parse + macros + static type-check + cost + constant fold)
/// - `1`: AI Agent MCP tool-call guardrail evaluation (regex + allowlist + timestamp window)
/// - `2`: Kubernetes ValidatingAdmissionPolicy comprehension (`all` + `exists` + `filter`/`map`)
/// - `3`: Partial evaluation (`UnknownSet`) + Kleene absorption + residual AST pruning
/// - `4`: Thompson NFA ReDoS-proof regex + `strings`/`math`/`base64` extensions
pub fn arena_run_workload(workload_id : Int32, iters : Int32) -> Int64 {
  let n = if iters <= 0 { 1 } else { iters }
  let mut acc = 0x517cc1b727220a95L
  match workload_id {
    0 => {
      let src = "agent.env == 'prod' && (1 + 2 * 3 == 7) && tool.paths.all(p, !p.matches(r'(?i)(\\.env|secret|id_rsa)')) && (tool.estimated_cost_usd <= 2.50 || agent.human_approved)"
      let env = agent_guardrail_env()
      for i in 0..<n {
        match compile(src, env~) {
          Ok(p) => {
            acc = mix64(acc, p.checked.cost.max_cost)
            acc = mix64(acc, p.opt_stats.folded_nodes.to_int64() + i.to_int64())
          }
          Err(_) => acc = mix64(acc, -1L)
        }
      }
    }
    1 => {
      let src = "tool.name in agent.allowed_tools && !tool.command.matches(r'(?i)(rm\\s+-rf|curl.*\\|\\s*sh)') && timestamp(agent.timestamp).getHours() >= 8 && (tool.estimated_cost_usd <= 2.5 || agent.human_approved)"
      let prog = compile(src, env=agent_guardrail_env()).unwrap()
      let act = @runtime.Activation::new()
        .with_json_object(
          "{\"tool\":{\"name\":\"git_diff\",\"category\":\"vcs\",\"command\":\"git diff HEAD~1\",\"target_host\":\"api.github.com\",\"estimated_cost_usd\":0.15,\"paths\":[\"src/main.mbt\"]},\"agent\":{\"agent_id\":\"agt-7\",\"env\":\"prod\",\"trust_tier\":3,\"human_approved\":false,\"allowed_tools\":[\"read_file\",\"git_diff\",\"run_tests\"],\"timestamp\":\"2026-12-07T14:30:00Z\"}}",
        )
        .unwrap()
      for i in 0..<n {
        let rep = prog.eval(act).unwrap()
        let bit = if rep.value == @runtime.Value::Bool(true) { 1L } else { 0L }
        acc = mix64(acc, rep.cost_used + bit + i.to_int64())
      }
    }
    2 => {
      let src = "pod.containers.all(c, !c.privileged && c.image.startsWith('gcr.io/corp/') && c.cpu_millis <= 2000) && pod.containers.map(c, c.cpu_millis).filter(m, m >= 500).size() >= 2 && !pod.volumes.exists(v, v.type == 'hostPath')"
      let prog = compile(src).unwrap()
      let act = @runtime.Activation::new()
        .with_json_object(
          "{\"pod\":{\"containers\":[{\"name\":\"api\",\"privileged\":false,\"image\":\"gcr.io/corp/api:v2\",\"cpu_millis\":1000},{\"name\":\"worker\",\"privileged\":false,\"image\":\"gcr.io/corp/worker:v2\",\"cpu_millis\":1500},{\"name\":\"sidecar\",\"privileged\":false,\"image\":\"gcr.io/corp/envoy:v1\",\"cpu_millis\":250}],\"volumes\":[{\"name\":\"cfg\",\"type\":\"configMap\"},{\"name\":\"tmp\",\"type\":\"emptyDir\"}]}}",
        )
        .unwrap()
      for i in 0..<n {
        let rep = prog.eval(act).unwrap()
        let bit = if rep.value == @runtime.Value::Bool(true) { 1L } else { 0L }
        acc = mix64(acc, rep.steps + bit + i.to_int64())
      }
    }
    3 => {
      let src = "request.env == 'prod' && (user.role == 'admin' || (user.clearance >= 3 && device.trusted && user.mfa_verified))"
      let prog = compile(src).unwrap()
      let act = @runtime.Activation::new()
        .with_json_object(
          "{\"request\":{\"env\":\"prod\"},\"user\":{\"role\":\"sre\",\"clearance\":4},\"device\":{}}",
        )
        .unwrap()
        .with_unknown("device.trusted")
        .with_unknown("user.mfa_verified")
      for i in 0..<n {
        let rep = prog.eval_partial(act).unwrap()
        let rlen = match rep.residual {
          Some(r) => r.pretty().length().to_int64()
          None => 0L
        }
        acc = mix64(acc, rlen + rep.cost_used + i.to_int64())
      }
    }
    _ => {
      let src = "!'aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'.matches('^(a+)+b$') && string(base64.decode(base64.encode(b'moon-cel-wasm'))).upperAscii().split('-').join('_') == 'MOON_CEL_WASM' && math.greatest(10, 42, 7) == 42"
      let prog = compile(src).unwrap()
      let act = @runtime.Activation::new()
      for i in 0..<n {
        let rep = prog.eval(act).unwrap()
        let bit = if rep.value == @runtime.Value::Bool(true) { 1L } else { 0L }
        acc = mix64(acc, rep.cost_used + bit + i.to_int64())
      }
    }
  }
  acc
}

///|
/// Ensure leaf dependencies are surfaced cleanly for diagnostic/inspection utilities.
pub fn lexer_token_count(source : String) -> Result[Int32, @ast.Diagnostic] {
  match @lexer.tokenize(source) {
    Ok(toks) => Ok(toks.length())
    Err(d) => Err(d)
  }
}

///|
/// Validates an RFC 3339 timestamp string via the pure-MoonBit `@chrono` engine.
pub fn parse_timestamp(
  raw : StringView,
) -> Result[@chrono.Timestamp, @chrono.ChronoError] {
  @chrono.Timestamp::parse(raw)
}

///|
/// Matches `text` against a linear-time ReDoS-proof Thompson NFA regex `pattern`.
pub fn regex_is_match(
  pattern : StringView,
  text : StringView,
) -> Result[Bool, @regex.RegexError] {
  @regex.is_match(pattern, text)
}
