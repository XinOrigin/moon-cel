///|
/// Errors returned while compiling a CEL RE2-compatible regular expression.
#derive(Eq, Debug)
pub(all) enum RegexError {
  InvalidSyntax(String)
  LimitExceeded(String)
}

///|
priv enum CharMatcher {
  AnyChar(Bool) // dotall
  Literal(Int32, Bool) // codepoint, case_insensitive
  Class(Bool, Array[(Int32, Int32)], Bool) // negated, ranges, case_insensitive
}

///|
priv enum NfaInst {
  Match
  Consume(CharMatcher, Int32) // matcher, next
  Split(Int32, Int32)
  AssertStart(Bool, Int32) // multiline, next
  AssertEnd(Bool, Int32) // multiline, next
  AssertWordBoundary(Bool, Int32) // negated (\B), next
}

///|
/// Compiled linear-time Thompson NFA regular expression (`O(states * input_len)`).
/// Immune to catastrophic backtracking (ReDoS) across `wasm`, `wasm-gc`, `js`, and `native`.
pub struct Regex {
  priv insts : Array[NfaInst]
  priv start : Int32
  priv pattern : String
}

///|
pub fn Regex::pattern(self : Regex) -> String {
  self.pattern
}

///|
pub fn Regex::state_count(self : Regex) -> Int32 {
  self.insts.length()
}

///|
priv enum AstNode {
  Empty
  Atom(CharMatcher)
  Assert(Int32) // 0=start(m=false), 1=start(m=true), 2=end(m=false), 3=end(m=true), 4=\b, 5=\B
  Concat(Array[AstNode])
  Alt(Array[AstNode])
  Repeat(AstNode, Int32, Int32?) // node, min, max (None = unbounded)
}

///|
priv struct Parser {
  chars : Array[Char]
  mut pos : Int32
  mut depth : Int32
  mut case_insensitive : Bool
  mut dotall : Bool
  mut multiline : Bool
}

///|
fn is_ascii_word(c : Int32) -> Bool {
  (c >= 48 && c <= 57) ||
  (c >= 65 && c <= 90) ||
  (c >= 97 && c <= 122) ||
  c == 95
}

///|
fn ascii_lower(c : Int32) -> Int32 {
  if c >= 65 && c <= 90 {
    c + 32
  } else {
    c
  }
}

///|
fn digit_ranges() -> Array[(Int32, Int32)] {
  [(48, 57)]
}

///|
fn word_ranges() -> Array[(Int32, Int32)] {
  [(48, 57), (65, 90), (95, 95), (97, 122)]
}

///|
fn space_ranges() -> Array[(Int32, Int32)] {
  [(9, 13), (32, 32)]
}

///|
fn append_ranges(
  dst : Array[(Int32, Int32)],
  src : Array[(Int32, Int32)],
) -> Unit {
  for r in src {
    dst.push(r)
  }
}

///|
fn Parser::peek(self : Parser) -> Int32? {
  if self.pos < self.chars.length() {
    Some(self.chars[self.pos].to_int())
  } else {
    None
  }
}

///|
fn Parser::next(self : Parser) -> Int32? {
  if self.pos < self.chars.length() {
    let c = self.chars[self.pos].to_int()
    self.pos = self.pos + 1
    Some(c)
  } else {
    None
  }
}

///|
fn Parser::parse_hex_digits(
  self : Parser,
  count : Int32,
) -> Result[Int32, RegexError] {
  let mut acc = 0
  for _ in 0..<count {
    match self.next() {
      Some(c) if c >= 48 && c <= 57 => acc = (acc << 4) | (c - 48)
      Some(c) if c >= 65 && c <= 70 => acc = (acc << 4) | (c - 65 + 10)
      Some(c) if c >= 97 && c <= 102 => acc = (acc << 4) | (c - 97 + 10)
      _ => return Err(InvalidSyntax("invalid hex escape in regex"))
    }
  }
  Ok(acc)
}

