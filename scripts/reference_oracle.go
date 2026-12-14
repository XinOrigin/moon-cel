// Independent cel-go reference oracle for the MoonBit CEL engine (generator script).
//
// Not part of CI: it needs Go and network access to fetch cel.dev/cel-go. It produced
// scripts/reference_vectors.json, which `scripts/verify_reference_vectors.py` replays
// against the built WasmGC SDK on every run.
//
// Usage:
//   mkdir /tmp/cel-oracle && cd /tmp/cel-oracle
//   go mod init celoracle
//   go get cel.dev/cel-go@latest
//   cp <this file> main.go && go run . > vectors.json
//
// Each record carries the stage that rejected the expression (compile or eval), the value
// (typed JSON for scalars, plain JSON for lists/maps), or the first error line.
package main

import (
	"encoding/json"
	"fmt"
	"os"

	"cel.dev/cel-go/cel"
	"cel.dev/cel-go/common/types"
	"cel.dev/cel-go/common/types/ref"
)

var vectors = []string{
	// Historical timezone behaviour (the delivered fix).
	`timestamp('2006-03-20T12:00:00Z').getHours('America/New_York')`,
	`timestamp('2007-03-20T12:00:00Z').getHours('America/New_York')`,
	`timestamp('2006-10-29T01:30:00-04:00').getHours('America/New_York')`,
	`timestamp('2006-10-29T01:30:00-05:00').getHours('America/New_York')`,

	// Timestamp precision and fraction handling.
	`timestamp('2006-03-20T12:00:00.123456789Z').getMilliseconds()`,
	`timestamp('2006-03-20T12:00:00.123456789123Z').getMilliseconds()`,
	`timestamp('2006-03-20T12:00:00.000000001Z').getMilliseconds()`,
	`timestamp('2006-03-20T12:00:00.999999999Z').getMilliseconds()`,
	`timestamp('2005-12-31T23:59:59Z').getFullYear('America/New_York')`,
	`timestamp('9999-12-31T23:59:59Z').getFullYear('UTC')`,

	// Duration truncation.
	`duration('1.5h').getHours()`,
	`duration('0.000000001h').getMilliseconds()`,
	`duration('-0.000000001s').getMilliseconds()`,
	`duration('3599.999999999s').getHours()`,

	// Extension surfaces called out in the ledger.
	`{'a': 1, 'b': 2}.transformMapEntry(k, v, {k: v + 1})`,
	`optional.of(0).orValue(5)`,
	`[?optional.of(0), ?optional.none()]`,
	`{?'k': optional.of(0), ?'j': optional.none()}`,
	`string(1.0)`,
	`double('1e3')`,
	`int('1.5')`,
	`int(1.9)`,
	`uint('-1')`,
	`type(1) == int`,
	`1 == 1.0`,
	`dyn(1) == dyn(1.0)`,

	// Sub-second local time across a day boundary and an unknown zone.
	`timestamp('2006-03-20T23:59:59.999999999Z').getHours('+01:00')`,
	`timestamp('2006-03-20T00:00:00.999999999Z').getHours('+01:00')`,
	`duration('1h0.5s').getMilliseconds()`,
	`timestamp('2006-03-20T12:00:00Z').getHours('Not/A_Zone')`,

	// RE2 regular expression conformance (Unicode SimpleFold, classes, escapes, POSIX).
	`'É'.matches('(?i)é')`,
	`'σ'.matches('(?i)^Σ$')`,
	`'ς'.matches('(?i)^[σ]$')`,
	`'É'.matches('(?i)^[^é]$')`,
	`'a'.matches('(?i)^[^é]$')`,
	`'K'.matches('(?i)^k$')`,
	`'éΣ你'.matches('^\\p{L}+$')`,
	`'Σσς'.matches('^\\p{Greek}+$')`,
	`'μ'.matches('(?i)^\\P{Greek}$')`,
	`'a.b+*'.matches('^\\Qa.b+*\\E$')`,
	`'A'.matches('^\\101$')`,
	`'😀'.matches('^\\x{1F600}$')`,
	`'aZ_09'.matches('^[[:word:]]+$')`,
	`'abc'.matches('^(?P<tok>[a-z]+)$')`,
}

func describe(val ref.Val) any {
	switch v := val.(type) {
	case types.Int:
		return map[string]any{"kind": "int", "value": int64(v)}
	case types.Uint:
		return map[string]any{"kind": "uint", "value": uint64(v)}
	case types.Double:
		return map[string]any{"kind": "double", "value": float64(v)}
	case types.Bool:
		return map[string]any{"kind": "bool", "value": bool(v)}
	case types.String:
		return map[string]any{"kind": "string", "value": string(v)}
	case types.Bytes:
		return map[string]any{"kind": "bytes", "value": fmt.Sprintf("%x", []byte(v))}
	case types.Duration:
		return map[string]any{"kind": "duration", "value": v.Duration.String()}
	case types.Timestamp:
		return map[string]any{"kind": "timestamp", "value": v.Time.UTC().Format("2006-01-02T15:04:05.999999999Z07:00")}
	case types.Null:
		return map[string]any{"kind": "null"}
	case *types.Type:
		return map[string]any{"kind": "type", "value": v.TypeName()}
	default:
		raw := val.Value()
		if b, err := json.Marshal(raw); err == nil {
			return map[string]any{"kind": "json", "value": json.RawMessage(b)}
		}
		return map[string]any{"kind": "other", "value": fmt.Sprintf("%v", raw)}
	}
}

func main() {
	env, err := cel.NewEnv(cel.OptionalTypes())
	if err != nil {
		fmt.Fprintln(os.Stderr, "env:", err)
		os.Exit(1)
	}
	results := make([]map[string]any, 0, len(vectors))
	for _, src := range vectors {
		entry := map[string]any{"expr": src}
		ast, iss := env.Compile(src)
		if iss.Err() != nil {
			entry["ok"] = false
			entry["stage"] = "compile"
			entry["error"] = iss.Err().Error()
			results = append(results, entry)
			continue
		}
		prg, err := env.Program(ast)
		if err != nil {
			entry["ok"] = false
			entry["stage"] = "plan"
			entry["error"] = err.Error()
			results = append(results, entry)
			continue
		}
		val, _, err := prg.Eval(map[string]any{})
		if err != nil {
			entry["ok"] = false
			entry["stage"] = "eval"
			entry["error"] = err.Error()
			results = append(results, entry)
			continue
		}
		entry["ok"] = true
		entry["result"] = describe(val)
		results = append(results, entry)
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(results); err != nil {
		fmt.Fprintln(os.Stderr, "encode:", err)
		os.Exit(1)
	}
}
