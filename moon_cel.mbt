///|
/// Returns the current `moon-cel` library version string.
pub fn library_version() -> String {
  "0.2.7"
}

///|
/// Re-exported CEL AST, type-checker, optimizer, regex, chrono, and runtime types.
pub using @ast {
  type CelType,
  type Diagnostic,
  type Expr,
  type MessageSyntax,
  type FieldPresence,
  type ScalarKind,
  type FieldKind,
  type FieldDefault,
  type FieldSchema,
  type MessageSchema,
  type EnumSchema,
  type ExtensionSchema,
  type SchemaRegistry,
}

///|
pub using @checker {
  type TypeEnv,
  type CostEstimate,
  type CheckedExpr,
  type ObjectSchema,
}

///|
pub using @optimize {type OptimizeStats, type OptimizedExpr}

///|
pub using @runtime {
  type Value,
  type MapKey,
  type Activation,
  type EvalLimits,
  type EvalReport,
  type RuntimeError,
}

///|
pub using @chrono {type Timestamp, type Duration, type ChronoError}

///|
pub using @regex {type RegexError}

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
/// Unified error returned by one-shot `eval_expr` and `eval_json` helpers.
#derive(Eq, Debug)
pub(all) enum CelError {
  Compile(CompileError)
  Runtime(@runtime.RuntimeError)
}

///|
/// Formats a `CelError` into a human-readable message.
pub fn CelError::display(self : CelError) -> String {
  match self {
    Compile(e) => e.display()
    Runtime(e) => e.display()
  }
}

///|
/// A compiled, type-checked, cost-estimated, and optionally constant-folded CEL program.
pub struct Program {
  priv source : String
  priv env : @checker.TypeEnv
  priv checked : @checker.CheckedExpr
  priv optimized_ast : @ast.Expr
  priv opt_stats : @optimize.OptimizeStats
}

