/*
 * Copyright 2026 XinOrigin. Licensed under the Apache License, Version 2.0.
 * Modified/derived conformance exporter for Google CEL (`cel.dev/expr` / `google/cel-spec`,
 * Copyright The CEL Authors, Apache License, Version 2.0, https://github.com/google/cel-spec).
 * Exports `tests/simple/testdata/*.textproto` into portable `cases.json` vectors
 * and exports `proto2`/`proto3` message, enum, and extension schemas into `proto_schemas.json`.
 * See `../../LICENSE` and `../../NOTICE` for full license and attribution notices.
 */
package main

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"

	exprpb "cel.dev/expr"
	_ "cel.dev/expr/conformance/proto2"
	_ "cel.dev/expr/conformance/proto3"
	testpb "cel.dev/expr/conformance/test"
	"google.golang.org/protobuf/encoding/prototext"
	"google.golang.org/protobuf/proto"
	"google.golang.org/protobuf/reflect/protoreflect"
	"google.golang.org/protobuf/reflect/protoregistry"
	"google.golang.org/protobuf/types/known/anypb"
	"google.golang.org/protobuf/types/known/durationpb"
	"google.golang.org/protobuf/types/known/fieldmaskpb"
	"google.golang.org/protobuf/types/known/structpb"
	"google.golang.org/protobuf/types/known/timestamppb"
	"google.golang.org/protobuf/types/known/wrapperspb"
)

type TaggedVal struct {
	Kind     string          `json:"kind"`
	Val      string          `json:"val,omitempty"`
	BoolVal  bool            `json:"bool_val,omitempty"`
	ListVal  []TaggedVal     `json:"list_val,omitempty"`
	MapVal   []TaggedMapItem `json:"map_val,omitempty"`
	TypeName string          `json:"type_name,omitempty"`
	Fields   []TaggedMapItem `json:"fields,omitempty"`
}

type TaggedMapItem struct {
	Key   TaggedVal `json:"key"`
	Value TaggedVal `json:"value"`
}

type BindingItem struct {
	Name  string    `json:"name"`
	Value TaggedVal `json:"value"`
}

type TypeEnvItem struct {
	Name string       `json:"name"`
	Type string       `json:"type"`
	Elem *TypeEnvType `json:"type_spec,omitempty"`
}

type TypeEnvType struct {
	Kind   string         `json:"kind"`
	Name   string         `json:"name,omitempty"`
	Elem   *TypeEnvType   `json:"elem,omitempty"`
	Key    *TypeEnvType   `json:"key,omitempty"`
	Val    *TypeEnvType   `json:"val,omitempty"`
	Params []*TypeEnvType `json:"params,omitempty"`
}

type FuncOverloadOut struct {
	Params     []*TypeEnvType `json:"params,omitempty"`
	Result     *TypeEnvType   `json:"result"`
	IsInstance bool           `json:"is_instance,omitempty"`
}

type FuncDeclOut struct {
	Name      string            `json:"name"`
	Overloads []FuncOverloadOut `json:"overloads"`
}

type CaseOut struct {
	Suite        string        `json:"suite"`
	Section      string        `json:"section"`
	Name         string        `json:"name"`
	Expr         string        `json:"expr"`
	DisableCheck bool          `json:"disable_check"`
	CheckOnly    bool          `json:"check_only,omitempty"`
	Container    string        `json:"container,omitempty"`
	TypeEnv      []TypeEnvItem `json:"type_env,omitempty"`
	FuncDecls    []FuncDeclOut `json:"func_decls,omitempty"`
	HasFuncDecl  bool          `json:"has_func_decl,omitempty"`
	Bindings     []BindingItem `json:"bindings,omitempty"`
	ExpectKind   string        `json:"expect_kind"` // "value" | "error" | "unknown" | "typed_result"
	ExpectVal    *TaggedVal    `json:"expect_val,omitempty"`
	ExpectType   *TypeEnvType  `json:"expect_type,omitempty"`
	Skipped      string        `json:"skipped,omitempty"`
}

type FieldKindOut struct {
	Kind   string        `json:"kind"` // "scalar" | "message" | "wrapper" | "repeated" | "map"
	Scalar string        `json:"scalar,omitempty"`
	Name   string        `json:"name,omitempty"`
	Elem   *FieldKindOut `json:"elem,omitempty"`
	Key    string        `json:"key,omitempty"`
	Val    *FieldKindOut `json:"val,omitempty"`
}

type FieldSchemaOut struct {
	Name       string       `json:"name"`
	Number     int32        `json:"number"`
	Kind       FieldKindOut `json:"kind"`
	Presence   string       `json:"presence"` // "explicit" | "implicit" | "collection"
	Default    *TaggedVal   `json:"default,omitempty"`
	OneofGroup string       `json:"oneof_group,omitempty"`
}

