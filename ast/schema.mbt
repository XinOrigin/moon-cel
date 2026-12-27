///|
/// Protobuf schema syntax edition governing default field presence semantics.
#derive(Eq, Debug)
pub(all) enum MessageSyntax {
  Proto2
  Proto3
}

///|
/// Field presence tracking rule in CEL (`cel-spec` v0.26.0).
#derive(Eq, Debug)
pub(all) enum FieldPresence {
  /// Presence is tracked explicitly (`proto2` optional/required, `proto3` optional,
  /// message-typed singular fields, and `oneof` members).
  Explicit
  /// Presence is true iff value != type zero value (`proto3` non-optional scalar/enum).
  Implicit
  /// Repeated / map collection field: present iff non-empty.
  Collection
}

///|
/// Scalar/enum wire and range kinds for protobuf/CEL message fields.
#derive(Eq, Debug)
pub(all) enum ScalarKind {
  Bool
  Int32
  Int64
  Sint32
  Sint64
  Sfixed32
  Sfixed64
  Uint32
  Uint64
  Fixed32
  Fixed64
  Float
  Double
  String
  Bytes
  Enum(String)
}

///|
/// Field value kind in a `MessageSchema`.
#derive(Eq, Debug)
pub(all) enum FieldKind {
  Scalar(ScalarKind)
  Message(String)
  Wrapper(ScalarKind)
  Repeated(FieldKind)
  Map(ScalarKind, FieldKind)
}

///|
/// Static default value specification for a message field (`proto2` custom defaults or `Zero`).
#derive(Eq, Debug)
pub(all) enum FieldDefault {
  Zero
  Bool(Bool)
  Int(Int64)
  Uint(UInt64)
  Double(Double)
  String(String)
  Bytes(Bytes)
}

///|
/// Metadata for a single field inside a `MessageSchema` or `ExtensionSchema`.
#derive(Eq, Debug)
pub(all) struct FieldSchema {
  name : String
  number : Int32
  kind : FieldKind
  presence : FieldPresence
  default_value : FieldDefault
  oneof_group : String?
}

///|
/// Full CEL message descriptor supporting proto2/proto3 presence, defaults, oneofs, and wire tags.
#derive(Eq, Debug)
pub(all) struct MessageSchema {
  name : String
  syntax : MessageSyntax
  fields : Map[String, FieldSchema]
  fields_by_number : Map[Int32, FieldSchema]
  oneofs : Map[String, Array[String]]
}

///|
/// Registered protobuf enum type with symbolic member constants.
#derive(Eq, Debug)
pub(all) struct EnumSchema {
  name : String
  values : Map[String, Int64]
}

///|
/// Proto2 extension field declaration attached to an extendee message type.
#derive(Eq, Debug)
pub(all) struct ExtensionSchema {
  full_name : String
  extendee : String
  field : FieldSchema
}

///|
/// Shared registry of message schemas, enums, and extensions across compile & runtime.
#derive(Eq, Debug)
pub(all) struct SchemaRegistry {
  messages : Map[String, MessageSchema]
  enums : Map[String, EnumSchema]
  extensions : Map[String, ExtensionSchema]
}

///|
/// Maps a `ScalarKind` to its CEL static type.
pub fn ScalarKind::to_cel_type(self : ScalarKind) -> CelType {
  match self {
    Bool => CelType::Bool
    Int32 | Int64 | Sint32 | Sint64 | Sfixed32 | Sfixed64 | Enum(_) =>
      CelType::Int
    Uint32 | Uint64 | Fixed32 | Fixed64 => CelType::Uint
    Float | Double => CelType::Double
    String => CelType::String
    Bytes => CelType::Bytes
  }
}

///|
/// Maps a `FieldKind` to its CEL static type (unboxing well-known wrappers/containers).
pub fn FieldKind::to_cel_type(self : FieldKind) -> CelType {
  match self {
    Scalar(s) => s.to_cel_type()
    Wrapper(s) => s.to_cel_type()
    Message("google.protobuf.Timestamp") => CelType::Timestamp
    Message("google.protobuf.Duration") => CelType::Duration
    Message("google.protobuf.Struct") =>
      CelType::Map(CelType::String, CelType::Dyn)
    Message("google.protobuf.ListValue") => CelType::List(CelType::Dyn)
    Message("google.protobuf.Value") | Message("google.protobuf.Any") =>
      CelType::Dyn
    Message("google.protobuf.NullValue") => CelType::Null
    Message(name) => CelType::Object(name)
    Repeated(elem) => CelType::List(elem.to_cel_type())
    Map(k, v) => CelType::Map(k.to_cel_type(), v.to_cel_type())
  }
}

///|
/// Reports whether `null` is a valid assignable value for this field kind in CEL.
pub fn FieldKind::is_nullable(self : FieldKind) -> Bool {
  match self {
    Wrapper(_) => true
    Message("google.protobuf.Struct") | Message("google.protobuf.ListValue") =>
      false
    Message(_) => true
    _ => false
  }
}