///|
fn Parser::parse_escape_char_or_class(
  self : Parser,
  in_class~ : Bool,
) -> Result[(Int32?, Array[(Int32, Int32)]?, Bool), RegexError] {
  // Returns (single_char?, class_ranges?, negated_shorthand)
  match self.next() {
    None => Err(InvalidSyntax("trailing backslash in regex"))
    Some(110) => Ok((Some(10), None, false)) // \n
    Some(114) => Ok((Some(13), None, false)) // \r
    Some(116) => Ok((Some(9), None, false)) // \t
    Some(102) => Ok((Some(12), None, false)) // \f
    Some(118) => Ok((Some(11), None, false)) // \v
    Some(100) => Ok((None, Some(digit_ranges()), false)) // \d
    Some(68) => Ok((None, Some(digit_ranges()), true)) // \D
    Some(119) => Ok((None, Some(word_ranges()), false)) // \w
    Some(87) => Ok((None, Some(word_ranges()), true)) // \W
    Some(115) => Ok((None, Some(space_ranges()), false)) // \s
    Some(83) => Ok((None, Some(space_ranges()), true)) // \S
    Some(120) => // \xHH
      match self.parse_hex_digits(2) {
        Ok(v) => Ok((Some(v), None, false))
        Err(e) => Err(e)
      }
    Some(c) => {
      if !in_class && c >= 49 && c <= 57 {
        return Err(
          InvalidSyntax("RE2 does not support backreferences (\\1..\\9)"),
        )
      }
      if (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) {
        let ch = c.to_char().unwrap().to_string()
        return Err(
          InvalidSyntax("unsupported or invalid escape sequence '\\\{ch}'"),
        )
      }
      Ok((Some(c), None, false))
    }
  }
}

///|
fn Parser::parse_posix_class(
  self : Parser,
) -> Result[Array[(Int32, Int32)], RegexError] {
  // '[:' at self.pos, self.pos + 1
  self.pos = self.pos + 2
  let sb = StringBuilder()
  let mut closed = false
  while self.pos < self.chars.length() {
    let ch = self.chars[self.pos]
    if ch.to_int() == 58 &&
      self.pos + 1 < self.chars.length() &&
      self.chars[self.pos + 1].to_int() == 93 {
      self.pos = self.pos + 2
      closed = true
      break
    }
    sb.write_char(ch)
    self.pos = self.pos + 1
  }
  if !closed {
    return Err(InvalidSyntax("unterminated POSIX character class '[:'"))
  }
  let name = sb.to_string()
  let (neg_posix, base_name) = if name.has_prefix("^") {
    (true, name[1:name.length()].to_owned())
  } else {
    (false, name)
  }
  let base_ranges = match base_name {
    "digit" => digit_ranges()
    "alpha" => [(65, 90), (97, 122)]
    "alnum" => [(48, 57), (65, 90), (97, 122)]
    "space" => space_ranges()
    "lower" => [(97, 122)]
    "upper" => [(65, 90)]
    "xdigit" => [(48, 57), (65, 70), (97, 102)]
    "ascii" => [(0, 127)]
    _ =>
      return Err(
        InvalidSyntax("unsupported POSIX character class '[:\{name}:]'"),
      )
  }
  let effective_ranges = if self.case_insensitive {
    fold_ascii_case_ranges(base_ranges)
  } else {
    base_ranges
  }
  if neg_posix {
    Ok(invert_ranges(effective_ranges))
  } else {
    Ok(effective_ranges)
  }
}