type MessageSchemaOut struct {
	Name   string           `json:"name"`
	Syntax string           `json:"syntax"` // "proto2" | "proto3"
	Fields []FieldSchemaOut `json:"fields"`
}

type EnumSchemaOut struct {
	Name   string           `json:"name"`
	Values map[string]int64 `json:"values"`
}

type ExtensionSchemaOut struct {
	FullName string         `json:"full_name"`
	Extendee string         `json:"extendee"`
	Field    FieldSchemaOut `json:"field"`
}

type SchemaBundleOut struct {
	Messages   []MessageSchemaOut   `json:"messages"`
	Enums      []EnumSchemaOut      `json:"enums"`
	Extensions []ExtensionSchemaOut `json:"extensions"`
}

func formatDouble(d float64) string {
	if math.IsNaN(d) {
		return "NaN"
	}
	if math.IsInf(d, 1) {
		return "+Inf"
	}
	if math.IsInf(d, -1) {
		return "-Inf"
	}
	return strconv.FormatFloat(d, 'g', 17, 64)
}

func convertType(t *exprpb.Type) (*TypeEnvType, string) {
	if t == nil {
		return &TypeEnvType{Kind: "dyn"}, ""
	}
	switch k := t.TypeKind.(type) {
	case *exprpb.Type_Dyn:
		return &TypeEnvType{Kind: "dyn"}, ""
	case *exprpb.Type_Null:
		return &TypeEnvType{Kind: "null"}, ""
	case *exprpb.Type_Primitive:
		switch k.Primitive {
		case exprpb.Type_BOOL:
			return &TypeEnvType{Kind: "bool"}, ""
		case exprpb.Type_INT64:
			return &TypeEnvType{Kind: "int"}, ""
		case exprpb.Type_UINT64:
			return &TypeEnvType{Kind: "uint"}, ""
		case exprpb.Type_DOUBLE:
			return &TypeEnvType{Kind: "double"}, ""
		case exprpb.Type_STRING:
			return &TypeEnvType{Kind: "string"}, ""
		case exprpb.Type_BYTES:
			return &TypeEnvType{Kind: "bytes"}, ""
		}
	case *exprpb.Type_Wrapper:
		var inner *TypeEnvType
		switch k.Wrapper {
		case exprpb.Type_BOOL:
			inner = &TypeEnvType{Kind: "bool"}
		case exprpb.Type_INT64:
			inner = &TypeEnvType{Kind: "int"}
		case exprpb.Type_UINT64:
			inner = &TypeEnvType{Kind: "uint"}
		case exprpb.Type_DOUBLE:
			inner = &TypeEnvType{Kind: "double"}
		case exprpb.Type_STRING:
			inner = &TypeEnvType{Kind: "string"}
		case exprpb.Type_BYTES:
			inner = &TypeEnvType{Kind: "bytes"}
		default:
			inner = &TypeEnvType{Kind: "dyn"}
		}
		return &TypeEnvType{Kind: "wrapper", Elem: inner}, ""
	case *exprpb.Type_WellKnown:
		switch k.WellKnown {
		case exprpb.Type_ANY:
			return &TypeEnvType{Kind: "dyn"}, ""
		case exprpb.Type_TIMESTAMP:
			return &TypeEnvType{Kind: "timestamp"}, ""
		case exprpb.Type_DURATION:
			return &TypeEnvType{Kind: "duration"}, ""
		}
	case *exprpb.Type_MessageType:
		switch k.MessageType {
		case "google.protobuf.Timestamp":
			return &TypeEnvType{Kind: "timestamp"}, ""
		case "google.protobuf.Duration":
			return &TypeEnvType{Kind: "duration"}, ""
		case "google.protobuf.Struct":
			return &TypeEnvType{
				Kind: "map",
				Key:  &TypeEnvType{Kind: "string"},
				Val:  &TypeEnvType{Kind: "dyn"},
			}, ""
		case "google.protobuf.ListValue":
			return &TypeEnvType{
				Kind: "list",
				Elem: &TypeEnvType{Kind: "dyn"},
			}, ""
		case "google.protobuf.Value", "google.protobuf.Any":
			return &TypeEnvType{Kind: "dyn"}, ""
		case "google.protobuf.NullValue":
			return &TypeEnvType{Kind: "null"}, ""
		case "google.protobuf.BoolValue":
			return &TypeEnvType{Kind: "wrapper", Elem: &TypeEnvType{Kind: "bool"}}, ""
		case "google.protobuf.Int32Value", "google.protobuf.Int64Value":
			return &TypeEnvType{Kind: "wrapper", Elem: &TypeEnvType{Kind: "int"}}, ""
		case "google.protobuf.UInt32Value", "google.protobuf.UInt64Value":
			return &TypeEnvType{Kind: "wrapper", Elem: &TypeEnvType{Kind: "uint"}}, ""
		case "google.protobuf.FloatValue", "google.protobuf.DoubleValue":
			return &TypeEnvType{Kind: "wrapper", Elem: &TypeEnvType{Kind: "double"}}, ""
		case "google.protobuf.StringValue":
			return &TypeEnvType{Kind: "wrapper", Elem: &TypeEnvType{Kind: "string"}}, ""
		case "google.protobuf.BytesValue":
			return &TypeEnvType{Kind: "wrapper", Elem: &TypeEnvType{Kind: "bytes"}}, ""
		case "google.protobuf.Empty":
			return &TypeEnvType{
				Kind: "map",
				Key:  &TypeEnvType{Kind: "string"},
				Val:  &TypeEnvType{Kind: "dyn"},
			}, ""
		default:
			return &TypeEnvType{Kind: "message", Name: k.MessageType}, ""
		}
	case *exprpb.Type_ListType_:
		el, skip := convertType(k.ListType.ElemType)
		if skip != "" {
			return nil, skip
		}
		return &TypeEnvType{Kind: "list", Elem: el}, ""
	case *exprpb.Type_MapType_:
		kt, skip1 := convertType(k.MapType.KeyType)
		if skip1 != "" {
			return nil, skip1
		}
		vt, skip2 := convertType(k.MapType.ValueType)
		if skip2 != "" {
			return nil, skip2
		}
		return &TypeEnvType{Kind: "map", Key: kt, Val: vt}, ""
	case *exprpb.Type_Type:
		if k.Type == nil {
			return &TypeEnvType{Kind: "type", Elem: &TypeEnvType{Kind: "dyn"}}, ""
		}
		inner, skip := convertType(k.Type)
		if skip != "" {
			return nil, skip
		}
		return &TypeEnvType{Kind: "type", Elem: inner}, ""
	case *exprpb.Type_TypeParam:
		return &TypeEnvType{Kind: "type_param", Name: k.TypeParam}, ""
	case *exprpb.Type_AbstractType_:
		if k.AbstractType != nil && k.AbstractType.Name == "optional_type" && len(k.AbstractType.ParameterTypes) == 1 {
			el, skip := convertType(k.AbstractType.ParameterTypes[0])
			if skip != "" {
				return nil, skip
			}
			return &TypeEnvType{Kind: "optional", Elem: el}, ""
		}
		if k.AbstractType != nil {
			params := make([]*TypeEnvType, 0, len(k.AbstractType.ParameterTypes))
			for _, pt := range k.AbstractType.ParameterTypes {
				conv, skip := convertType(pt)
				if skip != "" {
					return nil, skip
				}
				params = append(params, conv)
			}
			return &TypeEnvType{Kind: "abstract", Name: k.AbstractType.Name, Params: params}, ""
		}
		return &TypeEnvType{Kind: "dyn"}, ""
	}
	return &TypeEnvType{Kind: "dyn"}, ""
}

