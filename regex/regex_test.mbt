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
