///|
/// Declared custom function signature in a CEL `TypeEnv`.
#derive(Eq, Debug)
pub(all) struct FuncSignature {
  params : Array[@ast.CelType]
  result : @ast.CelType
}

///|
/// Declared structured object/message schema for static field checking.
#derive(Eq, Debug)
pub(all) struct ObjectSchema {
  name : String
  fields : Map[String, @ast.CelType]
}

///|
/// Static cost bounds estimated for a CEL expression (Kubernetes CEL cost-budget style).
#derive(Eq, Debug)
pub(all) struct CostEstimate {
  min_cost : Int64
  max_cost : Int64
  max_comprehension_depth : Int32
}

///|
/// Output of static type checking and cost estimation.
#derive(Eq, Debug)
pub(all) struct CheckedExpr {
  expr : @ast.Expr
  result_type : @ast.CelType
  node_types : Map[Int32, @ast.CelType]
  diagnostics : Array[@ast.Diagnostic]
  cost : CostEstimate
}

///|
/// Returns `true` if static type checking produced zero diagnostics.
pub fn CheckedExpr::is_ok(self : CheckedExpr) -> Bool {
  self.diagnostics.is_empty()
}

///|
/// Rich inferred CEL type preserving `type(T)`, parameterized abstract types,
/// and generic type variables for `cel-spec` type deduction and polymorphic overloads.
#derive(Eq, Debug)
pub(all) enum RichType {
  Basic(@ast.CelType)
  Wrapper(@ast.CelType)
  List(RichType)
  Map(RichType, RichType)
  Optional(RichType)
  TypeOf(RichType)
  Abstract(String, Array[RichType])
  TypeParam(String)
}

///|
/// Polymorphic function overload signature supporting `TypeParam`, `TypeOf`, and `Abstract` types.
#derive(Eq, Debug)
pub(all) struct RichFuncSignature {
  params : Array[RichType]
  result : RichType
  is_instance : Bool
}

///|
/// Type environment holding variable declarations, object schemas, and custom function overloads.
pub struct TypeEnv {
  priv vars : Map[String, @ast.CelType]
  priv rich_vars : Map[String, RichType]
  priv schemas : Map[String, ObjectSchema]
  priv registry : @ast.SchemaRegistry
  priv functions : Map[String, Array[FuncSignature]]
  priv rich_functions : Map[String, Array[RichFuncSignature]]
  priv allow_undeclared_vars : Bool
  priv strict_numeric_equality : Bool
  priv container : String
}

///|
/// Creates an empty strict `TypeEnv` (undeclared variables are rejected statically).
pub fn TypeEnv::new(allow_undeclared_vars~ : Bool = false) -> TypeEnv {
  {
    vars: Map([]),
    rich_vars: Map([]),
    schemas: Map([]),
    registry: @ast.SchemaRegistry::new(),
    functions: Map([]),
    rich_functions: Map([]),
    allow_undeclared_vars,
    strict_numeric_equality: false,
    container: "",
  }
}

///|
/// Returns the registered CEL message/enum/extension schema registry.
pub fn TypeEnv::schema_registry(self : TypeEnv) -> @ast.SchemaRegistry {
  self.registry
}

///|
/// Returns the configured CEL package/namespace container prefix.
pub fn TypeEnv::container_name(self : TypeEnv) -> String {
  self.container
}

///|
/// Returns a new `TypeEnv` with variable `name : ty` declared.
pub fn TypeEnv::with_var(
  self : TypeEnv,
  name : String,
  ty : @ast.CelType,
) -> TypeEnv {
  let vars = self.vars.copy()
  vars[name] = ty
  {
    vars,
    rich_vars: self.rich_vars.copy(),
    schemas: self.schemas.copy(),
    registry: self.registry,
    functions: self.functions.copy(),
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: self.container,
  }
}

///|
/// Returns a new `TypeEnv` that also flags static equality between different numeric types.
pub fn TypeEnv::with_strict_numeric_equality(self : TypeEnv) -> TypeEnv {
  {
    vars: self.vars.copy(),
    rich_vars: self.rich_vars.copy(),
    schemas: self.schemas.copy(),
    registry: self.registry,
    functions: self.functions.copy(),
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: true,
    container: self.container,
  }
}

///|
/// Returns a new `TypeEnv` with a CEL package/namespace container prefix for resolution.
pub fn TypeEnv::with_container(self : TypeEnv, container : String) -> TypeEnv {
  {
    vars: self.vars.copy(),
    rich_vars: self.rich_vars.copy(),
    schemas: self.schemas.copy(),
    registry: self.registry,
    functions: self.functions.copy(),
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: strip_leading_dot(container),
  }
}

///|
/// Returns a new `TypeEnv` with an object/message schema registered for static field validation.
pub fn TypeEnv::with_schema(
  self : TypeEnv,
  name : String,
  fields : Array[(String, @ast.CelType)],
) -> TypeEnv {
  let schemas = self.schemas.copy()
  let field_map : Map[String, @ast.CelType] = Map([])
  for pair in fields {
    field_map[pair.0] = pair.1
  }
  schemas[name] = { name, fields: field_map, }
  {
    vars: self.vars.copy(),
    rich_vars: self.rich_vars.copy(),
    schemas,
    registry: self.registry,
    functions: self.functions.copy(),
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: self.container,
  }
}

///|
/// Returns a new `TypeEnv` with a CEL proto2/proto3 `MessageSchema` registered.
pub fn TypeEnv::with_message_schema(
  self : TypeEnv,
  schema : @ast.MessageSchema,
) -> TypeEnv {
  {
    vars: self.vars.copy(),
    rich_vars: self.rich_vars.copy(),
    schemas: self.schemas.copy(),
    registry: self.registry.with_message(schema),
    functions: self.functions.copy(),
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: self.container,
  }
}

///|
/// Returns a new `TypeEnv` with a protobuf `EnumSchema` registered.
pub fn TypeEnv::with_enum(self : TypeEnv, schema : @ast.EnumSchema) -> TypeEnv {
  {
    vars: self.vars.copy(),
    rich_vars: self.rich_vars.copy(),
    schemas: self.schemas.copy(),
    registry: self.registry.with_enum(schema),
    functions: self.functions.copy(),
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: self.container,
  }
}

///|
/// Returns a new `TypeEnv` with a proto2 `ExtensionSchema` registered.
pub fn TypeEnv::with_extension(
  self : TypeEnv,
  ext : @ast.ExtensionSchema,
) -> TypeEnv {
  {
    vars: self.vars.copy(),
    rich_vars: self.rich_vars.copy(),
    schemas: self.schemas.copy(),
    registry: self.registry.with_extension(ext),
    functions: self.functions.copy(),
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: self.container,
  }
}

///|
/// Returns a new `TypeEnv` with all schemas from `reg` merged into the environment.
pub fn TypeEnv::with_schema_registry(
  self : TypeEnv,
  reg : @ast.SchemaRegistry,
) -> TypeEnv {
  {
    vars: self.vars.copy(),
    rich_vars: self.rich_vars.copy(),
    schemas: self.schemas.copy(),
    registry: self.registry.merge(reg),
    functions: self.functions.copy(),
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: self.container,
  }
}

///|
/// Returns a new `TypeEnv` with a custom top-level function overload registered.
pub fn TypeEnv::with_function(
  self : TypeEnv,
  name : String,
  params : Array[@ast.CelType],
  result : @ast.CelType,
) -> TypeEnv {
  let functions = self.functions.copy()
  let sigs = match functions.get(name) {
    Some(arr) => arr.copy()
    None => []
  }
  sigs.push({ params, result, })
  functions[name] = sigs
  {
    vars: self.vars.copy(),
    rich_vars: self.rich_vars.copy(),
    schemas: self.schemas.copy(),
    registry: self.registry,
    functions,
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: self.container,
  }
}

///|
fn rich_type_to_shallow_cel(rt : RichType) -> @ast.CelType {
  match rt {
    Basic(ct) | Wrapper(ct) => ct
    List(el) => @ast.List(rich_type_to_shallow_cel(el))
    Map(k, v) =>
      @ast.Map(rich_type_to_shallow_cel(k), rich_type_to_shallow_cel(v))
    Optional(el) => @ast.Optional(rich_type_to_shallow_cel(el))
    TypeOf(_) => @ast.Type
    Abstract(_, _) | TypeParam(_) => @ast.Dyn
  }
}

///|
fn cel_to_rich_type(ct : @ast.CelType) -> RichType {
  match ct {
    @ast.List(el) => List(cel_to_rich_type(el))
    @ast.Map(k, v) => Map(cel_to_rich_type(k), cel_to_rich_type(v))
    @ast.Optional(el) => Optional(cel_to_rich_type(el))
    @ast.Type => TypeOf(Basic(@ast.Dyn))
    other => Basic(other)
  }
}

///|
/// Returns a new `TypeEnv` with a rich polymorphic/abstract variable type declared.
pub fn TypeEnv::with_rich_var(
  self : TypeEnv,
  name : String,
  rt : RichType,
) -> TypeEnv {
  let vars = self.vars.copy()
  vars[name] = rich_type_to_shallow_cel(rt)
  let rich_vars = self.rich_vars.copy()
  rich_vars[name] = rt
  {
    vars,
    rich_vars,
    schemas: self.schemas.copy(),
    registry: self.registry,
    functions: self.functions.copy(),
    rich_functions: self.rich_functions.copy(),
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: self.container,
  }
}

///|
/// Returns a new `TypeEnv` with a polymorphic/abstract function overload registered.
pub fn TypeEnv::with_rich_function(
  self : TypeEnv,
  name : String,
  params : Array[RichType],
  result : RichType,
  is_instance~ : Bool = false,
) -> TypeEnv {
  let rich_functions = self.rich_functions.copy()
  let sigs = match rich_functions.get(name) {
    Some(arr) => arr.copy()
    None => []
  }
  sigs.push({ params, result, is_instance, })
  rich_functions[name] = sigs
  {
    vars: self.vars.copy(),
    rich_vars: self.rich_vars.copy(),
    schemas: self.schemas.copy(),
    registry: self.registry,
    functions: self.functions.copy(),
    rich_functions,
    allow_undeclared_vars: self.allow_undeclared_vars,
    strict_numeric_equality: self.strict_numeric_equality,
    container: self.container,
  }
}

///|
fn is_assignable(actual : @ast.CelType, expected : @ast.CelType) -> Bool {
  if actual == @ast.Dyn || expected == @ast.Dyn || actual == expected {
    return true
  }
  match (actual, expected) {
    (@ast.List(a), @ast.List(b)) => is_assignable(a, b)
    (@ast.Map(ak, av), @ast.Map(bk, bv)) =>
      is_assignable(ak, bk) && is_assignable(av, bv)
    (@ast.Optional(a), @ast.Optional(b)) => is_assignable(a, b)
    _ => false
  }
}

///|
fn strip_leading_dot(name : String) -> String {
  match name.strip_prefix(".") {
    Some(rest) => rest.to_owned()
    None => name
  }
}

///|
fn unify_types(a : @ast.CelType, b : @ast.CelType) -> @ast.CelType {
  if a == b {
    return a
  }
  if a == @ast.Null && is_nullable_type(b) {
    return b
  }
  if b == @ast.Null && is_nullable_type(a) {
    return a
  }
  match (a, b) {
    (@ast.List(@ast.Dyn), @ast.List(eb)) => @ast.List(eb)
    (@ast.List(ea), @ast.List(@ast.Dyn)) => @ast.List(ea)
    (@ast.List(ea), @ast.List(eb)) => @ast.List(unify_types(ea, eb))
    (@ast.Map(@ast.Dyn, @ast.Dyn), @ast.Map(kb, vb)) => @ast.Map(kb, vb)
    (@ast.Map(ka, va), @ast.Map(@ast.Dyn, @ast.Dyn)) => @ast.Map(ka, va)
    (@ast.Map(ka, va), @ast.Map(kb, vb)) =>
      @ast.Map(unify_types(ka, kb), unify_types(va, vb))
    (@ast.Optional(@ast.Dyn), @ast.Optional(b)) => @ast.Optional(b)
    (@ast.Optional(a), @ast.Optional(@ast.Dyn)) => @ast.Optional(a)
    (@ast.Optional(a), @ast.Optional(b)) => @ast.Optional(unify_types(a, b))
    _ => @ast.Dyn
  }
}

///|
fn types_compatible(a : @ast.CelType, b : @ast.CelType) -> Bool {
  if a == @ast.Dyn || b == @ast.Dyn || a == b {
    return true
  }
  if (a == @ast.Null && is_nullable_type(b)) ||
    (b == @ast.Null && is_nullable_type(a)) {
    return true
  }
  match (a, b) {
    (@ast.List(ea), @ast.List(eb)) => types_compatible(ea, eb)
    (@ast.Map(ka, va), @ast.Map(kb, vb)) =>
      types_compatible(ka, kb) && types_compatible(va, vb)
    (@ast.Optional(ia), @ast.Optional(ib)) => types_compatible(ia, ib)
    _ => false
  }
}

///|
fn types_eq_compatible(
  a : @ast.CelType,
  b : @ast.CelType,
  allow_mixed_numeric : Bool,
) -> Bool {
  if a == @ast.Dyn || b == @ast.Dyn || a == b {
    return true
  }
  if a.is_numeric() && b.is_numeric() {
    return allow_mixed_numeric
  }
  match (a, b) {
    (@ast.List(ea), @ast.List(eb)) =>
      types_eq_compatible(ea, eb, allow_mixed_numeric)
    (@ast.Map(ka, va), @ast.Map(kb, vb)) =>
      types_eq_compatible(ka, kb, allow_mixed_numeric) &&
      types_eq_compatible(va, vb, allow_mixed_numeric)
    (@ast.Optional(ia), @ast.Optional(ib)) =>
      types_eq_compatible(ia, ib, allow_mixed_numeric)
    _ => false
  }
}

///|
fn container_candidates(container : String, name : String) -> Array[String] {
  let clean = strip_leading_dot(name)
  let c = strip_leading_dot(container)
  if c.is_empty() {
    return [clean]
  }
  let parts : Array[String] = c.split(".").map(fn(s) { s.to_owned() }).collect()
  let out : Array[String] = []
  let mut k = parts.length()
  while k > 0 {
    let prefix = StringBuilder()
    for i in 0..<k {
      if i > 0 {
        prefix.write_char('.')
      }
      prefix.write_string(parts[i])
    }
    prefix.write_char('.')
    prefix.write_string(clean)
    out.push(prefix.to_string())
    k = k - 1
  }
  out.push(clean)
  out
}

///|
fn is_ordered_type(t : @ast.CelType) -> Bool {
  match t {
    @ast.Int
    | @ast.Uint
    | @ast.Double
    | @ast.Bool
    | @ast.String
    | @ast.Bytes
    | @ast.Timestamp
    | @ast.Duration
    | @ast.Dyn => true
    _ => false
  }
}

///|
fn is_builtin_type_name(name : String) -> Bool {
  match name {
    "int"
    | "uint"
    | "double"
    | "bool"
    | "string"
    | "bytes"
    | "list"
    | "map"
    | "null_type"
    | "type"
    | "optional_type" => true
    _ => false
  }
}

///|
fn well_known_struct_type(raw_name : String) -> @ast.CelType? {
  let name = strip_leading_dot(raw_name)
  match name {
    "google.protobuf.BoolValue" => Some(@ast.CelType::Bool)
    "google.protobuf.Int32Value" | "google.protobuf.Int64Value" =>
      Some(@ast.CelType::Int)
    "google.protobuf.UInt32Value" | "google.protobuf.UInt64Value" =>
      Some(@ast.CelType::Uint)
    "google.protobuf.FloatValue" | "google.protobuf.DoubleValue" =>
      Some(@ast.CelType::Double)
    "google.protobuf.StringValue" => Some(@ast.CelType::String)
    "google.protobuf.BytesValue" => Some(@ast.CelType::Bytes)
    "google.protobuf.Timestamp" => Some(@ast.CelType::Timestamp)
    "google.protobuf.Duration" => Some(@ast.CelType::Duration)
    "google.protobuf.Value" => Some(@ast.CelType::Dyn)
    "google.protobuf.ListValue" => Some(@ast.CelType::List(@ast.Dyn))
    "google.protobuf.Struct" => Some(@ast.CelType::Map(@ast.String, @ast.Dyn))
    "google.protobuf.Empty" => Some(@ast.CelType::Map(@ast.String, @ast.Dyn))
    "google.protobuf.Any" => Some(@ast.CelType::Dyn)
    "google.protobuf.FieldMask" =>
      Some(@ast.CelType::Object("google.protobuf.FieldMask"))
    _ => None
  }
}

///|
fn is_nullable_type(t : @ast.CelType) -> Bool {
  match t {
    @ast.Null | @ast.Dyn | @ast.Object(_) | @ast.Timestamp | @ast.Duration =>
      true
    _ => false
  }
}

///|
fn checker_dotted_path(expr : @ast.Expr) -> (String, String, Bool)? {
  match expr.kind {
    @ast.Ident(name) => {
      let root_qualified = name.has_prefix(".")
      let clean = strip_leading_dot(name)
      Some((clean, clean, root_qualified))
    }
    @ast.Select(target, field, false) =>
      match checker_dotted_path(target) {
        Some((root, prefix, root_qualified)) =>
          Some((root, prefix + "." + field, root_qualified))
        None => None
      }
    _ => None
  }
}

///|
fn CheckerState::has_local(self : CheckerState, name : String) -> Bool {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    if self.scopes[i].contains(name) {
      return true
    }
    i = i - 1
  }
  false
}

///|
fn is_known_extension_method(
  ns : String,
  method_name : String,
  arity : Int32,
) -> Bool {
  match ns {
    "math" =>
      match method_name {
        "greatest" | "least" => arity >= 1
        "abs"
        | "sign"
        | "ceil"
        | "floor"
        | "round"
        | "trunc"
        | "isInf"
        | "isNaN"
        | "isFinite"
        | "bitNot" => arity == 1
        "bitAnd" | "bitOr" | "bitXor" | "bitShiftLeft" | "bitShiftRight" =>
          arity == 2
        _ => false
      }
    "base64" =>
      (method_name == "encode" || method_name == "decode") && arity == 1
    "strings" => method_name == "quote" && arity == 1
    "optional" =>
      match method_name {
        "of" | "ofNonZeroValue" => arity == 1
        "none" => arity == 0
        _ => false
      }
    "sets" =>
      match method_name {
        "contains" | "equivalent" | "intersects" => arity == 2
        _ => false
      }
    "lists" => method_name == "range" && arity == 1
    _ => false
  }
}

///|
fn CheckerState::is_extension_namespace_ex(
  self : CheckerState,
  name : String,
  root_qualified : Bool,
) -> Bool {
  match name {
    "math" | "base64" | "strings" | "optional" | "sets" | "lists" =>
      if root_qualified {
        !self.env.vars.contains(name)
      } else {
        self.lookup_var(name) is None
      }
    _ => false
  }
}

///|
fn CheckerState::is_extension_namespace_call_ex(
  self : CheckerState,
  ns : String,
  method_name : String,
  arity : Int32,
  root_qualified : Bool,
) -> Bool {
  if !self.is_extension_namespace_ex(ns, root_qualified) {
    return false
  }
  if self.env.allow_undeclared_vars {
    is_known_extension_method(ns, method_name, arity)
  } else {
    true
  }
}

///|
#derive(Eq)
priv enum IType {
  Exact(@ast.CelType)
  IWrapper(@ast.CelType)
  IList(IType)
  IMap(IType, IType)
  IOptional(IType)
  ITypeOf(IType)
  IAbstract(String, Array[IType])
  IVar(Int32)
}

///|
priv struct CheckerState {
  env : TypeEnv
  scopes : Array[Map[String, @ast.CelType]]
  itype_scopes : Array[Map[String, IType]]
  nullable_scopes : Array[Map[String, Bool]]
  nullable_inner_scopes : Array[Map[String, Bool]]
  nullable_nodes : Map[Int32, Bool]
  nullable_inner_nodes : Map[Int32, Bool]
  node_types : Map[Int32, @ast.CelType]
  node_itypes : Map[Int32, IType]
  tvars : Array[IType?]
  diagnostics : Array[@ast.Diagnostic]
}

///|
fn CheckerState::fresh_tvar(self : CheckerState) -> IType {
  let id = self.tvars.length()
  self.tvars.push(None)
  IVar(id)
}

///|
fn CheckerState::resolve_itype(self : CheckerState, it : IType) -> IType {
  match it {
    IVar(id) if id >= 0 && id < self.tvars.length() =>
      match self.tvars[id] {
        Some(inner) => {
          let res = self.resolve_itype(inner)
          self.tvars[id] = Some(res)
          res
        }
        None => IVar(id)
      }
    IList(el) => IList(self.resolve_itype(el))
    IMap(k, v) => IMap(self.resolve_itype(k), self.resolve_itype(v))
    IOptional(el) => IOptional(self.resolve_itype(el))
    ITypeOf(el) => ITypeOf(self.resolve_itype(el))
    IAbstract(name, ps) =>
      IAbstract(name, ps.map(fn(p) { self.resolve_itype(p) }))
    _ => it
  }
}

///|
fn CheckerState::itype_mentions_var(
  self : CheckerState,
  target_id : Int32,
  it : IType,
) -> Bool {
  match self.resolve_itype(it) {
    IVar(id) => id == target_id
    IList(el) | IOptional(el) | ITypeOf(el) =>
      self.itype_mentions_var(target_id, el)
    IMap(k, v) =>
      self.itype_mentions_var(target_id, k) ||
      self.itype_mentions_var(target_id, v)
    IAbstract(_, ps) => {
      for p in ps {
        if self.itype_mentions_var(target_id, p) {
          return true
        }
      }
      false
    }
    Exact(_) | IWrapper(_) => false
  }
}

///|
fn itype_for_field_kind(kind : @ast.FieldKind) -> IType {
  match kind {
    @ast.FieldKind::Wrapper(s) => IWrapper(s.to_cel_type())
    @ast.FieldKind::Repeated(el) => IList(itype_for_field_kind(el))
    @ast.FieldKind::Map(k, v) =>
      IMap(Exact(k.to_cel_type()), itype_for_field_kind(v))
    other => Exact(other.to_cel_type())
  }
}

///|
fn itype_from_cel(t : @ast.CelType) -> IType {
  match t {
    @ast.List(el) => IList(itype_from_cel(el))
    @ast.Map(k, v) => IMap(itype_from_cel(k), itype_from_cel(v))
    @ast.Optional(el) => IOptional(itype_from_cel(el))
    @ast.Type => ITypeOf(Exact(@ast.Dyn))
    other => Exact(other)
  }
}