///|
fn Parser::parse_char_class(self : Parser) -> Result[AstNode, RegexError] {
  // '[' already consumed
  let mut negated = false
  if self.peek() == Some(94) {
    negated = true
    self.pos = self.pos + 1
  }
  let ranges : Array[(Int32, Int32)] = []
  let mut first = true
  while true {
    match self.peek() {
      None => return Err(InvalidSyntax("unterminated character class '['"))
      Some(93) if !first => {
        self.pos = self.pos + 1
        return Ok(Atom(Class(negated, ranges, self.case_insensitive)))
      }
      _ => ()
    }
    first = false
    let start_opt : Int32? = if self.peek() == Some(91) &&
      self.pos + 1 < self.chars.length() &&
      self.chars[self.pos + 1].to_int() == 58 {
      match self.parse_posix_class() {
        Err(e) => return Err(e)
        Ok(posix_ranges) => {
          append_ranges(ranges, posix_ranges)
          None
        }
      }
    } else if self.peek() == Some(92) {
      self.pos = self.pos + 1
      match self.parse_escape_char_or_class(in_class=true) {
        Err(e) => return Err(e)
        Ok((Some(ch), None, _)) => Some(ch)
        Ok((None, Some(shorthand), false)) => {
          append_ranges(ranges, shorthand)
          None
        }
        Ok((None, Some(shorthand), true)) => {
          // Negated shorthand inside class: expand complement over ASCII + Unicode
          let inv = invert_ranges(shorthand)
          append_ranges(ranges, inv)
          None
        }
        _ => None
      }
    } else {
      self.next()
    }
    match start_opt {
      None => ()
      Some(lo) =>
        if self.peek() == Some(45) &&
          self.pos + 1 < self.chars.length() &&
          self.chars[self.pos + 1].to_int() != 93 {
          self.pos = self.pos + 1 // consume '-'
          let hi = if self.peek() == Some(92) {
            self.pos = self.pos + 1
            match self.parse_escape_char_or_class(in_class=true) {
              Ok((Some(c), None, _)) => c
              _ => return Err(InvalidSyntax("invalid character range end"))
            }
          } else {
            match self.next() {
              Some(c) => c
              None => return Err(InvalidSyntax("unterminated character class"))
            }
          }
          if hi < lo {
            return Err(InvalidSyntax("character class range out of order"))
          }
          ranges.push((lo, hi))
        } else {
          ranges.push((lo, lo))
        }
    }
  }
  Err(InvalidSyntax("unterminated character class"))
}

///|
fn invert_ranges(src : Array[(Int32, Int32)]) -> Array[(Int32, Int32)] {
  let sorted = src.copy()
  sorted.sort_by(fn(a, b) { a.0.compare(b.0) })
  let out : Array[(Int32, Int32)] = []
  let mut cur = 0
  for r in sorted {
    if r.0 > cur {
      out.push((cur, r.0 - 1))
    }
    if r.1 + 1 > cur {
      cur = r.1 + 1
    }
  }
  if cur <= 0x10ffff {
    out.push((cur, 0x10ffff))
  }
  out
}

///|
fn fold_ascii_case_ranges(src : Array[(Int32, Int32)]) -> Array[(Int32, Int32)] {
  let expanded : Array[(Int32, Int32)] = []
  for r in src {
    let (lo, hi) = r
    expanded.push((lo, hi))
    let u_lo = if lo > 65 { lo } else { 65 }
    let u_hi = if hi < 90 { hi } else { 90 }
    if u_lo <= u_hi {
      expanded.push((u_lo + 32, u_hi + 32))
    }
    let l_lo = if lo > 97 { lo } else { 97 }
    let l_hi = if hi < 122 { hi } else { 122 }
    if l_lo <= l_hi {
      expanded.push((l_lo - 32, l_hi - 32))
    }
  }
  if expanded.is_empty() {
    return expanded
  }
  expanded.sort_by(fn(a, b) {
    let c = a.0.compare(b.0)
    if c != 0 {
      c
    } else {
      a.1.compare(b.1)
    }
  })
  let merged : Array[(Int32, Int32)] = [expanded[0]]
  for i in 1..<expanded.length() {
    let r = expanded[i]
    let last_idx = merged.length() - 1
    let last = merged[last_idx]
    if r.0 <= last.1 + 1 {
      let new_hi = if r.1 > last.1 { r.1 } else { last.1 }
      merged[last_idx] = (last.0, new_hi)
    } else {
      merged.push(r)
    }
  }
  merged
}

