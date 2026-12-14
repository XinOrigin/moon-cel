///|
test "regex RE2 substring search, anchors, character classes, quantifiers, and flags" {
  assert_eq(@regex.is_match("[0-9]+", "abc123def"), Ok(true))
  assert_eq(@regex.is_match("^[0-9]+$", "abc123def"), Ok(false))
  assert_eq(@regex.is_match("^[0-9]+$", "12345"), Ok(true))
  assert_eq(
    @regex.is_match(
      "^https?://[a-z0-9.-]+/[a-z]+$", "https://api.example.org/v1",
    ),
    Ok(false),
  )
  assert_eq(
    @regex.is_match(
      "^https?://[a-z0-9.-]+/[a-z0-9]+$", "https://api.example.org/v1",
    ),
    Ok(true),
  )
  assert_eq(@regex.is_match("\\brm\\s+-rf\\b", "sudo rm -rf /"), Ok(true))
  assert_eq(@regex.is_match("\\brm\\s+-rf\\b", "farm -rf /"), Ok(false))
  assert_eq(
    @regex.is_match("(?i)^bearer\\s+[a-z0-9._-]+$", "BEARER abc.123_def"),
    Ok(true),
  )
  assert_eq(@regex.is_match("(?m)^error:", "ok\nerror: failed"), Ok(true))
  assert_eq(@regex.is_match("^error:", "ok\nerror: failed"), Ok(false))
  assert_eq(@regex.is_match("(?s)a.b", "a\nb"), Ok(true))
  assert_eq(@regex.is_match("a.b", "a\nb"), Ok(false))
  assert_eq(@regex.is_match("^[a-f]{2,4}$", "cafe"), Ok(true))
  assert_eq(@regex.is_match("^[a-f]{2,4}$", "cafeb"), Ok(false))
  assert_eq(@regex.is_match("(foo|bar)+", "foobarfoo"), Ok(true))
  assert_eq(@regex.is_match("[^0-9]+", "12345"), Ok(false))
  assert_eq(@regex.is_match("[^0-9]+", "12a45"), Ok(true))
}

///|
test "regex Thompson NFA resists catastrophic ReDoS and rejects unsafe patterns" {
  // Classic exponential-backtracking ReDoS payload completes in linear time
  let redos = @regex.Regex::compile("^(a+)+b$").unwrap()
  let evil = "a".repeat(120) + "c"
  assert_false(redos.is_match(evil))
  assert_true(redos.is_match("a".repeat(120) + "b"))

  let nested = @regex.Regex::compile("^(a|aa)+b$").unwrap()
  assert_false(nested.is_match(evil))

  // Syntax & budget errors
  assert_true(
    @regex.Regex::compile("(unclosed") is Err(@regex.InvalidSyntax(_)),
  )
  assert_true(
    @regex.Regex::compile("[unclosed") is Err(@regex.InvalidSyntax(_)),
  )
  assert_true(@regex.Regex::compile("*invalid") is Err(@regex.InvalidSyntax(_)))
  assert_true(@regex.Regex::compile("(a)\\1") is Err(@regex.InvalidSyntax(_)))
  assert_true(@regex.Regex::compile("a{5000}") is Err(@regex.LimitExceeded(_)))
}

///|
test "regex: empty-group repetition DoS bomb and nesting depth cap" {
  assert_true(@regex.Regex::compile("(((?:){1000}){1000}){1000}") is Err(_))
  let mut deep = "x"
  for _ in 0..<140 {
    deep = "(" + deep + ")"
  }
  assert_true(@regex.Regex::compile(deep) is Err(_))
}

