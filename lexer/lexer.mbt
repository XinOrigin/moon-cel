///|
/// Token variants defined by the Google CEL lexical specification (`cel-spec`).
#derive(Eq, Debug)
pub(all) enum TokenKind {
  Eof
  Ident(String)
  EscapedIdent(String)
  ReservedIdent(String)
  Int(Int64)
  IntMinMagnitude // 9223372036854775808 (valid only immediately after unary '-')
  Uint(UInt64)
  Double(Double)
  String(String)
  Bytes(Bytes)
  True
  False
  Null
  In
  Plus
  Minus
  Star
  Slash
  Percent
  Bang
  Question
  Colon
  Dot
  Comma
  LParen
  RParen
  LBracket
  RBracket
  LBrace
  RBrace
  EqEq
  BangEq
  Lt
  LtEq
  Gt
  GtEq
  AndAnd
  OrOr
}

///|
/// A lexed CEL token with exact source span.
#derive(Eq, Debug)
pub(all) struct Token {
  kind : TokenKind
  span : @ast.Span
}

///|
fn is_ident_start(c : Int32) -> Bool {
  (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
}

///|
fn is_ident_cont(c : Int32) -> Bool {
  is_ident_start(c) || (c >= 48 && c <= 57)
}

///|
fn is_digit(c : Int32) -> Bool {
  c >= 48 && c <= 57
}

///|
fn hex_val(c : Int32) -> Int32? {
  if c >= 48 && c <= 57 {
    Some(c - 48)
  } else if c >= 65 && c <= 70 {
    Some(c - 65 + 10)
  } else if c >= 97 && c <= 102 {
    Some(c - 97 + 10)
  } else {
    None
  }
}

///|
fn is_cel_reserved_word(s : String) -> Bool {
  match s {
    "as"
    | "break"
    | "const"
    | "continue"
    | "else"
    | "for"
    | "function"
    | "if"
    | "import"
    | "let"
    | "loop"
    | "package"
    | "namespace"
    | "return"
    | "var"
    | "void"
    | "while" => true
    _ => false
  }
}

///|
priv struct Lexer {
  chars : Array[Char]
  mut pos : Int32
  mut line : Int32
  mut col : Int32
}

///|
fn Lexer::peek(self : Lexer, offset~ : Int32 = 0) -> Int32? {
  let idx = self.pos + offset
  if idx >= 0 && idx < self.chars.length() {
    Some(self.chars[idx].to_int())
  } else {
    None
  }
}

///|
fn Lexer::advance(self : Lexer) -> Char? {
  if self.pos >= self.chars.length() {
    return None
  }
  let ch = self.chars[self.pos]
  self.pos = self.pos + 1
  if ch == '\n' {
    self.line = self.line + 1
    self.col = 1
  } else {
    self.col = self.col + 1
  }
  Some(ch)
}

///|
fn Lexer::skip_ws_and_comments(self : Lexer) -> Unit {
  while true {
    match self.peek() {
      Some(32) | Some(9) | Some(10) | Some(12) | Some(13) =>
        ignore(self.advance())
      Some(47) if self.peek(offset=1) == Some(47) => {
        // CEL '//' line comment terminated only by '\n' or EOF (carriage return alone does not terminate)
        ignore(self.advance())
        ignore(self.advance())
        while true {
          match self.peek() {
            None | Some(10) => break
            _ => ignore(self.advance())
          }
        }
      }
      _ => break
    }
  }
}

///|
fn Lexer::read_hex_u32(
  self : Lexer,
  count : Int32,
  err_span : @ast.Span,
) -> Result[Int64, @ast.Diagnostic] {
  let mut acc : Int64 = 0L
  for _ in 0..<count {
    match self.advance() {
      Some(ch) =>
        match hex_val(ch.to_int()) {
          Some(v) => acc = (acc << 4) | v.to_int64()
          None =>
            return Err(
              @ast.Diagnostic::new(
                "LEX_INVALID_ESCAPE", "invalid hexadecimal escape sequence", err_span,
              ),
            )
        }
      None =>
        return Err(
          @ast.Diagnostic::new(
            "LEX_INVALID_ESCAPE", "unterminated hexadecimal escape sequence", err_span,
          ),
        )
    }
  }
  Ok(acc)
}

///|
fn Lexer::lex_string_or_bytes(
  self : Lexer,
  start_pos : Int32,
  start_line : Int32,
  start_col : Int32,
  is_raw~ : Bool,
  is_bytes~ : Bool,
) -> Result[Token, @ast.Diagnostic] {
  let quote_code = match self.advance() {
    Some(q) => q.to_int()
    None =>
      return Err(
        @ast.Diagnostic::new(
          "LEX_UNTERMINATED_STRING",
          "expected string quote",
          @ast.Span::new(start_pos, self.pos, start_line, start_col),
        ),
      )
  }
  let is_triple = self.peek() == Some(quote_code) &&
    self.peek(offset=1) == Some(quote_code)
  if is_triple {
    ignore(self.advance())
    ignore(self.advance())
  }
  let str_buf = StringBuilder()
  let byte_buf = @buffer.Buffer(capacity=32)
  while true {
    match self.peek() {
      None =>
        return Err(
          @ast.Diagnostic::new(
            "LEX_UNTERMINATED_STRING",
            "unterminated string or bytes literal",
            @ast.Span::new(start_pos, self.pos, start_line, start_col),
          ),
        )
      Some(10) | Some(13) if !is_triple =>
        return Err(
          @ast.Diagnostic::new(
            "LEX_UNTERMINATED_STRING",
            "unescaped newline inside single-line literal",
            @ast.Span::new(start_pos, self.pos, start_line, start_col),
          ),
        )
      Some(13) if is_triple => {
        ignore(self.advance())
        if self.peek() == Some(10) {
          ignore(self.advance())
        } else {
          self.line = self.line + 1
          self.col = 1
        }
        if is_bytes {
          byte_buf.write_byte(b'\n')
        } else {
          str_buf.write_char('\n')
        }
      }
      Some(c) if c == quote_code =>
        if is_triple {
          if self.peek(offset=1) == Some(quote_code) &&
            self.peek(offset=2) == Some(quote_code) {
            ignore(self.advance())
            ignore(self.advance())
            ignore(self.advance())
            break
          } else {
            let ch = self.advance().unwrap()
            if is_bytes {
              byte_buf.write_byte(ch.to_int().to_byte())
            } else {
              str_buf.write_char(ch)
            }
          }
        } else {
          ignore(self.advance())
          break
        }
      Some(92) if !is_raw => {
        let esc_span = @ast.Span::new(
          self.pos,
          self.pos + 1,
          self.line,
          self.col,
        )
        ignore(self.advance()) // '\'
        match self.advance() {
          None =>
            return Err(
              @ast.Diagnostic::new(
                "LEX_UNTERMINATED_STRING", "trailing backslash at end of literal",
                esc_span,
              ),
            )
          Some(esc) => {
            let ec = esc.to_int()
            if ec == 92 || ec == 34 || ec == 39 || ec == 96 || ec == 63 {
              if is_bytes {
                byte_buf.write_byte(ec.to_byte())
              } else {
                str_buf.write_char(esc)
              }
            } else if ec == 97 {
              // \a
              if is_bytes {
                byte_buf.write_byte(b'\x07')
              } else {
                str_buf.write_char('\u0007')
              }
            } else if ec == 98 {
              // \b
              if is_bytes {
                byte_buf.write_byte(b'\x08')
              } else {
                str_buf.write_char('\b')
              }
            } else if ec == 102 {
              // \f
              if is_bytes {
                byte_buf.write_byte(b'\x0c')
              } else {
                str_buf.write_char('\u000c')
              }
            } else if ec == 110 {
              // \n
              if is_bytes {
                byte_buf.write_byte(b'\n')
              } else {
                str_buf.write_char('\n')
              }
            } else if ec == 114 {
              // \r
              if is_bytes {
                byte_buf.write_byte(b'\r')
              } else {
                str_buf.write_char('\r')
              }
            } else if ec == 116 {
              // \t
              if is_bytes {
                byte_buf.write_byte(b'\t')
              } else {
                str_buf.write_char('\t')
              }
            } else if ec == 118 {
              // \v
              if is_bytes {
                byte_buf.write_byte(b'\x0b')
              } else {
                str_buf.write_char('\u000b')
              }
            } else if ec == 120 || ec == 88 {
              // \xHH
              let v = match self.read_hex_u32(2, esc_span) {
                Ok(n) => n.to_int()
                Err(e) => return Err(e)
              }
              if is_bytes {
                byte_buf.write_byte(v.to_byte())
              } else {
                str_buf.write_char(v.to_char().unwrap())
              }
            } else if ec == 117 || ec == 85 {
              // \uHHHH or \UHHHHHHHH (strings only)
              if is_bytes {
                return Err(
                  @ast.Diagnostic::new(
                    "LEX_INVALID_ESCAPE", "Unicode \\u/\\U escapes are not allowed in bytes literals",
                    esc_span,
                  ),
                )
              }
              let digits = if ec == 117 { 4 } else { 8 }
              let cp = match self.read_hex_u32(digits, esc_span) {
                Ok(n) => n
                Err(e) => return Err(e)
              }
              if cp < 0L || cp > 0x10ffffL || (cp >= 0xd800L && cp <= 0xdfffL) {
                return Err(
                  @ast.Diagnostic::new(
                    "LEX_INVALID_ESCAPE", "invalid Unicode scalar value in escape sequence",
                    esc_span,
                  ),
                )
              }
              match cp.to_int().to_char() {
                Some(ch) => str_buf.write_char(ch)
                None =>
                  return Err(
                    @ast.Diagnostic::new(
                      "LEX_INVALID_ESCAPE", "invalid Unicode scalar value in escape sequence",
                      esc_span,
                    ),
                  )
              }
            } else if ec >= 48 && ec <= 51 {
              // 3-digit octal \000..\377
              let d1 = ec - 48
              let d2 = match self.advance() {
                Some(c2) if c2.to_int() >= 48 && c2.to_int() <= 55 =>
                  c2.to_int() - 48
                _ =>
                  return Err(
                    @ast.Diagnostic::new(
                      "LEX_INVALID_ESCAPE", "invalid octal escape sequence", esc_span,
                    ),
                  )
              }
              let d3 = match self.advance() {
                Some(c3) if c3.to_int() >= 48 && c3.to_int() <= 55 =>
                  c3.to_int() - 48
                _ =>
                  return Err(
                    @ast.Diagnostic::new(
                      "LEX_INVALID_ESCAPE", "invalid octal escape sequence", esc_span,
                    ),
                  )
              }
              let val = d1 * 64 + d2 * 8 + d3
              if is_bytes {
                byte_buf.write_byte(val.to_byte())
              } else {
                str_buf.write_char(val.to_char().unwrap())
              }
            } else {
              return Err(
                @ast.Diagnostic::new(
                  "LEX_INVALID_ESCAPE",
                  "unknown escape sequence '\\\{esc.to_string()}'",
                  esc_span,
                ),
              )
            }
          }
        }
      }
      _ => {
        let ch = self.advance().unwrap()
        if is_bytes {
          let encoded = @utf8.encode(ch.to_string())
          byte_buf.write_bytesview(encoded[:])
        } else {
          str_buf.write_char(ch)
        }
      }
    }
  }
  let span = @ast.Span::new(start_pos, self.pos, start_line, start_col)
  if is_bytes {
    Ok({ kind: Bytes(byte_buf.to_bytes()), span, })
  } else {
    Ok({ kind: String(str_buf.to_string()), span, })
  }
}

///|
fn parse_u64_radix(s : String, radix : UInt64) -> UInt64? {
  if s.is_empty() {
    return None
  }
  let max_u64 = 18446744073709551615UL
  let mut acc = 0UL
  for i in 0..<s.length() {
    let digit = match hex_val(s[i].to_int()) {
      Some(d) if d.to_uint64() < radix => d.to_uint64()
      _ => return None
    }
    if acc > (max_u64 - digit) / radix {
      return None
    }
    acc = acc * radix + digit
  }
  Some(acc)
}

///|
fn Lexer::lex_number(self : Lexer) -> Result[Token, @ast.Diagnostic] {
  let start_pos = self.pos
  let start_line = self.line
  let start_col = self.col
  // Hex integer literal: 0x... / 0X...
  if self.peek() == Some(48) &&
    (self.peek(offset=1) == Some(120) || self.peek(offset=1) == Some(88)) {
    ignore(self.advance())
    ignore(self.advance())
    let hex_buf = StringBuilder()
    while true {
      match self.peek() {
        Some(c) if hex_val(c) is Some(_) =>
          hex_buf.write_char(self.advance().unwrap())
        _ => break
      }
    }
    let hex_str = hex_buf.to_string()
    let is_uint = self.peek() == Some(117) || self.peek() == Some(85)
    if is_uint {
      ignore(self.advance())
    }
    let span = @ast.Span::new(start_pos, self.pos, start_line, start_col)
    let val = match parse_u64_radix(hex_str, 16UL) {
      Some(v) => v
      None =>
        return Err(
          @ast.Diagnostic::new(
            "LEX_INVALID_NUMBER", "invalid or overflowing hex integer literal", span,
          ),
        )
    }
    if is_uint {
      return Ok({ kind: Uint(val), span, })
    }
    if val == 9223372036854775808UL {
      return Ok({ kind: IntMinMagnitude, span, })
    }
    if val > 9223372036854775807UL {
      return Err(
        @ast.Diagnostic::new(
          "LEX_INT_OVERFLOW", "hex integer literal exceeds signed 64-bit range",
          span,
        ),
      )
    }
    return Ok({ kind: Int(val.reinterpret_as_int64()), span, })
  }

  let sb = StringBuilder()
  let mut is_float = false
  if self.peek() == Some(46) {
    is_float = true
    sb.write_char(self.advance().unwrap())
    while true {
      match self.peek() {
        Some(c) if is_digit(c) => sb.write_char(self.advance().unwrap())
        _ => break
      }
    }
  } else {
    while true {
      match self.peek() {
        Some(c) if is_digit(c) => sb.write_char(self.advance().unwrap())
        _ => break
      }
    }
    if self.peek() == Some(46) &&
      (match self.peek(offset=1) {
        Some(c) => is_digit(c)
        None => false
      }) {
      is_float = true
      sb.write_char(self.advance().unwrap())
      while true {
        match self.peek() {
          Some(c) if is_digit(c) => sb.write_char(self.advance().unwrap())
          _ => break
        }
      }
    }
  }
  if self.peek() == Some(101) || self.peek() == Some(69) {
    is_float = true
    sb.write_char(self.advance().unwrap())
    if self.peek() == Some(43) || self.peek() == Some(45) {
      sb.write_char(self.advance().unwrap())
    }
    let exp_start = self.pos
    while true {
      match self.peek() {
        Some(c) if is_digit(c) => sb.write_char(self.advance().unwrap())
        _ => break
      }
    }
    if self.pos == exp_start {
      return Err(
        @ast.Diagnostic::new(
          "LEX_INVALID_NUMBER",
          "missing exponent digits in float literal",
          @ast.Span::new(start_pos, self.pos, start_line, start_col),
        ),
      )
    }
  }
  let text = sb.to_string()
  if is_float {
    let span = @ast.Span::new(start_pos, self.pos, start_line, start_col)
    let d = @string.parse_double(text) catch {
      _ =>
        return Err(
          @ast.Diagnostic::new(
            "LEX_INVALID_NUMBER",
            "invalid float literal: \{text}",
            span,
          ),
        )
    }
    return Ok({ kind: Double(d), span, })
  }
  let is_uint = self.peek() == Some(117) || self.peek() == Some(85)
  if is_uint {
    ignore(self.advance())
  }
  let span = @ast.Span::new(start_pos, self.pos, start_line, start_col)
  let val = match parse_u64_radix(text, 10UL) {
    Some(v) => v
    None =>
      return Err(
        @ast.Diagnostic::new(
          "LEX_INT_OVERFLOW",
          "integer literal exceeds 64-bit range: \{text}",
          span,
        ),
      )
  }
  if is_uint {
    return Ok({ kind: Uint(val), span, })
  }
  if val == 9223372036854775808UL {
    return Ok({ kind: IntMinMagnitude, span, })
  }
  if val > 9223372036854775807UL {
    return Err(
      @ast.Diagnostic::new(
        "LEX_INT_OVERFLOW",
        "integer literal exceeds signed 64-bit range: \{text}",
        span,
      ),
    )
  }
  Ok({ kind: Int(val.reinterpret_as_int64()), span, })
}

///|
/// Tokenizes a CEL expression string into a token array terminated by `TokenKind::Eof`.
pub fn tokenize(src : StringView) -> Result[Array[Token], @ast.Diagnostic] {
  let chars : Array[Char] = []
  for ch in src {
    chars.push(ch)
  }
  let lex : Lexer = { chars, pos: 0, line: 1, col: 1, }
  let tokens : Array[Token] = []
  while true {
    lex.skip_ws_and_comments()
    let start_pos = lex.pos
    let start_line = lex.line
    let start_col = lex.col
    match lex.peek() {
      None => {
        tokens.push({
          kind: Eof,
          span: @ast.Span::new(start_pos, start_pos, start_line, start_col),
        })
        return Ok(tokens)
      }
      Some(96) => {
        // Backtick-escaped identifier per CEL CEP-348: `[a-zA-Z0-9_.\-/]+`
        ignore(lex.advance())
        let sb = StringBuilder()
        let mut closed = false
        while true {
          match lex.peek() {
            None => break
            Some(96) => {
              ignore(lex.advance())
              closed = true
              break
            }
            Some(ch_c) => {
              let valid = (ch_c >= 65 && ch_c <= 90) ||
                (ch_c >= 97 && ch_c <= 122) ||
                (ch_c >= 48 && ch_c <= 57) ||
                ch_c == 95 ||
                ch_c == 46 ||
                ch_c == 45 ||
                ch_c == 47
              if !valid {
                return Err(
                  @ast.Diagnostic::new(
                    "LEX_INVALID_ESCAPED_IDENT",
                    "illegal character inside backtick-escaped identifier",
                    @ast.Span::new(
                      start_pos,
                      lex.pos + 1,
                      start_line,
                      start_col,
                    ),
                  ),
                )
              }
              sb.write_char(lex.advance().unwrap())
            }
          }
        }
        let span = @ast.Span::new(start_pos, lex.pos, start_line, start_col)
        let name = sb.to_string()
        if !closed || name.is_empty() {
          return Err(
            @ast.Diagnostic::new(
              "LEX_INVALID_ESCAPED_IDENT", "unterminated or empty backtick-escaped identifier",
              span,
            ),
          )
        }
        tokens.push({ kind: EscapedIdent(name), span, })
      }
      Some(34) | Some(39) =>
        match
          lex.lex_string_or_bytes(
            start_pos,
            start_line,
            start_col,
            is_raw=false,
            is_bytes=false,
          ) {
          Ok(tok) => tokens.push(tok)
          Err(e) => return Err(e)
        }
      Some(c) if is_digit(c) ||
        (
          c == 46 &&
          (match lex.peek(offset=1) {
            Some(n) => is_digit(n)
            None => false
          })
        ) =>
        match lex.lex_number() {
          Ok(tok) => tokens.push(tok)
          Err(e) => return Err(e)
        }
      Some(c) if is_ident_start(c) => {
        // Check string/bytes prefix combinations: r"...", b"...", rb"...", br"..."
        let p0 = c
        let p1 = lex.peek(offset=1)
        let p2 = lex.peek(offset=2)
        let is_r0 = p0 == 114 || p0 == 82
        let is_b0 = p0 == 98 || p0 == 66
        let is_quote1 = p1 == Some(34) || p1 == Some(39)
        let is_quote2 = p2 == Some(34) || p2 == Some(39)
        let is_b1 = p1 == Some(98) || p1 == Some(66)
        let is_r1 = p1 == Some(114) || p1 == Some(82)
        if is_r0 && is_quote1 {
          ignore(lex.advance())
          match
            lex.lex_string_or_bytes(
              start_pos,
              start_line,
              start_col,
              is_raw=true,
              is_bytes=false,
            ) {
            Ok(tok) => {
              tokens.push(tok)
              continue
            }
            Err(e) => return Err(e)
          }
        }
        if is_b0 && is_quote1 {
          ignore(lex.advance())
          match
            lex.lex_string_or_bytes(
              start_pos,
              start_line,
              start_col,
              is_raw=false,
              is_bytes=true,
            ) {
            Ok(tok) => {
              tokens.push(tok)
              continue
            }
            Err(e) => return Err(e)
          }
        }
        if ((is_r0 && is_b1) || (is_b0 && is_r1)) && is_quote2 {
          ignore(lex.advance())
          ignore(lex.advance())
          match
            lex.lex_string_or_bytes(
              start_pos,
              start_line,
              start_col,
              is_raw=true,
              is_bytes=true,
            ) {
            Ok(tok) => {
              tokens.push(tok)
              continue
            }
            Err(e) => return Err(e)
          }
        }
        let sb = StringBuilder()
        while true {
          match lex.peek() {
            Some(ch) if is_ident_cont(ch) =>
              sb.write_char(lex.advance().unwrap())
            _ => break
          }
        }
        let ident = sb.to_string()
        let span = @ast.Span::new(start_pos, lex.pos, start_line, start_col)
        let kind = match ident {
          "true" => True
          "false" => False
          "null" => Null
          "in" => In
          _ =>
            if is_cel_reserved_word(ident) {
              ReservedIdent(ident)
            } else {
              Ident(ident)
            }
        }
        tokens.push({ kind, span, })
      }
      Some(38) => {
        ignore(lex.advance())
        if lex.peek() == Some(38) {
          ignore(lex.advance())
          tokens.push({
            kind: AndAnd,
            span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
          })
        } else {
          return Err(
            @ast.Diagnostic::new(
              "LEX_UNEXPECTED_CHAR",
              "expected '&&' after '&'",
              @ast.Span::new(start_pos, lex.pos, start_line, start_col),
            ),
          )
        }
      }
      Some(124) => {
        ignore(lex.advance())
        if lex.peek() == Some(124) {
          ignore(lex.advance())
          tokens.push({
            kind: OrOr,
            span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
          })
        } else {
          return Err(
            @ast.Diagnostic::new(
              "LEX_UNEXPECTED_CHAR",
              "expected '||' after '|'",
              @ast.Span::new(start_pos, lex.pos, start_line, start_col),
            ),
          )
        }
      }
      Some(61) => {
        ignore(lex.advance())
        if lex.peek() == Some(61) {
          ignore(lex.advance())
          tokens.push({
            kind: EqEq,
            span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
          })
        } else {
          return Err(
            @ast.Diagnostic::new(
              "LEX_UNEXPECTED_CHAR",
              "unexpected '=' (use '==' for equality)",
              @ast.Span::new(start_pos, lex.pos, start_line, start_col),
            ),
          )
        }
      }
      Some(33) => {
        ignore(lex.advance())
        if lex.peek() == Some(61) {
          ignore(lex.advance())
          tokens.push({
            kind: BangEq,
            span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
          })
        } else {
          tokens.push({
            kind: Bang,
            span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
          })
        }
      }
      Some(60) => {
        ignore(lex.advance())
        if lex.peek() == Some(61) {
          ignore(lex.advance())
          tokens.push({
            kind: LtEq,
            span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
          })
        } else {
          tokens.push({
            kind: Lt,
            span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
          })
        }
      }
      Some(62) => {
        ignore(lex.advance())
        if lex.peek() == Some(61) {
          ignore(lex.advance())
          tokens.push({
            kind: GtEq,
            span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
          })
        } else {
          tokens.push({
            kind: Gt,
            span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
          })
        }
      }
      Some(43) => {
        ignore(lex.advance())
        tokens.push({
          kind: Plus,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(45) => {
        ignore(lex.advance())
        tokens.push({
          kind: Minus,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(42) => {
        ignore(lex.advance())
        tokens.push({
          kind: Star,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(47) => {
        ignore(lex.advance())
        tokens.push({
          kind: Slash,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(37) => {
        ignore(lex.advance())
        tokens.push({
          kind: Percent,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(63) => {
        ignore(lex.advance())
        tokens.push({
          kind: Question,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(58) => {
        ignore(lex.advance())
        tokens.push({
          kind: Colon,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(46) => {
        ignore(lex.advance())
        tokens.push({
          kind: Dot,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(44) => {
        ignore(lex.advance())
        tokens.push({
          kind: Comma,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(40) => {
        ignore(lex.advance())
        tokens.push({
          kind: LParen,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(41) => {
        ignore(lex.advance())
        tokens.push({
          kind: RParen,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(91) => {
        ignore(lex.advance())
        tokens.push({
          kind: LBracket,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(93) => {
        ignore(lex.advance())
        tokens.push({
          kind: RBracket,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(123) => {
        ignore(lex.advance())
        tokens.push({
          kind: LBrace,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(125) => {
        ignore(lex.advance())
        tokens.push({
          kind: RBrace,
          span: @ast.Span::new(start_pos, lex.pos, start_line, start_col),
        })
      }
      Some(other) =>
        return Err(
          @ast.Diagnostic::new(
            "LEX_UNEXPECTED_CHAR",
            "unexpected character '\{other.to_char().unwrap().to_string()}'",
            @ast.Span::new(start_pos, start_pos + 1, start_line, start_col),
          ),
        )
    }
  }
  Ok(tokens)
}