///|
fn CheckerState::instantiate_rich(
  self : CheckerState,
  rt : RichType,
  params_map : Map[String, IType],
) -> IType {
  match rt {
    Basic(ct) => itype_from_cel(ct)
    Wrapper(ct) => IWrapper(ct)
    List(el) => IList(self.instantiate_rich(el, params_map))
    Map(k, v) =>
      IMap(
        self.instantiate_rich(k, params_map),
        self.instantiate_rich(v, params_map),
      )
    Optional(el) => IOptional(self.instantiate_rich(el, params_map))
    TypeOf(el) => ITypeOf(self.instantiate_rich(el, params_map))
    Abstract(name, ps) =>
      IAbstract(name, ps.map(fn(p) { self.instantiate_rich(p, params_map) }))
    TypeParam(name) =>
      match params_map.get(name) {
        Some(v) => v
        None => {
          let v = self.fresh_tvar()
          params_map[name] = v
          v
        }
      }
  }
}

///|
fn CheckerState::lower_itype_shallow(
  self : CheckerState,
  it : IType,
) -> @ast.CelType {
  match self.resolve_itype(it) {
    Exact(ct) | IWrapper(ct) => ct
    IList(el) => @ast.List(self.lower_itype_shallow(el))
    IMap(k, v) =>
      @ast.Map(self.lower_itype_shallow(k), self.lower_itype_shallow(v))
    IOptional(el) => @ast.Optional(self.lower_itype_shallow(el))
    ITypeOf(_) => @ast.Type
    IAbstract(_, _) | IVar(_) => @ast.Dyn
  }
}

///|
fn CheckerState::to_rich_type(self : CheckerState, it : IType) -> RichType {
  match self.resolve_itype(it) {
    Exact(ct) => Basic(ct)
    IWrapper(ct) => Wrapper(ct)
    IList(el) => List(self.to_rich_type(el))
    IMap(k, v) => Map(self.to_rich_type(k), self.to_rich_type(v))
    IOptional(el) => Optional(self.to_rich_type(el))
    ITypeOf(el) => TypeOf(self.to_rich_type(el))
    IAbstract(name, ps) =>
      Abstract(name, ps.map(fn(p) { self.to_rich_type(p) }))
    IVar(_) => Basic(@ast.Dyn)
  }
}

///|
fn CheckerState::is_nullable_itype(self : CheckerState, it : IType) -> Bool {
  match self.resolve_itype(it) {
    Exact(ct) => is_nullable_type(ct)
    IWrapper(_) | IOptional(_) | IAbstract(_, _) => true
    _ => false
  }
}

///|
fn CheckerState::join_itype(
  self : CheckerState,
  a_raw : IType,
  b_raw : IType,
) -> IType {
  let a = self.resolve_itype(a_raw)
  let b = self.resolve_itype(b_raw)
  match (a, b) {
    (IVar(ia), IVar(ib)) if ia == ib => IVar(ia)
    (IVar(ia), other) => {
      if !self.itype_mentions_var(ia, other) {
        self.tvars[ia] = Some(other)
      }
      other
    }
    (other, IVar(ib)) => {
      if !self.itype_mentions_var(ib, other) {
        self.tvars[ib] = Some(other)
      }
      other
    }
    (Exact(ca), Exact(cb)) => Exact(unify_types(ca, cb))
    (IWrapper(ca), IWrapper(cb)) =>
      if ca == cb {
        IWrapper(ca)
      } else {
        Exact(@ast.Dyn)
      }
    (IWrapper(ca), Exact(@ast.Null)) | (Exact(@ast.Null), IWrapper(ca)) =>
      IWrapper(ca)
    (IWrapper(ca), Exact(cb)) if ca == cb => IWrapper(ca)
    (Exact(ca), IWrapper(cb)) if ca == cb => IWrapper(cb)
    (Exact(@ast.Null), other) if self.is_nullable_itype(other) => other
    (other, Exact(@ast.Null)) if self.is_nullable_itype(other) => other
    (IList(ea), IList(eb)) => IList(self.join_itype(ea, eb))
    (IMap(ka, va), IMap(kb, vb)) =>
      IMap(self.join_itype(ka, kb), self.join_itype(va, vb))
    (IOptional(ea), IOptional(eb)) => IOptional(self.join_itype(ea, eb))
    (ITypeOf(ea), ITypeOf(eb)) =>
      if self.resolve_itype(ea) == self.resolve_itype(eb) {
        ITypeOf(self.resolve_itype(ea))
      } else {
        ITypeOf(self.join_type_inner(ea, eb))
      }
    (IAbstract(na, pa), IAbstract(nb, pb)) if na == nb &&
      pa.length() == pb.length() => {
      let merged : Array[IType] = []
      for i in 0..<pa.length() {
        merged.push(self.join_itype(pa[i], pb[i]))
      }
      IAbstract(na, merged)
    }
    _ => Exact(@ast.Dyn)
  }
}

///|
fn CheckerState::join_type_inner(
  self : CheckerState,
  a_raw : IType,
  b_raw : IType,
) -> IType {
  let a = self.resolve_itype(a_raw)
  let b = self.resolve_itype(b_raw)
  match (a, b) {
    (IVar(_), _) | (_, IVar(_)) => Exact(@ast.Dyn)
    (Exact(ca), Exact(cb)) if ca == cb => Exact(ca)
    (IList(ea), IList(eb)) =>
      if self.resolve_itype(ea) == self.resolve_itype(eb) {
        IList(self.resolve_itype(ea))
      } else {
        Exact(@ast.Dyn)
      }
    (IMap(ka, va), IMap(kb, vb)) =>
      if self.resolve_itype(ka) == self.resolve_itype(kb) &&
        self.resolve_itype(va) == self.resolve_itype(vb) {
        IMap(self.resolve_itype(ka), self.resolve_itype(va))
      } else {
        Exact(@ast.Dyn)
      }
    (IOptional(ea), IOptional(eb)) =>
      if self.resolve_itype(ea) == self.resolve_itype(eb) {
        IOptional(self.resolve_itype(ea))
      } else {
        Exact(@ast.Dyn)
      }
    (ITypeOf(ea), ITypeOf(eb)) => ITypeOf(self.join_type_inner(ea, eb))
    (IAbstract(na, pa), IAbstract(nb, pb)) if na == nb &&
      pa.length() == pb.length() => {
      let merged : Array[IType] = []
      for i in 0..<pa.length() {
        merged.push(self.join_type_inner(pa[i], pb[i]))
      }
      IAbstract(na, merged)
    }
    _ => Exact(@ast.Dyn)
  }
}

///|
fn CheckerState::match_param_itype(
  self : CheckerState,
  actual_raw : IType,
  expected_raw : IType,
  tparam_vars : Map[Int32, Bool],
) -> Int32? {
  let actual = self.resolve_itype(actual_raw)
  let expected = self.resolve_itype(expected_raw)
  match (actual, expected) {
    (_, IVar(id)) if tparam_vars.get(id).unwrap_or(false) => {
      let already_dyn = actual == Exact(@ast.Dyn)
      self.tvars[id] = Some(actual)
      Some(if already_dyn { 1 } else { 2 })
    }
    (_, Exact(@ast.Dyn)) => Some(0)
    (Exact(@ast.Dyn), _) => Some(1)
    (IVar(id), other) => {
      if !self.itype_mentions_var(id, other) {
        self.tvars[id] = Some(other)
      }
      Some(3)
    }
    (other, IVar(id)) => {
      if !self.itype_mentions_var(id, other) {
        self.tvars[id] = Some(other)
      }
      Some(2)
    }
    (Exact(ca), Exact(cb)) =>
      if ca == cb {
        Some(4)
      } else if is_assignable(ca, cb) {
        Some(2)
      } else {
        None
      }
    (IWrapper(ca), IWrapper(cb)) => if ca == cb { Some(4) } else { None }
    (IWrapper(ca), Exact(cb)) =>
      if ca == cb {
        Some(3)
      } else if is_assignable(ca, cb) {
        Some(2)
      } else {
        None
      }
    (Exact(ca), IWrapper(cb)) =>
      if ca == cb {
        Some(2)
      } else if is_assignable(ca, cb) {
        Some(2)
      } else {
        None
      }
    (Exact(@ast.Null), other) if self.is_nullable_itype(other) => Some(2)
    (IList(ea), IList(eb)) =>
      match self.match_param_itype(ea, eb, tparam_vars) {
        Some(s) => Some(s + 2)
        None => None
      }
    (IMap(ka, va), IMap(kb, vb)) =>
      match
        (
          self.match_param_itype(ka, kb, tparam_vars),
          self.match_param_itype(va, vb, tparam_vars),
        ) {
        (Some(sk), Some(sv)) => Some(sk + sv + 2)
        _ => None
      }
    (IOptional(ea), IOptional(eb)) =>
      match self.match_param_itype(ea, eb, tparam_vars) {
        Some(s) => Some(s + 2)
        None => None
      }
    (ITypeOf(ea), ITypeOf(eb)) =>
      match self.match_param_itype(ea, eb, tparam_vars) {
        Some(s) => Some(s + 2)
        None => None
      }
    (IAbstract(na, pa), IAbstract(nb, pb)) if na == nb &&
      pa.length() == pb.length() => {
      let mut total = 2
      for i in 0..<pa.length() {
        match self.match_param_itype(pa[i], pb[i], tparam_vars) {
          Some(s) => total = total + s
          None => return None
        }
      }
      Some(total)
    }
    _ => None
  }
}

///|
fn CheckerState::push_scope_ex(
  self : CheckerState,
  scope : Map[String, @ast.CelType],
  null_scope : Map[String, Bool],
  null_inner_scope : Map[String, Bool],
) -> Unit {
  self.scopes.push(scope)
  let it_scope : Map[String, IType] = Map([])
  for k, v in scope {
    it_scope[k] = itype_from_cel(v)
  }
  self.itype_scopes.push(it_scope)
  self.nullable_scopes.push(null_scope)
  self.nullable_inner_scopes.push(null_inner_scope)
}

///|
fn CheckerState::push_scope_rich(
  self : CheckerState,
  scope : Map[String, @ast.CelType],
  it_scope : Map[String, IType],
  null_scope : Map[String, Bool],
  null_inner_scope : Map[String, Bool],
) -> Unit {
  self.scopes.push(scope)
  self.itype_scopes.push(it_scope)
  self.nullable_scopes.push(null_scope)
  self.nullable_inner_scopes.push(null_inner_scope)
}

///|
fn CheckerState::push_scope(
  self : CheckerState,
  scope : Map[String, @ast.CelType],
  null_scope : Map[String, Bool],
) -> Unit {
  self.push_scope_ex(scope, null_scope, Map([]))
}

///|
fn CheckerState::pop_scope(self : CheckerState) -> Unit {
  ignore(self.scopes.pop())
  ignore(self.itype_scopes.pop())
  ignore(self.nullable_scopes.pop())
  ignore(self.nullable_inner_scopes.pop())
}

///|
fn CheckerState::lookup_itype(self : CheckerState, name : String) -> IType? {
  let mut i = self.itype_scopes.length() - 1
  while i >= 0 {
    match self.itype_scopes[i].get(name) {
      Some(it) => return Some(self.resolve_itype(it))
      None => i = i - 1
    }
  }
  None
}

///|
fn CheckerState::expr_itype(self : CheckerState, expr : @ast.Expr) -> IType {
  match self.node_itypes.get(expr.id) {
    Some(it) => self.resolve_itype(it)
    None =>
      match self.node_types.get(expr.id) {
        Some(ct) => itype_from_cel(ct)
        None => Exact(@ast.Dyn)
      }
  }
}

///|
fn CheckerState::is_nullable_var(self : CheckerState, name : String) -> Bool {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    if self.scopes[i].contains(name) {
      return self.nullable_scopes[i].get(name).unwrap_or(false)
    }
    i = i - 1
  }
  false
}

///|
fn CheckerState::is_nullable_inner_var(
  self : CheckerState,
  name : String,
) -> Bool {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    if self.scopes[i].contains(name) {
      return self.nullable_inner_scopes[i].get(name).unwrap_or(false)
    }
    i = i - 1
  }
  false
}

///|
fn CheckerState::is_nullable_expr(
  self : CheckerState,
  expr : @ast.Expr,
  ty : @ast.CelType,
) -> Bool {
  is_nullable_type(ty) || self.nullable_nodes.get(expr.id).unwrap_or(false)
}

///|
fn CheckerState::is_nullable_inner_expr(
  self : CheckerState,
  expr : @ast.Expr,
  ty : @ast.CelType,
) -> Bool {
  if self.nullable_inner_nodes.get(expr.id).unwrap_or(false) {
    return true
  }
  match ty {
    @ast.Optional(inner) => inner != @ast.Dyn && is_nullable_type(inner)
    _ => false
  }
}

///|
fn CheckerState::lookup_schema_resolved(
  self : CheckerState,
  type_name : String,
) -> (String, ObjectSchema?) {
  let root_qualified = type_name.has_prefix(".")
  let clean = strip_leading_dot(type_name)
  if root_qualified {
    match self.env.schemas.get(clean) {
      Some(schema) => return (clean, Some(schema))
      None =>
        match self.env.schemas.get(type_name) {
          Some(schema) => return (clean, Some(schema))
          None => return (clean, None)
        }
    }
  }
  for cand in container_candidates(self.env.container, clean) {
    match self.env.schemas.get(cand) {
      Some(schema) => return (cand, Some(schema))
      None => ()
    }
  }
  (clean, None)
}

///|
fn CheckerState::lookup_schema(
  self : CheckerState,
  type_name : String,
) -> ObjectSchema? {
  self.lookup_schema_resolved(type_name).1
}

///|
fn CheckerState::lookup_message_resolved(
  self : CheckerState,
  type_name : String,
) -> (String, @ast.MessageSchema?) {
  let root_qualified = type_name.has_prefix(".")
  let clean = strip_leading_dot(type_name)
  if root_qualified {
    match self.env.registry.messages.get(clean) {
      Some(schema) => return (clean, Some(schema))
      None => return (clean, None)
    }
  }
  for cand in container_candidates(self.env.container, clean) {
    match self.env.registry.messages.get(cand) {
      Some(schema) => return (cand, Some(schema))
      None => ()
    }
  }
  (clean, None)
}

///|
fn CheckerState::lookup_enum_member(
  self : CheckerState,
  full_path : String,
  root_qualified : Bool,
) -> (String, Int64, Bool)? {
  let clean = strip_leading_dot(full_path)
  let cands = if root_qualified {
    [clean]
  } else {
    container_candidates(self.env.container, clean)
  }
  for cand in cands {
    match cand.rev_find(".") {
      Some(dot_idx) => {
        let enum_name = cand[:dot_idx].to_owned()
        let entry_name = cand[dot_idx + 1:].to_owned()
        match self.env.registry.enums.get(enum_name) {
          Some(es) =>
            match es.values.get(entry_name) {
              Some(v) => return Some((enum_name, v, true))
              None => return Some((enum_name, 0L, false))
            }
          None => ()
        }
      }
      None => ()
    }
  }
  None
}

///|
fn CheckerState::lookup_extension(
  self : CheckerState,
  ext_path : String,
  extendee_name : String,
  root_qualified : Bool,
) -> @ast.ExtensionSchema? {
  let clean = strip_leading_dot(ext_path)
  let clean_ext = strip_leading_dot(extendee_name)
  let cands = if root_qualified {
    [clean]
  } else {
    container_candidates(self.env.container, clean)
  }
  for cand in cands {
    match self.env.registry.extensions.get(cand) {
      Some(ext) if ext.extendee == clean_ext => return Some(ext)
      _ => ()
    }
  }
  None
}

///|
fn CheckerState::lookup_message_field(
  self : CheckerState,
  schema : @ast.MessageSchema,
  field : String,
) -> @ast.FieldSchema? {
  match schema.fields.get(field) {
    Some(f) => Some(f)
    None =>
      if field.contains(".") {
        self.lookup_extension(field, schema.name, true).map(fn(e) { e.field })
      } else {
        None
      }
  }
}

///|
fn CheckerState::check_message_field_assign(
  self : CheckerState,
  resolved_name : String,
  schema : @ast.MessageSchema,
  field : String,
  eff_ty : @ast.CelType,
  span : @ast.Span,
) -> Unit {
  match self.lookup_message_field(schema, field) {
    Some(f) => {
      let expected = f.kind.to_cel_type()
      let ok = if eff_ty == @ast.Null {
        f.kind.is_nullable()
      } else {
        is_assignable(eff_ty, expected)
      }
      if !ok {
        self.error(
          "TYPE_MISMATCH",
          "field '\{field}' of '\{resolved_name}' expects \{expected.display()}, got \{eff_ty.display()}",
          span,
        )
      }
    }
    None =>
      self.error(
        "TYPE_UNKNOWN_FIELD",
        "type '\{resolved_name}' has no field '\{field}'",
        span,
      )
  }
}

///|
fn CheckerState::resolve_wkt_name(
  self : CheckerState,
  type_name : String,
) -> (String, @ast.CelType)? {
  let root_qualified = type_name.has_prefix(".")
  let clean = strip_leading_dot(type_name)
  if root_qualified {
    return match well_known_struct_type(clean) {
      Some(t) => Some((clean, t))
      None => None
    }
  }
  for cand in container_candidates(self.env.container, clean) {
    match well_known_struct_type(cand) {
      Some(t) => return Some((cand, t))
      None => ()
    }
  }
  None
}

///|
fn CheckerState::has_declared_var_prefix(
  self : CheckerState,
  full_path : String,
) -> Bool {
  let chars = full_path.to_array()
  let sb = StringBuilder()
  for c in chars {
    if c == '.' {
      if self.env.vars.contains(sb.to_string()) {
        return true
      }
    }
    sb.write_char(c)
  }
  false
}

///|
fn CheckerState::resolve_container_var(
  self : CheckerState,
  name : String,
  root_qualified : Bool,
) -> @ast.CelType? {
  let clean = strip_leading_dot(name)
  if root_qualified {
    return self.env.vars.get(clean)
  }
  for cand in container_candidates(self.env.container, clean) {
    match self.env.vars.get(cand) {
      Some(t) => return Some(t)
      None => ()
    }
  }
  None
}

///|
fn CheckerState::resolve_container_rich_var(
  self : CheckerState,
  name : String,
  root_qualified : Bool,
) -> IType? {
  let clean = strip_leading_dot(name)
  if root_qualified {
    return self.env.rich_vars
      .get(clean)
      .map(fn(rt) { self.instantiate_rich(rt, Map([])) })
  }
  for cand in container_candidates(self.env.container, clean) {
    match self.env.rich_vars.get(cand) {
      Some(rt) => return Some(self.instantiate_rich(rt, Map([])))
      None => ()
    }
  }
  None
}

///|
/// Rejects a struct literal that names the same field twice: a repeated name used to
/// overwrite the earlier value silently.
fn CheckerState::check_duplicate_fields(
  self : CheckerState,
  type_name : String,
  names : Array[String],
  span : @ast.Span,
) -> Unit {
  let seen : Map[String, Bool] = Map([])
  for name in names {
    if seen.contains(name) {
      self.error(
        "TYPE_DUPLICATE_FIELD",
        "duplicate field '\{name}' in '\{strip_leading_dot(type_name)}'",
        span,
      )
    }
    seen[name] = true
  }
}

