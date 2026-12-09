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

type CaseOut struct {
	Suite        string        `json:"suite"`
	Section      string        `json:"section"`
	Name         string        `json:"name"`
	Expr         string        `json:"expr"`
	DisableCheck bool          `json:"disable_check"`
	Bindings     []BindingItem `json:"bindings,omitempty"`
	ExpectKind   string        `json:"expect_kind"` // "value" | "error" | "unknown"
	ExpectVal    *TaggedVal    `json:"expect_val,omitempty"`
	Skipped      string        `json:"skipped,omitempty"`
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
		if err := (prototext.UnmarshalOptions{DiscardUnknown: true}).Unmarshal(raw, &stf); err != nil {
			fmt.Fprintf(os.Stderr, "WARN unmarshal %s: %v\n", f, err)
			continue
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
				}
				if tc.Container != "" {
					c.Skipped = "proto_container:" + tc.Container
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
				// Check type_env for proto message types
				if c.Skipped == "" && len(tc.TypeEnv) > 0 {
					for _, decl := range tc.TypeEnv {
						if ident := decl.GetIdent(); ident != nil && ident.Type != nil {
							if mt := ident.Type.GetMessageType(); mt != "" &&
								mt != "google.protobuf.Timestamp" &&
								mt != "google.protobuf.Duration" {
								c.Skipped = "proto_type_env:" + mt
								break
							}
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
