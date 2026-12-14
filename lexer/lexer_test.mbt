///|
test "lexer tokenizes CEL literals, raw/triple/bytes strings, comments, and operators" {
  let src =
    #|// CEL policy header comment
    #|req.size <= 0x10u && r"\d+" != "a\nb\u0041" || b"\x00\xff" == rb"hi"
  let toks = @lexer.tokenize(src).unwrap()
  assert_eq(toks[0].kind, @lexer.Ident("req"))
  assert_eq(toks[0].span.line, 2)
  assert_eq(toks[0].span.col, 1)
  assert_eq(toks[1].kind, @lexer.Dot)
  assert_eq(toks[2].kind, @lexer.Ident("size"))
  assert_eq(toks[3].kind, @lexer.LtEq)
  assert_eq(toks[4].kind, @lexer.Uint(16UL))
  assert_eq(toks[5].kind, @lexer.AndAnd)
  assert_eq(toks[6].kind, @lexer.String("\\d+"))
  assert_eq(toks[7].kind, @lexer.BangEq)
  assert_eq(toks[8].kind, @lexer.String("a\nbA"))
  assert_eq(toks[9].kind, @lexer.OrOr)
  assert_eq(toks[10].kind, @lexer.Bytes(b"\x00\xff"))
  assert_eq(toks[11].kind, @lexer.EqEq)
  assert_eq(toks[12].kind, @lexer.Bytes(b"hi"))
  assert_eq(toks[13].kind, @lexer.Eof)
}

///|
test "lexer handles triple-quoted strings, Int64::MIN magnitude, floats, and reserved words" {
  let t1 = @lexer.tokenize(
    "\"\"\"line1\nline2\"\"\" .5 1.25e-2 -9223372036854775808",
  ).unwrap()
  assert_eq(t1[0].kind, @lexer.String("line1\nline2"))
  assert_eq(t1[1].kind, @lexer.Double(0.5))
  assert_eq(t1[2].kind, @lexer.Double(0.0125))
  assert_eq(t1[3].kind, @lexer.Minus)
  assert_eq(t1[4].kind, @lexer.IntMinMagnitude)

  // Reserved words tokenize as ReservedIdent (disallowed as roots, allowed after '.')
  assert_eq(
    @lexer.tokenize("for").unwrap()[0].kind,
    @lexer.ReservedIdent("for"),
  )
  assert_eq(@lexer.tokenize("if").unwrap()[0].kind, @lexer.ReservedIdent("if"))
  assert_eq(
    @lexer.tokenize("let").unwrap()[0].kind,
    @lexer.ReservedIdent("let"),
  )
  // '#' is not a CEL comment
  assert_true(@lexer.tokenize("# not a comment\ntrue") is Err(_))
  assert_true(@lexer.tokenize("b\"\\u0041\"") is Err(_))
  assert_true(@lexer.tokenize("\"unterminated") is Err(_))
  assert_true(@lexer.tokenize("a = b") is Err(_))
}

///|
test "lexer rejects out-of-range \\U80000000..FFFFFFFF and surrogate escapes without panicking" {
  let bad_escapes = [
    "\"\\U80000000\"", "\"\\UFFFFFFFF\"", "\"\\U00110000\"", "\"\\U0000D800\"", "\"\\uDFFF\"",
  ]
  for src in bad_escapes {
    match @lexer.tokenize(src) {
      Err(d) => assert_eq(d.code, "LEX_INVALID_ESCAPE")
      Ok(_) => fail("expected LEX_INVALID_ESCAPE for \{src}")
    }
  }
  let emoji_cp : Int32 = 0x1f600
  let ok_emoji = @lexer.tokenize("\"\\U0001F600\"").unwrap()
  assert_eq(
    ok_emoji[0].kind,
    @lexer.String(emoji_cp.to_char().unwrap().to_string()),
  )
  let max_cp : Int32 = 0x10ffff
  let ok_max = @lexer.tokenize("\"\\U0010FFFF\"").unwrap()
  assert_eq(
    ok_max[0].kind,
    @lexer.String(max_cp.to_char().unwrap().to_string()),
  )
  let hex_cp : Int32 = 0x7f
  let ok_hex = @lexer.tokenize("\"\\x7f\" b\"\\xff\"").unwrap()
  assert_eq(
    ok_hex[0].kind,
    @lexer.String(hex_cp.to_char().unwrap().to_string()),
  )
  assert_eq(ok_hex[1].kind, @lexer.Bytes(b"\xff"))
}

///|
test "lexer normalizes CRLF and bare CR in triple-quoted string and bytes literals (A01-004)" {
  let str_cases = [
    "\"\"\"a\r\nb\"\"\"", "\"\"\"a\rb\"\"\"", "'''a\r\nb'''", "r\"\"\"a\r\nb\"\"\"",
    "r'''a\rb'''",
  ]
  for src in str_cases {
    let toks = @lexer.tokenize(src).unwrap()
    assert_eq(toks[0].kind, @lexer.String("a\nb"))
  }

  let bytes_cases = [
    "b\"\"\"a\r\nb\"\"\"", "rb\"\"\"a\rb\"\"\"", "br\"\"\"a\r\nb\"\"\"",
  ]
  for src in bytes_cases {
    let toks = @lexer.tokenize(src).unwrap()
    assert_eq(toks[0].kind, @lexer.Bytes(b"a\nb"))
  }

  // Adjacent bare CR followed by CRLF produces two LFs
  let multi = @lexer.tokenize("\"\"\"a\r\r\nb\"\"\"").unwrap()
  assert_eq(multi[0].kind, @lexer.String("a\n\nb"))

  // Escaped \r inside non-raw triple-quoted literals preserves literal 0x0d
  let esc_str = @lexer.tokenize("\"\"\"a\\rb\"\"\"").unwrap()
  assert_eq(esc_str[0].kind, @lexer.String("a\rb"))
  let esc_bytes = @lexer.tokenize("b\"\"\"a\\rb\"\"\"").unwrap()
  assert_eq(esc_bytes[0].kind, @lexer.Bytes(b"a\rb"))

  // Line/column tracking stays consistent across LF, CRLF, and bare CR
  let lf_toks = @lexer.tokenize("\"\"\"a\nb\"\"\" x").unwrap()
  let crlf_toks = @lexer.tokenize("\"\"\"a\r\nb\"\"\" x").unwrap()
  let cr_toks = @lexer.tokenize("\"\"\"a\rb\"\"\" x").unwrap()
  assert_eq(crlf_toks[1].span.line, lf_toks[1].span.line)
  assert_eq(crlf_toks[1].span.col, lf_toks[1].span.col)
  assert_eq(cr_toks[1].span.line, lf_toks[1].span.line)
  assert_eq(cr_toks[1].span.col, lf_toks[1].span.col)

  // Single-quoted literals still reject unescaped CR / CRLF
  for bad in ["\"a\rb\"", "\"a\r\nb\"", "r\"a\rb\"", "b\"a\r\nb\""] {
    match @lexer.tokenize(bad) {
      Err(d) => assert_eq(d.code, "LEX_UNTERMINATED_STRING")
      Ok(_) => fail("expected LEX_UNTERMINATED_STRING for single-quoted CR")
    }
  }
}