///|
fn Parser::parse_int_opt(self : Parser) -> Int32? {
  let start = self.pos
  let mut acc = 0
  while true {
    match self.peek() {
      Some(c) if c >= 48 && c <= 57 => {
        if acc <= 100000 {
          acc = acc * 10 + (c - 48)
        }
        self.pos = self.pos + 1
      }
      _ => break
    }
  }
  if self.pos == start {
    None
  } else {
    Some(acc)
  }
}

///|
fn Parser::parse_expr(self : Parser) -> Result[AstNode, RegexError] {
  self.depth = self.depth + 1
  if self.depth > 128 {
    self.depth = self.depth - 1
    return Err(LimitExceeded("regex group nesting depth exceeded limit (128)"))
  }
  let branches : Array[AstNode] = []
  match self.parse_concat() {
    Ok(b) => branches.push(b)
    Err(e) => {
      self.depth = self.depth - 1
      return Err(e)
    }
  }
  while self.peek() == Some(124) {
    self.pos = self.pos + 1
    match self.parse_concat() {
      Ok(b) => branches.push(b)
      Err(e) => {
        self.depth = self.depth - 1
        return Err(e)
      }
    }
  }
  self.depth = self.depth - 1
  if branches.length() == 1 {
    Ok(branches[0])
  } else {
    Ok(Alt(branches))
  }
}

///|
fn Parser::parse_concat(self : Parser) -> Result[AstNode, RegexError] {
  let parts : Array[AstNode] = []
  while true {
    match self.peek() {
      None | Some(124) | Some(41) => break
      _ =>
        match self.parse_quantified() {
          Ok(Empty) => ()
          Ok(n) => parts.push(n)
          Err(e) => return Err(e)
        }
    }
  }
  if parts.is_empty() {
    Ok(Empty)
  } else if parts.length() == 1 {
    Ok(parts[0])
  } else {
    Ok(Concat(parts))
  }
}