///|
test "regex: exact (?i) character class ranges without inversion or expansion" {
  assert_eq(@regex.is_match("(?i)^[A-_]$", "b"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[A-_]$", "["), Ok(true))
  assert_eq(@regex.is_match("(?i)^[@-Z]$", "["), Ok(false))
  assert_eq(@regex.is_match("(?i)^[@-Z]$", "z"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[@-Z]$", "@"), Ok(true))
}

///|
test "regex: reject non-RE2 escapes and keep RE2 escapes" {
  // Non-RE2 / invalid escapes must return InvalidSyntax
  let bad_escapes = [
    "\\p", "\\P", "\\u0041", "\\E", "[\\b]", "\\1", "\\7", "\\8", "\\C",
  ]
  for pat in bad_escapes {
    assert_true(@regex.Regex::compile(pat) is Err(@regex.InvalidSyntax(_)))
  }
  // Standard RE2 escapes, octal, hex, \a, \Q..\E, and punctuation escapes work
  assert_eq(@regex.is_match("^\\d+\\s+\\w+$", "42  abc_1"), Ok(true))
  assert_eq(@regex.is_match("^\\D\\W\\S$", "a-x"), Ok(true))
  assert_eq(
    @regex.is_match("^\\a\\n\\r\\t\\f\\v$", "\u0007\n\r\t\u000c\u000b"),
    Ok(true),
  )
  assert_eq(@regex.is_match("^\\x41\\x{5a}$", "AZ"), Ok(true))
  assert_eq(@regex.is_match("^\\0\\101$", "\u0000A"), Ok(true))
  assert_eq(@regex.is_match("^[\\0]$", "\u0000"), Ok(true))
  assert_eq(@regex.is_match("^\\Qabc+*\\E$", "abc+*"), Ok(true))
  assert_eq(@regex.is_match("^\\.\\\\\\[\\]\\-\\{\\}$", ".\\[]-{}"), Ok(true))
  assert_eq(@regex.is_match("^\\Afoo\\Bbar\\z$", "foobar"), Ok(true))
}

///|
test "regex: POSIX character classes inside brackets" {
  assert_eq(@regex.is_match("^[[:digit:]]+$", "01239"), Ok(true))
  assert_eq(@regex.is_match("^[[:digit:]]+$", "012a9"), Ok(false))
  assert_eq(@regex.is_match("^[[:alpha:]]+$", "AbCdZ"), Ok(true))
  assert_eq(@regex.is_match("^[[:alpha:]]+$", "Ab1Z"), Ok(false))
  assert_eq(@regex.is_match("^[[:alnum:]]+$", "Ab9Z"), Ok(true))
  assert_eq(@regex.is_match("^[[:space:]]+$", " \t\n\r"), Ok(true))
  assert_eq(@regex.is_match("^[[:lower:]]+$", "abc"), Ok(true))
  assert_eq(@regex.is_match("^[[:lower:]]+$", "abC"), Ok(false))
  assert_eq(@regex.is_match("^[[:upper:]]+$", "ABC"), Ok(true))
  assert_eq(@regex.is_match("^[[:xdigit:]]+$", "09afAF"), Ok(true))
  assert_eq(@regex.is_match("^[[:xdigit:]]+$", "09ag"), Ok(false))
  assert_eq(@regex.is_match("^[[:ascii:]]+$", "a0~\n"), Ok(true))
  assert_eq(@regex.is_match("^[^[:digit:]]+$", "abc"), Ok(true))
  assert_eq(@regex.is_match("^[^[:digit:]]+$", "a1c"), Ok(false))
  assert_eq(@regex.is_match("^[[:^digit:]]+$", "abc"), Ok(true))
  assert_eq(@regex.is_match("^[[:^digit:]]+$", "1"), Ok(false))
  // Outside outer [...], [:digit:] is a regular bracket class containing :, d, i, g, t
  assert_eq(@regex.is_match("^[:digit:]+$", ":dgt:"), Ok(true))
  assert_eq(@regex.is_match("^[:digit:]+$", "5"), Ok(false))
  // Invalid or unterminated POSIX classes return InvalidSyntax
  assert_true(
    @regex.Regex::compile("[[:unknown:]]") is Err(@regex.InvalidSyntax(_)),
  )
  assert_true(
    @regex.Regex::compile("[[:digit:") is Err(@regex.InvalidSyntax(_)),
  )
}

///|
test "regex: quantifier integer overflow returns LimitExceeded instead of literal backtrack" {
  assert_true(
    @regex.Regex::compile("a{1000001}") is Err(@regex.LimitExceeded(_)),
  )
  assert_true(
    @regex.Regex::compile("a{1,1000001}") is Err(@regex.LimitExceeded(_)),
  )
  assert_true(
    @regex.Regex::compile("a{1000001,}") is Err(@regex.LimitExceeded(_)),
  )
  assert_true(
    @regex.Regex::compile("a{99999999999999999999}")
    is Err(@regex.LimitExceeded(_)),
  )
  // Non-quantifier brace expression still parses literally
  assert_eq(@regex.is_match("^a{1000001x}$", "a{1000001x}"), Ok(true))
}

///|
test "regex: (?i) ASCII case folding on POSIX classes before negation" {
  // Negated POSIX lower/upper under (?i) reject all ASCII letters and match non-letters
  assert_eq(@regex.is_match("(?i)^[[:^lower:]]$", "a"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]]$", "A"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]]$", "z"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]]$", "Z"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]]$", "5"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]]$", "["), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]]$", "_"), Ok(true))

  assert_eq(@regex.is_match("(?i)^[[:^upper:]]$", "a"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:^upper:]]$", "A"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:^upper:]]$", "z"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:^upper:]]$", "Z"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:^upper:]]$", "5"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:^upper:]]$", "["), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:^upper:]]$", "_"), Ok(true))

  // Positive POSIX lower/upper under (?i) match both cases and reject non-letters
  assert_eq(@regex.is_match("(?i)^[[:lower:]]$", "a"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:lower:]]$", "A"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:lower:]]$", "5"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:upper:]]$", "a"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:upper:]]$", "A"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:upper:]]$", "5"), Ok(false))

  // Double negation: (?i)[^[:^lower:]] matches ASCII letters only
  assert_eq(@regex.is_match("(?i)^[^[:^lower:]]$", "a"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[^[:^lower:]]$", "A"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[^[:^lower:]]$", "5"), Ok(false))

  // Mixed class: (?i)[[:^lower:]a] matches non-letters plus a/A, rejecting b/B
  assert_eq(@regex.is_match("(?i)^[[:^lower:]a]$", "a"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]a]$", "A"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]a]$", "5"), Ok(true))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]a]$", "b"), Ok(false))
  assert_eq(@regex.is_match("(?i)^[[:^lower:]a]$", "B"), Ok(false))

  // Scoped flag disable restores case-sensitive POSIX negation
  assert_eq(@regex.is_match("(?i:(?-i:^[[:^lower:]]$))", "A"), Ok(true))
  assert_eq(@regex.is_match("(?i:(?-i:^[[:^lower:]]$))", "a"), Ok(false))
}
