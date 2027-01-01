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
	"math"
	"os"
	"strings"
	"time"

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

	// double(string) boundaries.
	`double('')`,
	`double(' 1')`,
	`double('1 ')`,
	`double('+1.25')`,
	`double('-.5')`,
	`double('1.')`,
	`double('-0')`,
	`double('01')`,
	`double('1E+3')`,
	`double('-2.5e-3')`,
	`double('1e')`,
	`double('NaN')`,
	`double('nAn')`,
	`double('+NaN')`,
	`double('-NaN')`,
	`double('Inf')`,
	`double('-inf')`,
	`double('+INFINITY')`,
	`double('inFiniTy')`,
	`double('1e309')`,
	`double('-1e999')`,
	`double('5e-324')`,
	`double('1e-9999')`,
	`double('1_000.5')`,
	`double('1__0')`,
	`double('0x1.8p1')`,
	`double('0x10')`,
	`double('１２')`,
	`double('+')`,

	// bool(string) boundaries.
	`bool('')`,
	`bool(' true')`,
	`bool('false ')`,
	`bool('1')`,
	`bool('0')`,
	`bool('t')`,
	`bool('f')`,
	`bool('T')`,
	`bool('F')`,
	`bool('true')`,
	`bool('TRUE')`,
	`bool('True')`,
	`bool('false')`,
	`bool('FALSE')`,
	`bool('False')`,
	`bool('tRuE')`,
	`bool('FaLsE')`,
	`bool('yes')`,
	`bool('no')`,
	`bool('+1')`,
	`bool('-0')`,
	`bool('01')`,
	`bool('NaN')`,
	`bool('１')`,

	// timestamp(string) boundaries.
	`timestamp('')`,
	`timestamp(' 2024-01-01T00:00:00Z')`,
	`timestamp('2024-01-01T00:00:00Z ')`,
	`timestamp('1970-01-01T00:00:00Z')`,
	`timestamp('2024-02-29T23:59:59.123456789123Z')`,
	`timestamp('2023-02-29T00:00:00Z')`,
	`timestamp('2024-01-01t00:00:00Z')`,
	`timestamp('2024-01-01T00:00:00z')`,
	`timestamp('2024-01-01 00:00:00Z')`,
	`timestamp('2024-01-01T00:00:00')`,
	`timestamp('2024-01-01T00:00:00+08:00')`,
	`timestamp('2024-01-01T00:00:00-05:30')`,
	`timestamp('2024-01-01T00:00:00-00:00')`,
	`timestamp('2024-01-01T00:00:00+0800')`,
	`timestamp('2024-01-01T00:00:00+24:00')`,
	`timestamp('2024-01-01T00:00:00+01:60')`,
	`timestamp('2024-01-01T00:00:00UTC')`,
	`timestamp('2024-01-01T00:00:00.Z')`,
	`timestamp('2024-01-01T00:00:00,5Z')`,
	`timestamp('2016-12-31T23:59:60Z')`,
	`timestamp('0001-01-01T00:00:00Z')`,
	`timestamp('0001-01-01T00:00:00+00:01')`,
	`timestamp('0000-01-01T00:00:00Z')`,
	`timestamp('9999-12-31T23:59:59.999999999Z')`,
	`timestamp('9999-12-31T23:59:59-01:00')`,

	// duration(string) boundaries.
	`duration('')`,
	`duration(' 1s')`,
	`duration('1s ')`,
	`duration('0')`,
	`duration('+0')`,
	`duration('-0')`,
	`duration('1')`,
	`duration('+1s')`,
	`duration('-1.25s')`,
	`duration('.5s')`,
	`duration('1.s')`,
	`duration('.s')`,
	`duration('1.5h30m')`,
	`duration('1m2s3ms4us5ns')`,
	`duration('1ms')`,
	`duration('1µs')`,
	`duration('1μs')`,
	`duration('0.000000001s')`,
	`duration('0.0000000009s')`,
	`duration('1S')`,
	`duration('1d')`,
	`duration('1e3s')`,
	`duration('NaNs')`,
	`duration('1s-1s')`,
	`duration('9223372036.854775807s')`,
	`duration('9223372036.854775808s')`,
	`duration('-9223372036.854775808s')`,
	`duration('-9223372036.854775809s')`,
	`duration('315576000001s')`,
	`duration('9999999999999999999999ns')`,

	// bytes(string) boundaries.
	`bytes('')`,
	`bytes(' ')`,
	`bytes(' text ')`,
	`bytes('ABC')`,
	`bytes('abc')`,
	`bytes('+5')`,
	`bytes('-0')`,
	`bytes('1e3')`,
	`bytes('NaN')`,
	`bytes('Inf')`,
	`bytes('\x00')`,
	`bytes('a\x00b')`,
	`bytes('\n\r\t')`,
	`bytes('é')`,
	`bytes('e\u0301')`,
	`bytes('中文')`,
	`bytes('😀')`,
	`bytes('\uFEFF')`,
	`bytes('\u007f')`,
	`bytes('\u0080')`,
	`bytes('\u07FF')`,
	`bytes('\u0800')`,
	`bytes('\U0010FFFF')`,

	// string(bytes) boundaries.
	`string(b'')`,
	`string(b' ')`,
	`string(b' abc ')`,
	`string(b'ABC')`,
	`string(b'-0')`,
	`string(b'\x00')`,
	`string(b'a\x00b')`,
	`string(b'\n\r\t')`,
	`string(b'\x7f')`,
	`string(b'\xc2\x80')`,
	`string(b'\xc3\xa9')`,
	`string(b'\xe4\xb8\xad')`,
	`string(b'\xf0\x9f\x98\x80')`,
	`string(b'\xf4\x8f\xbf\xbf')`,
	`string(b'\xef\xbb\xbf')`,
	`string(b'\xef\xbf\xbd')`,
	`string(b'\xff')`,
	`string(b'\x80')`,
	`string(b'\xc0\x80')`,
	`string(b'\xc2')`,
	`string(b'\xe2\x82')`,
	`string(b'\xe2\x28\xa1')`,
	`string(b'\xed\xa0\x80')`,
	`string(b'\xf0\x80\x80\x80')`,
	`string(b'\xf4\x90\x80\x80')`,
	`string(b'\xf5\x80\x80\x80')`,
	`string(b'x\xffy')`,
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
	case types.Timestamp:
		return v.Time.UTC().Format(time.RFC3339Nano)
	case types.Duration:
		// The SDK exposes decimal seconds. Split before negating to handle MinInt64.
		secs, ns := v.Duration/time.Second, v.Duration%time.Second
		sign := ""
		if v.Duration < 0 {
			sign, secs, ns = "-", -secs, -ns
		}
		decimal := fmt.Sprintf("%s%d.%09d", sign, secs, ns)
		return strings.TrimSuffix(strings.TrimRight(decimal, "0"), ".") + "s"
	case types.Double:
		// JSON has no non-finite numbers. Use the SDK's string representation.
		switch {
		case math.IsNaN(float64(v)):
			return "NaN"
		case math.IsInf(float64(v), 1):
			return "Infinity"
		case math.IsInf(float64(v), -1):
			return "-Infinity"
		}
		return float64(v)
	case types.Bytes:
		// encoding/json encodes []byte as base64, as does Value::to_json.
		return []byte(v)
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
		entry := vector{Expr: src, CelGo: evaluate(env, src)}
		switch src {
		case "1 == 1.0":
			entry.MoonCel = &outcome{OK: true, Value: true}
			entry.Note = "moon-cel permits exact cross-type numeric equality. The default cel-go environment rejects this overload."
		case "duration('1h0.5s').getMilliseconds()":
			entry.MoonCel = &outcome{OK: true, Value: 500}
			entry.Note = "cel-spec v0.26.0 pins duration.getMilliseconds() to the sub-second component (123.321s -> 321), which the corpus scores; cel-go v0.33 returns the whole span."
		case "double('0x1.8p1')":
			entry.MoonCel = &outcome{Stage: "eval", Error: "invalid argument: invalid double string: 0x1.8p1"}
			entry.Note = "Go ParseFloat accepts hexadecimal significands with binary exponents. CEL v0.26.0 does not require this syntax, and moon-cel uses the decimal MoonBit parser."
		case "timestamp('2024-01-01t00:00:00Z')", "timestamp('2024-01-01T00:00:00z')":
			entry.MoonCel = &outcome{OK: true, Value: "2024-01-01T00:00:00Z"}
			entry.Note = "RFC 3339 section 5.6 permits lowercase t and z. Go time.Parse rejects them. The SDK normalizes the result to uppercase UTC."
		case "duration('9223372036.854775808s')", "duration('-9223372036.854775809s')":
			entry.MoonCel = &outcome{OK: true, Value: strings.TrimSuffix(strings.TrimPrefix(src, "duration('"), "')")}
			entry.Note = "These durations exceed Go's signed 64-bit nanosecond range by 1 ns. CEL's Protobuf Duration supports up to 315576000000 seconds plus fractional nanoseconds in either direction."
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