///|
fn CheckerState::check_wkt_field(
  self : CheckerState,
  wkt_name : String,
  field : String,
  eff_ty : @ast.CelType,
  val_expr : @ast.Expr,
  span : @ast.Span,
) -> Unit {
  match wkt_name {
    "google.protobuf.BoolValue" =>
      if field != "value" {
        self.error(
          "TYPE_UNKNOWN_FIELD",
          "type '\{wkt_name}' has no field '\{field}'",
          span,
        )
      } else if !is_assignable(eff_ty, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "field 'value' of '\{wkt_name}' expects bool, got \{eff_ty.display()}",
          span,
        )
      }
    "google.protobuf.Int32Value" | "google.protobuf.Int64Value" =>
      if field != "value" {
        self.error(
          "TYPE_UNKNOWN_FIELD",
          "type '\{wkt_name}' has no field '\{field}'",
          span,
        )
      } else if !is_assignable(eff_ty, @ast.Int) {
        self.error(
          "TYPE_MISMATCH",
          "field 'value' of '\{wkt_name}' expects int, got \{eff_ty.display()}",
          span,
        )
      }
    "google.protobuf.UInt32Value" | "google.protobuf.UInt64Value" =>
      if field != "value" {
        self.error(
          "TYPE_UNKNOWN_FIELD",
          "type '\{wkt_name}' has no field '\{field}'",
          span,
        )
      } else if !is_assignable(eff_ty, @ast.Uint) {
        self.error(
          "TYPE_MISMATCH",
          "field 'value' of '\{wkt_name}' expects uint, got \{eff_ty.display()}",
          span,
        )
      }
    "google.protobuf.FloatValue" | "google.protobuf.DoubleValue" =>
      if field != "value" {
        self.error(
          "TYPE_UNKNOWN_FIELD",
          "type '\{wkt_name}' has no field '\{field}'",
          span,
        )
      } else if !is_assignable(eff_ty, @ast.Double) {
        self.error(
          "TYPE_MISMATCH",
          "field 'value' of '\{wkt_name}' expects double, got \{eff_ty.display()}",
          span,
        )
      }
    "google.protobuf.StringValue" =>
      if field != "value" {
        self.error(
          "TYPE_UNKNOWN_FIELD",
          "type '\{wkt_name}' has no field '\{field}'",
          span,
        )
      } else if !is_assignable(eff_ty, @ast.String) {
        self.error(
          "TYPE_MISMATCH",
          "field 'value' of '\{wkt_name}' expects string, got \{eff_ty.display()}",
          span,
        )
      }
    "google.protobuf.BytesValue" =>
      if field != "value" {
        self.error(
          "TYPE_UNKNOWN_FIELD",
          "type '\{wkt_name}' has no field '\{field}'",
          span,
        )
      } else if !is_assignable(eff_ty, @ast.Bytes) {
        self.error(
          "TYPE_MISMATCH",
          "field 'value' of '\{wkt_name}' expects bytes, got \{eff_ty.display()}",
          span,
        )
      }
    "google.protobuf.Timestamp" | "google.protobuf.Duration" =>
      match field {
        "seconds" | "nanos" =>
          if !is_assignable(eff_ty, @ast.Int) {
            self.error(
              "TYPE_MISMATCH",
              "field '\{field}' of '\{wkt_name}' expects int, got \{eff_ty.display()}",
              span,
            )
          }
        _ =>
          self.error(
            "TYPE_UNKNOWN_FIELD",
            "type '\{wkt_name}' has no field '\{field}'",
            span,
          )
      }
    "google.protobuf.ListValue" =>
      if field != "values" {
        self.error(
          "TYPE_UNKNOWN_FIELD",
          "type '\{wkt_name}' has no field '\{field}'",
          span,
        )
      } else if !is_assignable(eff_ty, @ast.List(@ast.Dyn)) {
        self.error(
          "TYPE_MISMATCH",
          "field 'values' of '\{wkt_name}' expects list<dyn>, got \{eff_ty.display()}",
          span,
        )
      }
    "google.protobuf.Struct" =>
      if field != "fields" {
        self.error(
          "TYPE_UNKNOWN_FIELD",
          "type '\{wkt_name}' has no field '\{field}'",
          span,
        )
      } else if !is_assignable(eff_ty, @ast.Map(@ast.String, @ast.Dyn)) {
        self.error(
          "TYPE_MISMATCH",
          "field 'fields' of '\{wkt_name}' expects map<string, dyn>, got \{eff_ty.display()}",
          span,
        )
      }
    "google.protobuf.Empty" =>
      self.error(
        "TYPE_UNKNOWN_FIELD",
        "type '\{wkt_name}' has no field '\{field}'",
        span,
      )
    "google.protobuf.Value" =>
      match field {
        "null_value" =>
          if !is_assignable(eff_ty, @ast.Null) &&
            !is_assignable(eff_ty, @ast.Int) {
            self.error(
              "TYPE_MISMATCH",
              "field 'null_value' of '\{wkt_name}' expects null_type or int, got \{eff_ty.display()}",
              span,
            )
          } else {
            match val_expr.kind {
              @ast.Literal(@ast.Literal::Int(n)) if n != 0L =>
                self.error(
                  "TYPE_MISMATCH",
                  "field 'null_value' of '\{wkt_name}' expects null or 0, got \{n}",
                  span,
                )
              @ast.Call(Some(recv), "of", args) if recv.kind ==
                @ast.Ident("optional") &&
                args.length() == 1 =>
                match args[0].kind {
                  @ast.Literal(@ast.Literal::Int(n)) if n != 0L =>
                    self.error(
                      "TYPE_MISMATCH",
                      "field 'null_value' of '\{wkt_name}' expects null or 0, got \{n}",
                      span,
                    )
                  _ => ()
                }
              _ => ()
            }
          }
        "number_value" =>
          if !is_assignable(eff_ty, @ast.Double) &&
            !is_assignable(eff_ty, @ast.Int) {
            self.error(
              "TYPE_MISMATCH",
              "field 'number_value' of '\{wkt_name}' expects double or int, got \{eff_ty.display()}",
              span,
            )
          }
        "string_value" =>
          if !is_assignable(eff_ty, @ast.String) {
            self.error(
              "TYPE_MISMATCH",
              "field 'string_value' of '\{wkt_name}' expects string, got \{eff_ty.display()}",
              span,
            )
          }
        "bool_value" =>
          if !is_assignable(eff_ty, @ast.Bool) {
            self.error(
              "TYPE_MISMATCH",
              "field 'bool_value' of '\{wkt_name}' expects bool, got \{eff_ty.display()}",
              span,
            )
          }
        "struct_value" =>
          if !is_assignable(eff_ty, @ast.Map(@ast.String, @ast.Dyn)) {
            self.error(
              "TYPE_MISMATCH",
              "field 'struct_value' of '\{wkt_name}' expects map<string, dyn>, got \{eff_ty.display()}",
              span,
            )
          }
        "list_value" =>
          if !is_assignable(eff_ty, @ast.List(@ast.Dyn)) {
            self.error(
              "TYPE_MISMATCH",
              "field 'list_value' of '\{wkt_name}' expects list<dyn>, got \{eff_ty.display()}",
              span,
            )
          }
        _ =>
          self.error(
            "TYPE_UNKNOWN_FIELD",
            "type '\{wkt_name}' has no field '\{field}'",
            span,
          )
      }
    "google.protobuf.FieldMask" =>
      if field != "paths" {
        self.error(
          "TYPE_UNKNOWN_FIELD",
          "type '\{wkt_name}' has no field '\{field}'",
          span,
        )
      } else if !is_assignable(eff_ty, @ast.List(@ast.String)) {
        self.error(
          "TYPE_MISMATCH",
          "field 'paths' of '\{wkt_name}' expects list<string>, got \{eff_ty.display()}",
          span,
        )
      }
    "google.protobuf.Any" =>
      match field {
        "type_url" =>
          if !is_assignable(eff_ty, @ast.String) {
            self.error(
              "TYPE_MISMATCH",
              "field 'type_url' of '\{wkt_name}' expects string, got \{eff_ty.display()}",
              span,
            )
          }
        "value" =>
          if !is_assignable(eff_ty, @ast.Bytes) {
            self.error(
              "TYPE_MISMATCH",
              "field 'value' of '\{wkt_name}' expects bytes, got \{eff_ty.display()}",
              span,
            )
          }
        _ =>
          self.error(
            "TYPE_UNKNOWN_FIELD",
            "type '\{wkt_name}' has no field '\{field}'",
            span,
          )
      }
    _ => ()
  }
}

///|
fn CheckerState::error(
  self : CheckerState,
  code : String,
  message : String,
  span : @ast.Span,
) -> Unit {
  self.diagnostics.push(@ast.Diagnostic::new(code, message, span))
}

///|
fn CheckerState::lookup_var(
  self : CheckerState,
  name : String,
) -> @ast.CelType? {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    match self.scopes[i].get(name) {
      Some(ty) => return Some(ty)
      None => i = i - 1
    }
  }
  self.resolve_container_var(name, false)
}