///|
/// Returns the protobuf wire type tag (0=varint, 1=64-bit, 2=length-delimited, 5=32-bit).
pub fn ScalarKind::wire_type(self : ScalarKind) -> Int32 {
  match self {
    Bool | Int32 | Int64 | Sint32 | Sint64 | Uint32 | Uint64 | Enum(_) => 0
    Fixed64 | Sfixed64 | Double => 1
    String | Bytes => 2
    Fixed32 | Sfixed32 | Float => 5
  }
}

///|
/// Builds a `FieldSchema` with sensible defaults for presence based on `syntax` if unspecified.
pub fn FieldSchema::new(
  name : String,
  kind : FieldKind,
  syntax~ : MessageSyntax = Proto3,
  number~ : Int32 = 0,
  presence~ : FieldPresence? = None,
  default_value~ : FieldDefault = Zero,
  oneof_group~ : String? = None,
) -> FieldSchema {
  let eff_presence = match presence {
    Some(p) => p
    None =>
      match kind {
        Repeated(_) | Map(_, _) => Collection
        Message(_) | Wrapper(_) => Explicit
        Scalar(_) =>
          match oneof_group {
            Some(_) => Explicit
            None =>
              match syntax {
                Proto2 => Explicit
                Proto3 => Implicit
              }
          }
      }
  }
  { name, number, kind, presence: eff_presence, default_value, oneof_group, }
}

///|
/// Constructs a `MessageSchema`, indexing fields by name, field number, and oneof group.
pub fn MessageSchema::new(
  name : String,
  syntax : MessageSyntax,
  field_list : Array[FieldSchema],
) -> MessageSchema {
  let fields : Map[String, FieldSchema] = Map([])
  let fields_by_number : Map[Int32, FieldSchema] = Map([])
  let oneofs : Map[String, Array[String]] = Map([])
  for f in field_list {
    fields[f.name] = f
    if f.number > 0 {
      fields_by_number[f.number] = f
    }
    match f.oneof_group {
      Some(g) => {
        let arr = match oneofs.get(g) {
          Some(existing) => existing
          None => []
        }
        arr.push(f.name)
        oneofs[g] = arr
      }
      None => ()
    }
  }
  { name, syntax, fields, fields_by_number, oneofs, }
}

///|
/// Constructs an `EnumSchema` from `(member_name, int64_value)` pairs.
pub fn EnumSchema::new(
  name : String,
  entries : Array[(String, Int64)],
) -> EnumSchema {
  let values : Map[String, Int64] = Map([])
  for entry in entries {
    values[entry.0] = entry.1
  }
  { name, values, }
}

///|
/// Constructs a proto2 `ExtensionSchema` targeting `extendee`.
pub fn ExtensionSchema::new(
  full_name : String,
  extendee : String,
  field : FieldSchema,
) -> ExtensionSchema {
  { full_name, extendee, field, }
}

///|
/// Creates an empty `SchemaRegistry`.
pub fn SchemaRegistry::new() -> SchemaRegistry {
  { messages: Map([]), enums: Map([]), extensions: Map([]), }
}

///|
/// Returns a new `SchemaRegistry` with `schema` added/replaced.
pub fn SchemaRegistry::with_message(
  self : SchemaRegistry,
  schema : MessageSchema,
) -> SchemaRegistry {
  let messages = self.messages.copy()
  messages[schema.name] = schema
  { messages, enums: self.enums.copy(), extensions: self.extensions.copy(), }
}

///|
/// Returns a new `SchemaRegistry` with `schema` added/replaced.
pub fn SchemaRegistry::with_enum(
  self : SchemaRegistry,
  schema : EnumSchema,
) -> SchemaRegistry {
  let enums = self.enums.copy()
  enums[schema.name] = schema
  { messages: self.messages.copy(), enums, extensions: self.extensions.copy(), }
}

///|
/// Returns a new `SchemaRegistry` with `ext` added/replaced.
pub fn SchemaRegistry::with_extension(
  self : SchemaRegistry,
  ext : ExtensionSchema,
) -> SchemaRegistry {
  let extensions = self.extensions.copy()
  extensions[ext.full_name] = ext
  { messages: self.messages.copy(), enums: self.enums.copy(), extensions, }
}

///|
/// Merges `other` onto `self` (entries in `other` override same-named entries in `self`).
pub fn SchemaRegistry::merge(
  self : SchemaRegistry,
  other : SchemaRegistry,
) -> SchemaRegistry {
  if other.messages.is_empty() &&
    other.enums.is_empty() &&
    other.extensions.is_empty() {
    return self
  }
  if self.messages.is_empty() &&
    self.enums.is_empty() &&
    self.extensions.is_empty() {
    return other
  }
  let messages = self.messages.copy()
  for k, v in other.messages {
    messages[k] = v
  }
  let enums = self.enums.copy()
  for k, v in other.enums {
    enums[k] = v
  }
  let extensions = self.extensions.copy()
  for k, v in other.extensions {
    extensions[k] = v
  }
  { messages, enums, extensions, }
}