///|
fn Parser::parse_quantified(self : Parser) -> Result[AstNode, RegexError] {
  let mut node = match self.parse_atom() {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  while true {
    match self.peek() {
      Some(42) => {
        self.pos = self.pos + 1
        if self.peek() == Some(63) {
          self.pos = self.pos + 1
        }
        node = Repeat(node, 0, None)
      }
      Some(43) => {
        self.pos = self.pos + 1
        if self.peek() == Some(63) {
          self.pos = self.pos + 1
        }
        node = Repeat(node, 1, None)
      }
      Some(63) => {
        self.pos = self.pos + 1
        if self.peek() == Some(63) {
          self.pos = self.pos + 1
        }
        node = Repeat(node, 0, Some(1))
      }
      Some(123) => {
        let saved = self.pos
        self.pos = self.pos + 1
        match self.parse_int_opt() {
          None => {
            self.pos = saved
            break
          }
          Some(min_rep) => {
            let max_rep : Int32? = if self.peek() == Some(44) {
              self.pos = self.pos + 1
              if self.peek() == Some(125) {
                None
              } else {
                match self.parse_int_opt() {
                  Some(m) => Some(m)
                  None => {
                    self.pos = saved
                    break
                  }
                }
              }
            } else {
              Some(min_rep)
            }
            if self.peek() != Some(125) {
              self.pos = saved
              break
            }
            self.pos = self.pos + 1
            if self.peek() == Some(63) {
              self.pos = self.pos + 1
            }
            if min_rep > 1000 {
              return Err(LimitExceeded("regex repetition count exceeds 1000"))
            }
            match max_rep {
              Some(mx) => {
                if mx > 1000 {
                  return Err(
                    LimitExceeded("regex max repetition count exceeds 1000"),
                  )
                }
                if mx < min_rep {
                  return Err(InvalidSyntax("regex repetition max < min"))
                }
              }
              None => ()
            }
            node = Repeat(node, min_rep, max_rep)
          }
        }
      }
      _ => break
    }
  }
  Ok(node)
}

///|
fn Parser::parse_atom(self : Parser) -> Result[AstNode, RegexError] {
  match self.next() {
    None => Err(InvalidSyntax("unexpected end of regex"))
    Some(46) => Ok(Atom(AnyChar(self.dotall))) // '.'
    Some(94) => Ok(Assert(if self.multiline { 1 } else { 0 })) // '^'
    Some(36) => Ok(Assert(if self.multiline { 3 } else { 2 })) // '$'
    Some(91) => self.parse_char_class() // '['
    Some(42) | Some(43) | Some(63) =>
      Err(InvalidSyntax("nothing to repeat in regex"))
    Some(92) =>
      match self.peek() {
        Some(65) => {
          self.pos = self.pos + 1
          Ok(Assert(0)) // \A
        }
        Some(122) => {
          self.pos = self.pos + 1
          Ok(Assert(2)) // \z
        }
        Some(98) => {
          self.pos = self.pos + 1
          Ok(Assert(4)) // \b
        }
        Some(66) => {
          self.pos = self.pos + 1
          Ok(Assert(5)) // \B
        }
        _ =>
          match self.parse_escape_char_or_class(in_class=false) {
            Err(e) => Err(e)
            Ok((Some(c), None, _)) =>
              Ok(Atom(Literal(c, self.case_insensitive)))
            Ok((None, Some(ranges), neg)) =>
              Ok(Atom(Class(neg, ranges, self.case_insensitive)))
            _ => Err(InvalidSyntax("invalid escape sequence"))
          }
      }
    Some(40) => {
      // '(' — capturing, non-capturing (?:...), or inline flags (?ims-ims:...) / (?i)
      let prev_ci = self.case_insensitive
      let prev_ds = self.dotall
      let prev_ml = self.multiline
      if self.peek() == Some(63) {
        self.pos = self.pos + 1
        if self.peek() == Some(58) {
          self.pos = self.pos + 1
        } else {
          let mut enable = true
          let mut saw_flag = false
          while true {
            match self.peek() {
              Some(105) => {
                self.case_insensitive = enable
                saw_flag = true
                self.pos = self.pos + 1
              }
              Some(115) => {
                self.dotall = enable
                saw_flag = true
                self.pos = self.pos + 1
              }
              Some(109) => {
                self.multiline = enable
                saw_flag = true
                self.pos = self.pos + 1
              }
              Some(45) => {
                enable = false
                self.pos = self.pos + 1
              }
              Some(41) if saw_flag => {
                self.pos = self.pos + 1
                // Standalone flag modifier (?i) stays active for enclosing group
                return Ok(Empty)
              }
              Some(58) if saw_flag => {
                self.pos = self.pos + 1
                break
              }
              _ => return Err(InvalidSyntax("unsupported regex group (?...)"))
            }
          }
        }
      }
      let inner = match self.parse_expr() {
        Ok(n) => n
        Err(e) => return Err(e)
      }
      if self.next() != Some(41) {
        return Err(InvalidSyntax("unclosed '(' in regex"))
      }
      self.case_insensitive = prev_ci
      self.dotall = prev_ds
      self.multiline = prev_ml
      Ok(inner)
    }
    Some(c) => Ok(Atom(Literal(c, self.case_insensitive)))
  }
}

///|
priv struct Compiler {
  insts : Array[NfaInst]
  max_states : Int32
  mut steps : Int32
  max_steps : Int32
  mut depth : Int32
}

///|
fn Compiler::tick(self : Compiler) -> Result[Unit, RegexError] {
  self.steps = self.steps + 1
  if self.steps > self.max_steps {
    Err(
      LimitExceeded(
        "regex compilation exceeded maximum step budget (\{self.max_steps.to_string()})",
      ),
    )
  } else {
    Ok(())
  }
}

///|
fn Compiler::emit(self : Compiler, inst : NfaInst) -> Result[Int32, RegexError] {
  if self.insts.length() >= self.max_states {
    return Err(
      LimitExceeded(
        "compiled regex exceeds maximum NFA state limit (\{self.max_states.to_string()})",
      ),
    )
  }
  let idx = self.insts.length()
  self.insts.push(inst)
  Ok(idx)
}

///|
fn Compiler::compile_node(
  self : Compiler,
  node : AstNode,
  next_state : Int32,
) -> Result[Int32, RegexError] {
  match self.tick() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  self.depth = self.depth + 1
  if self.depth > 128 {
    self.depth = self.depth - 1
    return Err(LimitExceeded("regex compiler depth exceeded limit (128)"))
  }
  let res = match node {
    Empty => Ok(next_state)
    Atom(m) => self.emit(Consume(m, next_state))
    Assert(kind) =>
      match kind {
        0 => self.emit(AssertStart(false, next_state))
        1 => self.emit(AssertStart(true, next_state))
        2 => self.emit(AssertEnd(false, next_state))
        3 => self.emit(AssertEnd(true, next_state))
        4 => self.emit(AssertWordBoundary(false, next_state))
        _ => self.emit(AssertWordBoundary(true, next_state))
      }
    Concat(parts) => {
      let mut cur = next_state
      let mut i = parts.length() - 1
      while i >= 0 {
        cur = match self.compile_node(parts[i], cur) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
        i = i - 1
      }
      Ok(cur)
    }
    Alt(branches) => {
      if branches.is_empty() {
        return Ok(next_state)
      }
      let mut cur = match
        self.compile_node(branches[branches.length() - 1], next_state) {
        Ok(s) => s
        Err(e) => return Err(e)
      }
      let mut i = branches.length() - 2
      while i >= 0 {
        let lhs = match self.compile_node(branches[i], next_state) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
        cur = match self.emit(Split(lhs, cur)) {
          Ok(s) => s
          Err(e) => return Err(e)
        }
        i = i - 1
      }
      Ok(cur)
    }
    Repeat(inner, min_rep, max_opt) => {
      // Build suffix first (either unbounded tail or bounded optional copies), then min_rep mandatory copies.
      let mut cur = match max_opt {
        None => {
          // Zero-or-more loop: Split(body_start, next_state) where body loops back to split
          let split_idx = match self.emit(Split(0, next_state)) {
            Ok(idx) => idx
            Err(e) => return Err(e)
          }
          let body_start = match self.compile_node(inner, split_idx) {
            Ok(s) => s
            Err(e) => return Err(e)
          }
          self.insts[split_idx] = Split(body_start, next_state)
          split_idx
        }
        Some(max_rep) => {
          let mut opt_cur = next_state
          let extra = max_rep - min_rep
          for _ in 0..<extra {
            let body_s = match self.compile_node(inner, opt_cur) {
              Ok(s) => s
              Err(e) => return Err(e)
            }
            opt_cur = match self.emit(Split(body_s, next_state)) {
              Ok(s) => s
              Err(e) => return Err(e)
            }
          }
          opt_cur
        }
      }
      for _ in 0..<min_rep {
        match self.tick() {
          Ok(_) => ()
          Err(e) => {
            self.depth = self.depth - 1
            return Err(e)
          }
        }
        cur = match self.compile_node(inner, cur) {
          Ok(s) => s
          Err(e) => {
            self.depth = self.depth - 1
            return Err(e)
          }
        }
      }
      Ok(cur)
    }
  }
  self.depth = self.depth - 1
  res
}

///|
/// Compiles a CEL RE2-compatible regular expression into a linear-time Thompson NFA.
pub fn Regex::compile(
  pattern : StringView,
  max_states~ : Int32 = 4096,
) -> Result[Regex, RegexError] {
  let pat = pattern.to_owned()
  let chars : Array[Char] = []
  for ch in pat {
    chars.push(ch)
  }
  let parser : Parser = {
    chars,
    pos: 0,
    depth: 0,
    case_insensitive: false,
    dotall: false,
    multiline: false,
  }
  let ast = match parser.parse_expr() {
    Ok(n) => n
    Err(e) => return Err(e)
  }
  if parser.pos < chars.length() {
    return Err(InvalidSyntax("unexpected ')' in regex"))
  }
  let comp : Compiler = {
    insts: [Match],
    max_states,
    steps: 0,
    max_steps: max_states * 4,
    depth: 0,
  }
  let start = match comp.compile_node(ast, 0) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  Ok({ insts: comp.insts, start, pattern: pat, })
}

///|
fn matches_char(m : CharMatcher, code : Int32) -> Bool {
  match m {
    AnyChar(dotall) => dotall || code != 10
    Literal(target, ci) =>
      if ci {
        ascii_lower(code) == ascii_lower(target)
      } else {
        code == target
      }
    Class(negated, ranges, ci) => {
      let alt_code = if ci {
        if code >= 65 && code <= 90 {
          code + 32
        } else if code >= 97 && code <= 122 {
          code - 32
        } else {
          code
        }
      } else {
        code
      }
      let mut hit = false
      for r in ranges {
        if (code >= r.0 && code <= r.1) ||
          (ci && alt_code >= r.0 && alt_code <= r.1) {
          hit = true
          break
        }
      }
      if negated {
        !hit
      } else {
        hit
      }
    }
  }
}

///|
fn add_state(
  insts : Array[NfaInst],
  list : Array[Int32],
  visited : FixedArray[Int32],
  gen : Int32,
  chars : Array[Char],
  pos : Int32,
  state : Int32,
) -> Bool {
  // Explicit iterative worklist avoids recursion depth issues on complex alternations
  let stack : Array[Int32] = [state]
  let mut matched = false
  let len = chars.length()
  while !stack.is_empty() {
    let s = stack.pop().unwrap()
    if visited[s] == gen {
      continue
    }
    visited[s] = gen
    match insts[s] {
      Match => matched = true
      Split(a, b) => {
        stack.push(b)
        stack.push(a)
      }
      AssertStart(multiline, nxt) => {
        let ok = pos == 0 || (multiline && chars[pos - 1].to_int() == 10)
        if ok {
          stack.push(nxt)
        }
      }
      AssertEnd(multiline, nxt) => {
        let ok = pos == len || (multiline && chars[pos].to_int() == 10)
        if ok {
          stack.push(nxt)
        }
      }
      AssertWordBoundary(negated, nxt) => {
        let left_w = pos > 0 && is_ascii_word(chars[pos - 1].to_int())
        let right_w = pos < len && is_ascii_word(chars[pos].to_int())
        let is_bound = left_w != right_w
        if (negated && !is_bound) || (!negated && is_bound) {
          stack.push(nxt)
        }
      }
      Consume(_, _) => list.push(s)
    }
  }
  matched
}

///|
/// Reports whether `self` matches any substring of `text` (CEL RE2 `matches` semantics).
/// Runs in strict linear time `O(state_count * text.length())`.
pub fn Regex::is_match(self : Regex, text : StringView) -> Bool {
  let chars : Array[Char] = []
  for ch in text {
    chars.push(ch)
  }
  let n_states = self.insts.length()
  let visited = FixedArray::make(n_states, 0)
  let mut cur : Array[Int32] = []
  let mut nxt : Array[Int32] = []
  let mut gen = 1
  if add_state(self.insts, cur, visited, gen, chars, 0, self.start) {
    return true
  }
  let len = chars.length()
  for pos in 0..<len {
    let code = chars[pos].to_int()
    gen = gen + 1
    nxt.clear()
    for s in cur {
      match self.insts[s] {
        Consume(m, target) =>
          if matches_char(m, code) {
            if add_state(self.insts, nxt, visited, gen, chars, pos + 1, target) {
              return true
            }
          }
        _ => ()
      }
    }
    // Unanchored substring search: also allow a new match to begin at pos + 1
    if add_state(self.insts, nxt, visited, gen, chars, pos + 1, self.start) {
      return true
    }
    let tmp = cur
    cur = nxt
    nxt = tmp
  }
  false
}

///|
/// Convenience helper compiling `pattern` and testing substring match against `text`.
pub fn is_match(
  pattern : StringView,
  text : StringView,
) -> Result[Bool, RegexError] {
  match Regex::compile(pattern) {
    Ok(re) => Ok(re.is_match(text))
    Err(e) => Err(e)
  }
}