///|
fn CheckerState::check_expr(
  self : CheckerState,
  expr : @ast.Expr,
) -> @ast.CelType {
  let ty = match expr.kind {
    @ast.Literal(lit) =>
      match lit {
        @ast.Literal::Null => @ast.CelType::Null
        @ast.Literal::Bool(_) => @ast.CelType::Bool
        @ast.Literal::Int(_) => @ast.CelType::Int
        @ast.Literal::Uint(_) => @ast.CelType::Uint
        @ast.Literal::Double(_) => @ast.CelType::Double
        @ast.Literal::String(_) => @ast.CelType::String
        @ast.Literal::Bytes(_) => @ast.CelType::Bytes
      }
    @ast.Ident(name) => {
      let root_qualified = name.has_prefix(".")
      let clean = strip_leading_dot(name)
      let found = if root_qualified {
        self.env.vars.get(clean)
      } else {
        self.lookup_var(clean)
      }
      match found {
        Some(t) => {
          if !root_qualified {
            if self.is_nullable_var(clean) {
              self.nullable_nodes[expr.id] = true
            }
            if self.is_nullable_inner_var(clean) {
              self.nullable_inner_nodes[expr.id] = true
            }
            match self.lookup_itype(clean) {
              Some(it) => self.node_itypes[expr.id] = it
              None =>
                self.node_itypes[expr.id] = self
                  .resolve_container_rich_var(clean, false)
                  .unwrap_or(itype_from_cel(t))
            }
          } else {
            self.node_itypes[expr.id] = self
              .resolve_container_rich_var(clean, true)
              .unwrap_or(itype_from_cel(t))
          }
          t
        }
        None =>
          if is_builtin_type_name(clean) {
            let inner_it = match clean {
              "int" => Exact(@ast.Int)
              "uint" => Exact(@ast.Uint)
              "double" => Exact(@ast.Double)
              "bool" => Exact(@ast.Bool)
              "string" => Exact(@ast.String)
              "bytes" => Exact(@ast.Bytes)
              "null_type" => Exact(@ast.Null)
              "list" => IList(self.fresh_tvar())
              "map" => IMap(self.fresh_tvar(), self.fresh_tvar())
              "optional_type" => IOptional(self.fresh_tvar())
              "type" => ITypeOf(self.fresh_tvar())
              _ => Exact(@ast.Dyn)
            }
            self.node_itypes[expr.id] = ITypeOf(inner_it)
            @ast.Type
          } else {
            let (resolved_msg, msg_opt) = self.lookup_message_resolved(name)
            match msg_opt {
              Some(_) => {
                self.node_itypes[expr.id] = ITypeOf(
                  Exact(@ast.Object(resolved_msg)),
                )
                @ast.Type
              }
              None =>
                if self.env.allow_undeclared_vars {
                  self.node_itypes[expr.id] = Exact(@ast.Dyn)
                  @ast.Dyn
                } else {
                  self.error(
                    "TYPE_UNDECLARED_IDENT",
                    "undeclared reference to '\{name}'",
                    expr.span,
                  )
                  self.node_itypes[expr.id] = Exact(@ast.Dyn)
                  @ast.Dyn
                }
            }
          }
      }
    }
    @ast.Unary(op, inner) => {
      let it = self.check_expr(inner)
      match op {
        @ast.Not => {
          if !is_assignable(it, @ast.Bool) {
            self.error(
              "TYPE_MISMATCH",
              "operator '!' requires bool, got \{it.display()}",
              expr.span,
            )
          }
          @ast.Bool
        }
        @ast.Neg =>
          match it {
            @ast.Int => @ast.Int
            @ast.Double => @ast.Double
            @ast.Dyn => @ast.Dyn
            _ => {
              self.error(
                "TYPE_MISMATCH",
                "unary '-' requires int or double, got \{it.display()}",
                expr.span,
              )
              @ast.Dyn
            }
          }
      }
    }
    @ast.Binary(op, lhs, rhs) => self.check_binary(op, lhs, rhs, expr.span)
    @ast.Ternary(cond, then_e, else_e) => {
      let ct = self.check_expr(cond)
      if !is_assignable(ct, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "ternary condition requires bool, got \{ct.display()}",
          cond.span,
        )
      }
      let tt = self.check_expr(then_e)
      let ft = self.check_expr(else_e)
      let t_it = self.expr_itype(then_e)
      let f_it = self.expr_itype(else_e)
      let t_null = self.is_nullable_expr(then_e, tt)
      let f_null = self.is_nullable_expr(else_e, ft)
      let t_null_in = self.is_nullable_inner_expr(then_e, tt)
      let f_null_in = self.is_nullable_inner_expr(else_e, ft)
      if t_null_in || f_null_in {
        self.nullable_inner_nodes[expr.id] = true
      }
      if tt == @ast.Null && f_null {
        self.nullable_nodes[expr.id] = true
        self.node_itypes[expr.id] = f_it
        ft
      } else if ft == @ast.Null && t_null {
        self.nullable_nodes[expr.id] = true
        self.node_itypes[expr.id] = t_it
        tt
      } else if tt != @ast.Dyn &&
        ft != @ast.Dyn &&
        tt != ft &&
        !is_assignable(tt, ft) &&
        !is_assignable(ft, tt) {
        self.error(
          "TYPE_MISMATCH",
          "ternary branches have incompatible types: \{tt.display()} vs \{ft.display()}",
          expr.span,
        )
        @ast.Dyn
      } else {
        if t_null || f_null {
          self.nullable_nodes[expr.id] = true
        }
        let joined_it = self.join_itype(t_it, f_it)
        self.node_itypes[expr.id] = joined_it
        self.lower_itype_shallow(joined_it)
      }
    }
    @ast.Select(target, field, test_only) => {
      // Longest-prefix qualified identifier & well-known type resolution
      if !test_only {
        match checker_dotted_path(expr) {
          Some((root, full_path, root_qualified)) if root_qualified ||
            !self.has_local(root) => {
            if root_qualified {
              match self.env.vars.get(full_path) {
                Some(vty) => {
                  self.node_types[expr.id] = vty
                  return vty
                }
                None => ()
              }
            } else {
              for cand in container_candidates(self.env.container, full_path) {
                match self.env.vars.get(cand) {
                  Some(vty) => {
                    self.node_types[expr.id] = vty
                    return vty
                  }
                  None => ()
                }
                if self.has_declared_var_prefix(cand) {
                  break
                }
              }
            }
            if !self.env.vars.contains(root) &&
              !self.has_declared_var_prefix(full_path) &&
              self.resolve_container_var(root, root_qualified) is None {
              let cands = if root_qualified {
                [full_path]
              } else {
                container_candidates(self.env.container, full_path)
              }
              for cand in cands {
                if cand == "google.protobuf.NullValue" ||
                  cand == "google.protobuf.NullValue.NULL_VALUE" {
                  self.node_types[expr.id] = @ast.Null
                  return @ast.Null
                }
                if well_known_struct_type(cand) is Some(wkt_inner) {
                  self.node_types[expr.id] = @ast.Type
                  self.node_itypes[expr.id] = ITypeOf(itype_from_cel(wkt_inner))
                  return @ast.Type
                }
                match self.env.registry.messages.get(cand) {
                  Some(ms) => {
                    self.node_types[expr.id] = @ast.Type
                    self.node_itypes[expr.id] = ITypeOf(
                      Exact(@ast.Object(ms.name)),
                    )
                    return @ast.Type
                  }
                  None => ()
                }
              }
              match self.lookup_enum_member(full_path, root_qualified) {
                Some((enum_name, _, true)) => {
                  ignore(enum_name)
                  self.node_types[expr.id] = @ast.Int
                  self.node_itypes[expr.id] = Exact(@ast.Int)
                  return @ast.Int
                }
                Some((enum_name, _, false)) => {
                  self.error(
                    "TYPE_UNKNOWN_FIELD",
                    "enum '\{enum_name}' has no member '\{field}'",
                    expr.span,
                  )
                  self.node_types[expr.id] = @ast.Int
                  return @ast.Int
                }
                None => ()
              }
            }
          }
          _ => ()
        }
      }
      let raw_tt = self.check_expr(target)
      let t_it = self.expr_itype(target)
      match t_it {
        IVar(id) => self.tvars[id] = Some(Exact(@ast.Dyn))
        _ => ()
      }
      let (tt, is_opt_recv) = match raw_tt {
        @ast.Optional(inner) => (inner, true)
        other => (other, false)
      }
      match tt {
        @ast.Object(schema_name) =>
          match self.lookup_message_resolved(schema_name) {
            (resolved_msg, Some(msg_schema)) =>
              match self.lookup_message_field(msg_schema, field) {
                Some(f_schema) =>
                  if test_only {
                    @ast.Bool
                  } else {
                    let ft = f_schema.kind.to_cel_type()
                    let f_it = itype_for_field_kind(f_schema.kind)
                    if f_schema.kind.is_nullable() {
                      if is_opt_recv {
                        self.nullable_inner_nodes[expr.id] = true
                      } else {
                        self.nullable_nodes[expr.id] = true
                      }
                    }
                    let out_it = if is_opt_recv {
                      IOptional(f_it)
                    } else {
                      f_it
                    }
                    self.node_itypes[expr.id] = out_it
                    if is_opt_recv {
                      @ast.Optional(ft)
                    } else {
                      ft
                    }
                  }
                None => {
                  self.error(
                    "TYPE_UNKNOWN_FIELD",
                    "type '\{resolved_msg}' has no field '\{field}'",
                    expr.span,
                  )
                  if test_only {
                    @ast.Bool
                  } else if is_opt_recv {
                    @ast.Optional(@ast.Dyn)
                  } else {
                    @ast.Dyn
                  }
                }
              }
            (_, None) =>
              match self.lookup_schema(schema_name) {
                Some(schema) =>
                  match schema.fields.get(field) {
                    Some(ft) =>
                      if test_only {
                        @ast.Bool
                      } else if is_opt_recv {
                        @ast.Optional(ft)
                      } else {
                        ft
                      }
                    None => {
                      self.error(
                        "TYPE_UNKNOWN_FIELD",
                        "type '\{schema_name}' has no field '\{field}'",
                        expr.span,
                      )
                      if test_only {
                        @ast.Bool
                      } else if is_opt_recv {
                        @ast.Optional(@ast.Dyn)
                      } else {
                        @ast.Dyn
                      }
                    }
                  }
                None => {
                  if !self.env.allow_undeclared_vars {
                    self.error(
                      "TYPE_UNKNOWN_SCHEMA",
                      "unregistered object schema '\{schema_name}'",
                      expr.span,
                    )
                  }
                  if test_only {
                    @ast.Bool
                  } else if is_opt_recv {
                    @ast.Optional(@ast.Dyn)
                  } else {
                    @ast.Dyn
                  }
                }
              }
          }
        @ast.Map(k_ty, val_ty) => {
          if k_ty != @ast.String && k_ty != @ast.Dyn {
            self.error(
              "TYPE_MISMATCH",
              "field selection requires string map keys, got map<\{k_ty.display()}, ...>",
              expr.span,
            )
          }
          if test_only {
            @ast.Bool
          } else if is_opt_recv {
            let val_it = match self.resolve_itype(t_it) {
              IOptional(IMap(_, vit)) | IMap(_, vit) => vit
              _ => itype_from_cel(val_ty)
            }
            let out_it = IOptional(val_it)
            self.node_itypes[expr.id] = out_it
            self.lower_itype_shallow(out_it)
          } else {
            let val_it = match self.resolve_itype(t_it) {
              IOptional(IMap(_, vit)) | IMap(_, vit) => vit
              _ => itype_from_cel(val_ty)
            }
            self.node_itypes[expr.id] = val_it
            self.lower_itype_shallow(val_it)
          }
        }
        @ast.Dyn =>
          if test_only {
            @ast.Bool
          } else if is_opt_recv {
            @ast.Optional(@ast.Dyn)
          } else {
            @ast.Dyn
          }
        _ => {
          self.error(
            "TYPE_INVALID_SELECT",
            "cannot select field '\{field}' on type \{raw_tt.display()}",
            expr.span,
          )
          if test_only {
            @ast.Bool
          } else if is_opt_recv {
            @ast.Optional(@ast.Dyn)
          } else {
            @ast.Dyn
          }
        }
      }
    }
    @ast.SelectOpt(target, field) => {
      let raw_tt = self.check_expr(target)
      let t_it = self.expr_itype(target)
      match t_it {
        IVar(id) => self.tvars[id] = Some(Exact(@ast.Dyn))
        _ => ()
      }
      let tt = match raw_tt {
        @ast.Optional(inner) => inner
        other => other
      }
      match tt {
        @ast.Object(schema_name) =>
          match self.lookup_message_resolved(schema_name) {
            (resolved_msg, Some(msg_schema)) =>
              match self.lookup_message_field(msg_schema, field) {
                Some(f_schema) => {
                  let ft = f_schema.kind.to_cel_type()
                  let f_it = itype_for_field_kind(f_schema.kind)
                  if f_schema.kind.is_nullable() {
                    self.nullable_inner_nodes[expr.id] = true
                  }
                  let out_it = IOptional(f_it)
                  self.node_itypes[expr.id] = out_it
                  @ast.Optional(ft)
                }
                None => {
                  self.error(
                    "TYPE_UNKNOWN_FIELD",
                    "type '\{resolved_msg}' has no field '\{field}'",
                    expr.span,
                  )
                  @ast.Optional(@ast.Dyn)
                }
              }
            (_, None) =>
              match self.lookup_schema(schema_name) {
                Some(schema) =>
                  match schema.fields.get(field) {
                    Some(ft) => @ast.Optional(ft)
                    None => {
                      self.error(
                        "TYPE_UNKNOWN_FIELD",
                        "type '\{schema_name}' has no field '\{field}'",
                        expr.span,
                      )
                      @ast.Optional(@ast.Dyn)
                    }
                  }
                None => {
                  if !self.env.allow_undeclared_vars {
                    self.error(
                      "TYPE_UNKNOWN_SCHEMA",
                      "unregistered object schema '\{schema_name}'",
                      expr.span,
                    )
                  }
                  @ast.Optional(@ast.Dyn)
                }
              }
          }
        @ast.Map(k_ty, val_ty) => {
          if k_ty != @ast.String && k_ty != @ast.Dyn {
            self.error(
              "TYPE_MISMATCH",
              "optional field selection requires string map keys, got map<\{k_ty.display()}, ...>",
              expr.span,
            )
          }
          @ast.Optional(val_ty)
        }
        @ast.Dyn => @ast.Optional(@ast.Dyn)
        _ => {
          self.error(
            "TYPE_INVALID_SELECT",
            "cannot optional-select field '\{field}' on type \{raw_tt.display()}",
            expr.span,
          )
          @ast.Optional(@ast.Dyn)
        }
      }
    }
    @ast.Index(target, idx) => {
      let raw_tt = self.check_expr(target)
      let (tt, is_opt_recv) = match raw_tt {
        @ast.Optional(inner) => (inner, true)
        other => (other, false)
      }
      match self.expr_itype(target) {
        IVar(id) => self.tvars[id] = Some(Exact(@ast.Dyn))
        _ => ()
      }
      let it = self.check_expr(idx)
      let t_it = self.expr_itype(target)
      match tt {
        @ast.List(elem) => {
          if it != @ast.Int && it != @ast.Uint && it != @ast.Dyn {
            self.error(
              "TYPE_MISMATCH",
              "list index must be int or uint, got \{it.display()}",
              idx.span,
            )
          }
          let res_elem_it = match self.resolve_itype(t_it) {
            IOptional(IList(el)) | IList(el) => el
            _ => itype_from_cel(elem)
          }
          let out_it = if is_opt_recv {
            IOptional(res_elem_it)
          } else {
            res_elem_it
          }
          self.node_itypes[expr.id] = out_it
          self.lower_itype_shallow(out_it)
        }
        @ast.Map(k, v) => {
          let cross_num_key = it.is_numeric() &&
            (k == @ast.Int || k == @ast.Uint || k == @ast.Dyn)
          if !is_assignable(it, k) && !is_assignable(k, it) && !cross_num_key {
            self.error(
              "TYPE_MISMATCH",
              "map key type mismatch: expected \{k.display()}, got \{it.display()}",
              idx.span,
            )
          }
          let res_val_it = match self.resolve_itype(t_it) {
            IOptional(IMap(_, vit)) | IMap(_, vit) => vit
            _ => itype_from_cel(v)
          }
          let out_it = if is_opt_recv {
            IOptional(res_val_it)
          } else {
            res_val_it
          }
          self.node_itypes[expr.id] = out_it
          self.lower_itype_shallow(out_it)
        }
        @ast.Dyn => if is_opt_recv { @ast.Optional(@ast.Dyn) } else { @ast.Dyn }
        _ => {
          self.error(
            "TYPE_INVALID_INDEX",
            "cannot index into type \{raw_tt.display()}",
            expr.span,
          )
          if is_opt_recv {
            @ast.Optional(@ast.Dyn)
          } else {
            @ast.Dyn
          }
        }
      }
    }
    @ast.IndexOpt(target, idx) => {
      let raw_tt = self.check_expr(target)
      let t_it = self.expr_itype(target)
      match t_it {
        IVar(id) => self.tvars[id] = Some(Exact(@ast.Dyn))
        _ => ()
      }
      let tt = match raw_tt {
        @ast.Optional(inner) => inner
        other => other
      }
      let it = self.check_expr(idx)
      match tt {
        @ast.List(elem) => {
          if it != @ast.Int && it != @ast.Uint && it != @ast.Dyn {
            self.error(
              "TYPE_MISMATCH",
              "optional list index must be int or uint, got \{it.display()}",
              idx.span,
            )
          }
          let res_elem_it = match self.resolve_itype(t_it) {
            IOptional(IList(el)) | IList(el) => el
            _ => itype_from_cel(elem)
          }
          let out_it = IOptional(res_elem_it)
          self.node_itypes[expr.id] = out_it
          self.lower_itype_shallow(out_it)
        }
        @ast.Map(k, v) => {
          let cross_num_key = it.is_numeric() &&
            (k == @ast.Int || k == @ast.Uint || k == @ast.Dyn)
          if !is_assignable(it, k) && !is_assignable(k, it) && !cross_num_key {
            self.error(
              "TYPE_MISMATCH",
              "optional map key type mismatch: expected \{k.display()}, got \{it.display()}",
              idx.span,
            )
          }
          let res_val_it = match self.resolve_itype(t_it) {
            IOptional(IMap(_, vit)) | IMap(_, vit) => vit
            _ => itype_from_cel(v)
          }
          let out_it = IOptional(res_val_it)
          self.node_itypes[expr.id] = out_it
          self.lower_itype_shallow(out_it)
        }
        @ast.Dyn => @ast.Optional(@ast.Dyn)
        _ => {
          self.error(
            "TYPE_INVALID_INDEX",
            "cannot optional-index into type \{raw_tt.display()}",
            expr.span,
          )
          @ast.Optional(@ast.Dyn)
        }
      }
    }
    @ast.List(elems) =>
      if elems.is_empty() {
        let it = IList(self.fresh_tvar())
        self.node_itypes[expr.id] = it
        @ast.List(@ast.Dyn)
      } else {
        ignore(self.check_expr(elems[0]))
        let mut elem_it = self.expr_itype(elems[0])
        for i in 1..<elems.length() {
          ignore(self.check_expr(elems[i]))
          let next_it = self.expr_itype(elems[i])
          elem_it = self.join_itype(elem_it, next_it)
        }
        let list_it = IList(elem_it)
        self.node_itypes[expr.id] = list_it
        self.lower_itype_shallow(list_it)
      }
    @ast.OptList(elems) =>
      if elems.is_empty() {
        let it = IList(self.fresh_tvar())
        self.node_itypes[expr.id] = it
        @ast.List(@ast.Dyn)
      } else {
        let mut elem_it : IType? = None
        for item in elems {
          let raw_ty = self.check_expr(item.1)
          let raw_it = self.expr_itype(item.1)
          let eff_it = if item.0 {
            match self.resolve_itype(raw_it) {
              IOptional(inner) => inner
              Exact(@ast.Dyn) | IVar(_) => Exact(@ast.Dyn)
              _ => {
                self.error(
                  "TYPE_MISMATCH",
                  "optional list element '?' requires optional<T>, got \{raw_ty.display()}",
                  item.1.span,
                )
                Exact(@ast.Dyn)
              }
            }
          } else {
            raw_it
          }
          elem_it = match elem_it {
            None => Some(eff_it)
            Some(prev) => Some(self.join_itype(prev, eff_it))
          }
        }
        let list_it = IList(elem_it.unwrap_or(self.fresh_tvar()))
        self.node_itypes[expr.id] = list_it
        self.lower_itype_shallow(list_it)
      }
    @ast.Map(entries) =>
      if entries.is_empty() {
        let it = IMap(self.fresh_tvar(), self.fresh_tvar())
        self.node_itypes[expr.id] = it
        @ast.Map(@ast.Dyn, @ast.Dyn)
      } else {
        let mut k_ty = self.check_expr(entries[0].0)
        if !k_ty.is_map_key() {
          self.error(
            "TYPE_INVALID_MAP_KEY",
            "illegal CEL map key type: \{k_ty.display()}",
            entries[0].0.span,
          )
        }
        ignore(self.check_expr(entries[0].1))
        let mut k_it = self.expr_itype(entries[0].0)
        let mut v_it = self.expr_itype(entries[0].1)
        for i in 1..<entries.length() {
          let nk = self.check_expr(entries[i].0)
          if !nk.is_map_key() {
            self.error(
              "TYPE_INVALID_MAP_KEY",
              "illegal CEL map key type: \{nk.display()}",
              entries[i].0.span,
            )
          }
          ignore(self.check_expr(entries[i].1))
          k_it = self.join_itype(k_it, self.expr_itype(entries[i].0))
          v_it = self.join_itype(v_it, self.expr_itype(entries[i].1))
          k_ty = nk
        }
        let map_it = IMap(k_it, v_it)
        self.node_itypes[expr.id] = map_it
        self.lower_itype_shallow(map_it)
      }
    @ast.OptMap(entries) =>
      if entries.is_empty() {
        let it = IMap(self.fresh_tvar(), self.fresh_tvar())
        self.node_itypes[expr.id] = it
        @ast.Map(@ast.Dyn, @ast.Dyn)
      } else {
        let mut k_it : IType? = None
        let mut v_it : IType? = None
        for entry in entries {
          let nk = self.check_expr(entry.1)
          if !nk.is_map_key() {
            self.error(
              "TYPE_INVALID_MAP_KEY",
              "illegal CEL map key type: \{nk.display()}",
              entry.1.span,
            )
          }
          let nkit = self.expr_itype(entry.1)
          let raw_v = self.check_expr(entry.2)
          let raw_vit = self.expr_itype(entry.2)
          let nvit = if entry.0 {
            match self.resolve_itype(raw_vit) {
              IOptional(inner) => inner
              Exact(@ast.Dyn) | IVar(_) => Exact(@ast.Dyn)
              _ => {
                self.error(
                  "TYPE_MISMATCH",
                  "optional map entry '?' requires optional<T> value, got \{raw_v.display()}",
                  entry.2.span,
                )
                Exact(@ast.Dyn)
              }
            }
          } else {
            raw_vit
          }
          k_it = match k_it {
            None => Some(nkit)
            Some(prev) => Some(self.join_itype(prev, nkit))
          }
          v_it = match v_it {
            None => Some(nvit)
            Some(prev) => Some(self.join_itype(prev, nvit))
          }
        }
        let map_it = IMap(
          k_it.unwrap_or(self.fresh_tvar()),
          v_it.unwrap_or(self.fresh_tvar()),
        )
        self.node_itypes[expr.id] = map_it
        self.lower_itype_shallow(map_it)
      }
    @ast.Struct(type_name, fields) => {
      let clean_name = strip_leading_dot(type_name)
      self.check_duplicate_fields(
        type_name,
        fields.map(fn(pair) { pair.0 }),
        expr.span,
      )
      match self.resolve_wkt_name(type_name) {
        Some((wkt_name, wkt)) => {
          if wkt_name == "google.protobuf.Value" && fields.length() > 1 {
            self.error(
              "TYPE_INVALID_ONEOF",
              "google.protobuf.Value allows at most one oneof field",
              expr.span,
            )
          }
          for pair in fields {
            let v_ty = self.check_expr(pair.1)
            self.check_wkt_field(wkt_name, pair.0, v_ty, pair.1, pair.1.span)
          }
          self.nullable_nodes[expr.id] = true
          wkt
        }
        None =>
          match self.lookup_message_resolved(type_name) {
            (resolved_msg, Some(msg_schema)) => {
              for pair in fields {
                let v_ty = self.check_expr(pair.1)
                self.check_message_field_assign(
                  resolved_msg,
                  msg_schema,
                  pair.0,
                  v_ty,
                  pair.1.span,
                )
              }
              self.nullable_nodes[expr.id] = true
              @ast.Object(resolved_msg)
            }
            (_, None) => {
              let (resolved_name, schema_opt) = self.lookup_schema_resolved(
                type_name,
              )
              match schema_opt {
                Some(schema) => {
                  for pair in fields {
                    let v_ty = self.check_expr(pair.1)
                    match schema.fields.get(pair.0) {
                      Some(expected) =>
                        if !is_assignable(v_ty, expected) {
                          self.error(
                            "TYPE_MISMATCH",
                            "field '\{pair.0}' of '\{resolved_name}' expects \{expected.display()}, got \{v_ty.display()}",
                            pair.1.span,
                          )
                        }
                      None =>
                        self.error(
                          "TYPE_UNKNOWN_FIELD",
                          "type '\{resolved_name}' has no field '\{pair.0}'",
                          pair.1.span,
                        )
                    }
                  }
                  self.nullable_nodes[expr.id] = true
                  @ast.Object(resolved_name)
                }
                None => {
                  if !self.env.allow_undeclared_vars {
                    self.error(
                      "TYPE_UNKNOWN_SCHEMA",
                      "unregistered object schema '\{clean_name}'",
                      expr.span,
                    )
                  }
                  for pair in fields {
                    ignore(self.check_expr(pair.1))
                  }
                  self.nullable_nodes[expr.id] = true
                  @ast.Object(resolved_name)
                }
              }
            }
          }
      }
    }
    @ast.OptStruct(type_name, fields) => {
      let clean_name = strip_leading_dot(type_name)
      self.check_duplicate_fields(
        type_name,
        fields.map(fn(entry) { entry.1 }),
        expr.span,
      )
      match self.resolve_wkt_name(type_name) {
        Some((wkt_name, wkt)) => {
          if wkt_name == "google.protobuf.Value" && fields.length() > 1 {
            self.error(
              "TYPE_INVALID_ONEOF",
              "google.protobuf.Value allows at most one oneof field",
              expr.span,
            )
          }
          for entry in fields {
            let raw_v = self.check_expr(entry.2)
            let eff_ty = if entry.0 {
              match raw_v {
                @ast.Optional(inner) => inner
                @ast.Dyn => @ast.Dyn
                _ => {
                  self.error(
                    "TYPE_MISMATCH",
                    "optional struct field '?' requires optional<T>, got \{raw_v.display()}",
                    entry.2.span,
                  )
                  @ast.Dyn
                }
              }
            } else {
              raw_v
            }
            self.check_wkt_field(
              wkt_name,
              entry.1,
              eff_ty,
              entry.2,
              entry.2.span,
            )
          }
          self.nullable_nodes[expr.id] = true
          wkt
        }
        None => {
          let (resolved_msg, msg_opt) = self.lookup_message_resolved(type_name)
          let (resolved_name, schema_opt) = if msg_opt is Some(_) {
            (resolved_msg, None)
          } else {
            self.lookup_schema_resolved(type_name)
          }
          if msg_opt is None &&
            schema_opt is None &&
            !self.env.allow_undeclared_vars {
            self.error(
              "TYPE_UNKNOWN_SCHEMA",
              "unregistered object schema '\{clean_name}'",
              expr.span,
            )
          }
          for entry in fields {
            let raw_v = self.check_expr(entry.2)
            let eff_ty = if entry.0 {
              match raw_v {
                @ast.Optional(inner) => inner
                @ast.Dyn => @ast.Dyn
                _ => {
                  self.error(
                    "TYPE_MISMATCH",
                    "optional struct field '?' requires optional<T>, got \{raw_v.display()}",
                    entry.2.span,
                  )
                  @ast.Dyn
                }
              }
            } else {
              raw_v
            }
            match msg_opt {
              Some(msg_schema) =>
                self.check_message_field_assign(
                  resolved_name,
                  msg_schema,
                  entry.1,
                  eff_ty,
                  entry.2.span,
                )
              None =>
                match schema_opt {
                  Some(schema) =>
                    match schema.fields.get(entry.1) {
                      Some(expected) =>
                        if !is_assignable(eff_ty, expected) {
                          self.error(
                            "TYPE_MISMATCH",
                            "field '\{entry.1}' of '\{resolved_name}' expects \{expected.display()}, got \{eff_ty.display()}",
                            entry.2.span,
                          )
                        }
                      None =>
                        self.error(
                          "TYPE_UNKNOWN_FIELD",
                          "type '\{resolved_name}' has no field '\{entry.1}'",
                          entry.2.span,
                        )
                    }
                  None => ()
                }
            }
          }
          self.nullable_nodes[expr.id] = true
          @ast.Object(resolved_name)
        }
      }
    }
    @ast.Call(recv_opt, name, args) =>
      self.check_call(expr.id, recv_opt, name, args, expr.span)
    @ast.Comprehension(comp) => {
      let range_ty = self.check_expr(comp.iter_range)
      let range_it = self.expr_itype(comp.iter_range)
      let (iter_ty, iter_it) = match range_it {
        IList(el) => (self.lower_itype_shallow(el), el)
        IMap(k, _) => (self.lower_itype_shallow(k), k)
        IVar(id) => {
          self.tvars[id] = Some(Exact(@ast.Dyn))
          let inner_it = self.fresh_tvar()
          (@ast.Dyn, inner_it)
        }
        Exact(@ast.Dyn) => (@ast.Dyn, Exact(@ast.Dyn))
        _ => {
          self.error(
            "TYPE_MISMATCH",
            "comprehension target must be list or map, got \{range_ty.display()}",
            comp.iter_range.span,
          )
          (@ast.Dyn, Exact(@ast.Dyn))
        }
      }
      let accu_ty = self.check_expr(comp.accu_init)
      let accu_it = self.expr_itype(comp.accu_init)
      let accu_scope : Map[String, @ast.CelType] = Map([])
      let accu_it_scope : Map[String, IType] = Map([])
      let accu_null_scope : Map[String, Bool] = Map([])
      let accu_null_inner_scope : Map[String, Bool] = Map([])
      accu_scope[comp.accu_var] = accu_ty
      accu_it_scope[comp.accu_var] = accu_it
      if self.is_nullable_expr(comp.accu_init, accu_ty) {
        accu_null_scope[comp.accu_var] = true
      }
      if self.is_nullable_inner_expr(comp.accu_init, accu_ty) {
        accu_null_inner_scope[comp.accu_var] = true
      }
      self.push_scope_rich(
        accu_scope, accu_it_scope, accu_null_scope, accu_null_inner_scope,
      )
      let cond_ty = self.check_expr(comp.loop_condition)
      if !is_assignable(cond_ty, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "comprehension loop condition must be bool, got \{cond_ty.display()}",
          comp.loop_condition.span,
        )
      }
      let iter_scope : Map[String, @ast.CelType] = Map([])
      let iter_it_scope : Map[String, IType] = Map([])
      iter_scope[comp.iter_var] = iter_ty
      iter_it_scope[comp.iter_var] = iter_it
      self.push_scope_rich(iter_scope, iter_it_scope, Map([]), Map([]))
      let step_ty = self.check_expr(comp.loop_step)
      let step_it = self.expr_itype(comp.loop_step)
      if self.is_nullable_expr(comp.loop_step, step_ty) {
        accu_null_scope[comp.accu_var] = true
      }
      if self.is_nullable_inner_expr(comp.loop_step, step_ty) {
        accu_null_inner_scope[comp.accu_var] = true
      }
      self.pop_scope()
      // Update accumulator scope type if refined (e.g. list<T> + list<int> -> list<int>)
      let (refined_accu, refined_accu_it) : (@ast.CelType, IType) = match
        (self.resolve_itype(accu_it), self.resolve_itype(step_it)) {
        (IList(ea), IList(es)) => {
          let joined = IList(self.join_itype(ea, es))
          (self.lower_itype_shallow(joined), joined)
        }
        _ => {
          if !is_assignable(step_ty, accu_ty) &&
            !is_assignable(accu_ty, step_ty) {
            self.error(
              "TYPE_MISMATCH",
              "comprehension step type \{step_ty.display()} incompatible with accumulator type \{accu_ty.display()}",
              comp.loop_step.span,
            )
          }
          (accu_ty, accu_it)
        }
      }
      accu_scope[comp.accu_var] = refined_accu
      accu_it_scope[comp.accu_var] = refined_accu_it
      let res_ty = self.check_expr(comp.result)
      let res_it = self.expr_itype(comp.result)
      self.node_itypes[expr.id] = res_it
      if self.is_nullable_expr(comp.result, res_ty) {
        self.nullable_nodes[expr.id] = true
      }
      if self.is_nullable_inner_expr(comp.result, res_ty) {
        self.nullable_inner_nodes[expr.id] = true
      }
      self.pop_scope()
      res_ty
    }
    @ast.Comprehension2(comp) => {
      let range_ty = self.check_expr(comp.iter_range)
      let range_it = self.expr_itype(comp.iter_range)
      let (iter_ty1, iter_it1, iter_ty2, iter_it2) = match range_it {
        IList(el) =>
          (@ast.CelType::Int, Exact(@ast.Int), self.lower_itype_shallow(el), el)
        IMap(k, v) =>
          (self.lower_itype_shallow(k), k, self.lower_itype_shallow(v), v)
        IVar(id) => {
          self.tvars[id] = Some(Exact(@ast.Dyn))
          (@ast.Dyn, self.fresh_tvar(), @ast.Dyn, self.fresh_tvar())
        }
        Exact(@ast.Dyn) =>
          (@ast.Dyn, Exact(@ast.Dyn), @ast.Dyn, Exact(@ast.Dyn))
        _ => {
          self.error(
            "TYPE_MISMATCH",
            "two-variable comprehension target must be list or map, got \{range_ty.display()}",
            comp.iter_range.span,
          )
          (@ast.Dyn, Exact(@ast.Dyn), @ast.Dyn, Exact(@ast.Dyn))
        }
      }
      let accu_ty = self.check_expr(comp.accu_init)
      let accu_it = self.expr_itype(comp.accu_init)
      let accu_scope : Map[String, @ast.CelType] = Map([])
      let accu_it_scope : Map[String, IType] = Map([])
      let accu_null_scope : Map[String, Bool] = Map([])
      let accu_null_inner_scope : Map[String, Bool] = Map([])
      accu_scope[comp.accu_var] = accu_ty
      accu_it_scope[comp.accu_var] = accu_it
      if self.is_nullable_expr(comp.accu_init, accu_ty) {
        accu_null_scope[comp.accu_var] = true
      }
      if self.is_nullable_inner_expr(comp.accu_init, accu_ty) {
        accu_null_inner_scope[comp.accu_var] = true
      }
      self.push_scope_rich(
        accu_scope, accu_it_scope, accu_null_scope, accu_null_inner_scope,
      )
      let cond_ty = self.check_expr(comp.loop_condition)
      if !is_assignable(cond_ty, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "comprehension loop condition must be bool, got \{cond_ty.display()}",
          comp.loop_condition.span,
        )
      }
      let iter_scope : Map[String, @ast.CelType] = Map([])
      let iter_it_scope : Map[String, IType] = Map([])
      iter_scope[comp.iter_var] = iter_ty1
      iter_scope[comp.iter_var2] = iter_ty2
      iter_it_scope[comp.iter_var] = iter_it1
      iter_it_scope[comp.iter_var2] = iter_it2
      self.push_scope_rich(iter_scope, iter_it_scope, Map([]), Map([]))
      let step_ty = self.check_expr(comp.loop_step)
      let step_it = self.expr_itype(comp.loop_step)
      if self.is_nullable_expr(comp.loop_step, step_ty) {
        accu_null_scope[comp.accu_var] = true
      }
      if self.is_nullable_inner_expr(comp.loop_step, step_ty) {
        accu_null_inner_scope[comp.accu_var] = true
      }
      self.pop_scope()
      let (refined_accu, refined_accu_it) : (@ast.CelType, IType) = match
        (self.resolve_itype(accu_it), self.resolve_itype(step_it)) {
        (IList(ea), IList(es)) => {
          let joined = IList(self.join_itype(ea, es))
          (self.lower_itype_shallow(joined), joined)
        }
        (IMap(ka, va), IMap(ks, vs)) => {
          let joined = IMap(self.join_itype(ka, ks), self.join_itype(va, vs))
          (self.lower_itype_shallow(joined), joined)
        }
        _ => (accu_ty, accu_it)
      }
      accu_scope[comp.accu_var] = refined_accu
      accu_it_scope[comp.accu_var] = refined_accu_it
      let res_ty = self.check_expr(comp.result)
      let res_it = self.expr_itype(comp.result)
      self.node_itypes[expr.id] = res_it
      if self.is_nullable_expr(comp.result, res_ty) {
        self.nullable_nodes[expr.id] = true
      }
      if self.is_nullable_inner_expr(comp.result, res_ty) {
        self.nullable_inner_nodes[expr.id] = true
      }
      self.pop_scope()
      res_ty
    }
  }
  self.node_types[expr.id] = ty
  ty
}

///|
fn CheckerState::check_binary(
  self : CheckerState,
  op : @ast.BinaryOp,
  lhs : @ast.Expr,
  rhs : @ast.Expr,
  span : @ast.Span,
) -> @ast.CelType {
  let lt = self.check_expr(lhs)
  let rt = self.check_expr(rhs)
  match op {
    @ast.And | @ast.Or => {
      if !is_assignable(lt, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' left operand requires bool, got \{lt.display()}",
          lhs.span,
        )
      }
      if !is_assignable(rt, @ast.Bool) {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' right operand requires bool, got \{rt.display()}",
          rhs.span,
        )
      }
      @ast.Bool
    }
    @ast.Eq | @ast.Ne => {
      // Mixing numeric types in a static `==` is accepted for production compatibility;
      // `strict_numeric_equality` turns it into a diagnostic for callers that want the
      // narrower reading. Dynamic (dyn) operands keep cross-numeric equality.
      let allow_mixed_num = !self.env.strict_numeric_equality
      if !allow_mixed_num && lt.is_numeric() && rt.is_numeric() && lt != rt {
        self.error(
          "TYPE_MIXED_NUMERIC_EQUALITY",
          "equality between \{lt.display()} and \{rt.display()} is only defined at runtime; convert one side explicitly",
          span,
        )
      }
      let ok_eq = (lt == @ast.Null && self.is_nullable_expr(rhs, rt)) ||
        (rt == @ast.Null && self.is_nullable_expr(lhs, lt)) ||
        types_eq_compatible(lt, rt, allow_mixed_num)
      if !ok_eq {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' cannot compare \{lt.display()} with \{rt.display()}",
          span,
        )
      }
      @ast.Bool
    }
    @ast.Lt | @ast.Le | @ast.Gt | @ast.Ge => {
      if !is_ordered_type(lt) || !is_ordered_type(rt) {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' does not support \{lt.display()} and \{rt.display()}",
          span,
        )
      } else if lt != @ast.Dyn &&
        rt != @ast.Dyn &&
        lt != rt &&
        (
          !(lt.is_numeric() && rt.is_numeric()) ||
          self.env.strict_numeric_equality
        ) {
        self.error(
          "TYPE_MISMATCH",
          "operator '\{op.symbol()}' cannot compare \{lt.display()} with \{rt.display()}",
          span,
        )
      }
      @ast.Bool
    }
    @ast.In => {
      let allow_mixed_num = !self.env.strict_numeric_equality
      match rt {
        @ast.List(elem) =>
          if !(lt == @ast.Null && is_nullable_type(elem)) &&
            !types_eq_compatible(lt, elem, allow_mixed_num) {
            self.error(
              "TYPE_MISMATCH",
              "operator 'in' left operand \{lt.display()} is incompatible with \{rt.display()}",
              lhs.span,
            )
          }
        @ast.Map(k, _) =>
          if !(lt == @ast.Null && is_nullable_type(k)) &&
            !types_eq_compatible(lt, k, allow_mixed_num) {
            self.error(
              "TYPE_MISMATCH",
              "operator 'in' left operand \{lt.display()} is incompatible with \{rt.display()}",
              lhs.span,
            )
          }
        @ast.Dyn => ()
        _ =>
          self.error(
            "TYPE_MISMATCH",
            "operator 'in' requires list or map on right-hand side, got \{rt.display()}",
            rhs.span,
          )
      }
      @ast.Bool
    }
    @ast.Add =>
      match (lt, rt) {
        (@ast.Int, @ast.Int) => @ast.Int
        (@ast.Uint, @ast.Uint) => @ast.Uint
        (@ast.Double, @ast.Double) => @ast.Double
        (@ast.String, @ast.String) => @ast.String
        (@ast.Bytes, @ast.Bytes) => @ast.Bytes
        (@ast.List(_), @ast.List(_)) =>
          match
            (
              self.resolve_itype(self.expr_itype(lhs)),
              self.resolve_itype(self.expr_itype(rhs)),
            ) {
            (IList(la), IList(lb)) => {
              let joined = IList(self.join_itype(la, lb))
              @ast.List(
                self.lower_itype_shallow(
                  match joined {
                    IList(el) => el
                    _ => Exact(@ast.Dyn)
                  },
                ),
              )
            }
            _ => @ast.List(@ast.Dyn)
          }
        (@ast.Timestamp, @ast.Duration) | (@ast.Duration, @ast.Timestamp) =>
          @ast.Timestamp
        (@ast.Duration, @ast.Duration) => @ast.Duration
        (@ast.Dyn, _) | (_, @ast.Dyn) => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "no matching overload for '+' with (\{lt.display()}, \{rt.display()})",
            span,
          )
          @ast.Dyn
        }
      }
    @ast.Sub =>
      match (lt, rt) {
        (@ast.Int, @ast.Int) => @ast.Int
        (@ast.Uint, @ast.Uint) => @ast.Uint
        (@ast.Double, @ast.Double) => @ast.Double
        (@ast.Timestamp, @ast.Timestamp) => @ast.Duration
        (@ast.Timestamp, @ast.Duration) => @ast.Timestamp
        (@ast.Duration, @ast.Duration) => @ast.Duration
        (@ast.Dyn, _) | (_, @ast.Dyn) => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "no matching overload for '-' with (\{lt.display()}, \{rt.display()})",
            span,
          )
          @ast.Dyn
        }
      }
    @ast.Mul | @ast.Div =>
      match (lt, rt) {
        (@ast.Int, @ast.Int) => @ast.Int
        (@ast.Uint, @ast.Uint) => @ast.Uint
        (@ast.Double, @ast.Double) => @ast.Double
        (@ast.Dyn, _) | (_, @ast.Dyn) => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "no matching overload for '\{op.symbol()}' with (\{lt.display()}, \{rt.display()})",
            span,
          )
          @ast.Dyn
        }
      }
    @ast.Mod =>
      match (lt, rt) {
        (@ast.Int, @ast.Int) => @ast.Int
        (@ast.Uint, @ast.Uint) => @ast.Uint
        (@ast.Dyn, _) | (_, @ast.Dyn) => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "no matching overload for '%' with (\{lt.display()}, \{rt.display()})",
            span,
          )
          @ast.Dyn
        }
      }
  }
}

