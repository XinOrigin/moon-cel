// Independent cel-go reference oracle for the MoonBit CEL engine (generator script).
//
// Not part of CI: it needs Go and network access to fetch cel.dev/cel-go. It produced
// scripts/reference_vectors.json, which `scripts/verify_reference_vectors.py` replays
// against the built WasmGC SDK on every run.
//
// Usage:
//
//	mkdir /tmp/cel-oracle && cd /tmp/cel-oracle
//	go mod init celoracle
//	go get cel.dev/cel-go@v0.33.4
//	cp <this file> main.go && go mod tidy && go run . > vectors.json
//	cp vectors.json <repo>/scripts/reference_vectors.json
//
// The fixture records SDK JSON values and preserves the rejection stage and first error line.
package main

import (
	"encoding/json"
	"fmt"
	"os"
	"strings"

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
	// Integer conversions use decimal digits even when a leading zero is present.
	`int('0x10')`, `int('0b101')`, `int('0o17')`, `int('1_000')`,
	`int('-0x10')`, `int('+5')`, `int(' 5')`, `int('010')`,
	`uint('0x10')`, `uint('1_0')`, `uint('+5')`, `uint('010')`,
}

type outcome struct {
	OK    bool   `json:"ok"`
	Value any    `json:"value,omitempty"`
	Stage string `json:"stage,omitempty"`
	Error string `json:"error,omitempty"`
}

type vector struct {
	Expr    string   `json:"expr"`
	CelGo   outcome  `json:"cel_go"`
	Match   bool     `json:"match"`
	MoonCel *outcome `json:"moon_cel,omitempty"`
	Note    string   `json:"note,omitempty"`
}

func describe(val ref.Val) any {
	switch v := val.(type) {
	case *types.Type:
		return v.TypeName()
	default:
		return val.Value()
	}
}

func rejection(stage string, err error) outcome {
	line, _, _ := strings.Cut(err.Error(), "\n")
	return outcome{Stage: stage, Error: line}
}

func evaluate(env *cel.Env, src string) outcome {
	ast, iss := env.Compile(src)
	if iss.Err() != nil {
		return rejection("compile", iss.Err())
	}
	prg, err := env.Program(ast)
	if err != nil {
		return rejection("plan", err)
	}
	val, _, err := prg.Eval(map[string]any{})
	if err != nil {
		return rejection("eval", err)
	}
	return outcome{OK: true, Value: describe(val)}
}

func main() {
	env, err := cel.NewEnv(cel.OptionalTypes())
	if err != nil {
		fmt.Fprintln(os.Stderr, "env:", err)
		os.Exit(1)
	}
	results := make([]vector, 0, len(vectors))
	for _, src := range vectors {
		entry := vector{Expr: src, CelGo: evaluate(env, src), Match: true}
		switch src {
		case "1 == 1.0":
			entry.MoonCel = &outcome{OK: true, Value: true}
			entry.Note = "moon-cel permits exact cross-type numeric equality. The default cel-go environment rejects this overload."
		case "duration('1h0.5s').getMilliseconds()":
			entry.MoonCel = &outcome{OK: true, Value: 500}
			entry.Note = "cel-spec v0.26.0 pins duration.getMilliseconds() to the sub-second component (123.321s -> 321), which the corpus scores; cel-go v0.33 returns the whole span."
		}
		entry.Match = entry.MoonCel == nil
		results = append(results, entry)
	}
	fixture := struct {
		Source    string   `json:"source"`
		Generator string   `json:"generator"`
		Note      string   `json:"note"`
		Vectors   []vector `json:"vectors"`
	}{
		"cel-go v0.33.4 (cel.dev/cel-go), default env plus OptionalTypes",
		"scripts/reference_oracle.go",
		"match=false rows are documented divergences pinned to current moon-cel behaviour",
		results,
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	enc.SetEscapeHTML(false)
	if err := enc.Encode(fixture); err != nil {
		fmt.Fprintln(os.Stderr, "encode:", err)
		os.Exit(1)
	}
}