func convertStructPbValue(v *structpb.Value) TaggedVal {
	if v == nil {
		return TaggedVal{Kind: "null"}
	}
	switch k := v.Kind.(type) {
	case *structpb.Value_NullValue:
		return TaggedVal{Kind: "null"}
	case *structpb.Value_NumberValue:
		return TaggedVal{Kind: "double", Val: formatDouble(k.NumberValue)}
	case *structpb.Value_StringValue:
		return TaggedVal{Kind: "string", Val: k.StringValue}
	case *structpb.Value_BoolValue:
		return TaggedVal{Kind: "bool", BoolVal: k.BoolValue}
	case *structpb.Value_StructValue:
		return convertStructPbStruct(k.StructValue)
	case *structpb.Value_ListValue:
		return convertStructPbList(k.ListValue)
	default:
		return TaggedVal{Kind: "null"}
	}
}

func convertStructPbList(lv *structpb.ListValue) TaggedVal {
	if lv == nil {
		return TaggedVal{Kind: "list", ListVal: []TaggedVal{}}
	}
	items := make([]TaggedVal, 0, len(lv.Values))
	for _, elem := range lv.Values {
		items = append(items, convertStructPbValue(elem))
	}
	return TaggedVal{Kind: "list", ListVal: items}
}

func convertStructPbStruct(st *structpb.Struct) TaggedVal {
	if st == nil {
		return TaggedVal{Kind: "map", MapVal: []TaggedMapItem{}}
	}
	keys := make([]string, 0, len(st.Fields))
	for k := range st.Fields {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	entries := make([]TaggedMapItem, 0, len(keys))
	for _, k := range keys {
		entries = append(entries, TaggedMapItem{
			Key:   TaggedVal{Kind: "string", Val: k},
			Value: convertStructPbValue(st.Fields[k]),
		})
	}
	return TaggedVal{Kind: "map", MapVal: entries}
}

func convertScalarProtoValue(fd protoreflect.FieldDescriptor, v protoreflect.Value) TaggedVal {
	switch fd.Kind() {
	case protoreflect.BoolKind:
		return TaggedVal{Kind: "bool", BoolVal: v.Bool()}
	case protoreflect.Int32Kind, protoreflect.Sint32Kind, protoreflect.Sfixed32Kind,
		protoreflect.Int64Kind, protoreflect.Sint64Kind, protoreflect.Sfixed64Kind:
		return TaggedVal{Kind: "int", Val: strconv.FormatInt(v.Int(), 10)}
	case protoreflect.Uint32Kind, protoreflect.Fixed32Kind,
		protoreflect.Uint64Kind, protoreflect.Fixed64Kind:
		return TaggedVal{Kind: "uint", Val: strconv.FormatUint(v.Uint(), 10)}
	case protoreflect.FloatKind:
		return TaggedVal{Kind: "double", Val: formatDouble(float64(float32(v.Float())))}
	case protoreflect.DoubleKind:
		return TaggedVal{Kind: "double", Val: formatDouble(v.Float())}
	case protoreflect.StringKind:
		return TaggedVal{Kind: "string", Val: v.String()}
	case protoreflect.BytesKind:
		return TaggedVal{Kind: "bytes", Val: base64.StdEncoding.EncodeToString(v.Bytes())}
	case protoreflect.EnumKind:
		if fd.Enum().FullName() == "google.protobuf.NullValue" {
			return TaggedVal{Kind: "null"}
		}
		return TaggedVal{Kind: "int", Val: strconv.FormatInt(int64(v.Enum()), 10)}
	default:
		return TaggedVal{Kind: "null"}
	}
}

func convertProtoMessage(msg proto.Message) (TaggedVal, string) {
	fullName := string(msg.ProtoReflect().Descriptor().FullName())
	switch m := msg.(type) {
	case *timestamppb.Timestamp:
		return TaggedVal{Kind: "timestamp", Val: fmt.Sprintf("%d:%d", m.Seconds, m.Nanos)}, ""
	case *durationpb.Duration:
		return TaggedVal{Kind: "duration", Val: fmt.Sprintf("%d:%d", m.Seconds, m.Nanos)}, ""
	case *wrapperspb.BoolValue:
		return TaggedVal{Kind: "bool", BoolVal: m.Value}, ""
	case *wrapperspb.Int32Value:
		return TaggedVal{Kind: "int", Val: strconv.FormatInt(int64(m.Value), 10)}, ""
	case *wrapperspb.Int64Value:
		return TaggedVal{Kind: "int", Val: strconv.FormatInt(m.Value, 10)}, ""
	case *wrapperspb.UInt32Value:
		return TaggedVal{Kind: "uint", Val: strconv.FormatUint(uint64(m.Value), 10)}, ""
	case *wrapperspb.UInt64Value:
		return TaggedVal{Kind: "uint", Val: strconv.FormatUint(m.Value, 10)}, ""
	case *wrapperspb.FloatValue:
		return TaggedVal{Kind: "double", Val: formatDouble(float64(m.Value))}, ""
	case *wrapperspb.DoubleValue:
		return TaggedVal{Kind: "double", Val: formatDouble(m.Value)}, ""
	case *wrapperspb.StringValue:
		return TaggedVal{Kind: "string", Val: m.Value}, ""
	case *wrapperspb.BytesValue:
		return TaggedVal{Kind: "bytes", Val: base64.StdEncoding.EncodeToString(m.Value)}, ""
	case *structpb.Value:
		return convertStructPbValue(m), ""
	case *structpb.Struct:
		return convertStructPbStruct(m), ""
	case *structpb.ListValue:
		return convertStructPbList(m), ""
	case *fieldmaskpb.FieldMask:
		paths := make([]TaggedVal, 0, len(m.Paths))
		for _, p := range m.Paths {
			paths = append(paths, TaggedVal{Kind: "string", Val: p})
		}
		return TaggedVal{
			Kind:     "object",
			TypeName: "google.protobuf.FieldMask",
			Fields: []TaggedMapItem{
				{Key: TaggedVal{Kind: "string", Val: "paths"}, Value: TaggedVal{Kind: "list", ListVal: paths}},
			},
		}, ""
	case *anypb.Any:
		return TaggedVal{
			Kind:     "object",
			TypeName: "google.protobuf.Any",
			Fields: []TaggedMapItem{
				{Key: TaggedVal{Kind: "string", Val: "type_url"}, Value: TaggedVal{Kind: "string", Val: m.TypeUrl}},
				{Key: TaggedVal{Kind: "string", Val: "value"}, Value: TaggedVal{Kind: "bytes", Val: base64.StdEncoding.EncodeToString(m.Value)}},
			},
		}, ""
	}
	if fullName == "google.protobuf.Empty" {
		return TaggedVal{Kind: "map", MapVal: []TaggedMapItem{}}, ""
	}

	type fieldEntry struct {
		num  int32
		item TaggedMapItem
	}
	var collected []fieldEntry
	var rangeErr string
	msg.ProtoReflect().Range(func(fd protoreflect.FieldDescriptor, v protoreflect.Value) bool {
		fname := string(fd.Name())
		if fd.IsExtension() {
			fname = string(fd.FullName())
		}
		var tv TaggedVal
		if fd.IsMap() {
			mval := v.Map()
			var items []TaggedMapItem
			mval.Range(func(mk protoreflect.MapKey, mv protoreflect.Value) bool {
				ktv := convertScalarProtoValue(fd.MapKey(), mk.Value())
				var vtv TaggedVal
				if fd.MapValue().Kind() == protoreflect.MessageKind || fd.MapValue().Kind() == protoreflect.GroupKind {
					var errStr string
					vtv, errStr = convertProtoMessage(mv.Message().Interface())
					if errStr != "" {
						rangeErr = errStr
						return false
					}
				} else {
					vtv = convertScalarProtoValue(fd.MapValue(), mv)
				}
				items = append(items, TaggedMapItem{Key: ktv, Value: vtv})
				return true
			})
			if rangeErr != "" {
				return false
			}
			tv = TaggedVal{Kind: "map", MapVal: items}
		} else if fd.IsList() {
			lval := v.List()
			items := make([]TaggedVal, 0, lval.Len())
			for i := 0; i < lval.Len(); i++ {
				elem := lval.Get(i)
				var etv TaggedVal
				if fd.Kind() == protoreflect.MessageKind || fd.Kind() == protoreflect.GroupKind {
					var errStr string
					etv, errStr = convertProtoMessage(elem.Message().Interface())
					if errStr != "" {
						rangeErr = errStr
						return false
					}
				} else {
					etv = convertScalarProtoValue(fd, elem)
				}
				items = append(items, etv)
			}
			tv = TaggedVal{Kind: "list", ListVal: items}
		} else if fd.Kind() == protoreflect.MessageKind || fd.Kind() == protoreflect.GroupKind {
			var errStr string
			tv, errStr = convertProtoMessage(v.Message().Interface())
			if errStr != "" {
				rangeErr = errStr
				return false
			}
		} else {
			tv = convertScalarProtoValue(fd, v)
		}
		collected = append(collected, fieldEntry{
			num: int32(fd.Number()),
			item: TaggedMapItem{
				Key:   TaggedVal{Kind: "string", Val: fname},
				Value: tv,
			},
		})
		return true
	})
	if rangeErr != "" {
		return TaggedVal{}, rangeErr
	}
	sort.Slice(collected, func(i, j int) bool { return collected[i].num < collected[j].num })
	fields := make([]TaggedMapItem, 0, len(collected))
	for _, ce := range collected {
		fields = append(fields, ce.item)
	}
	return TaggedVal{
		Kind:     "object",
		TypeName: fullName,
		Fields:   fields,
	}, ""
}

func convertValue(v *exprpb.Value) (TaggedVal, string) {
	if v == nil {
		return TaggedVal{Kind: "null"}, ""
	}
	switch k := v.Kind.(type) {
	case *exprpb.Value_NullValue:
		return TaggedVal{Kind: "null"}, ""
	case *exprpb.Value_BoolValue:
		return TaggedVal{Kind: "bool", BoolVal: k.BoolValue}, ""
	case *exprpb.Value_Int64Value:
		return TaggedVal{Kind: "int", Val: strconv.FormatInt(k.Int64Value, 10)}, ""
	case *exprpb.Value_Uint64Value:
		return TaggedVal{Kind: "uint", Val: strconv.FormatUint(k.Uint64Value, 10)}, ""
	case *exprpb.Value_DoubleValue:
		return TaggedVal{Kind: "double", Val: formatDouble(k.DoubleValue)}, ""
	case *exprpb.Value_StringValue:
		return TaggedVal{Kind: "string", Val: k.StringValue}, ""
	case *exprpb.Value_BytesValue:
		return TaggedVal{Kind: "bytes", Val: base64.StdEncoding.EncodeToString(k.BytesValue)}, ""
	case *exprpb.Value_TypeValue:
		return TaggedVal{Kind: "type", Val: k.TypeValue}, ""
	case *exprpb.Value_ListValue:
		items := make([]TaggedVal, 0, len(k.ListValue.Values))
		for _, elem := range k.ListValue.Values {
			tv, skip := convertValue(elem)
			if skip != "" {
				return TaggedVal{}, skip
			}
			items = append(items, tv)
		}
		return TaggedVal{Kind: "list", ListVal: items}, ""
	case *exprpb.Value_MapValue:
		entries := make([]TaggedMapItem, 0, len(k.MapValue.Entries))
		for _, e := range k.MapValue.Entries {
			kv, skip1 := convertValue(e.Key)
			if skip1 != "" {
				return TaggedVal{}, skip1
			}
			vv, skip2 := convertValue(e.Value)
			if skip2 != "" {
				return TaggedVal{}, skip2
			}
			entries = append(entries, TaggedMapItem{Key: kv, Value: vv})
		}
		return TaggedVal{Kind: "map", MapVal: entries}, ""
	case *exprpb.Value_ObjectValue:
		anyVal := k.ObjectValue
		msg, err := anyVal.UnmarshalNew()
		if err != nil {
			return TaggedVal{}, "proto_unmarshal_err:" + anyVal.TypeUrl + ":" + err.Error()
		}
		return convertProtoMessage(msg)
	default:
		return TaggedVal{}, fmt.Sprintf("unsupported_value_kind:%T", v.Kind)
	}
}

func scalarKindName(fd protoreflect.FieldDescriptor) string {
	switch fd.Kind() {
	case protoreflect.BoolKind:
		return "bool"
	case protoreflect.Int32Kind:
		return "int32"
	case protoreflect.Int64Kind:
		return "int64"
	case protoreflect.Sint32Kind:
		return "sint32"
	case protoreflect.Sint64Kind:
		return "sint64"
	case protoreflect.Sfixed32Kind:
		return "sfixed32"
	case protoreflect.Sfixed64Kind:
		return "sfixed64"
	case protoreflect.Uint32Kind:
		return "uint32"
	case protoreflect.Uint64Kind:
		return "uint64"
	case protoreflect.Fixed32Kind:
		return "fixed32"
	case protoreflect.Fixed64Kind:
		return "fixed64"
	case protoreflect.FloatKind:
		return "float"
	case protoreflect.DoubleKind:
		return "double"
	case protoreflect.StringKind:
		return "string"
	case protoreflect.BytesKind:
		return "bytes"
	case protoreflect.EnumKind:
		return "enum:" + string(fd.Enum().FullName())
	default:
		return "int64"
	}
}

func singularFieldKind(fd protoreflect.FieldDescriptor) FieldKindOut {
	if fd.Kind() == protoreflect.MessageKind || fd.Kind() == protoreflect.GroupKind {
		mname := string(fd.Message().FullName())
		switch mname {
		case "google.protobuf.BoolValue":
			return FieldKindOut{Kind: "wrapper", Scalar: "bool"}
		case "google.protobuf.Int32Value":
			return FieldKindOut{Kind: "wrapper", Scalar: "int32"}
		case "google.protobuf.Int64Value":
			return FieldKindOut{Kind: "wrapper", Scalar: "int64"}
		case "google.protobuf.UInt32Value":
			return FieldKindOut{Kind: "wrapper", Scalar: "uint32"}
		case "google.protobuf.UInt64Value":
			return FieldKindOut{Kind: "wrapper", Scalar: "uint64"}
		case "google.protobuf.FloatValue":
			return FieldKindOut{Kind: "wrapper", Scalar: "float"}
		case "google.protobuf.DoubleValue":
			return FieldKindOut{Kind: "wrapper", Scalar: "double"}
		case "google.protobuf.StringValue":
			return FieldKindOut{Kind: "wrapper", Scalar: "string"}
		case "google.protobuf.BytesValue":
			return FieldKindOut{Kind: "wrapper", Scalar: "bytes"}
		default:
			return FieldKindOut{Kind: "message", Name: mname}
		}
	}
	if fd.Kind() == protoreflect.EnumKind && fd.Enum().FullName() == "google.protobuf.NullValue" {
		return FieldKindOut{Kind: "message", Name: "google.protobuf.NullValue"}
	}
	return FieldKindOut{Kind: "scalar", Scalar: scalarKindName(fd)}
}

func buildFieldSchemaOut(fd protoreflect.FieldDescriptor) FieldSchemaOut {
	var fk FieldKindOut
	var presence string
	if fd.IsMap() {
		valKind := singularFieldKind(fd.MapValue())
		fk = FieldKindOut{
			Kind: "map",
			Key:  scalarKindName(fd.MapKey()),
			Val:  &valKind,
		}
		presence = "collection"
	} else if fd.IsList() {
		elemKind := singularFieldKind(fd)
		fk = FieldKindOut{
			Kind: "repeated",
			Elem: &elemKind,
		}
		presence = "collection"
	} else {
		fk = singularFieldKind(fd)
		if fd.HasPresence() {
			presence = "explicit"
		} else {
			presence = "implicit"
		}
	}
	var defOut *TaggedVal
	if fd.HasDefault() {
		tv := convertScalarProtoValue(fd, fd.Default())
		defOut = &tv
	}
	oneofGroup := ""
	if oo := fd.ContainingOneof(); oo != nil && !oo.IsSynthetic() {
		oneofGroup = string(oo.Name())
	}
	return FieldSchemaOut{
		Name:       string(fd.Name()),
		Number:     int32(fd.Number()),
		Kind:       fk,
		Presence:   presence,
		Default:    defOut,
		OneofGroup: oneofGroup,
	}
}

func exportSchemas() SchemaBundleOut {
	bundle := SchemaBundleOut{}
	seenMsg := map[string]bool{}
	seenEnum := map[string]bool{}
	seenExt := map[string]bool{}

	var visitEnum func(ed protoreflect.EnumDescriptor)
	visitEnum = func(ed protoreflect.EnumDescriptor) {
		name := string(ed.FullName())
		if seenEnum[name] {
			return
		}
		seenEnum[name] = true
		vals := map[string]int64{}
		for i := 0; i < ed.Values().Len(); i++ {
			vd := ed.Values().Get(i)
			vals[string(vd.Name())] = int64(vd.Number())
		}
		bundle.Enums = append(bundle.Enums, EnumSchemaOut{Name: name, Values: vals})
	}

	var visitMessage func(md protoreflect.MessageDescriptor)
	visitMessage = func(md protoreflect.MessageDescriptor) {
		name := string(md.FullName())
		if seenMsg[name] {
			return
		}
		seenMsg[name] = true
		syntax := "proto3"
		if md.Syntax() == protoreflect.Proto2 {
			syntax = "proto2"
		}
		fields := make([]FieldSchemaOut, 0, md.Fields().Len())
		for i := 0; i < md.Fields().Len(); i++ {
			fields = append(fields, buildFieldSchemaOut(md.Fields().Get(i)))
		}
		bundle.Messages = append(bundle.Messages, MessageSchemaOut{
			Name:   name,
			Syntax: syntax,
			Fields: fields,
		})
		for i := 0; i < md.Messages().Len(); i++ {
			nt := md.Messages().Get(i)
			if !nt.IsMapEntry() {
				visitMessage(nt)
			}
		}
		for i := 0; i < md.Enums().Len(); i++ {
			visitEnum(md.Enums().Get(i))
		}
		for i := 0; i < md.Extensions().Len(); i++ {
			ext := md.Extensions().Get(i)
			fn := string(ext.FullName())
			if !seenExt[fn] {
				seenExt[fn] = true
				fs := buildFieldSchemaOut(ext)
				fs.Name = fn
				bundle.Extensions = append(bundle.Extensions, ExtensionSchemaOut{
					FullName: fn,
					Extendee: string(ext.ContainingMessage().FullName()),
					Field:    fs,
				})
			}
		}
	}

	protoregistry.GlobalFiles.RangeFiles(func(fd protoreflect.FileDescriptor) bool {
		pkg := string(fd.Package())
		if !strings.HasPrefix(pkg, "cel.expr.conformance.proto") {
			return true
		}
		for i := 0; i < fd.Messages().Len(); i++ {
			visitMessage(fd.Messages().Get(i))
		}
		for i := 0; i < fd.Enums().Len(); i++ {
			visitEnum(fd.Enums().Get(i))
		}
		for i := 0; i < fd.Extensions().Len(); i++ {
			ext := fd.Extensions().Get(i)
			fn := string(ext.FullName())
			if !seenExt[fn] {
				seenExt[fn] = true
				fs := buildFieldSchemaOut(ext)
				fs.Name = fn
				bundle.Extensions = append(bundle.Extensions, ExtensionSchemaOut{
					FullName: fn,
					Extendee: string(ext.ContainingMessage().FullName()),
					Field:    fs,
				})
			}
		}
		return true
	})

	sort.Slice(bundle.Messages, func(i, j int) bool { return bundle.Messages[i].Name < bundle.Messages[j].Name })
	sort.Slice(bundle.Enums, func(i, j int) bool { return bundle.Enums[i].Name < bundle.Enums[j].Name })
	sort.Slice(bundle.Extensions, func(i, j int) bool { return bundle.Extensions[i].FullName < bundle.Extensions[j].FullName })
	return bundle
}

func main() {
	files, err := filepath.Glob("testdata/*.textproto")
	if err != nil {
		panic(err)
	}
	sort.Strings(files)

	var out []CaseOut
	totalParsed := 0
	totalSkipped := 0

	for _, f := range files {
		raw, err := os.ReadFile(f)
		if err != nil {
			panic(err)
		}
		var stf testpb.SimpleTestFile
		if err := prototext.Unmarshal(raw, &stf); err != nil {
			panic(fmt.Errorf("unmarshal %s: %w", f, err))
		}
		suite := stf.Name
		for _, sec := range stf.Section {
			for _, tc := range sec.Test {
				totalParsed++
				c := CaseOut{
					Suite:        suite,
					Section:      sec.Name,
					Name:         tc.Name,
					Expr:         tc.Expr,
					DisableCheck: tc.DisableCheck,
					CheckOnly:    tc.CheckOnly,
					Container:    tc.Container,
				}
				// Check bindings
				if c.Skipped == "" && len(tc.Bindings) > 0 {
					keys := make([]string, 0, len(tc.Bindings))
					for k := range tc.Bindings {
						keys = append(keys, k)
					}
					sort.Strings(keys)
					for _, k := range keys {
						bv := tc.Bindings[k]
						switch bk := bv.Kind.(type) {
						case *exprpb.ExprValue_Value:
							tv, skip := convertValue(bk.Value)
							if skip != "" {
								c.Skipped = "binding_" + skip
								break
							}
							c.Bindings = append(c.Bindings, BindingItem{Name: k, Value: tv})
						default:
							c.Skipped = "non_value_binding"
						}
					}
				}
				// Check and export type_env declarations
				if c.Skipped == "" && len(tc.TypeEnv) > 0 {
					for _, decl := range tc.TypeEnv {
						if fnDecl := decl.GetFunction(); fnDecl != nil {
							c.HasFuncDecl = true
							var overloads []FuncOverloadOut
							for _, ovl := range fnDecl.GetOverloads() {
								var paramsOut []*TypeEnvType
								for _, p := range ovl.GetParams() {
									pt, skip := convertType(p)
									if skip != "" {
										c.Skipped = skip
										break
									}
									paramsOut = append(paramsOut, pt)
								}
								if c.Skipped != "" {
									break
								}
								resT, skip := convertType(ovl.GetResultType())
								if skip != "" {
									c.Skipped = skip
									break
								}
								overloads = append(overloads, FuncOverloadOut{
									Params:     paramsOut,
									Result:     resT,
									IsInstance: ovl.GetIsInstanceFunction(),
								})
							}
							if c.Skipped != "" {
								break
							}
							c.FuncDecls = append(c.FuncDecls, FuncDeclOut{
								Name:      decl.Name,
								Overloads: overloads,
							})
							continue
						}
						if ident := decl.GetIdent(); ident != nil && ident.Type != nil {
							ts, skip := convertType(ident.Type)
							if skip != "" {
								c.Skipped = skip
								break
							}
							c.TypeEnv = append(c.TypeEnv, TypeEnvItem{
								Name: decl.Name,
								Type: ts.Kind,
								Elem: ts,
							})
						}
					}
				}
				// Result matcher
				if c.Skipped == "" {
					switch m := tc.ResultMatcher.(type) {
					case nil:
						// Default in cel-spec: expects bool true!
						c.ExpectKind = "value"
						v := TaggedVal{Kind: "bool", BoolVal: true}
						c.ExpectVal = &v
					case *testpb.SimpleTest_Value:
						tv, skip := convertValue(m.Value)
						if skip != "" {
							c.Skipped = "expect_" + skip
						} else {
							c.ExpectKind = "value"
							c.ExpectVal = &tv
						}
					case *testpb.SimpleTest_TypedResult:
						tr := m.TypedResult
						if tr == nil {
							c.Skipped = "empty_typed_result"
						} else {
							if tr.DeducedType != nil {
								dt, skip := convertType(tr.DeducedType)
								if skip != "" {
									c.Skipped = "expect_" + skip
								} else {
									c.ExpectType = dt
								}
							}
							if c.Skipped == "" && tr.Result != nil && !tc.CheckOnly {
								tv, skip := convertValue(tr.Result)
								if skip != "" {
									c.Skipped = "expect_" + skip
								} else {
									c.ExpectVal = &tv
								}
							}
							if c.Skipped == "" {
								c.ExpectKind = "typed_result"
							}
						}
					case *testpb.SimpleTest_EvalError, *testpb.SimpleTest_AnyEvalErrors:
						c.ExpectKind = "error"
					case *testpb.SimpleTest_Unknown, *testpb.SimpleTest_AnyUnknowns:
						c.ExpectKind = "unknown"
					default:
						c.Skipped = "unsupported_matcher"
					}
				}
				if c.Skipped != "" {
					totalSkipped++
				}
				out = append(out, c)
			}
		}
	}

	data, err := json.MarshalIndent(out, "", "  ")
	if err != nil {
		panic(err)
	}
	if err := os.WriteFile("cases.json", data, 0o644); err != nil {
		panic(err)
	}
	schemas := exportSchemas()
	sdata, err := json.MarshalIndent(schemas, "", "  ")
	if err != nil {
		panic(err)
	}
	if err := os.WriteFile("proto_schemas.json", sdata, 0o644); err != nil {
		panic(err)
	}
	fmt.Printf("EXPORTED_OFFICIAL_CASES total=%d runnable=%d skipped=%d messages=%d enums=%d extensions=%d\n",
		totalParsed, totalParsed-totalSkipped, totalSkipped,
		len(schemas.Messages), len(schemas.Enums), len(schemas.Extensions))
}