///|
fn CheckerState::validate_const_regex(
  self : CheckerState,
  pat_expr : @ast.Expr,
) -> Unit {
  match pat_expr.kind {
    @ast.Literal(@ast.String(pat)) =>
      match @regex.Regex::compile(pat) {
        Ok(_) => ()
        Err(e) =>
          self.error(
            "TYPE_INVALID_REGEX",
            "invalid regex literal in matches(): \{Debug::to_repr(e).to_string()}",
            pat_expr.span,
          )
      }
    _ => ()
  }
}

///|
fn CheckerState::check_call(
  self : CheckerState,
  expr_id : Int32,
  recv_opt : @ast.Expr?,
  name : String,
  args : Array[@ast.Expr],
  span : @ast.Span,
) -> @ast.CelType {
  // Handle binding macros (`optMap`, `optFlatMap`, `sortBy`) BEFORE checking args
  // so their bound iteration variable is in scope when checking the body expression.
  match (recv_opt, name) {
    (Some(recv), "optMap") if args.length() == 2 => {
      let rt = self.check_expr(recv)
      let recv_it = self.expr_itype(recv)
      let inner_ty = match rt {
        @ast.Optional(t) => t
        @ast.Dyn => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "optMap() requires optional receiver, got \{rt.display()}",
            span,
          )
          @ast.Dyn
        }
      }
      let inner_it = match self.resolve_itype(recv_it) {
        IOptional(el) => el
        _ => itype_from_cel(inner_ty)
      }
      let var_name = match args[0].kind {
        @ast.Ident(v) if !v.has_prefix(".") => v
        _ => {
          self.error(
            "MACRO_INVALID_ARGS",
            "optMap() first argument must be a simple identifier",
            args[0].span,
          )
          ignore(self.check_expr(args[1]))
          return @ast.Optional(@ast.Dyn)
        }
      }
      let scope : Map[String, @ast.CelType] = Map([])
      let it_scope : Map[String, IType] = Map([])
      let null_scope : Map[String, Bool] = Map([])
      scope[var_name] = inner_ty
      it_scope[var_name] = inner_it
      if self.is_nullable_inner_expr(recv, rt) {
        null_scope[var_name] = true
      }
      self.push_scope_rich(scope, it_scope, null_scope, Map([]))
      let body_ty = self.check_expr(args[1])
      let body_it = self.expr_itype(args[1])
      if self.is_nullable_expr(args[1], body_ty) {
        self.nullable_inner_nodes[expr_id] = true
      }
      self.pop_scope()
      let out_it = IOptional(body_it)
      self.node_itypes[expr_id] = out_it
      return self.lower_itype_shallow(out_it)
    }
    (Some(recv), "optFlatMap") if args.length() == 2 => {
      let rt = self.check_expr(recv)
      let recv_it = self.expr_itype(recv)
      let inner_ty = match rt {
        @ast.Optional(t) => t
        @ast.Dyn => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "optFlatMap() requires optional receiver, got \{rt.display()}",
            span,
          )
          @ast.Dyn
        }
      }
      let inner_it = match self.resolve_itype(recv_it) {
        IOptional(el) => el
        _ => itype_from_cel(inner_ty)
      }
      let var_name = match args[0].kind {
        @ast.Ident(v) if !v.has_prefix(".") => v
        _ => {
          self.error(
            "MACRO_INVALID_ARGS",
            "optFlatMap() first argument must be a simple identifier",
            args[0].span,
          )
          ignore(self.check_expr(args[1]))
          return @ast.Optional(@ast.Dyn)
        }
      }
      let scope : Map[String, @ast.CelType] = Map([])
      let it_scope : Map[String, IType] = Map([])
      let null_scope : Map[String, Bool] = Map([])
      scope[var_name] = inner_ty
      it_scope[var_name] = inner_it
      if self.is_nullable_inner_expr(recv, rt) {
        null_scope[var_name] = true
      }
      self.push_scope_rich(scope, it_scope, null_scope, Map([]))
      let body_ty = self.check_expr(args[1])
      let body_it = self.expr_itype(args[1])
      if self.is_nullable_inner_expr(args[1], body_ty) {
        self.nullable_inner_nodes[expr_id] = true
      }
      self.pop_scope()
      return match self.resolve_itype(body_it) {
        IOptional(u) => {
          let out_it = IOptional(u)
          self.node_itypes[expr_id] = out_it
          self.lower_itype_shallow(out_it)
        }
        _ =>
          match body_ty {
            @ast.Optional(u) => @ast.Optional(u)
            @ast.Dyn => @ast.Optional(@ast.Dyn)
            _ => {
              self.error(
                "TYPE_MISMATCH",
                "optFlatMap() body must return optional<T>, got \{body_ty.display()}",
                args[1].span,
              )
              @ast.Optional(@ast.Dyn)
            }
          }
      }
    }
    (Some(recv), "sortBy") if args.length() == 2 => {
      let rt = self.check_expr(recv)
      let elem_ty = match rt {
        @ast.List(elem) => elem
        @ast.Dyn => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "sortBy() requires list receiver, got \{rt.display()}",
            span,
          )
          @ast.Dyn
        }
      }
      let var_name = match args[0].kind {
        @ast.Ident(v) if !v.has_prefix(".") => v
        _ => {
          self.error(
            "MACRO_INVALID_ARGS",
            "sortBy() first argument must be a simple identifier",
            args[0].span,
          )
          return @ast.List(elem_ty)
        }
      }
      let scope : Map[String, @ast.CelType] = Map([])
      scope[var_name] = elem_ty
      self.push_scope(scope, Map([]))
      let key_ty = self.check_expr(args[1])
      self.pop_scope()
      if !is_ordered_type(key_ty) {
        self.error(
          "TYPE_MISMATCH",
          "sortBy() key must be comparable, got \{key_ty.display()}",
          args[1].span,
        )
      }
      return @ast.List(elem_ty)
    }
    (Some(recv), "@block") if recv.kind == @ast.Ident("cel") &&
      args.length() == 2 =>
      match args[0].kind {
        @ast.List(slots) => {
          let block_scope : Map[String, @ast.CelType] = Map([])
          let block_it_scope : Map[String, IType] = Map([])
          let block_null_scope : Map[String, Bool] = Map([])
          let block_null_inner_scope : Map[String, Bool] = Map([])
          self.push_scope_rich(
            block_scope, block_it_scope, block_null_scope, block_null_inner_scope,
          )
          for i in 0..<slots.length() {
            let slot_expr = slots[i]
            let slot_ty = self.check_expr(slot_expr)
            let slot_it = self.expr_itype(slot_expr)
            let slot_name = "@index" + i.to_string()
            block_scope[slot_name] = slot_ty
            block_it_scope[slot_name] = slot_it
            if self.is_nullable_expr(slot_expr, slot_ty) {
              block_null_scope[slot_name] = true
            }
            if self.is_nullable_inner_expr(slot_expr, slot_ty) {
              block_null_inner_scope[slot_name] = true
            }
          }
          self.node_types[recv.id] = @ast.Dyn
          self.node_types[args[0].id] = @ast.List(@ast.Dyn)
          let body_ty = self.check_expr(args[1])
          let body_it = self.expr_itype(args[1])
          self.node_itypes[expr_id] = body_it
          if self.is_nullable_expr(args[1], body_ty) {
            self.nullable_nodes[expr_id] = true
          }
          if self.is_nullable_inner_expr(args[1], body_ty) {
            self.nullable_inner_nodes[expr_id] = true
          }
          self.pop_scope()
          return body_ty
        }
        _ => {
          self.error(
            "MACRO_INVALID_ARGS",
            "cel.block() expects a list literal as first argument",
            args[0].span,
          )
          return @ast.Dyn
        }
      }
    (Some(recv), "hasExt" | "getExt") if recv.kind == @ast.Ident("proto") &&
      args.length() == 2 &&
      !self.has_local("proto") &&
      self.lookup_var("proto") is None => {
      let msg_ty = self.check_expr(args[0])
      let ext_opt = match checker_dotted_path(args[1]) {
        Some((_, ext_path, root_q)) =>
          match msg_ty {
            @ast.Object(mname) => self.lookup_extension(ext_path, mname, root_q)
            _ => None
          }
        None => None
      }
      match ext_opt {
        Some(ext) => {
          self.node_types[recv.id] = @ast.Dyn
          self.node_types[args[1].id] = ext.field.kind.to_cel_type()
          if name == "hasExt" {
            self.node_itypes[expr_id] = Exact(@ast.Bool)
            return @ast.Bool
          } else {
            let ft = ext.field.kind.to_cel_type()
            let f_it = itype_for_field_kind(ext.field.kind)
            if ext.field.kind.is_nullable() {
              self.nullable_nodes[expr_id] = true
            }
            self.node_itypes[expr_id] = f_it
            return ft
          }
        }
        None => {
          self.error(
            "TYPE_UNKNOWN_FIELD",
            "unknown proto2 extension in proto.\{name}()",
            args[1].span,
          )
          return if name == "hasExt" { @ast.Bool } else { @ast.Dyn }
        }
      }
    }
    _ => ()
  }
  let arg_types = args.map(fn(a) { self.check_expr(a) })
  match recv_opt {
    Some(recv) => {
      // Handle namespaced extension calls only if not shadowed by a declared/local variable
      // (and in allow_undeclared_vars mode, only for known extension method calls).
      match recv.kind {
        @ast.Ident(raw_ns) => {
          let ns = strip_leading_dot(raw_ns)
          let root_qualified = raw_ns.has_prefix(".")
          if self.is_extension_namespace_call_ex(
              ns,
              name,
              arg_types.length(),
              root_qualified,
            ) {
            match ns {
              "math" => return self.check_math_call(name, args, arg_types, span)
              "base64" => return self.check_base64_call(name, arg_types, span)
              "strings" =>
                match name {
                  "quote" if arg_types.length() == 1 => {
                    if !is_assignable(arg_types[0], @ast.String) {
                      self.error(
                        "TYPE_NO_OVERLOAD", "strings.quote() expects string", span,
                      )
                    }
                    return @ast.String
                  }
                  _ => {
                    self.error(
                      "TYPE_UNKNOWN_FUNCTION",
                      "unknown strings function 'strings.\{name}'",
                      span,
                    )
                    return @ast.String
                  }
                }
              "optional" =>
                match name {
                  "of" | "ofNonZeroValue" if arg_types.length() == 1 => {
                    if self.is_nullable_expr(args[0], arg_types[0]) {
                      self.nullable_inner_nodes[expr_id] = true
                    }
                    let arg_it = self.expr_itype(args[0])
                    let res_it = IOptional(arg_it)
                    self.node_itypes[expr_id] = res_it
                    return self.lower_itype_shallow(res_it)
                  }
                  "none" if arg_types.is_empty() => {
                    let res_it = IOptional(self.fresh_tvar())
                    self.node_itypes[expr_id] = res_it
                    return @ast.Optional(@ast.Dyn)
                  }
                  _ => {
                    self.error(
                      "TYPE_UNKNOWN_FUNCTION",
                      "unknown optional function 'optional.\{name}'",
                      span,
                    )
                    return @ast.Optional(@ast.Dyn)
                  }
                }
              "sets" =>
                match name {
                  "contains" | "equivalent" | "intersects" if arg_types.length() ==
                    2 => {
                    if !is_assignable(arg_types[0], @ast.List(@ast.Dyn)) ||
                      !is_assignable(arg_types[1], @ast.List(@ast.Dyn)) {
                      self.error(
                        "TYPE_NO_OVERLOAD",
                        "sets.\{name}() requires (list, list)",
                        span,
                      )
                    }
                    return @ast.Bool
                  }
                  _ => {
                    self.error(
                      "TYPE_UNKNOWN_FUNCTION",
                      "unknown sets function 'sets.\{name}'",
                      span,
                    )
                    return @ast.Bool
                  }
                }
              "lists" =>
                match name {
                  "range" if arg_types.length() == 1 => {
                    if !is_assignable(arg_types[0], @ast.Int) {
                      self.error(
                        "TYPE_NO_OVERLOAD", "lists.range() expects int", span,
                      )
                    }
                    return @ast.List(@ast.Int)
                  }
                  _ => {
                    self.error(
                      "TYPE_UNKNOWN_FUNCTION",
                      "unknown lists function 'lists.\{name}'",
                      span,
                    )
                    return @ast.List(@ast.Dyn)
                  }
                }
              _ => ()
            }
          }
        }
        _ => ()
      }
      let rt = self.check_expr(recv)
      match name {
        "size" if arg_types.is_empty() => {
          match rt {
            @ast.String
            | @ast.Bytes
            | @ast.List(_)
            | @ast.Map(_, _)
            | @ast.Dyn => ()
            _ =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "size() not supported on \{rt.display()}",
                span,
              )
          }
          @ast.Int
        }
        "contains" | "startsWith" | "endsWith" if arg_types.length() == 1 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() expects (string, string), got (\{rt.display()}, \{arg_types[0].display()})",
              span,
            )
          }
          @ast.Bool
        }
        "matches" if arg_types.length() == 1 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD", "matches() expects (string, string)", span,
            )
          }
          self.validate_const_regex(args[0])
          @ast.Bool
        }
        // Timestamp & Duration accessors
        "getFullYear"
        | "getMonth"
        | "getDate"
        | "getDayOfMonth"
        | "getDayOfYear"
        | "getDayOfWeek" => {
          if !is_assignable(rt, @ast.Timestamp) || arg_types.length() > 1 {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() requires timestamp receiver and 0 or 1 timezone string",
              span,
            )
          } else if arg_types.length() == 1 &&
            !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_MISMATCH",
              "timezone argument must be string",
              args[0].span,
            )
          }
          @ast.Int
        }
        "getHours" | "getMinutes" | "getSeconds" | "getMilliseconds" => {
          if rt == @ast.Duration {
            if !arg_types.is_empty() {
              self.error(
                "TYPE_NO_OVERLOAD",
                "\{name}() on duration takes 0 arguments",
                span,
              )
            }
          } else if is_assignable(rt, @ast.Timestamp) {
            if arg_types.length() > 1 {
              self.error(
                "TYPE_NO_OVERLOAD",
                "\{name}() requires timestamp receiver and 0 or 1 timezone string",
                span,
              )
            } else if arg_types.length() == 1 &&
              !is_assignable(arg_types[0], @ast.String) {
              self.error(
                "TYPE_MISMATCH",
                "timezone argument must be string",
                args[0].span,
              )
            }
          } else {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() requires timestamp or duration receiver",
              span,
            )
          }
          @ast.Int
        }
        // CEL strings & lists extension methods
        "lowerAscii" | "upperAscii" | "trim" if arg_types.is_empty() => {
          if !is_assignable(rt, @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() requires string receiver",
              span,
            )
          }
          @ast.String
        }
        "reverse" if arg_types.is_empty() =>
          match rt {
            @ast.String => @ast.String
            @ast.List(elem) => @ast.List(elem)
            @ast.Dyn => @ast.Dyn
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD", "reverse() requires string or list receiver",
                span,
              )
              @ast.Dyn
            }
          }
        "format" if arg_types.length() == 1 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.List(@ast.Dyn)) {
            self.error(
              "TYPE_NO_OVERLOAD", "format() expects string.format(list)", span,
            )
          }
          @ast.String
        }
        "slice" if arg_types.length() == 2 => {
          let elem = match rt {
            @ast.List(e) => e
            @ast.Dyn => @ast.Dyn
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD", "slice() requires list receiver", span,
              )
              @ast.Dyn
            }
          }
          if !is_assignable(arg_types[0], @ast.Int) ||
            !is_assignable(arg_types[1], @ast.Int) {
            self.error(
              "TYPE_NO_OVERLOAD", "slice() expects (int, int) bounds", span,
            )
          }
          @ast.List(elem)
        }
        "flatten" if arg_types.length() <= 1 => {
          match rt {
            @ast.List(_) | @ast.Dyn => ()
            _ =>
              self.error(
                "TYPE_NO_OVERLOAD", "flatten() requires list receiver", span,
              )
          }
          if arg_types.length() == 1 && !is_assignable(arg_types[0], @ast.Int) {
            self.error("TYPE_NO_OVERLOAD", "flatten() depth must be int", span)
          }
          @ast.List(@ast.Dyn)
        }
        "distinct" if arg_types.is_empty() =>
          match rt {
            @ast.List(e) => @ast.List(e)
            @ast.Dyn => @ast.List(@ast.Dyn)
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD", "distinct() requires list receiver", span,
              )
              @ast.List(@ast.Dyn)
            }
          }
        "sort" if arg_types.is_empty() =>
          match rt {
            @ast.List(e) => {
              if !is_ordered_type(e) {
                self.error(
                  "TYPE_MISMATCH",
                  "sort() requires comparable element type, got list<\{e.display()}>",
                  span,
                )
              }
              @ast.List(e)
            }
            @ast.Dyn => @ast.List(@ast.Dyn)
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD", "sort() requires list receiver", span,
              )
              @ast.List(@ast.Dyn)
            }
          }
        "charAt" if arg_types.length() == 1 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.Int) {
            self.error(
              "TYPE_NO_OVERLOAD", "charAt() expects string.charAt(int)", span,
            )
          }
          @ast.String
        }
        "indexOf" | "lastIndexOf" if arg_types.length() == 1 ||
          arg_types.length() == 2 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) ||
            (arg_types.length() == 2 && !is_assignable(arg_types[1], @ast.Int)) {
            self.error(
              "TYPE_NO_OVERLOAD",
              "\{name}() expects string.\{name}(string[, int])",
              span,
            )
          }
          @ast.Int
        }
        "substring" if arg_types.length() == 1 || arg_types.length() == 2 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.Int) ||
            (arg_types.length() == 2 && !is_assignable(arg_types[1], @ast.Int)) {
            self.error(
              "TYPE_NO_OVERLOAD", "substring() expects string receiver and int bounds",
              span,
            )
          }
          @ast.String
        }
        "replace" if arg_types.length() == 2 || arg_types.length() == 3 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) ||
            !is_assignable(arg_types[1], @ast.String) ||
            (arg_types.length() == 3 && !is_assignable(arg_types[2], @ast.Int)) {
            self.error(
              "TYPE_NO_OVERLOAD", "replace() expects string.replace(string, string[, int])",
              span,
            )
          }
          @ast.String
        }
        "split" if arg_types.length() == 1 || arg_types.length() == 2 => {
          if !is_assignable(rt, @ast.String) ||
            !is_assignable(arg_types[0], @ast.String) ||
            (arg_types.length() == 2 && !is_assignable(arg_types[1], @ast.Int)) {
            self.error(
              "TYPE_NO_OVERLOAD", "split() expects string.split(string[, int])",
              span,
            )
          }
          @ast.List(@ast.String)
        }
        "join" if arg_types.length() <= 1 => {
          if !is_assignable(rt, @ast.List(@ast.String)) ||
            (
              arg_types.length() == 1 &&
              !is_assignable(arg_types[0], @ast.String)
            ) {
            self.error(
              "TYPE_NO_OVERLOAD", "join() requires list<string> receiver and optional string separator",
              span,
            )
          }
          @ast.String
        }
        // CEL optional extension methods
        "hasValue" if arg_types.is_empty() => {
          match rt {
            @ast.Optional(_) | @ast.Dyn => ()
            _ =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "hasValue() requires optional receiver, got \{rt.display()}",
                span,
              )
          }
          @ast.Bool
        }
        "value" if arg_types.is_empty() =>
          match rt {
            @ast.Optional(inner) => {
              if self.is_nullable_inner_expr(recv, rt) {
                self.nullable_nodes[expr_id] = true
              }
              inner
            }
            @ast.Dyn => @ast.Dyn
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD",
                "value() requires optional receiver, got \{rt.display()}",
                span,
              )
              @ast.Dyn
            }
          }
        "or" if arg_types.length() == 1 => {
          let lhs_in = self.is_nullable_inner_expr(recv, rt)
          let rhs_in = self.is_nullable_inner_expr(args[0], arg_types[0])
          match (rt, arg_types[0]) {
            (@ast.Optional(a), @ast.Optional(b)) => {
              let compat = types_compatible(a, b) ||
                (a == @ast.Null && rhs_in) ||
                (b == @ast.Null && lhs_in)
              if !compat {
                self.error(
                  "TYPE_MISMATCH",
                  "or() incompatible optional types: optional<\{a.display()}> vs optional<\{b.display()}>",
                  span,
                )
                @ast.Optional(@ast.Dyn)
              } else {
                if lhs_in || rhs_in {
                  self.nullable_inner_nodes[expr_id] = true
                }
                if a == @ast.Dyn {
                  @ast.Optional(b)
                } else if b == @ast.Dyn {
                  @ast.Optional(a)
                } else if a == @ast.Null && rhs_in {
                  @ast.Optional(b)
                } else if b == @ast.Null && lhs_in {
                  @ast.Optional(a)
                } else {
                  @ast.Optional(unify_types(a, b))
                }
              }
            }
            (@ast.Optional(a), @ast.Dyn) | (@ast.Dyn, @ast.Optional(a)) => {
              if lhs_in || rhs_in {
                self.nullable_inner_nodes[expr_id] = true
              }
              @ast.Optional(a)
            }
            (@ast.Dyn, @ast.Dyn) => @ast.Optional(@ast.Dyn)
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD", "or() requires (optional<T>, optional<T>)", span,
              )
              @ast.Optional(@ast.Dyn)
            }
          }
        }
        "orValue" if arg_types.length() == 1 => {
          let recv_in = self.is_nullable_inner_expr(recv, rt)
          let arg_null = self.is_nullable_expr(args[0], arg_types[0])
          match rt {
            @ast.Optional(@ast.Dyn) => {
              if recv_in || arg_null {
                self.nullable_nodes[expr_id] = true
              }
              arg_types[0]
            }
            @ast.Optional(inner) => {
              let compat = types_compatible(inner, arg_types[0]) ||
                (inner == @ast.Null && arg_null) ||
                (arg_types[0] == @ast.Null && recv_in)
              if !compat {
                self.error(
                  "TYPE_MISMATCH",
                  "orValue() expects \{inner.display()}, got \{arg_types[0].display()}",
                  span,
                )
                @ast.Dyn
              } else {
                if recv_in || arg_null {
                  self.nullable_nodes[expr_id] = true
                }
                if inner == @ast.Null && arg_null {
                  arg_types[0]
                } else if arg_types[0] == @ast.Null && recv_in {
                  inner
                } else {
                  unify_types(inner, arg_types[0])
                }
              }
            }
            @ast.Dyn => {
              if arg_null {
                self.nullable_nodes[expr_id] = true
              }
              arg_types[0]
            }
            _ => {
              self.error(
                "TYPE_NO_OVERLOAD",
                "orValue() requires optional receiver, got \{rt.display()}",
                span,
              )
              arg_types[0]
            }
          }
        }
        _ => {
          let full_args : Array[@ast.CelType] = [rt]
          for t in arg_types {
            full_args.push(t)
          }
          let full_its : Array[IType] = [self.expr_itype(recv)]
          for a in args {
            full_its.push(self.expr_itype(a))
          }
          return self.check_custom_overloads(
            expr_id, name, full_its, full_args, true, rt, span,
          )
        }
      }
    }
    None =>
      match name {
        "__not_strictly_false__" if arg_types.length() == 1 => @ast.Bool
        "__map_insert__" if arg_types.length() == 3 =>
          match arg_types[0] {
            @ast.Map(k, v) => {
              let nk = if k == @ast.Dyn {
                arg_types[1]
              } else {
                unify_types(k, arg_types[1])
              }
              let nv = if v == @ast.Dyn {
                arg_types[2]
              } else {
                unify_types(v, arg_types[2])
              }
              @ast.Map(nk, nv)
            }
            _ => @ast.Map(arg_types[1], arg_types[2])
          }
        "size" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.String
            | @ast.Bytes
            | @ast.List(_)
            | @ast.Map(_, _)
            | @ast.Dyn => ()
            _ =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "size() does not accept \{arg_types[0].display()}",
                span,
              )
          }
          @ast.Int
        }
        "matches" if arg_types.length() == 2 => {
          if !is_assignable(arg_types[0], @ast.String) ||
            !is_assignable(arg_types[1], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD", "matches(string, string) type mismatch", span,
            )
          }
          self.validate_const_regex(args[1])
          @ast.Bool
        }
        "int" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Int
            | @ast.Uint
            | @ast.Double
            | @ast.String
            | @ast.Timestamp
            | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "int() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Int
        }
        "uint" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Uint | @ast.Int | @ast.Double | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "uint() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Uint
        }
        "double" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Double | @ast.Int | @ast.Uint | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "double() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Double
        }
        "string" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.String
            | @ast.Bool
            | @ast.Int
            | @ast.Uint
            | @ast.Double
            | @ast.Bytes
            | @ast.Timestamp
            | @ast.Duration
            | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "string() does not accept \{other.display()}",
                span,
              )
          }
          @ast.String
        }
        "bytes" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Bytes | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "bytes() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Bytes
        }
        "bool" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Bool | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "bool() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Bool
        }
        "timestamp" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Timestamp | @ast.String | @ast.Int | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "timestamp() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Timestamp
        }
        "duration" if arg_types.length() == 1 => {
          match arg_types[0] {
            @ast.Duration | @ast.String | @ast.Dyn => ()
            other =>
              self.error(
                "TYPE_NO_OVERLOAD",
                "duration() does not accept \{other.display()}",
                span,
              )
          }
          @ast.Duration
        }
        "type" if arg_types.length() == 1 => {
          self.node_itypes[expr_id] = ITypeOf(self.expr_itype(args[0]))
          @ast.Type
        }
        "dyn" if arg_types.length() == 1 => @ast.Dyn
        "strings.quote" if arg_types.length() == 1 => {
          if !is_assignable(arg_types[0], @ast.String) {
            self.error(
              "TYPE_NO_OVERLOAD", "strings.quote() expects string", span,
            )
          }
          @ast.String
        }
        _ => {
          let arg_its : Array[IType] = args.map(fn(a) { self.expr_itype(a) })
          return self.check_custom_overloads(
            expr_id,
            name,
            arg_its,
            arg_types,
            false,
            @ast.Dyn,
            span,
          )
        }
      }
  }
}

