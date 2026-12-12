///|
/// Regex dialect boundaries (CEL-02).
///
/// The engine implements a bounded RE2 subset. Two kinds of gaps are pinned here so they
/// can never regress silently:
///
/// * constructs the engine does not implement must be *rejected*, not reinterpreted as
///   literals (`\p{...}`, `\Q...\E`, octal escapes);
/// * case-insensitive matching folds ASCII only, so non-ASCII folding is documented as a
///   boundary instead of half-working, and a negated class evaluates its positive set
///   first (`(?i)[^a]` must not accept `A`).
test "CEL-02: unsupported RE2 constructs are rejected instead of reinterpreted" {
  for pattern in ["\\p{L}", "\\p{Greek}", "\\Qa.b\\E", "\\101"] {
    assert_true(
      @regex.Regex::compile(pattern) is Err(_),
      msg="pattern should be rejected: \{pattern}",
    )
  }
}

///|
test "CEL-02: unsupported POSIX and backreference forms are rejected" {
  for pattern in ["[[:word:]]", "(a)\\1"] {
    assert_true(
      @regex.Regex::compile(pattern) is Err(_),
      msg="pattern should be rejected: \{pattern}",
    )
  }
}

///|
test "CEL-02: ASCII case folding is the documented boundary" {
  // ASCII folding works.
  assert_eq(@regex.is_match("(?i)bearer", "BEARER"), Ok(true))
  // Non-ASCII folding is out of scope: the boundary is pinned, not half-implemented.
  assert_eq(@regex.is_match("(?i)é", "É"), Ok(false))
  // A negated class folds its positive set first, so the folded letter is excluded.
  assert_eq(@regex.is_match("(?i)[^a]", "A"), Ok(false))
  assert_eq(@regex.is_match("(?i)[^a]", "B"), Ok(true))
}
