///|
test "lexer tokenizes CEL literals, raw/triple/bytes strings, comments, and operators" {
  let src =
    #|# CEL policy header comment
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

  // Reserved words rejected per cel-spec
  assert_true(@lexer.tokenize("for") is Err(_))
  assert_true(@lexer.tokenize("if") is Err(_))
  assert_true(@lexer.tokenize("let") is Err(_))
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