///|
fn CheckerState::check_custom_overloads(
  self : CheckerState,
  expr_id : Int32,
  name : String,
  actual_its : Array[IType],
  actual_cel : Array[@ast.CelType],
  is_method : Bool,
  recv_cel : @ast.CelType,
  span : @ast.Span,
) -> @ast.CelType {
  let candidates : Array[RichFuncSignature] = []
  match self.env.rich_functions.get(name) {
    Some(rsigs) =>
      for rsig in rsigs {
        if rsig.is_instance == is_method &&
          rsig.params.length() == actual_its.length() {
          candidates.push(rsig)
        }
      }
    None => ()
  }
  match self.env.functions.get(name) {
    Some(sigs) =>
      for sig in sigs {
        if sig.params.length() == actual_cel.length() {
          candidates.push({
            params: sig.params.map(cel_to_rich_type),
            result: cel_to_rich_type(sig.result),
            is_instance: is_method,
          })
        }
      }
    None => ()
  }
  let declared_any = self.env.rich_functions.contains(name) ||
    self.env.functions.contains(name)
  if !declared_any {
    if is_method {
      self.error(
        "TYPE_UNKNOWN_FUNCTION",
        "unknown method '\{name}' on type \{recv_cel.display()}",
        span,
      )
    } else {
      self.error("TYPE_UNKNOWN_FUNCTION", "undeclared function '\{name}'", span)
    }
    return @ast.Dyn
  }
  let mut best_score : Int32 = -1
  let mut best_tvars : Array[IType?]? = None
  let mut best_res : IType? = None
  for cand in candidates {
    let saved_tvars = self.tvars.copy()
    let params_map : Map[String, IType] = Map([])
    let expected_its = cand.params.map(fn(p) {
      self.instantiate_rich(p, params_map)
    })
    let res_it = self.instantiate_rich(cand.result, params_map)
    let tparam_vars : Map[Int32, Bool] = Map([])
    for _, it in params_map {
      match it {
        IVar(id) => tparam_vars[id] = true
        _ => ()
      }
    }
    let mut total_score : Int32 = 0
    let mut all_ok = true
    for i in 0..<expected_its.length() {
      match
        self.match_param_itype(actual_its[i], expected_its[i], tparam_vars) {
        Some(s) => total_score = total_score + s
        None => {
          all_ok = false
          break
        }
      }
    }
    if all_ok && total_score > best_score {
      best_score = total_score
      best_tvars = Some(self.tvars.copy())
      best_res = Some(res_it)
    }
    while self.tvars.length() > saved_tvars.length() {
      ignore(self.tvars.pop())
    }
    for i in 0..<saved_tvars.length() {
      self.tvars[i] = saved_tvars[i]
    }
  }
  match (best_tvars, best_res) {
    (Some(win_tvars), Some(win_res)) => {
      while self.tvars.length() > win_tvars.length() {
        ignore(self.tvars.pop())
      }
      for i in 0..<self.tvars.length() {
        self.tvars[i] = win_tvars[i]
      }
      while self.tvars.length() < win_tvars.length() {
        self.tvars.push(win_tvars[self.tvars.length()])
      }
      let resolved_res = self.resolve_itype(win_res)
      self.node_itypes[expr_id] = resolved_res
      self.lower_itype_shallow(resolved_res)
    }
    _ => {
      if is_method {
        self.error(
          "TYPE_NO_OVERLOAD",
          "no matching overload for custom method '\{name}' on type \{recv_cel.display()}",
          span,
        )
      } else {
        self.error(
          "TYPE_NO_OVERLOAD",
          "no matching overload for custom function '\{name}'",
          span,
        )
      }
      @ast.Dyn
    }
  }
}

///|
fn CheckerState::check_math_call(
  self : CheckerState,
  name : String,
  args : Array[@ast.Expr],
  arg_types : Array[@ast.CelType],
  span : @ast.Span,
) -> @ast.CelType {
  match name {
    "greatest" | "least" => {
      if arg_types.is_empty() {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires at least 1 argument",
          span,
        )
        return @ast.Dyn
      }
      if arg_types.length() == 1 {
        match arg_types[0] {
          @ast.List(elem) => {
            if !elem.is_numeric() && elem != @ast.Dyn {
              self.error(
                "TYPE_NO_OVERLOAD",
                "math.\{name}() requires numeric list elements, got list<\{elem.display()}>",
                span,
              )
              return @ast.Dyn
            }
            match args[0].kind {
              @ast.List(elems) =>
                for e in elems {
                  match self.node_types.get(e.id) {
                    Some(et) if !et.is_numeric() && et != @ast.Dyn => {
                      self.error(
                        "TYPE_NO_OVERLOAD",
                        "math.\{name}() requires numeric list elements, got \{et.display()}",
                        e.span,
                      )
                      return @ast.Dyn
                    }
                    _ => ()
                  }
                }
              @ast.OptList(elems) =>
                for p in elems {
                  match self.node_types.get(p.1.id) {
                    Some(raw_et) => {
                      let et = if p.0 {
                        match raw_et {
                          @ast.Optional(inner) => inner
                          other => other
                        }
                      } else {
                        raw_et
                      }
                      if !et.is_numeric() && et != @ast.Dyn {
                        self.error(
                          "TYPE_NO_OVERLOAD",
                          "math.\{name}() requires numeric list elements, got \{et.display()}",
                          p.1.span,
                        )
                        return @ast.Dyn
                      }
                    }
                    None => ()
                  }
                }
              _ => ()
            }
            return elem
          }
          t if t.is_numeric() || t == @ast.Dyn => return t
          _ => {
            self.error(
              "TYPE_NO_OVERLOAD",
              "math.\{name}() requires numeric or list arguments",
              span,
            )
            return @ast.Dyn
          }
        }
      }
      let mut res = arg_types[0]
      for t in arg_types {
        if !t.is_numeric() && t != @ast.Dyn {
          self.error(
            "TYPE_NO_OVERLOAD",
            "math.\{name}() requires numeric arguments",
            span,
          )
        }
        res = unify_types(res, t)
      }
      res
    }
    "abs" | "sign" if arg_types.length() == 1 => {
      if !arg_types[0].is_numeric() && arg_types[0] != @ast.Dyn {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires numeric argument",
          span,
        )
      }
      arg_types[0]
    }
    "ceil" | "floor" | "round" | "trunc" if arg_types.length() == 1 => {
      if !is_assignable(arg_types[0], @ast.Double) {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires double argument",
          span,
        )
      }
      @ast.Double
    }
    "isInf" | "isNaN" | "isFinite" if arg_types.length() == 1 => {
      if !is_assignable(arg_types[0], @ast.Double) {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires double argument",
          span,
        )
      }
      @ast.Bool
    }
    "bitAnd" | "bitOr" | "bitXor" if arg_types.length() == 2 =>
      match (arg_types[0], arg_types[1]) {
        (@ast.Dyn, @ast.Dyn) => @ast.Dyn
        (@ast.Uint, @ast.Uint)
        | (@ast.Uint, @ast.Dyn)
        | (@ast.Dyn, @ast.Uint) => @ast.Uint
        (@ast.Int, @ast.Int) | (@ast.Int, @ast.Dyn) | (@ast.Dyn, @ast.Int) =>
          @ast.Int
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD",
            "math.\{name}() requires (int, int) or (uint, uint)",
            span,
          )
          @ast.Dyn
        }
      }
    "bitNot" if arg_types.length() == 1 =>
      match arg_types[0] {
        @ast.Uint => @ast.Uint
        @ast.Int => @ast.Int
        @ast.Dyn => @ast.Dyn
        _ => {
          self.error(
            "TYPE_NO_OVERLOAD", "math.bitNot() requires int or uint", span,
          )
          @ast.Dyn
        }
      }
    "bitShiftLeft" | "bitShiftRight" if arg_types.length() == 2 =>
      if (
          arg_types[0] == @ast.Int ||
          arg_types[0] == @ast.Uint ||
          arg_types[0] == @ast.Dyn
        ) &&
        is_assignable(arg_types[1], @ast.Int) {
        arg_types[0]
      } else {
        self.error(
          "TYPE_NO_OVERLOAD",
          "math.\{name}() requires (int|uint, int)",
          span,
        )
        @ast.Dyn
      }
    _ => {
      self.error(
        "TYPE_UNKNOWN_FUNCTION",
        "unknown math extension function 'math.\{name}'",
        span,
      )
      @ast.Dyn
    }
  }
}

///|
fn CheckerState::check_base64_call(
  self : CheckerState,
  name : String,
  arg_types : Array[@ast.CelType],
  span : @ast.Span,
) -> @ast.CelType {
  match name {
    "encode" if arg_types.length() == 1 => {
      if !is_assignable(arg_types[0], @ast.Bytes) {
        self.error(
          "TYPE_MISMATCH", "base64.encode() requires bytes argument", span,
        )
      }
      @ast.String
    }
    "decode" if arg_types.length() == 1 => {
      if !is_assignable(arg_types[0], @ast.String) {
        self.error(
          "TYPE_MISMATCH", "base64.decode() requires string argument", span,
        )
      }
      @ast.Bytes
    }
    _ => {
      self.error(
        "TYPE_UNKNOWN_FUNCTION",
        "unknown base64 extension function 'base64.\{name}'",
        span,
      )
      @ast.Dyn
    }
  }
}

///|
let max_cost_limit : Int64 = 1_000_000_000_000L

///|
let max_cost_depth : Int32 = 256

///|
let max_cost_visits : Int32 = 65_536

///|
fn sat_add(a : Int64, b : Int64) -> Int64 {
  if a >= max_cost_limit || b >= max_cost_limit || a > max_cost_limit - b {
    max_cost_limit
  } else {
    a + b
  }
}

///|
fn sat_mul(a : Int64, b : Int64) -> Int64 {
  if a <= 0L || b <= 0L {
    0L
  } else if a >= max_cost_limit / b {
    max_cost_limit
  } else {
    a * b
  }
}

///|
fn max_i64(a : Int64, b : Int64) -> Int64 {
  if a >= b {
    a
  } else {
    b
  }
}

///|
fn min_i64(a : Int64, b : Int64) -> Int64 {
  if a <= b {
    a
  } else {
    b
  }
}

///|
fn max_i32(a : Int32, b : Int32) -> Int32 {
  if a >= b {
    a
  } else {
    b
  }
}

///|
fn bit_len_i64(n : Int64) -> Int64 {
  let mut bits = 0L
  let mut k = n
  while k > 0L {
    k = k >> 1
    bits = bits + 1L
  }
  bits
}

///|
fn cost_add_i64(a : Int64, b : Int64) -> Int64? {
  if (b > 0L && a > 9223372036854775807L - b) ||
    (b < 0L && a < -9223372036854775808L - b) {
    None
  } else {
    Some(a + b)
  }
}

///|
fn cost_sub_i64(a : Int64, b : Int64) -> Int64? {
  if (b < 0L && a > 9223372036854775807L + b) ||
    (b > 0L && a < -9223372036854775808L + b) {
    None
  } else {
    Some(a - b)
  }
}

///|
fn cost_mul_i64(a : Int64, b : Int64) -> Int64? {
  if a == 0L || b == 0L {
    return Some(0L)
  }
  if (a == -1L && b == -9223372036854775808L) ||
    (b == -1L && a == -9223372036854775808L) {
    return None
  }
  let prod = a * b
  if prod / a != b {
    None
  } else {
    Some(prod)
  }
}

///|
priv struct ValueBound {
  const_int : Int64?
  list_len : Int64?
  str_len : Int64?
  node_weight : Int64
  elem_weight : Int64
  str_weight : Int64
}

///|
fn ValueBound::leaf() -> ValueBound {
  {
    const_int: None,
    list_len: None,
    str_len: None,
    node_weight: 1L,
    elem_weight: 1L,
    str_weight: 0L,
  }
}

///|
priv struct CostResult {
  cost : CostEstimate
  bound : ValueBound
}

///|
priv struct CostCtx {
  max_list_size : Int64
  max_string_size : Int64
  node_types : Map[Int32, @ast.CelType]
  scopes : Array[Map[String, ValueBound]]
  mut visited : Int32
}

///|
fn is_scalar_type(t : @ast.CelType) -> Bool {
  match t {
    @ast.Null
    | @ast.Bool
    | @ast.Int
    | @ast.Uint
    | @ast.Double
    | @ast.Timestamp
    | @ast.Duration
    | @ast.Type => true
    _ => false
  }
}

///|
fn is_scalar_or_string_type(t : @ast.CelType) -> Bool {
  is_scalar_type(t) || t == @ast.String || t == @ast.Bytes
}

///|
fn call_namespace(recv_opt : @ast.Expr?) -> String? {
  match recv_opt {
    Some(r) =>
      match r.kind {
        @ast.Ident(raw) => Some(strip_leading_dot(raw))
        _ => None
      }
    None => None
  }
}

///|
fn merge_bounds(
  a : ValueBound,
  b : ValueBound,
  safe_list : Int64,
  safe_str : Int64,
) -> ValueBound {
  let const_int = if a.const_int == b.const_int { a.const_int } else { None }
  let list_len = match (a.list_len, b.list_len) {
    (Some(x), Some(y)) => Some(max_i64(x, y))
    (Some(x), None) | (None, Some(x)) =>
      if x > safe_list {
        Some(x)
      } else {
        None
      }
    (None, None) => None
  }
  let str_len = match (a.str_len, b.str_len) {
    (Some(x), Some(y)) => Some(max_i64(x, y))
    (Some(x), None) | (None, Some(x)) =>
      if x > safe_str {
        Some(x)
      } else {
        None
      }
    (None, None) => None
  }
  {
    const_int,
    list_len,
    str_len,
    node_weight: max_i64(a.node_weight, b.node_weight),
    elem_weight: max_i64(a.elem_weight, b.elem_weight),
    str_weight: max_i64(a.str_weight, b.str_weight),
  }
}

///|
fn CostCtx::expr_type(self : CostCtx, expr : @ast.Expr) -> @ast.CelType {
  match self.node_types.get(expr.id) {
    Some(t) => t
    None =>
      match expr.kind {
        @ast.Literal(@ast.Literal::Null) => @ast.Null
        @ast.Literal(@ast.Literal::Bool(_)) => @ast.Bool
        @ast.Literal(@ast.Literal::Int(_)) => @ast.Int
        @ast.Literal(@ast.Literal::Uint(_)) => @ast.Uint
        @ast.Literal(@ast.Literal::Double(_)) => @ast.Double
        @ast.Literal(@ast.Literal::String(_)) => @ast.String
        @ast.Literal(@ast.Literal::Bytes(_)) => @ast.Bytes
        @ast.List(_) | @ast.OptList(_) => @ast.List(@ast.Dyn)
        @ast.Map(_) | @ast.OptMap(_) => @ast.Map(@ast.Dyn, @ast.Dyn)
        @ast.Struct(name, _) | @ast.OptStruct(name, _) =>
          well_known_struct_type(name).unwrap_or(
            @ast.Object(strip_leading_dot(name)),
          )
        _ => @ast.Dyn
      }
  }
}

///|
fn CostCtx::lookup_bound(self : CostCtx, name : String) -> ValueBound? {
  let mut i = self.scopes.length() - 1
  while i >= 0 {
    match self.scopes[i].get(name) {
      Some(b) => return Some(b)
      None => i = i - 1
    }
  }
  None
}

///|
fn CostCtx::est_format_arg(
  self : CostCtx,
  arg_expr : @ast.Expr,
  arg_b : ValueBound,
  safe_list : Int64,
  safe_str : Int64,
) -> (Int64, Int64) {
  let arg_ty = self.expr_type(arg_expr)
  if arg_b.node_weight > 1L {
    let cost = sat_add(sat_mul(2L, arg_b.node_weight), arg_b.str_weight / 4L)
    let out_len = sat_add(sat_mul(arg_b.node_weight, 4L), arg_b.str_weight)
    return (cost, out_len)
  }
  match arg_b.str_len {
    Some(sl) => {
      let safe_sl = max_i64(0L, sl)
      return (sat_add(1L, safe_sl / 4L), safe_sl)
    }
    None => ()
  }
  if arg_b.const_int is Some(_) || is_scalar_type(arg_ty) {
    return (1L, 16L)
  }
  if arg_ty == @ast.String || arg_ty == @ast.Bytes {
    return (sat_add(1L, safe_str / 4L), safe_str)
  }
  match arg_ty {
    @ast.Dyn | @ast.List(_) | @ast.Map(_, _) | @ast.Object(_) => {
      let n = max_i64(0L, arg_b.list_len.unwrap_or(safe_list))
      let per_elem = max_i64(2L, sat_add(safe_str / 10L, 4L))
      (sat_mul(n, per_elem), sat_mul(n, safe_str))
    }
    _ => (1L, 16L)
  }
}

