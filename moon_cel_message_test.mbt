///|
fn build_test_proto_env(
  syntax : @moon_cel.MessageSyntax,
  container : String,
) -> @moon_cel.TypeEnv {
  let prefix = container
  let nested_name = prefix + ".NestedMessage"
  let enum_name = prefix + ".NestedEnum"
  let msg_name = prefix + ".TestMsg"

  let nested_schema = @moon_cel.MessageSchema::new(nested_name, syntax, [
    @moon_cel.FieldSchema::new(
      "bb",
      @moon_cel.FieldKind::Scalar(@moon_cel.ScalarKind::Int32),
      syntax~,
      number=1,
    ),
  ])
  let enum_schema = @moon_cel.EnumSchema::new(enum_name, [
    ("FOO", 0L),
    ("BAR", 1L),
    ("BAZ", 2L),
  ])
  let int32_default : @moon_cel.FieldDefault = match syntax {
    Proto2 => @moon_cel.FieldDefault::Int(-32L)
    Proto3 => @moon_cel.FieldDefault::Zero
  }
  let enum_default : @moon_cel.FieldDefault = match syntax {
    Proto2 => @moon_cel.FieldDefault::Int(1L)
    Proto3 => @moon_cel.FieldDefault::Zero
  }
  let msg_schema = @moon_cel.MessageSchema::new(msg_name, syntax, [
    @moon_cel.FieldSchema::new(
      "single_int32",
      @moon_cel.FieldKind::Scalar(@moon_cel.ScalarKind::Int32),
      syntax~,
      number=1,
      default_value=int32_default,
    ),
    @moon_cel.FieldSchema::new(
      "single_fixed32",
      @moon_cel.FieldKind::Scalar(@moon_cel.ScalarKind::Fixed32),
      syntax~,
      number=2,
    ),
    @moon_cel.FieldSchema::new(
      "opt_str",
      @moon_cel.FieldKind::Scalar(@moon_cel.ScalarKind::String),
      syntax~,
      number=3,
      presence=Some(@moon_cel.FieldPresence::Explicit),
    ),
    @moon_cel.FieldSchema::new(
      "standalone_enum",
      @moon_cel.FieldKind::Scalar(@moon_cel.ScalarKind::Enum(enum_name)),
      syntax~,
      number=4,
    ),
    @moon_cel.FieldSchema::new(
      "standalone_message",
      @moon_cel.FieldKind::Message(nested_name),
      syntax~,
      number=5,
    ),
    @moon_cel.FieldSchema::new(
      "oneof_msg",
      @moon_cel.FieldKind::Message(nested_name),
      syntax~,
      number=6,
      oneof_group=Some("kind"),
    ),
    @moon_cel.FieldSchema::new(
      "oneof_enum",
      @moon_cel.FieldKind::Scalar(@moon_cel.ScalarKind::Enum(enum_name)),
      syntax~,
      number=7,
      default_value=enum_default,
      oneof_group=Some("kind"),
    ),
    @moon_cel.FieldSchema::new(
      "single_int32_wrapper",
      @moon_cel.FieldKind::Wrapper(@moon_cel.ScalarKind::Int32),
      syntax~,
      number=8,
    ),
    @moon_cel.FieldSchema::new(
      "single_any",
      @moon_cel.FieldKind::Message("google.protobuf.Any"),
      syntax~,
      number=9,
    ),
    @moon_cel.FieldSchema::new(
      "single_value",
      @moon_cel.FieldKind::Message("google.protobuf.Value"),
      syntax~,
      number=10,
    ),
    @moon_cel.FieldSchema::new(
      "repeated_int32",
      @moon_cel.FieldKind::Repeated(
        @moon_cel.FieldKind::Scalar(@moon_cel.ScalarKind::Int32),
      ),
      syntax~,
      number=11,
    ),
    @moon_cel.FieldSchema::new(
      "map_string_string",
      @moon_cel.FieldKind::Map(
        @moon_cel.ScalarKind::String,
        @moon_cel.FieldKind::Scalar(@moon_cel.ScalarKind::String),
      ),
      syntax~,
      number=12,
    ),
  ])
  let ext_schema = @moon_cel.ExtensionSchema::new(
    prefix + ".int32_ext",
    msg_name,
    @moon_cel.FieldSchema::new(
      prefix + ".int32_ext",
      @moon_cel.FieldKind::Scalar(@moon_cel.ScalarKind::Int32),
      syntax=@moon_cel.MessageSyntax::Proto2,
      number=1000,
    ),
  )
  @moon_cel.type_env(container~)
  .with_message_schema(nested_schema)
  .with_message_schema(msg_schema)
  .with_enum(enum_schema)
  .with_extension(ext_schema)
}

///|
fn eval_with_env(src : String, env : @moon_cel.TypeEnv) -> @moon_cel.Value {
  let prog = @moon_cel.compile(src, env~).unwrap()
  prog.eval(@moon_cel.activation()).unwrap().value
}

