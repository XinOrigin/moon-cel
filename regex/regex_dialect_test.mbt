///|
/// RE2 dialect compliance tests (CEL-02).
///
/// CEL `matches()` specifies Google RE2 syntax (`cel-spec/doc/langdef.md#matches`):
/// * Unicode simple case folding under `(?i)` (literals, char classes, negated classes, `\p{...}`/`\P{...}`)
/// * Unicode General Categories & Scripts (`\p{...}`, `\P{...}`, `\pL`, `\p{Greek}`, etc.)
/// * Literal quoting (`\Q...\E`), RE2 octal escapes (`\0`..`\777`), `\x{...}`, `\a`
/// * Full 14 RE2 POSIX bracket classes (`[[:word:]]`, `[[:blank:]]`, `[[:punct:]]`, etc.)
/// * Named capturing groups `(?P<name>...)` and ungreedy flag `(?U)`
/// * Non-RE2 PCRE constructs (backreferences `(a)\1`, lookarounds, unknown escapes) are rejected cleanly.
test "CEL-02: Unicode simple case folding matches RE2 across literals and classes" {
  // Non-ASCII 2-way fold
  assert_eq(@regex.is_match("(?i)é", "É"), Ok(true))
  assert_eq(@regex.is_match("(?i)É", "é"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[é]$", "É"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[^é]$", "É"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[^é]$", "a"), Ok(true))

  // Greek Sigma 3-way SimpleFold cycle (Σ U+03A3, σ U+03C3, ς U+03C2)
  assert_eq(@regex.is_match("(?i)^Σ$", "σ"), Ok(true))
  assert_eq(@regex.is_match("(?i)^Σ$", "ς"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[σ]$", "ς"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[σ]$", "Σ"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[^σ]$", "ς"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[^σ]$", "Σ"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[^σ]$", "α"), Ok(true))

  // Multi-script ASCII <-> non-ASCII SimpleFold cycles (k/K/K, s/S/ſ)
  assert_eq(@regex.is_match("(?i)^k$", "K"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[k]$", "K"), Ok(true))
  assert_eq(@regex.is_match("(?i)^s$", "ſ"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:ascii:]]$", "K"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:^ascii:]]$", "K"), Ok(false))

  // Negated bracket folds positive set first: (?i)[^a] excludes A
  assert_eq(@regex.is_match("(?i)[^a]", "A"), Ok(false))
  assert_eq(@regex.is_match("(?i)[^a]", "B"), Ok(true))
}

///|
test "CEL-02: RE2 Unicode properties, \\Q..\\E, octal, POSIX, and named groups" {
  // Unicode General Categories and Scripts (outside and inside [...])
  assert_eq(@regex.is_match("^\\p{L}+$", "éΣ你"), Ok(true))
  assert_eq(@regex.is_match("^\\pL+$", "éΣ你"), Ok(true))
  assert_eq(@regex.is_match("^\\p{Greek}+$", "Σσς"), Ok(true))
  assert_eq(@regex.is_match("^\\p{Greek}+$", "a"), Ok(false))
  assert_eq(@regex.is_match("^[\\p{Nd}\\p{Han}]+$", "7七"), Ok(true))
  assert_eq(@regex.is_match("^[^\\p{Greek}]$", "a"), Ok(true))
  assert_eq(@regex.is_match("^[^\\p{Greek}]$", "Σ"), Ok(false))
  assert_eq(@regex.is_match("(?i)^\\p{Lu}$", "a"), Ok(true))
  assert_eq(@regex.is_match("(?i)^\\P{Lu}$", "a"), Ok(false))
  assert_eq(@regex.is_match("(?i)^\\P{Greek}$", "μ"), Ok(false))
  assert_eq(@regex.is_match("(?i)^\\P{Greek}$", "µ"), Ok(false))

  // \Q...\E literal quoting (with quantifier on last quoted char and (?i))
  assert_eq(@regex.is_match("^\\Qa.b+*\\E$", "a.b+*"), Ok(true))
  assert_eq(@regex.is_match("^\\Qa.b+*\\E$", "axb"), Ok(false))
  assert_eq(@regex.is_match("^\\Qabc", "abc"), Ok(true))
  assert_eq(@regex.is_match("^\\Qabc\\E+$", "abccc"), Ok(true))
  assert_eq(@regex.is_match("^\\Qabc\\E+$", "ab"), Ok(false))
  assert_eq(@regex.is_match("(?i)^\\QÉ+\\E$", "é+"), Ok(true))

  // RE2 octal escapes (\0..\777) and braced hex (\x{...})
  assert_eq(@regex.is_match("^\\101$", "A"), Ok(true))
  assert_eq(@regex.is_match("^\\0$", "\u0000"), Ok(true))
  assert_eq(@regex.is_match("^\\07$", "\u0007"), Ok(true))
  assert_eq(@regex.is_match("^\\377$", "ÿ"), Ok(true))
  assert_eq(@regex.is_match("^\\400$", "Ā"), Ok(true))
  assert_eq(@regex.is_match("^[\\101]$", "A"), Ok(true))
  assert_eq(@regex.is_match("^\\x{1F600}$", "😀"), Ok(true))

  // Remaining RE2 POSIX classes (word, blank, cntrl, graph, print, punct)
  assert_eq(@regex.is_match("^[[:word:]]+$", "aZ_09"), Ok(true))
  assert_eq(@regex.is_match("^[[:blank:]]+$", "\t "), Ok(true))
  assert_eq(@regex.is_match("^[[:blank:]]+$", "\n"), Ok(false))
  assert_eq(@regex.is_match("^[[:cntrl:]]+$", "\u0007\u001f\u007f"), Ok(true))
  assert_eq(@regex.is_match("^[[:graph:]]+$", "!~az"), Ok(true))
  assert_eq(@regex.is_match("^[[:graph:]]+$", " "), Ok(false))
  assert_eq(@regex.is_match("^[[:print:]]+$", " !~"), Ok(true))
  assert_eq(@regex.is_match("^[[:punct:]]+$", "!.,;?:"), Ok(true))

  // Named capturing groups (?P<name>...) and (?<name>...), plus ungreedy flag
  assert_eq(@regex.is_match("^(?P<tok>[a-z]+)$", "abc"), Ok(true))
  assert_eq(@regex.is_match("^(?<tok>[a-z]+)$", "abc"), Ok(true))
  assert_eq(@regex.is_match("^(?U)a+$", "aaa"), Ok(true))
  // Property aliases, \p{Assigned}, \p{ASCII}, \p{^...}, \P{^...}, and non-quantifier brace
  assert_eq(@regex.is_match("^\\p{Assigned}+$", "Abc中🚀"), Ok(true))
  assert_eq(@regex.is_match("^\\p{ASCII}+$", "abc123"), Ok(true))
  assert_eq(@regex.is_match("^\\p{ASCII}+$", "é"), Ok(false))
  assert_eq(@regex.is_match("^\\p{Letter}+$", "AbcΣ"), Ok(true))
  assert_eq(@regex.is_match("^\\p{greek}+$", "Σσς"), Ok(true))
  assert_eq(@regex.is_match("^\\p{Decimal_Number}+$", "123"), Ok(true))
  assert_eq(@regex.is_match("^\\p{^Han}+$", "abc123"), Ok(true))
  assert_eq(@regex.is_match("^\\p{^Han}+$", "中文"), Ok(false))
  assert_eq(@regex.is_match("^\\P{^Han}+$", "中文"), Ok(true))
  assert_eq(@regex.is_match("^a*{b}$", "aa{b}"), Ok(true))
  assert_eq(@regex.is_match("^a+?$|^a??$", "a"), Ok(true))
}

///|
test "CEL-02: non-RE2 backreferences, lookarounds, stacked quantifiers, and invalid flags are rejected" {
  for
    pattern in [
      "(a)\\1", "\\1", "\\7", "\\8", "\\u0041", "\\C", "\\E", "[\\b]", "[\\Qab\\E]",
      "\\p", "\\p{}", "\\p{^}", "\\p{Unknown_Script}", "[[:unknown:]]", "(?P<>a)",
      "(?<>a)", "(?P<a-b>a)", "(?<=a)b", "(?<!a)b", "(?i)+", "(?i-)a", "(?--i)a",
      "(?-)a", "a**", "a++", "a*+", "a+??", "a???", "a{1,2}*", "a{1,2}{2,3}", "a{1000}{1000}",
      "\\Q\\E+",
    ] {
    assert_true(
      @regex.Regex::compile(pattern) is Err(@regex.InvalidSyntax(_)),
      msg="non-RE2/invalid pattern should be rejected: \{pattern}",
    )
  }
}