///|
fn CostCtx::est(self : CostCtx, expr : @ast.Expr, depth : Int32) -> CostResult {
  if depth > max_cost_depth || self.visited >= max_cost_visits {
    return {
      cost: {
        min_cost: 1L,
        max_cost: max_cost_limit,
        max_comprehension_depth: 0,
      },
      bound: ValueBound::leaf(),
    }
  }
  self.visited = self.visited + 1
  let safe_list = max_i64(0L, self.max_list_size)
  let safe_str = max_i64(0L, self.max_string_size)
  match expr.kind {
    @ast.Literal(lit) => {
      let bound : ValueBound = match lit {
        @ast.Literal::Int(n) => { ..ValueBound::leaf(), const_int: Some(n), }
        @ast.Literal::String(s) => {
          let len = s.length().to_int64()
          { ..ValueBound::leaf(), str_len: Some(len), str_weight: len, }
        }
        @ast.Literal::Bytes(b) => {
          let len = b.length().to_int64()
          { ..ValueBound::leaf(), str_len: Some(len), str_weight: len, }
        }
        _ => ValueBound::leaf()
      }
      {
        cost: { min_cost: 1L, max_cost: 1L, max_comprehension_depth: 0, },
        bound,
      }
    }
    @ast.Ident(name) => {
      let bound = if name.has_prefix(".") {
        ValueBound::leaf()
      } else {
        self.lookup_bound(name).unwrap_or(ValueBound::leaf())
      }
      {
        cost: { min_cost: 1L, max_cost: 1L, max_comprehension_depth: 0, },
        bound,
      }
    }
    @ast.Unary(op, inner) => {
      let r = self.est(inner, depth + 1)
      let bound = match (op, r.bound.const_int) {
        (@ast.Neg, Some(n)) if n != -9223372036854775808L =>
          { ..ValueBound::leaf(), const_int: Some(-n), }
        _ => ValueBound::leaf()
      }
      {
        cost: {
          min_cost: sat_add(r.cost.min_cost, 1L),
          max_cost: sat_add(r.cost.max_cost, 1L),
          max_comprehension_depth: r.cost.max_comprehension_depth,
        },
        bound,
      }
    }
    @ast.Binary(op, lhs, rhs) => {
      let lr = self.est(lhs, depth + 1)
      let rr = self.est(rhs, depth + 1)
      let lt = self.expr_type(lhs)
      let rt = self.expr_type(rhs)
      let folded_int : Int64? = match (lr.bound.const_int, rr.bound.const_int) {
        (Some(a), Some(b)) =>
          match op {
            @ast.Add => cost_add_i64(a, b)
            @ast.Sub => cost_sub_i64(a, b)
            @ast.Mul => cost_mul_i64(a, b)
            @ast.Div =>
              if b != 0L && !(a == -9223372036854775808L && b == -1L) {
                Some(a / b)
              } else {
                None
              }
            @ast.Mod =>
              if b != 0L && !(a == -9223372036854775808L && b == -1L) {
                Some(a % b)
              } else {
                None
              }
            _ => None
          }
        _ => None
      }
      let (op_cost, out_bound) : (Int64, ValueBound) = match op {
        @ast.Eq | @ast.Ne => {
          let c = if is_scalar_type(lt) || is_scalar_type(rt) {
            1L
          } else if lt == @ast.String ||
            rt == @ast.String ||
            lt == @ast.Bytes ||
            rt == @ast.Bytes {
            let ls = max_i64(0L, lr.bound.str_len.unwrap_or(safe_str))
            let rs = max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
            sat_add(1L, sat_add(ls, rs) / 20L)
          } else if lt is @ast.List(_) || rt is @ast.List(_) {
            let la = max_i64(0L, lr.bound.list_len.unwrap_or(safe_list))
            let lb = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
            let deep = max_i64(
              min_i64(la, lb),
              min_i64(lr.bound.node_weight, rr.bound.node_weight),
            )
            sat_add(sat_add(1L, sat_add(la, lb) / 2L), deep)
          } else {
            let la = max_i64(0L, lr.bound.list_len.unwrap_or(safe_list))
            let lb = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
            let map_eq = sat_add(
              sat_add(
                sat_add(1L, sat_mul(la, sat_add(lb / 4L, 1L))),
                sat_add(la, lb) / 2L,
              ),
              min_i64(lr.bound.node_weight, rr.bound.node_weight),
            )
            let ls = max_i64(0L, lr.bound.str_len.unwrap_or(safe_str))
            let rs = max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
            max_i64(map_eq, sat_add(1L, sat_add(ls, rs) / 20L))
          }
          (c, ValueBound::leaf())
        }
        @ast.In => {
          let rn = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
          let rhs_scalar_or_str_list = match rt {
            @ast.List(elem) => is_scalar_or_string_type(elem)
            @ast.Map(_, _) => true
            _ => false
          }
          let c = if is_scalar_or_string_type(lt) || rhs_scalar_or_str_list {
            sat_add(1L, rn)
          } else {
            let rhs_ew = if rr.bound.list_len is None {
              lr.bound.node_weight
            } else {
              rr.bound.elem_weight
            }
            let elem_w = min_i64(lr.bound.node_weight, rhs_ew)
            sat_add(1L, sat_mul(rn, sat_add(1L, elem_w)))
          }
          (c, ValueBound::leaf())
        }
        @ast.Add =>
          if is_scalar_type(lt) ||
            is_scalar_type(rt) ||
            lr.bound.const_int is Some(_) ||
            rr.bound.const_int is Some(_) {
            (1L, { ..ValueBound::leaf(), const_int: folded_int, })
          } else if lt == @ast.String ||
            rt == @ast.String ||
            lt == @ast.Bytes ||
            rt == @ast.Bytes {
            let ls = max_i64(0L, lr.bound.str_len.unwrap_or(safe_str))
            let rs = max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
            let out_len = sat_add(ls, rs)
            (
              sat_add(1L, out_len / 10L),
              {
                ..ValueBound::leaf(),
                str_len: Some(out_len),
                str_weight: out_len,
              },
            )
          } else if lt is @ast.List(_) || rt is @ast.List(_) {
            let la = max_i64(0L, lr.bound.list_len.unwrap_or(safe_list))
            let lb = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
            let out_len = sat_add(la, lb)
            (
              sat_add(1L, out_len / 4L),
              {
                const_int: None,
                list_len: Some(out_len),
                str_len: None,
                node_weight: sat_add(lr.bound.node_weight, rr.bound.node_weight),
                elem_weight: max_i64(lr.bound.elem_weight, rr.bound.elem_weight),
                str_weight: sat_add(lr.bound.str_weight, rr.bound.str_weight),
              },
            )
          } else {
            let ls = max_i64(0L, lr.bound.str_len.unwrap_or(safe_str))
            let rs = max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
            let out_str = sat_add(ls, rs)
            let str_cost = sat_add(1L, out_str / 10L)
            let la = max_i64(0L, lr.bound.list_len.unwrap_or(safe_list))
            let lb = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
            let out_list = sat_add(la, lb)
            let list_cost = sat_add(1L, out_list / 4L)
            (
              max_i64(str_cost, list_cost),
              {
                const_int: folded_int,
                list_len: Some(out_list),
                str_len: Some(out_str),
                node_weight: sat_add(lr.bound.node_weight, rr.bound.node_weight),
                elem_weight: max_i64(lr.bound.elem_weight, rr.bound.elem_weight),
                str_weight: sat_add(
                  out_str,
                  sat_add(lr.bound.str_weight, rr.bound.str_weight),
                ),
              },
            )
          }
        _ => (1L, { ..ValueBound::leaf(), const_int: folded_int, })
      }
      let min_c = match op {
        @ast.And | @ast.Or => sat_add(lr.cost.min_cost, 1L)
        _ => sat_add(sat_add(lr.cost.min_cost, rr.cost.min_cost), 1L)
      }
      {
        cost: {
          min_cost: min_c,
          max_cost: sat_add(
            sat_add(lr.cost.max_cost, rr.cost.max_cost),
            op_cost,
          ),
          max_comprehension_depth: max_i32(
            lr.cost.max_comprehension_depth,
            rr.cost.max_comprehension_depth,
          ),
        },
        bound: out_bound,
      }
    }
    @ast.Ternary(cond, t, f) => {
      let cr = self.est(cond, depth + 1)
      let tr = self.est(t, depth + 1)
      let fr = self.est(f, depth + 1)
      {
        cost: {
          min_cost: sat_add(
            cr.cost.min_cost,
            min_i64(tr.cost.min_cost, fr.cost.min_cost),
          ),
          max_cost: sat_add(
            sat_add(
              cr.cost.max_cost,
              max_i64(tr.cost.max_cost, fr.cost.max_cost),
            ),
            1L,
          ),
          max_comprehension_depth: max_i32(
            cr.cost.max_comprehension_depth,
            max_i32(
              tr.cost.max_comprehension_depth,
              fr.cost.max_comprehension_depth,
            ),
          ),
        },
        bound: merge_bounds(tr.bound, fr.bound, safe_list, safe_str),
      }
    }
    @ast.Select(target, _, _) | @ast.SelectOpt(target, _) => {
      let tr = self.est(target, depth + 1)
      {
        cost: {
          min_cost: sat_add(tr.cost.min_cost, 1L),
          max_cost: sat_add(tr.cost.max_cost, 1L),
          max_comprehension_depth: tr.cost.max_comprehension_depth,
        },
        bound: ValueBound::leaf(),
      }
    }
    @ast.Index(target, idx) | @ast.IndexOpt(target, idx) => {
      let tr = self.est(target, depth + 1)
      let ir = self.est(idx, depth + 1)
      {
        cost: {
          min_cost: sat_add(sat_add(tr.cost.min_cost, ir.cost.min_cost), 1L),
          max_cost: sat_add(sat_add(tr.cost.max_cost, ir.cost.max_cost), 1L),
          max_comprehension_depth: max_i32(
            tr.cost.max_comprehension_depth,
            ir.cost.max_comprehension_depth,
          ),
        },
        bound: { ..ValueBound::leaf(), node_weight: tr.bound.elem_weight, },
      }
    }
    @ast.List(elems) => {
      let mut mn = 10L
      let mut mx = 10L
      let mut dep = 0
      let mut weight = 1L
      let mut elem_w = 1L
      let mut str_w = 0L
      for e in elems {
        let r = self.est(e, depth + 1)
        mn = sat_add(mn, r.cost.min_cost)
        mx = sat_add(mx, r.cost.max_cost)
        dep = max_i32(dep, r.cost.max_comprehension_depth)
        weight = sat_add(weight, r.bound.node_weight)
        elem_w = max_i64(elem_w, r.bound.node_weight)
        str_w = sat_add(str_w, r.bound.str_weight)
      }
      {
        cost: { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, },
        bound: {
          const_int: None,
          list_len: Some(elems.length().to_int64()),
          str_len: None,
          node_weight: weight,
          elem_weight: elem_w,
          str_weight: str_w,
        },
      }
    }
    @ast.OptList(elems) => {
      let mut mn = 10L
      let mut mx = 10L
      let mut dep = 0
      let mut weight = 1L
      let mut elem_w = 1L
      let mut str_w = 0L
      for p in elems {
        let r = self.est(p.1, depth + 1)
        mn = sat_add(mn, r.cost.min_cost)
        mx = sat_add(mx, r.cost.max_cost)
        dep = max_i32(dep, r.cost.max_comprehension_depth)
        weight = sat_add(weight, r.bound.node_weight)
        elem_w = max_i64(elem_w, r.bound.node_weight)
        str_w = sat_add(str_w, r.bound.str_weight)
      }
      {
        cost: { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, },
        bound: {
          const_int: None,
          list_len: Some(elems.length().to_int64()),
          str_len: None,
          node_weight: weight,
          elem_weight: elem_w,
          str_weight: str_w,
        },
      }
    }
    @ast.Map(entries) => {
      let mut mn = 30L
      let mut mx = 30L
      let mut dep = 0
      let mut weight = 1L
      let mut elem_w = 1L
      let mut str_w = 0L
      for p in entries {
        let kr = self.est(p.0, depth + 1)
        let vr = self.est(p.1, depth + 1)
        mn = sat_add(mn, sat_add(kr.cost.min_cost, vr.cost.min_cost))
        mx = sat_add(mx, sat_add(kr.cost.max_cost, vr.cost.max_cost))
        dep = max_i32(
          dep,
          max_i32(
            kr.cost.max_comprehension_depth,
            vr.cost.max_comprehension_depth,
          ),
        )
        weight = sat_add(
          weight,
          sat_add(kr.bound.node_weight, vr.bound.node_weight),
        )
        elem_w = max_i64(elem_w, vr.bound.node_weight)
        str_w = sat_add(
          str_w,
          sat_add(kr.bound.str_weight, vr.bound.str_weight),
        )
      }
      {
        cost: { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, },
        bound: {
          const_int: None,
          list_len: Some(entries.length().to_int64()),
          str_len: None,
          node_weight: weight,
          elem_weight: elem_w,
          str_weight: str_w,
        },
      }
    }
    @ast.OptMap(entries) => {
      let mut mn = 30L
      let mut mx = 30L
      let mut dep = 0
      let mut weight = 1L
      let mut elem_w = 1L
      let mut str_w = 0L
      for p in entries {
        let kr = self.est(p.1, depth + 1)
        let vr = self.est(p.2, depth + 1)
        mn = sat_add(mn, sat_add(kr.cost.min_cost, vr.cost.min_cost))
        mx = sat_add(mx, sat_add(kr.cost.max_cost, vr.cost.max_cost))
        dep = max_i32(
          dep,
          max_i32(
            kr.cost.max_comprehension_depth,
            vr.cost.max_comprehension_depth,
          ),
        )
        weight = sat_add(
          weight,
          sat_add(kr.bound.node_weight, vr.bound.node_weight),
        )
        elem_w = max_i64(elem_w, vr.bound.node_weight)
        str_w = sat_add(
          str_w,
          sat_add(kr.bound.str_weight, vr.bound.str_weight),
        )
      }
      {
        cost: { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, },
        bound: {
          const_int: None,
          list_len: Some(entries.length().to_int64()),
          str_len: None,
          node_weight: weight,
          elem_weight: elem_w,
          str_weight: str_w,
        },
      }
    }
    @ast.Struct(_, fields) => {
      let mut mn = 40L
      let mut mx = 40L
      let mut dep = 0
      let mut weight = 1L
      let mut elem_w = 1L
      let mut str_w = 0L
      for p in fields {
        let vr = self.est(p.1, depth + 1)
        mn = sat_add(mn, vr.cost.min_cost)
        mx = sat_add(mx, vr.cost.max_cost)
        dep = max_i32(dep, vr.cost.max_comprehension_depth)
        weight = sat_add(weight, vr.bound.node_weight)
        elem_w = max_i64(elem_w, vr.bound.node_weight)
        str_w = sat_add(str_w, vr.bound.str_weight)
      }
      {
        cost: { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, },
        bound: {
          const_int: None,
          list_len: Some(fields.length().to_int64()),
          str_len: None,
          node_weight: weight,
          elem_weight: elem_w,
          str_weight: str_w,
        },
      }
    }
    @ast.OptStruct(_, fields) => {
      let mut mn = 40L
      let mut mx = 40L
      let mut dep = 0
      let mut weight = 1L
      let mut elem_w = 1L
      let mut str_w = 0L
      for p in fields {
        let vr = self.est(p.2, depth + 1)
        mn = sat_add(mn, vr.cost.min_cost)
        mx = sat_add(mx, vr.cost.max_cost)
        dep = max_i32(dep, vr.cost.max_comprehension_depth)
        weight = sat_add(weight, vr.bound.node_weight)
        elem_w = max_i64(elem_w, vr.bound.node_weight)
        str_w = sat_add(str_w, vr.bound.str_weight)
      }
      {
        cost: { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, },
        bound: {
          const_int: None,
          list_len: Some(fields.length().to_int64()),
          str_len: None,
          node_weight: weight,
          elem_weight: elem_w,
          str_weight: str_w,
        },
      }
    }
    @ast.Call(recv_opt, name, args) => {
      // Handle binding macros (`sortBy`, `optMap`, `optFlatMap`) with scoped ValueBound propagation
      match (recv_opt, name) {
        (Some(_), "cel.@block") if args.length() == 2 =>
          match args[0].kind {
            @ast.List(slots) => {
              let block_scope : Map[String, ValueBound] = Map([])
              self.scopes.push(block_scope)
              let mut slots_max = 0L
              let mut max_dep = 0
              for i in 0..<slots.length() {
                let sr = self.est(slots[i], depth + 1)
                slots_max = sat_add(slots_max, sr.cost.max_cost)
                max_dep = max_i32(max_dep, sr.cost.max_comprehension_depth)
                block_scope["@index" + i.to_string()] = sr.bound
              }
              let br = self.est(args[1], depth + 1)
              ignore(self.scopes.pop())
              return {
                cost: {
                  min_cost: br.cost.min_cost,
                  max_cost: sat_add(slots_max, br.cost.max_cost),
                  max_comprehension_depth: max_i32(
                    max_dep,
                    br.cost.max_comprehension_depth,
                  ),
                },
                bound: br.bound,
              }
            }
            _ => ()
          }
        (Some(r), "sortBy") if args.length() == 2 => {
          let rr = self.est(r, depth + 1)
          let n = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
          let scope : Map[String, ValueBound] = Map([])
          match args[0].kind {
            @ast.Ident(v) =>
              scope[v] = {
                ..ValueBound::leaf(),
                node_weight: rr.bound.elem_weight,
              }
            _ => ()
          }
          self.scopes.push(scope)
          let kr = self.est(args[1], depth + 1)
          ignore(self.scopes.pop())
          let sort_mult = max_i64(8L, bit_len_i64(n) + 4L)
          let sort_overhead = sat_mul(n, sort_mult)
          let key_total = sat_mul(n, sat_add(kr.cost.max_cost, 1L))
          let mx = sat_add(
            sat_add(1L, rr.cost.max_cost),
            sat_add(key_total, sort_overhead),
          )
          let mn = sat_add(1L, rr.cost.min_cost)
          let dep = if n == 0L {
            rr.cost.max_comprehension_depth
          } else {
            max_i32(
              rr.cost.max_comprehension_depth,
              kr.cost.max_comprehension_depth + 1,
            )
          }
          return {
            cost: { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, },
            bound: { ..rr.bound, list_len: Some(n), },
          }
        }
        (Some(r), "optMap" | "optFlatMap") if args.length() == 2 => {
          let rr = self.est(r, depth + 1)
          let scope : Map[String, ValueBound] = Map([])
          match args[0].kind {
            @ast.Ident(v) => scope[v] = rr.bound
            _ => ()
          }
          self.scopes.push(scope)
          let br = self.est(args[1], depth + 1)
          ignore(self.scopes.pop())
          return {
            cost: {
              min_cost: sat_add(1L, rr.cost.min_cost),
              max_cost: sat_add(sat_add(1L, rr.cost.max_cost), br.cost.max_cost),
              max_comprehension_depth: max_i32(
                rr.cost.max_comprehension_depth,
                br.cost.max_comprehension_depth,
              ),
            },
            bound: br.bound,
          }
        }
        (Some(r), "format") if args.length() == 1 => {
          let rr = self.est(r, depth + 1)
          let fmt_len = max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
          let fmt_base = sat_add(fmt_len / 4L, 1L)
          let mut arg_mn = 0L
          let mut arg_mx = 0L
          let mut arg_dep = 0
          let mut arg_weight_cost = 0L
          let mut out_pieces_len = 0L
          match args[0].kind {
            @ast.List(elems) => {
              arg_mn = 10L
              arg_mx = 10L
              for e in elems {
                let er = self.est(e, depth + 1)
                arg_mn = sat_add(arg_mn, er.cost.min_cost)
                arg_mx = sat_add(arg_mx, er.cost.max_cost)
                arg_dep = max_i32(arg_dep, er.cost.max_comprehension_depth)
                let (wc, pl) = self.est_format_arg(
                  e,
                  er.bound,
                  safe_list,
                  safe_str,
                )
                arg_weight_cost = sat_add(arg_weight_cost, wc)
                out_pieces_len = sat_add(out_pieces_len, pl)
              }
            }
            @ast.OptList(elems) => {
              arg_mn = 10L
              arg_mx = 10L
              for p in elems {
                let er = self.est(p.1, depth + 1)
                arg_mn = sat_add(arg_mn, er.cost.min_cost)
                arg_mx = sat_add(arg_mx, er.cost.max_cost)
                arg_dep = max_i32(arg_dep, er.cost.max_comprehension_depth)
                let (wc, pl) = self.est_format_arg(
                  p.1,
                  er.bound,
                  safe_list,
                  safe_str,
                )
                arg_weight_cost = sat_add(arg_weight_cost, wc)
                out_pieces_len = sat_add(out_pieces_len, pl)
              }
            }
            _ => {
              let ar = self.est(args[0], depth + 1)
              arg_mn = ar.cost.min_cost
              arg_mx = ar.cost.max_cost
              arg_dep = ar.cost.max_comprehension_depth
              let (wc, pl) = self.est_format_arg(
                args[0],
                ar.bound,
                safe_list,
                safe_str,
              )
              arg_weight_cost = wc
              out_pieces_len = pl
            }
          }
          let op_cost = sat_add(sat_add(1L, fmt_base), arg_weight_cost)
          let out_str = sat_add(fmt_len, out_pieces_len)
          return {
            cost: {
              min_cost: sat_add(sat_add(1L, rr.cost.min_cost), arg_mn),
              max_cost: sat_add(sat_add(rr.cost.max_cost, arg_mx), op_cost),
              max_comprehension_depth: max_i32(
                rr.cost.max_comprehension_depth,
                arg_dep,
              ),
            },
            bound: {
              ..ValueBound::leaf(),
              str_len: Some(out_str),
              str_weight: out_str,
            },
          }
        }
        _ => ()
      }
      let ns = call_namespace(recv_opt)
      let recv_r_opt = match recv_opt {
        Some(r) => Some(self.est(r, depth + 1))
        None => None
      }
      let arg_rs = args.map(fn(a) { self.est(a, depth + 1) })
      let (op_cost, out_bound) : (Int64, ValueBound) = match (ns, name) {
        (Some("lists"), "range") if args.length() == 1 => {
          let n = max_i64(0L, arg_rs[0].bound.const_int.unwrap_or(safe_list))
          (
            sat_add(1L, n),
            {
              const_int: None,
              list_len: Some(n),
              str_len: None,
              node_weight: sat_add(1L, n),
              elem_weight: 1L,
              str_weight: 0L,
            },
          )
        }
        (Some("sets"), "contains" | "intersects") if args.length() == 2 => {
          let na = max_i64(0L, arg_rs[0].bound.list_len.unwrap_or(safe_list))
          let nb = max_i64(0L, arg_rs[1].bound.list_len.unwrap_or(safe_list))
          let elem_eq = max_i64(
            1L,
            min_i64(arg_rs[0].bound.elem_weight, arg_rs[1].bound.elem_weight),
          )
          let c = sat_add(
            sat_add(1L, sat_add(na, nb)),
            sat_mul(sat_mul(na, nb), elem_eq),
          )
          (c, ValueBound::leaf())
        }
        (Some("sets"), "equivalent") if args.length() == 2 => {
          let na = max_i64(0L, arg_rs[0].bound.list_len.unwrap_or(safe_list))
          let nb = max_i64(0L, arg_rs[1].bound.list_len.unwrap_or(safe_list))
          let elem_eq = max_i64(
            1L,
            min_i64(arg_rs[0].bound.elem_weight, arg_rs[1].bound.elem_weight),
          )
          let one_dir = sat_add(
            sat_add(na, nb),
            sat_mul(sat_mul(na, nb), elem_eq),
          )
          (sat_add(1L, sat_mul(2L, one_dir)), ValueBound::leaf())
        }
        (Some("base64"), "encode" | "decode") if args.length() == 1 => {
          let len = max_i64(0L, arg_rs[0].bound.str_len.unwrap_or(safe_str))
          let out_len = sat_mul(len, 2L)
          (
            sat_add(1L, len / 10L),
            {
              ..ValueBound::leaf(),
              str_len: Some(out_len),
              str_weight: out_len,
            },
          )
        }
        (Some("strings"), "quote") if args.length() == 1 => {
          let s_len = max_i64(0L, arg_rs[0].bound.str_len.unwrap_or(safe_str))
          let out_len = sat_add(sat_mul(s_len, 2L), 2L)
          (
            sat_add(1L, s_len / 10L),
            {
              ..ValueBound::leaf(),
              str_len: Some(out_len),
              str_weight: out_len,
            },
          )
        }
        (Some("optional"), "of" | "ofNonZeroValue") if args.length() == 1 =>
          (1L, arg_rs[0].bound)
        _ =>
          match (recv_opt, recv_r_opt, name) {
            (Some(_), Some(rr), "distinct") if args.is_empty() => {
              let n = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
              let elem_eq = max_i64(1L, rr.bound.elem_weight)
              let pairs = sat_mul(n, n) / 2L
              let c = sat_add(sat_add(1L, n), sat_mul(pairs, elem_eq))
              (c, { ..rr.bound, list_len: Some(n), })
            }
            (Some(_), Some(rr), "sort") if args.is_empty() => {
              let n = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
              let sort_mult = max_i64(8L, bit_len_i64(n) + 4L)
              let c = sat_add(1L, sat_mul(n, sort_mult))
              (c, { ..rr.bound, list_len: Some(n), })
            }
            (Some(_), Some(rr), "flatten") if args.length() <= 1 => {
              let n = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
              let flat_cost = if args.is_empty() {
                max_i64(sat_mul(n, n), rr.bound.node_weight)
              } else {
                match arg_rs[0].bound.const_int {
                  Some(d) =>
                    if d < 0L {
                      0L
                    } else if d == 0L {
                      n
                    } else {
                      let cap_d = min_i64(d, 6L)
                      let mut acc = n
                      let mut step = 0L
                      while step < cap_d {
                        acc = sat_mul(acc, max_i64(2L, n))
                        step = step + 1L
                      }
                      max_i64(acc, rr.bound.node_weight)
                    }
                  None => {
                    let mut acc = n
                    let mut step = 0L
                    while step < 6L {
                      acc = sat_mul(acc, max_i64(2L, n))
                      step = step + 1L
                    }
                    max_i64(acc, rr.bound.node_weight)
                  }
                }
              }
              (
                sat_add(1L, flat_cost),
                {
                  const_int: None,
                  list_len: Some(flat_cost),
                  str_len: None,
                  node_weight: max_i64(1L, flat_cost),
                  elem_weight: 1L,
                  str_weight: rr.bound.str_weight,
                },
              )
            }
            (Some(r), Some(rr), "reverse") if args.is_empty() => {
              let rty = self.expr_type(r)
              let len = if rty == @ast.String {
                max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
              } else if rty is @ast.List(_) {
                max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
              } else {
                max_i64(
                  max_i64(0L, rr.bound.list_len.unwrap_or(safe_list)),
                  max_i64(0L, rr.bound.str_len.unwrap_or(safe_str)),
                )
              }
              (sat_add(1L, len / 4L), rr.bound)
            }
            (Some(_), Some(rr), "slice") if args.length() == 2 => {
              let n = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
              let out_len = match
                (arg_rs[0].bound.const_int, arg_rs[1].bound.const_int) {
                (Some(s), Some(e)) if s >= 0L && e >= s => min_i64(n, e - s)
                _ => n
              }
              let nw = max_i64(
                1L,
                min_i64(
                  rr.bound.node_weight,
                  sat_add(1L, sat_mul(out_len, rr.bound.elem_weight)),
                ),
              )
              (
                sat_add(1L, out_len / 4L),
                {
                  const_int: None,
                  list_len: Some(out_len),
                  str_len: None,
                  node_weight: nw,
                  elem_weight: rr.bound.elem_weight,
                  str_weight: rr.bound.str_weight,
                },
              )
            }
            (Some(_), Some(rr), "replace") if args.length() == 2 ||
              args.length() == 3 => {
              let ls = max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
              let lold = max_i64(
                0L,
                arg_rs[0].bound.str_len.unwrap_or(safe_str),
              )
              let lrep = max_i64(
                0L,
                arg_rs[1].bound.str_len.unwrap_or(safe_str),
              )
              let base_ins = match args[0].kind {
                @ast.Literal(@ast.Literal::String(old_s)) if old_s.length() > 0 =>
                  ls / old_s.length().to_int64()
                _ => sat_add(ls, 1L)
              }
              let max_ins = if args.length() == 3 {
                match arg_rs[2].bound.const_int {
                  Some(lim) if lim >= 0L => min_i64(base_ins, lim)
                  _ => base_ins
                }
              } else {
                base_ins
              }
              let out_len = sat_add(ls, sat_mul(max_ins, lrep))
              let c = sat_add(
                sat_add(
                  sat_add(1L, sat_add(ls, lold) / 4L),
                  sat_add(1L, out_len / 10L),
                ),
                max_ins,
              )
              (
                c,
                {
                  ..ValueBound::leaf(),
                  str_len: Some(out_len),
                  str_weight: out_len,
                },
              )
            }
            (Some(_), Some(rr), "split") if args.length() == 1 ||
              args.length() == 2 => {
              let ls = max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
              let lsep = max_i64(
                0L,
                arg_rs[0].bound.str_len.unwrap_or(safe_str),
              )
              let out_cnt = if args.length() == 2 {
                match arg_rs[1].bound.const_int {
                  Some(lim) if lim >= 0L => min_i64(lim, sat_add(ls, 1L))
                  _ => sat_add(ls, 1L)
                }
              } else {
                sat_add(ls, 1L)
              }
              let c = sat_add(sat_add(1L, sat_add(ls, lsep) / 4L), out_cnt)
              (
                c,
                {
                  const_int: None,
                  list_len: Some(out_cnt),
                  str_len: None,
                  node_weight: sat_add(1L, out_cnt),
                  elem_weight: 1L,
                  str_weight: ls,
                },
              )
            }
            (Some(_), Some(rr), "join") if args.length() <= 1 => {
              let n = max_i64(0L, rr.bound.list_len.unwrap_or(safe_list))
              let lsep = if args.length() == 1 {
                max_i64(0L, arg_rs[0].bound.str_len.unwrap_or(safe_str))
              } else {
                0L
              }
              let elem_str = if rr.bound.str_weight > 0L && n > 0L {
                max_i64(1L, sat_add(rr.bound.str_weight, n - 1L) / n)
              } else {
                safe_str
              }
              let out_str = sat_mul(n, sat_add(elem_str, lsep))
              let c = sat_add(sat_add(1L, n), out_str / 10L)
              (
                c,
                {
                  ..ValueBound::leaf(),
                  str_len: Some(out_str),
                  str_weight: out_str,
                },
              )
            }
            (Some(_), Some(rr), "matches") if args.length() == 1 => {
              let ls = max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
              let lpat = max_i64(
                0L,
                arg_rs[0].bound.str_len.unwrap_or(safe_str),
              )
              (
                sat_add(sat_add(1L, sat_add(ls, lpat) / 4L), 4L),
                ValueBound::leaf(),
              )
            }
            (None, None, "matches") if args.length() == 2 => {
              let ls = max_i64(0L, arg_rs[0].bound.str_len.unwrap_or(safe_str))
              let lpat = max_i64(
                0L,
                arg_rs[1].bound.str_len.unwrap_or(safe_str),
              )
              (
                sat_add(sat_add(1L, sat_add(ls, lpat) / 4L), 4L),
                ValueBound::leaf(),
              )
            }
            (None, None, "__map_insert__") if args.length() == 3 => {
              let accu_len = max_i64(
                0L,
                arg_rs[0].bound.list_len.unwrap_or(safe_list),
              )
              (
                sat_add(1L, accu_len / 4L),
                {
                  const_int: None,
                  list_len: Some(sat_add(accu_len, 1L)),
                  str_len: None,
                  node_weight: sat_add(
                    arg_rs[0].bound.node_weight,
                    sat_add(
                      arg_rs[1].bound.node_weight,
                      arg_rs[2].bound.node_weight,
                    ),
                  ),
                  elem_weight: max_i64(
                    arg_rs[0].bound.elem_weight,
                    arg_rs[2].bound.node_weight,
                  ),
                  str_weight: sat_add(
                    arg_rs[0].bound.str_weight,
                    sat_add(
                      arg_rs[1].bound.str_weight,
                      arg_rs[2].bound.str_weight,
                    ),
                  ),
                },
              )
            }
            (None, None, "strings.quote") if args.length() == 1 => {
              let s_len = max_i64(
                0L,
                arg_rs[0].bound.str_len.unwrap_or(safe_str),
              )
              let out_len = sat_add(sat_mul(s_len, 2L), 2L)
              (
                sat_add(1L, s_len / 10L),
                {
                  ..ValueBound::leaf(),
                  str_len: Some(out_len),
                  str_weight: out_len,
                },
              )
            }
            (None, None, "dyn") if args.length() == 1 => (1L, arg_rs[0].bound)
            (Some(_), Some(rr), "value") if args.is_empty() => (1L, rr.bound)
            (Some(_), Some(rr), "or" | "orValue") if args.length() == 1 =>
              (1L, merge_bounds(rr.bound, arg_rs[0].bound, safe_list, safe_str))
            (Some(_), Some(rr), "lowerAscii" | "upperAscii" | "trim") if args.is_empty() =>
              (1L, rr.bound)
            (Some(_), Some(rr), "contains" | "startsWith" | "endsWith") => {
              let ls = max_i64(0L, rr.bound.str_len.unwrap_or(safe_str))
              (sat_add(1L, ls / 32L), ValueBound::leaf())
            }
            _ => (1L, ValueBound::leaf())
          }
      }
      let mut mn = 1L
      let mut mx = op_cost
      let mut dep = 0
      match recv_r_opt {
        Some(rr) => {
          mn = sat_add(mn, rr.cost.min_cost)
          mx = sat_add(mx, rr.cost.max_cost)
          dep = max_i32(dep, rr.cost.max_comprehension_depth)
        }
        None => ()
      }
      for ar in arg_rs {
        mn = sat_add(mn, ar.cost.min_cost)
        mx = sat_add(mx, ar.cost.max_cost)
        dep = max_i32(dep, ar.cost.max_comprehension_depth)
      }
      {
        cost: { min_cost: mn, max_cost: mx, max_comprehension_depth: dep, },
        bound: out_bound,
      }
    }
    @ast.Comprehension(comp) => {
      let range_r = self.est(comp.iter_range, depth + 1)
      let init_r = self.est(comp.accu_init, depth + 1)
      let bound = max_i64(0L, range_r.bound.list_len.unwrap_or(safe_list))
      let accu_scope : Map[String, ValueBound] = Map([])
      if bound == 0L {
        accu_scope[comp.accu_var] = init_r.bound
        self.scopes.push(accu_scope)
        let res_r = self.est(comp.result, depth + 1)
        ignore(self.scopes.pop())
        {
          cost: {
            min_cost: sat_add(
              sat_add(range_r.cost.min_cost, init_r.cost.min_cost),
              res_r.cost.min_cost,
            ),
            max_cost: sat_add(
              sat_add(range_r.cost.max_cost, init_r.cost.max_cost),
              res_r.cost.max_cost,
            ),
            max_comprehension_depth: max_i32(
              max_i32(
                range_r.cost.max_comprehension_depth,
                init_r.cost.max_comprehension_depth,
              ),
              res_r.cost.max_comprehension_depth,
            ),
          },
          bound: res_r.bound,
        }
      } else {
        let widened_init = match init_r.bound.list_len {
          Some(cur) => {
            let new_len = max_i64(cur, bound)
            {
              ..init_r.bound,
              list_len: Some(new_len),
              node_weight: max_i64(
                init_r.bound.node_weight,
                sat_add(1L, new_len),
              ),
            }
          }
          None => { ..init_r.bound, const_int: None, }
        }
        accu_scope[comp.accu_var] = widened_init
        self.scopes.push(accu_scope)
        let cond_r = self.est(comp.loop_condition, depth + 1)
        let iter_scope : Map[String, ValueBound] = Map([])
        iter_scope[comp.iter_var] = {
          ..ValueBound::leaf(),
          node_weight: range_r.bound.elem_weight,
        }
        self.scopes.push(iter_scope)
        let step_r = self.est(comp.loop_step, depth + 1)
        ignore(self.scopes.pop())
        match init_r.bound.list_len {
          Some(_) =>
            accu_scope[comp.accu_var] = {
              ..widened_init,
              elem_weight: max_i64(
                widened_init.elem_weight,
                step_r.bound.elem_weight,
              ),
              node_weight: max_i64(
                widened_init.node_weight,
                sat_add(
                  1L,
                  sat_mul(bound, max_i64(1L, step_r.bound.elem_weight)),
                ),
              ),
            }
          None => ()
        }
        let res_r = self.est(comp.result, depth + 1)
        ignore(self.scopes.pop())
        let per_iter_max = sat_add(
          sat_add(cond_r.cost.max_cost, step_r.cost.max_cost),
          2L,
        )
        let total_max = sat_add(
          sat_add(
            sat_add(range_r.cost.max_cost, init_r.cost.max_cost),
            res_r.cost.max_cost,
          ),
          sat_mul(bound, per_iter_max),
        )
        let inner_dep = max_i32(
          cond_r.cost.max_comprehension_depth,
          step_r.cost.max_comprehension_depth,
        )
        {
          cost: {
            min_cost: sat_add(
              sat_add(range_r.cost.min_cost, init_r.cost.min_cost),
              res_r.cost.min_cost,
            ),
            max_cost: total_max,
            max_comprehension_depth: max_i32(
              max_i32(
                range_r.cost.max_comprehension_depth,
                init_r.cost.max_comprehension_depth,
              ),
              max_i32(res_r.cost.max_comprehension_depth, inner_dep + 1),
            ),
          },
          bound: res_r.bound,
        }
      }
    }
    @ast.Comprehension2(comp) => {
      let range_r = self.est(comp.iter_range, depth + 1)
      let init_r = self.est(comp.accu_init, depth + 1)
      let bound = max_i64(0L, range_r.bound.list_len.unwrap_or(safe_list))
      let accu_scope : Map[String, ValueBound] = Map([])
      if bound == 0L {
        accu_scope[comp.accu_var] = init_r.bound
        self.scopes.push(accu_scope)
        let res_r = self.est(comp.result, depth + 1)
        ignore(self.scopes.pop())
        {
          cost: {
            min_cost: sat_add(
              sat_add(range_r.cost.min_cost, init_r.cost.min_cost),
              res_r.cost.min_cost,
            ),
            max_cost: sat_add(
              sat_add(range_r.cost.max_cost, init_r.cost.max_cost),
              res_r.cost.max_cost,
            ),
            max_comprehension_depth: max_i32(
              max_i32(
                range_r.cost.max_comprehension_depth,
                init_r.cost.max_comprehension_depth,
              ),
              res_r.cost.max_comprehension_depth,
            ),
          },
          bound: res_r.bound,
        }
      } else {
        let widened_init = match init_r.bound.list_len {
          Some(cur) => {
            let new_len = max_i64(cur, bound)
            {
              ..init_r.bound,
              list_len: Some(new_len),
              node_weight: max_i64(
                init_r.bound.node_weight,
                sat_add(1L, new_len),
              ),
            }
          }
          None => { ..init_r.bound, const_int: None, }
        }
        accu_scope[comp.accu_var] = widened_init
        self.scopes.push(accu_scope)
        let cond_r = self.est(comp.loop_condition, depth + 1)
        let iter_scope : Map[String, ValueBound] = Map([])
        iter_scope[comp.iter_var] = ValueBound::leaf()
        iter_scope[comp.iter_var2] = {
          ..ValueBound::leaf(),
          node_weight: range_r.bound.elem_weight,
        }
        self.scopes.push(iter_scope)
        let step_r = self.est(comp.loop_step, depth + 1)
        ignore(self.scopes.pop())
        match init_r.bound.list_len {
          Some(_) =>
            accu_scope[comp.accu_var] = {
              ..widened_init,
              elem_weight: max_i64(
                widened_init.elem_weight,
                step_r.bound.elem_weight,
              ),
              node_weight: max_i64(
                widened_init.node_weight,
                sat_add(
                  1L,
                  sat_mul(bound, max_i64(1L, step_r.bound.elem_weight)),
                ),
              ),
            }
          None => ()
        }
        let res_r = self.est(comp.result, depth + 1)
        ignore(self.scopes.pop())
        let per_iter_max = sat_add(
          sat_add(cond_r.cost.max_cost, step_r.cost.max_cost),
          2L,
        )
        let total_max = sat_add(
          sat_add(
            sat_add(range_r.cost.max_cost, init_r.cost.max_cost),
            res_r.cost.max_cost,
          ),
          sat_mul(bound, per_iter_max),
        )
        let inner_dep = max_i32(
          cond_r.cost.max_comprehension_depth,
          step_r.cost.max_comprehension_depth,
        )
        {
          cost: {
            min_cost: sat_add(
              sat_add(range_r.cost.min_cost, init_r.cost.min_cost),
              res_r.cost.min_cost,
            ),
            max_cost: total_max,
            max_comprehension_depth: max_i32(
              max_i32(
                range_r.cost.max_comprehension_depth,
                init_r.cost.max_comprehension_depth,
              ),
              max_i32(res_r.cost.max_comprehension_depth, inner_dep + 1),
            ),
          },
          bound: res_r.bound,
        }
      }
    }
  }
}

