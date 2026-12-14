// Reproducible Go stdlib RE2 differential oracle generator (zero network dependencies).
//
// Go's standard `regexp` package implements Google's RE2 syntax and Unicode
// tables. Running this script records exact RE2 compile/match expectations into
// `scripts/re2_vectors.json`, which `scripts/verify_re2_oracle.py` checks
// against XinOrigin/moon_cel on every verification run.
//
// Usage:
//   go run scripts/re2_oracle.go > scripts/re2_vectors.json
package main

import (
	"encoding/json"
	"fmt"
	"os"
	"regexp"
	"runtime"
)

type Vector struct {
	Category string `json:"category"`
	Pattern  string `json:"pattern"`
	Input    string `json:"input"`
	Partial  bool   `json:"partial,omitempty"`
}

type Record struct {
	Category  string `json:"category"`
	Pattern   string `json:"pattern"`
	Input     string `json:"input"`
	Partial   bool   `json:"partial,omitempty"`
	CompileOk bool   `json:"compile_ok"`
	Match     bool   `json:"match"`
	Error     string `json:"error,omitempty"`
}

type Fixture struct {
	Source  string   `json:"source"`
	Total   int      `json:"total"`
	Records []Record `json:"vectors"`
}

var cases = []Vector{
	// 1. Unicode SimpleFold & negated character classes
	{"simple_fold", `(?i)^é$`, "É", false},
	{"simple_fold", `(?i)^É$`, "é", false},
	{"simple_fold", `(?i)^é$`, "e", false},
	{"simple_fold", `(?i)^[é]$`, "É", false},
	{"simple_fold", `(?i)^[^é]$`, "É", false},
	{"simple_fold", `(?i)^[^é]$`, "é", false},
	{"simple_fold", `(?i)^[^é]$`, "a", false},
	{"simple_fold", `(?i)^Σ$`, "σ", false},
	{"simple_fold", `(?i)^Σ$`, "ς", false},
	{"simple_fold", `(?i)^[σ]$`, "ς", false},
	{"simple_fold", `(?i)^[^σ]$`, "Σ", false},
	{"simple_fold", `(?i)^[^σ]$`, "ς", false},
	{"simple_fold", `(?i)^[^σ]$`, "α", false},
	{"simple_fold", `(?i)^k$`, "K", false},
	{"simple_fold", `(?i)^s$`, "ſ", false},
	{"simple_fold", `(?i)^ß$`, "ß", false},
	{"simple_fold", `(?i)^ß$`, "SS", false},
	{"simple_fold", `(?i)^[α-γ]$`, "Β", false},
	{"simple_fold", `(?i)^à$`, "À", false},
	{"simple_fold", `(?i)^ü$`, "Ü", false},
	{"simple_fold", `(?i)^д$`, "Д", false},

	// 2. Scoped / toggled flags
	{"flags", `^(?i:é)a$`, "Éa", false},
	{"flags", `^(?i:é)a$`, "ÉA", false},
	{"flags", `^(?i)a(?-i)b$`, "Ab", false},
	{"flags", `^(?i)a(?-i)b$`, "AB", false},
	{"flags", `^(?m)^b$`, "a\nb\nc", true},
	{"flags", `^(?s)a.b$`, "a\nb", false},
	{"flags", `^a.b$`, "a\nb", false},
	{"flags", `(?i)é`, "hello É world", true},

	// 3. Unicode General Categories, properties, aliases & negation
	{"unicode_prop", `^\p{L}+$`, "éΣ你д", false},
	{"unicode_prop", `^\P{L}+$`, "123!", false},
	{"unicode_prop", `(?i)^\P{Greek}$`, "μ", false},
	{"unicode_prop", `^\p{Lu}+$`, "ÉΣД", false},
	{"unicode_prop", `^\p{Ll}+$`, "éσςд", false},
	{"unicode_prop", `^\p{Nd}+$`, "0123", false},
	{"unicode_prop", `^\p{P}+$`, ".,!?", false},
	{"unicode_prop", `^\p{S}+$`, "$+=", false},
	{"unicode_prop", `^\p{Zs}+$`, " \u00a0", false},
	{"unicode_prop", `^\p{Assigned}+$`, "ÉΣ你😀", false},
	{"unicode_prop", `^\P{Assigned}+$`, "É", false},
	{"unicode_prop", `^\p{ASCII}+$`, "abc123!?", false},
	{"unicode_prop", `^\p{ASCII}+$`, "abcé", false},
	{"unicode_prop", `^\p{^Nd}+$`, "abc", false},
	{"unicode_prop", `^\p{^Nd}+$`, "123", false},
	{"unicode_prop", `^\P{^Nd}+$`, "456", false},
	{"unicode_prop", `^\P{^Nd}+$`, "abc", false},
	{"unicode_prop", `^\p{Letter}+$`, "abÉ", false},
	{"unicode_prop", `^\p{Lowercase_Letter}+$`, "éσ", false},
	{"unicode_prop", `^\p{Uppercase_Letter}+$`, "ÉΣ", false},
	{"unicode_prop", `^\p{Decimal_Number}+$`, "789", false},
	{"unicode_prop", `^\p{greek}+$`, "Σσς", false},
	{"unicode_prop", `^\p{LATIN}+$`, "abcéÉ", false},

	// 4. Unicode Scripts
	{"unicode_script", `^\p{Greek}+$`, "Σσςαβγ", false},
	{"unicode_script", `^\p{Han}+$`, "汉字测试", false},
	{"unicode_script", `^\p{Latin}+$`, "abcÉñ", false},
	{"unicode_script", `^\p{Cyrillic}+$`, "Привет", false},
	{"unicode_script", `^\p{Hiragana}+$`, "あいう", false},
	{"unicode_script", `^\p{Katakana}+$`, "アイウ", false},
	{"unicode_script", `^\p{Arabic}+$`, "مرحبا", false},
	{"unicode_script", `^\p{Hebrew}+$`, "שלום", false},
	{"unicode_script", `^\P{Han}+$`, "abcΣ", false},
	{"unicode_script", `^\p{^Han}+$`, "abc", false},

	// 5. Escapes, quoting, octal, hex braces, POSIX classes
	{"escapes_posix", `^\Qa.b+*[()]$\E$`, "a.b+*[()]$", false},
	{"escapes_posix", `^\Qa.b\E\d+$`, "a.b42", false},
	{"escapes_posix", `^\101\102\103$`, "ABC", false},
	{"escapes_posix", `^\07$`, "\x07", false},
	{"escapes_posix", `^\x{1F600}$`, "😀", false},
	{"escapes_posix", `^[[:alpha:]]+$`, "abcXYZ", false},
	{"escapes_posix", `^[[:word:]]+$`, "aZ_09", false},
	{"escapes_posix", `^[[:xdigit:]]+$`, "09afAF", false},
	{"escapes_posix", `^[[:^digit:]]+$`, "abc!", false},
	{"escapes_posix", `^[[:^digit:]]+$`, "123", false},

	// 6. Named captures, anchors & word boundaries
	{"groups_anchors", `^(?P<tok>[a-z]+)-\d+$`, "cel-42", false},
	{"groups_anchors", `^(?<tok>[a-z]+)-\d+$`, "cel-42", false},
	{"groups_anchors", `^\Aabc\z$`, "abc", false},
	{"groups_anchors", `^\Aabc\z$`, "abc\n", false},
	{"groups_anchors", `\bword\b`, "a word here", true},
	{"groups_anchors", `\bword\b`, "awordhere", true},
	{"groups_anchors", `\Bword\B`, "swordfish", true},

	// 7. Required RE2 syntax rejections (PCRE / stacked quantifiers / invalid classes)
	{"invalid_re2", `(a)\1`, "aa", false},
	{"invalid_re2", `\u0041`, "A", false},
	{"invalid_re2", `(?<=a)b`, "ab", true},
	{"invalid_re2", `(?<!a)b`, "cb", true},
	{"invalid_re2", `a(?=b)`, "ab", true},
	{"invalid_re2", `a(?!b)`, "ac", true},
	{"invalid_re2", `a**`, "a", false},
	{"invalid_re2", `a++`, "a", false},
	{"invalid_re2", `a*+`, "a", false},
	{"invalid_re2", `a{1,2}*`, "aa", false},
	{"invalid_re2", `a{1,2}{2,3}`, "aa", false},
	{"invalid_re2", `a???`, "a", false},
	{"invalid_re2", `(?i-)a`, "a", false},
	{"invalid_re2", `(?--i)a`, "a", false},
	{"invalid_re2", `(?-)a`, "a", false},
	{"invalid_re2", `\p{NoSuchScript}`, "a", false},
	{"invalid_re2", `[z-a]`, "a", false},
	{"invalid_re2", `a{1001}`, "a", false},
	{"invalid_re2", `(unclosed`, "a", false},
}