///|
test "cel v0.26.0 message semantics: field defaults & nested default traversal" {
  let env2 = build_test_proto_env(@moon_cel.MessageSyntax::Proto2, "test.p2")
  let env3 = build_test_proto_env(@moon_cel.MessageSyntax::Proto3, "test.p3")
  // Proto2 custom default (-32) vs Proto3 zero default (0)
  assert_eq(
    eval_with_env("TestMsg{}.single_int32", env2),
    @moon_cel.val_int(-32L),
  )
  assert_eq(
    eval_with_env("TestMsg{}.single_int32", env3),
    @moon_cel.val_int(0L),
  )
  // Unset fixed32, enum, wrapper, repeated, map, and nested message traversal
  assert_eq(
    eval_with_env("TestMsg{}.single_fixed32", env2),
    @moon_cel.val_uint(0UL),
  )
  assert_eq(
    eval_with_env("TestMsg{}.standalone_message.bb", env2),
    @moon_cel.val_int(0L),
  )
  assert_eq(
    eval_with_env("TestMsg{}.standalone_message.bb", env3),
    @moon_cel.val_int(0L),
  )
  assert_eq(
    eval_with_env("TestMsg{}.single_int32_wrapper == null", env2),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_with_env("TestMsg{}.repeated_int32", env3),
    @moon_cel.val_list([]),
  )
  assert_eq(
    eval_with_env("TestMsg{}.map_string_string", env3),
    @moon_cel.val_map([]),
  )
}

///|
test "cel v0.26.0 message semantics: proto2 vs proto3 field presence & oneof" {
  let env2 = build_test_proto_env(@moon_cel.MessageSyntax::Proto2, "test.p2")
  let env3 = build_test_proto_env(@moon_cel.MessageSyntax::Proto3, "test.p3")
  // Proto2 explicit presence: setting to default (-32 or FOO=0) still has() == true
  assert_eq(
    eval_with_env("!has(TestMsg{}.single_int32)", env2),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_with_env("has(TestMsg{single_int32: -32}.single_int32)", env2),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_with_env(
      "has(TestMsg{standalone_enum: NestedEnum.FOO}.standalone_enum)", env2,
    ),
    @moon_cel.val_bool(true),
  )
  // Proto3 implicit presence: setting scalar/enum to zero makes has() == false
  assert_eq(
    eval_with_env("has(TestMsg{single_int32: 0}.single_int32)", env3),
    @moon_cel.val_bool(false),
  )
  assert_eq(
    eval_with_env(
      "has(TestMsg{standalone_enum: NestedEnum.FOO}.standalone_enum)", env3,
    ),
    @moon_cel.val_bool(false),
  )
  // Proto3 explicit optional, singular message, and oneof have explicit presence even for zero/empty
  assert_eq(
    eval_with_env("has(TestMsg{opt_str: ''}.opt_str)", env3),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_with_env(
      "has(TestMsg{standalone_message: NestedMessage{}}.standalone_message)", env3,
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_with_env("has(TestMsg{oneof_enum: NestedEnum.FOO}.oneof_enum)", env3),
    @moon_cel.val_bool(true),
  )
  // Oneof mutual exclusion: setting oneof_enum clears earlier oneof_msg
  assert_eq(
    eval_with_env(
      "!has(TestMsg{oneof_msg: NestedMessage{bb: 7}, oneof_enum: NestedEnum.BAR}.oneof_msg)",
      env3,
    ),
    @moon_cel.val_bool(true),
  )
  // Collections present iff non-empty
  assert_eq(
    eval_with_env(
      "!has(TestMsg{repeated_int32: []}.repeated_int32) && has(TestMsg{repeated_int32: [1]}.repeated_int32)",
      env3,
    ),
    @moon_cel.val_bool(true),
  )
  // Optional select .? respects field presence
  assert_eq(
    eval_with_env(
      "!TestMsg{}.?repeated_int32.hasValue() && TestMsg{repeated_int32: [9]}.?repeated_int32.value() == [9]",
      env2,
    ),
    @moon_cel.val_bool(true),
  )
}

///|
test "cel v0.26.0 message semantics: set_null, Any wire codec, Value JSON, and proto2 ext" {
  let env2 = build_test_proto_env(@moon_cel.MessageSyntax::Proto2, "test.p2")
  // set_null clears nullable message/wrapper/Any fields
  assert_eq(
    eval_with_env(
      "TestMsg{standalone_message: null} == TestMsg{} && TestMsg{single_int32_wrapper: null} == TestMsg{}",
      env2,
    ),
    @moon_cel.val_bool(true),
  )
  // Proto2: explicit default != unset message; Proto3: implicit zero == unset message
  assert_eq(
    eval_with_env("TestMsg{single_int32: -32} == TestMsg{}", env2),
    @moon_cel.val_bool(false),
  )
  let env3 = build_test_proto_env(@moon_cel.MessageSyntax::Proto3, "test.p3")
  assert_eq(
    eval_with_env("TestMsg{single_int32: 0} == TestMsg{}", env3),
    @moon_cel.val_bool(true),
  )
  // Any packing, unpacking, and wire decode
  assert_eq(
    eval_with_env(
      "TestMsg{single_any: TestMsg{single_int32: 150}}.single_any.single_int32 == 150",
      env2,
    ),
    @moon_cel.val_bool(true),
  )
  assert_eq(
    eval_with_env(
      "google.protobuf.Any{type_url: 'type.googleapis.com/test.p2.TestMsg', value: b'\\x08\\x96\\x01'}.single_int32 == 150",
      env2,
    ),
    @moon_cel.val_bool(true),
  )
  // proto2 extension via proto.hasExt / proto.getExt / backtick field
  let env_with_var = env2.with_var("msg", @moon_cel.t_object("test.p2.TestMsg"))
  let msg_val = @moon_cel.val_object("test.p2.TestMsg", [
    ("test.p2.int32_ext", @moon_cel.val_int(42L)),
  ])
  let p = @moon_cel.compile(
    "proto.hasExt(msg, test.p2.int32_ext) && proto.getExt(msg, test.p2.int32_ext) == 42 && msg.`test.p2.int32_ext` == 42",
    env=env_with_var,
  ).unwrap()
  let act = @moon_cel.activation().with_var("msg", msg_val)
  assert_eq(p.eval(act).unwrap().value, @moon_cel.val_bool(true))
}