///|
/// Estimates worst-case and best-case static execution cost of `expr` using
/// inferred `node_types` from `check()` to tighten scalar vs compound bounds.
pub fn estimate_cost_with_types(
  expr : @ast.Expr,
  node_types : Map[Int32, @ast.CelType],
  max_list_size~ : Int64 = 100L,
  max_string_size~ : Int64 = 1024L,
) -> CostEstimate {
  let ctx : CostCtx = {
    max_list_size,
    max_string_size,
    node_types,
    scopes: [],
    visited: 0,
  }
  ctx.est(expr, 0).cost
}

///|
/// Estimates worst-case and best-case static execution cost of `expr`
/// (Kubernetes CEL CostBudget model: `max_list_size` bounds comprehension iterations).
pub fn estimate_cost(
  expr : @ast.Expr,
  max_list_size~ : Int64 = 100L,
  max_string_size~ : Int64 = 1024L,
) -> CostEstimate {
  estimate_cost_with_types(expr, Map([]), max_list_size~, max_string_size~)
}

///|
/// Statically type-checks `expr` under `env` and estimates worst-case execution cost.
pub fn check(
  expr : @ast.Expr,
  env : TypeEnv,
  max_list_size~ : Int64 = 100L,
  max_string_size~ : Int64 = 1024L,
) -> CheckedExpr {
  check_rich(expr, env, max_list_size~, max_string_size~).0
}

///|
/// Statically type-checks `expr` under `env` and also returns the inferred `RichType`
/// preserving `type(T)` inner types, parameterized abstract types, and generic results.
pub fn check_rich(
  expr : @ast.Expr,
  env : TypeEnv,
  max_list_size~ : Int64 = 100L,
  max_string_size~ : Int64 = 1024L,
) -> (CheckedExpr, RichType) {
  let state : CheckerState = {
    env,
    scopes: [],
    itype_scopes: [],
    nullable_scopes: [],
    nullable_inner_scopes: [],
    nullable_nodes: Map([]),
    nullable_inner_nodes: Map([]),
    node_types: Map([]),
    node_itypes: Map([]),
    tvars: [],
    diagnostics: [],
  }
  let result_type = state.check_expr(expr)
  let rich_result = state.to_rich_type(state.expr_itype(expr))
  let cost = estimate_cost_with_types(
    expr,
    state.node_types,
    max_list_size~,
    max_string_size~,
  )
  (
    {
      expr,
      result_type,
      node_types: state.node_types,
      diagnostics: state.diagnostics,
      cost,
    },
    rich_result,
  )
}

///|
/// Converts a `RichType` into canonical `cel.expr.Type`-compatible JSON for tooling/conformance.
pub fn rich_type_to_json(rt : RichType) -> Json {
  match rt {
    Basic(ct) =>
      match ct {
        @ast.Dyn => Json::string("dyn")
        @ast.Null => Json::string("null_type")
        @ast.Bool => Json::string("bool")
        @ast.Int => Json::string("int")
        @ast.Uint => Json::string("uint")
        @ast.Double => Json::string("double")
        @ast.String => Json::string("string")
        @ast.Bytes => Json::string("bytes")
        @ast.Duration => Json::string("google.protobuf.Duration")
        @ast.Timestamp => Json::string("google.protobuf.Timestamp")
        @ast.Type => Json::string("type")
        @ast.Object(name) => { "message_type": Json::string(name) }
        @ast.List(el) => { "list_type": rich_type_to_json(Basic(el)) }
        @ast.Map(k, v) =>
          {
            "map_type": {
              "key_type": rich_type_to_json(Basic(k)),
              "value_type": rich_type_to_json(Basic(v)),
            },
          }
        @ast.Optional(el) =>
          {
            "abstract_type": {
              "name": Json::string("optional_type"),
              "parameter_types": [rich_type_to_json(Basic(el))],
            },
          }
      }
    Wrapper(ct) => { "wrapper": rich_type_to_json(Basic(ct)) }
    List(el) => { "list_type": rich_type_to_json(el) }
    Map(k, v) =>
      {
        "map_type": {
          "key_type": rich_type_to_json(k),
          "value_type": rich_type_to_json(v),
        },
      }
    Optional(el) =>
      {
        "abstract_type": {
          "name": Json::string("optional_type"),
          "parameter_types": [rich_type_to_json(el)],
        },
      }
    TypeOf(el) => { "type": rich_type_to_json(el) }
    Abstract(name, ps) =>
      {
        "abstract_type": {
          "name": Json::string(name),
          "parameter_types": ps.map(rich_type_to_json),
        },
      }
    TypeParam(name) => { "type_param": Json::string(name) }
  }
}