func main() {
	out := make([]Record, 0, len(cases))
	seen := map[string]bool{}
	for _, tc := range cases {
		key := fmt.Sprintf("%s\x00%s\x00%v", tc.Pattern, tc.Input, tc.Partial)
		if seen[key] {
			fmt.Fprintf(os.Stderr, "duplicate case: %q %q\n", tc.Pattern, tc.Input)
			os.Exit(1)
		}
		seen[key] = true
		re, err := regexp.Compile(tc.Pattern)
		if err != nil {
			out = append(out, Record{
				Category:  tc.Category,
				Pattern:   tc.Pattern,
				Input:     tc.Input,
				Partial:   tc.Partial,
				CompileOk: false,
				Match:     false,
				Error:     err.Error(),
			})
			continue
		}
		out = append(out, Record{
			Category:  tc.Category,
			Pattern:   tc.Pattern,
			Input:     tc.Input,
			Partial:   tc.Partial,
			CompileOk: true,
			Match:     re.MatchString(tc.Input),
		})
	}
	fix := Fixture{
		Source:  fmt.Sprintf("%s stdlib regexp (RE2)", runtime.Version()),
		Total:   len(out),
		Records: out,
	}
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	if err := enc.Encode(fix); err != nil {
		fmt.Fprintf(os.Stderr, "encode error: %v\n", err)
		os.Exit(1)
	}
}
