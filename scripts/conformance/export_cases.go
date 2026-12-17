/*
 * Copyright 2026 XinOrigin. Licensed under the Apache License, Version 2.0.
 * Modified/derived conformance exporter for Google CEL (`cel.dev/expr` / `google/cel-spec`,
 * Copyright The CEL Authors, Apache License, Version 2.0, https://github.com/google/cel-spec).
 * Exports `tests/simple/testdata/*.textproto` into portable `cases.json` vectors.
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
	"google.golang.org/protobuf/types/known/durationpb"
	"google.golang.org/protobuf/types/known/timestamppb"
)

type TaggedVal struct {
	Kind    string          `json:"kind"`
	Val     string          `json:"val,omitempty"`
	BoolVal bool            `json:"bool_val,omitempty"`
	ListVal []TaggedVal     `json:"list_val,omitempty"`
	MapVal  []TaggedMapItem `json:"map_val,omitempty"`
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
	Name string   `json:"name"`
	Type string   `json:"type"`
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
	Suite         string        `json:"suite"`
	Section       string        `json:"section"`
	Name          string        `json:"name"`
	Expr          string        `json:"expr"`
	DisableCheck  bool          `json:"disable_check"`
	CheckOnly     bool          `json:"check_only,omitempty"`
	Container     string        `json:"container,omitempty"`
	TypeEnv       []TypeEnvItem `json:"type_env,omitempty"`
	FuncDecls     []FuncDeclOut `json:"func_decls,omitempty"`
	HasFuncDecl   bool          `json:"has_func_decl,omitempty"`
	Bindings      []BindingItem `json:"bindings,omitempty"`
	ExpectKind    string        `json:"expect_kind"` // "value" | "error" | "unknown" | "typed_result"
	ExpectVal     *TaggedVal    `json:"expect_val,omitempty"`
	ExpectType    *TypeEnvType  `json:"expect_type,omitempty"`
	Skipped       string        `json:"skipped,omitempty"`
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
		switch k.Wrapper {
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
	case *exprpb.Type_WellKnown:
		switch k.WellKnown {
		case exprpb.Type_ANY:
			return nil, "proto_any"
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
		default:
			return nil, "proto_type_env:" + k.MessageType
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
		d := k.DoubleValue
		s := ""
		if math.IsNaN(d) {
			s = "NaN"
		} else if math.IsInf(d, 1) {
			s = "+Inf"
		} else if math.IsInf(d, -1) {
			s = "-Inf"
		} else {
			s = strconv.FormatFloat(d, 'g', 17, 64)
		}
		return TaggedVal{Kind: "double", Val: s}, ""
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
		turl := anyVal.TypeUrl
		if strings.HasSuffix(turl, "google.protobuf.Timestamp") {
			var ts timestamppb.Timestamp
			if err := anyVal.UnmarshalTo(&ts); err != nil {
				return TaggedVal{}, "bad_timestamp_any"
			}
			return TaggedVal{
				Kind: "timestamp",
				Val:  fmt.Sprintf("%d:%d", ts.Seconds, ts.Nanos),
			}, ""
		}
		if strings.HasSuffix(turl, "google.protobuf.Duration") {
			var dur durationpb.Duration
			if err := anyVal.UnmarshalTo(&dur); err != nil {
				return TaggedVal{}, "bad_duration_any"
			}
			return TaggedVal{
				Kind: "duration",
				Val:  fmt.Sprintf("%d:%d", dur.Seconds, dur.Nanos),
			}, ""
		}
		return TaggedVal{}, "proto_object:" + turl
	default:
		return TaggedVal{}, fmt.Sprintf("unsupported_value_kind:%T", v.Kind)
	}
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
				if strings.HasPrefix(tc.Container, "cel.expr.conformance.proto") {
					c.Skipped = "proto_container:" + tc.Container
				} else if strings.Contains(tc.Expr, "google.protobuf.Any") {
					c.Skipped = "proto_any:google.protobuf.Any"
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
	fmt.Printf("EXPORTED_OFFICIAL_CASES total=%d runnable=%d skipped=%d\n",
		totalParsed, totalParsed-totalSkipped, totalSkipped)
}