///|
/// Returns the original CEL source string used to compile this `Program`.
pub fn Program::source(self : Program) -> String {
  self.source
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
/// Returns the AST optimization statistics produced during compilation.
pub fn Program::optimize_stats(self : Program) -> @optimize.OptimizeStats {
  self.opt_stats
}

///|
/// Renders the optimized AST back into readable CEL source syntax.
pub fn Program::pretty_optimized(self : Program) -> String {
  self.optimized_ast.pretty()
}

///|
fn Program::prepare_activation(
  self : Program,
  activation : @runtime.Activation,
) -> @runtime.Activation {
  let with_reg = activation.with_schema_registry(self.env.schema_registry())
  let env_cont = self.env.container_name()
  if with_reg.container_name().is_empty() && !env_cont.is_empty() {
    with_reg.with_container(env_cont)
  } else {
    with_reg
  }
}

///|
/// Evaluates the compiled program against `activation` with metered runtime safety limits.
pub fn Program::eval(
  self : Program,
  activation : @runtime.Activation,
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.EvalReport, @runtime.RuntimeError] {
  @runtime.eval(
    self.optimized_ast,
    self.prepare_activation(activation),
    limits~,
  )
}

///|
/// Partially evaluates the compiled program against an `activation` containing unknown paths.
/// When the result is `Value::Unknown(_)`, `report.residual` contains the pruned residual AST.
pub fn Program::eval_partial(
  self : Program,
  activation : @runtime.Activation,
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.EvalReport, @runtime.RuntimeError] {
  @runtime.eval_partial(
    self.optimized_ast,
    self.prepare_activation(activation),
    limits~,
    node_types=self.checked.node_types,
  )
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
/// Partially evaluates the compiled program against a JSON object context plus unknown attribute paths.
pub fn Program::eval_json_partial(
  self : Program,
  json_context : String,
  unknowns : Array[String],
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.EvalReport, @runtime.RuntimeError] {
  let mut act = if json_context.trim().is_empty() {
    @runtime.Activation::new()
  } else {
    match @runtime.Activation::new().with_json_object(json_context) {
      Ok(a) => a
      Err(e) => return Err(e)
    }
  }
  for u in unknowns {
    let trimmed = u.trim().to_owned()
    if !trimmed.is_empty() {
      act = act.with_unknown(trimmed)
    }
  }
  self.eval_partial(act, limits~)
}

// --- Self-contained root constructors (single-import ergonomics) ---

///|
/// Creates a strict `TypeEnv` (pass `allow_undeclared_vars=true` for dynamic JSON contexts).
/// `strict_numeric_equality=true` additionally reports static `==`/`!=` between different
/// numeric types instead of accepting them for production compatibility.
pub fn type_env(
  allow_undeclared_vars~ : Bool = false,
  strict_numeric_equality~ : Bool = false,
  container~ : String = "",
) -> @checker.TypeEnv {
  let env = @checker.TypeEnv::new(allow_undeclared_vars~)
  let env = if strict_numeric_equality {
    env.with_strict_numeric_equality()
  } else {
    env
  }
  if container.is_empty() {
    env
  } else {
    env.with_container(container)
  }
}

///|
/// Creates an empty runtime `Activation`.
pub fn activation() -> @runtime.Activation {
  @runtime.Activation::new()
}

///|
/// Creates a runtime `Activation` populated from a top-level JSON object string.
pub fn activation_from_json(
  raw_json : String,
) -> Result[@runtime.Activation, @runtime.RuntimeError] {
  @runtime.Activation::new().with_json_object(raw_json)
}

///|
/// Default runtime safety limits (`max_cost = 1_000_000`, `max_depth = 128`).
pub fn default_limits() -> @runtime.EvalLimits {
  @runtime.EvalLimits::default()
}

///|
/// Creates custom runtime safety limits.
pub fn eval_limits(max_cost : Int64, max_depth : Int32) -> @runtime.EvalLimits {
  { max_cost, max_depth, }
}

///|
/// Single-import `CelType` constructors for schema declarations.
pub fn t_dyn() -> @ast.CelType {
  @ast.CelType::Dyn
}

///|
pub fn t_bool() -> @ast.CelType {
  @ast.CelType::Bool
}

///|
pub fn t_int() -> @ast.CelType {
  @ast.CelType::Int
}

///|
pub fn t_uint() -> @ast.CelType {
  @ast.CelType::Uint
}

///|
pub fn t_double() -> @ast.CelType {
  @ast.CelType::Double
}

///|
pub fn t_string() -> @ast.CelType {
  @ast.CelType::String
}

///|
pub fn t_bytes() -> @ast.CelType {
  @ast.CelType::Bytes
}

///|
pub fn t_timestamp() -> @ast.CelType {
  @ast.CelType::Timestamp
}

///|
pub fn t_duration() -> @ast.CelType {
  @ast.CelType::Duration
}

///|
pub fn t_list(elem : @ast.CelType) -> @ast.CelType {
  @ast.CelType::List(elem)
}

///|
pub fn t_map(k : @ast.CelType, v : @ast.CelType) -> @ast.CelType {
  @ast.CelType::Map(k, v)
}

///|
pub fn t_optional(inner : @ast.CelType) -> @ast.CelType {
  @ast.CelType::Optional(inner)
}

///|
pub fn t_object(name : String) -> @ast.CelType {
  @ast.CelType::Object(name)
}

///|
pub fn t_null() -> @ast.CelType {
  @ast.CelType::Null
}

///|
pub fn t_type() -> @ast.CelType {
  @ast.CelType::Type
}

///|
/// Single-import `MapKey` constructors for building `Value::Map` entries.
pub fn key_string(s : String) -> @runtime.MapKey {
  @runtime.MapKey::String(s)
}

///|
pub fn key_int(i : Int64) -> @runtime.MapKey {
  @runtime.MapKey::Int(i)
}

///|
pub fn key_uint(u : UInt64) -> @runtime.MapKey {
  @runtime.MapKey::Uint(u)
}

///|
pub fn key_bool(b : Bool) -> @runtime.MapKey {
  @runtime.MapKey::Bool(b)
}

///|
/// Single-import `Value` constructors for building typed activations without sub-package imports.
pub fn val_null() -> @runtime.Value {
  @runtime.Value::Null
}

///|
pub fn val_bool(b : Bool) -> @runtime.Value {
  @runtime.Value::Bool(b)
}

///|
pub fn val_int(i : Int64) -> @runtime.Value {
  @runtime.Value::Int(i)
}

///|
pub fn val_uint(u : UInt64) -> @runtime.Value {
  @runtime.Value::Uint(u)
}

///|
pub fn val_double(d : Double) -> @runtime.Value {
  @runtime.Value::Double(d)
}

///|
pub fn val_string(s : String) -> @runtime.Value {
  @runtime.Value::String(s)
}

///|
pub fn val_bytes(b : Bytes) -> @runtime.Value {
  @runtime.Value::Bytes(b)
}

///|
pub fn val_list(xs : Array[@runtime.Value]) -> @runtime.Value {
  @runtime.Value::List(xs)
}

///|
pub fn val_optional(v : @runtime.Value?) -> @runtime.Value {
  @runtime.Value::Optional(v)
}

///|
pub fn val_map(
  entries : Array[(@runtime.MapKey, @runtime.Value)],
) -> @runtime.Value {
  @runtime.Value::Map(entries)
}

///|
pub fn val_timestamp(ts : @chrono.Timestamp) -> @runtime.Value {
  @runtime.Value::Timestamp(ts)
}

///|
pub fn val_duration(dur : @chrono.Duration) -> @runtime.Value {
  @runtime.Value::Duration(dur)
}

///|
pub fn val_object(
  type_name : String,
  fields : Array[(String, @runtime.Value)],
) -> @runtime.Value {
  let out : Array[(@runtime.MapKey, @runtime.Value)] = []
  for pair in fields {
    @runtime.map_set(out, @runtime.MapKey::String(pair.0), pair.1)
  }
  @runtime.Value::Object(type_name, out)
}

///|
/// Single-import `Value` extractors for inspecting evaluation results without sub-package imports.
pub fn val_as_bool(v : @runtime.Value) -> Bool? {
  match v {
    @runtime.Value::Bool(b) => Some(b)
    _ => None
  }
}

///|
pub fn val_as_int(v : @runtime.Value) -> Int64? {
  match v {
    @runtime.Value::Int(i) => Some(i)
    _ => None
  }
}

///|
pub fn val_as_uint(v : @runtime.Value) -> UInt64? {
  match v {
    @runtime.Value::Uint(u) => Some(u)
    _ => None
  }
}

///|
pub fn val_as_double(v : @runtime.Value) -> Double? {
  match v {
    @runtime.Value::Double(d) => Some(d)
    _ => None
  }
}

///|
pub fn val_as_string(v : @runtime.Value) -> String? {
  match v {
    @runtime.Value::String(s) => Some(s)
    _ => None
  }
}

///|
pub fn val_as_list(v : @runtime.Value) -> Array[@runtime.Value]? {
  match v {
    @runtime.Value::List(xs) => Some(xs)
    _ => None
  }
}

///|
pub fn val_as_unknown(v : @runtime.Value) -> Array[String]? {
  match v {
    @runtime.Value::Unknown(paths) => Some(paths)
    _ => None
  }
}

///|
pub fn val_is_null(v : @runtime.Value) -> Bool {
  v is @runtime.Value::Null
}

///|
pub fn val_as_bytes(v : @runtime.Value) -> Bytes? {
  match v {
    @runtime.Value::Bytes(b) => Some(b)
    _ => None
  }
}

///|
pub fn val_as_map(
  v : @runtime.Value,
) -> Array[(@runtime.MapKey, @runtime.Value)]? {
  match v {
    @runtime.Value::Map(entries) => Some(entries)
    _ => None
  }
}

///|
pub fn val_as_optional(v : @runtime.Value) -> @runtime.Value?? {
  match v {
    @runtime.Value::Optional(opt) => Some(opt)
    _ => None
  }
}

///|
pub fn val_as_timestamp(v : @runtime.Value) -> @chrono.Timestamp? {
  match v {
    @runtime.Value::Timestamp(ts) => Some(ts)
    _ => None
  }
}

///|
pub fn val_as_duration(v : @runtime.Value) -> @chrono.Duration? {
  match v {
    @runtime.Value::Duration(dur) => Some(dur)
    _ => None
  }
}

///|
pub fn val_as_type(v : @runtime.Value) -> @ast.CelType? {
  match v {
    @runtime.Value::Type(ty) => Some(ty)
    _ => None
  }
}

///|
pub fn val_as_object(
  v : @runtime.Value,
) -> (String, Array[(String, @runtime.Value)])? {
  match v {
    @runtime.Value::Object(name, entries) => {
      let fields : Array[(String, @runtime.Value)] = []
      for pair in entries {
        match pair.0 {
          @runtime.MapKey::String(k) => fields.push((k, pair.1))
          _ => ()
        }
      }
      Some((name, fields))
    }
    _ => None
  }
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
/// Compiles a CEL expression end-to-end: lex → parse + macros → static type-check → optimize → static cost budget.
pub fn compile(
  source : String,
  env~ : @checker.TypeEnv = @checker.TypeEnv::new(allow_undeclared_vars=true),
  options~ : CompileOptions = CompileOptions::default(),
) -> Result[Program, CompileError] {
  let ast = match @parser.parse(source, max_depth=options.max_parse_depth) {
    Ok(e) => e
    Err(d) => return Err(ParseError(d))
  }
  let raw_checked = @checker.check(ast, env)
  if !raw_checked.is_ok() {
    return Err(TypeErrors(raw_checked.diagnostics))
  }
  let (optimized_ast, opt_stats) = if options.optimize {
    let opt = @optimize.optimize(ast)
    (opt.expr, opt.stats)
  } else {
    (ast, { folded_nodes: 0, eliminated_branches: 0, })
  }
  let final_cost = if options.optimize {
    @checker.estimate_cost_with_types(optimized_ast, raw_checked.node_types)
  } else {
    raw_checked.cost
  }
  let checked : @checker.CheckedExpr = {
    expr: raw_checked.expr,
    result_type: raw_checked.result_type,
    node_types: raw_checked.node_types,
    diagnostics: raw_checked.diagnostics,
    cost: final_cost,
  }
  match options.max_static_cost {
    Some(limit) =>
      if checked.cost.max_cost > limit {
        return Err(CostBudgetExceeded(checked.cost, limit))
      }
    None => ()
  }
  Ok({ source, env, checked, optimized_ast, opt_stats, })
}

///|
/// Convenience one-shot evaluation of a CEL source expression against an `Activation`.
pub fn eval_expr(
  source : String,
  activation~ : @runtime.Activation = @runtime.Activation::new(),
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.Value, CelError] {
  let prog = match compile(source) {
    Ok(p) => p
    Err(e) => return Err(Compile(e))
  }
  match prog.eval(activation, limits~) {
    Ok(rep) => Ok(rep.value)
    Err(e) => Err(Runtime(e))
  }
}

///|
/// Convenience one-shot evaluation of a CEL source expression against a JSON object context.
pub fn eval_json(
  source : String,
  json_context : String,
  limits~ : @runtime.EvalLimits = @runtime.EvalLimits::default(),
) -> Result[@runtime.Value, CelError] {
  let act = match @runtime.Activation::new().with_json_object(json_context) {
    Ok(a) => a
    Err(e) => return Err(Runtime(e))
  }
  eval_expr(source, activation=act, limits~)
}

///|
/// Parses an RFC 3339 timestamp string via the pure-MoonBit `@chrono` engine.
pub fn parse_timestamp(
  raw : StringView,
) -> Result[@chrono.Timestamp, @chrono.ChronoError] {
  @chrono.Timestamp::parse(raw)
}

///|
/// Parses a CEL/Protobuf duration string (e.g. `"1h30m"`, `"-250ms"`) via `@chrono`.
pub fn parse_duration(
  raw : StringView,
) -> Result[@chrono.Duration, @chrono.ChronoError] {
  @chrono.Duration::parse(raw)
}

///|
/// Matches `text` against a linear-time ReDoS-proof Thompson NFA regex `pattern`.
pub fn regex_is_match(
  pattern : StringView,
  text : StringView,
) -> Result[Bool, @regex.RegexError] {
  @regex.is_match(pattern, text)
}
