// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::scalar_text(
  self : Reader,
  mode : Mode,
  indent : Int32,
) -> (String, Bool) raise Refused {
  if self.cur() == 0x23 {
    // `#` never begins a scalar: it is a comment, or it is a fault (§6.2).
    raise Unexpected(self.at(), '#')
  }
  if self.cur() is (0x2c | 0x5d | 0x7d) {
    // Nor does a flow indicator, which only ever closes something (§7.3.3).
    raise Unexpected(self.at(), self.printable())
  }
  if mode is Flow &&
    self.cur() == 0x2d &&
    self.ahead(1) is (-1 | 0x2c | 0x5d | 0x7d) {
    // `[-]` is not a dash: a `-` followed by nothing is an indicator in search of
    // an entry.
    raise Unexpected(self.at(), '-')
  }
  match self.cur() {
    0x27 => (self.single(indent), true)
    0x22 => (self.double(indent), true)
    _ => (self.plain(mode, indent), false)
  }
}

///|
/// A single-quoted scalar (§7.3.2): the only thing it spells is a quote, doubled.
///
/// This is the form a Windows path or a regular expression is written in, because
/// a backslash in it is a backslash.
fn Reader::single(self : Reader, indent : Int32) -> String raise Refused {
  let at = self.at()
  self.bump()
  let out = StringBuilder()
  // Blanks are held back until something follows them: at the end of a line they
  // are not content, and §6.5 drops them.
  let mut blanks = ""
  for ;; {
    if self.eof() {
      raise Truncated(at)
    }
    let c = self.cur()
    if c == 0x27 {
      out.write_string(blanks)
      self.bump()
      if self.cur() == 0x27 {
        out.write_char('\'')
        self.bump()
        blanks = ""
        continue
      }
      break
    }
    if self.break_unit(c) {
      blanks = ""
      if c == 0x2028 || c == 0x2029 {
        // A specific break is content: nothing is folded away and the line that
        // follows it is not a continuation to be indented, because it does not
        // start a line as far as the value is concerned (§5.4 of 1.1).
        out.write_string(
          match self.take_break() {
            Some(text) => text
            None => ""
          },
        )
        self.gap()
      } else {
        out.write_string(self.fold(at, indent))
      }
      continue
    }
    if is_blank(c) {
      blanks = blanks + (if c == 0x20 { " " } else { "\t" })
      self.bump()
      continue
    }
    out.write_string(blanks)
    blanks = ""
    out.write_char(self.src[self.pos].unsafe_to_char())
    self.bump()
  }
  out.to_string()
}

///|
/// A double-quoted scalar (§7.3.1): the only form with escapes, and the only one
/// that can spell a character no other form can.
fn Reader::double(self : Reader, indent : Int32) -> String raise Refused {
  let at = self.at()
  self.bump()
  let out = StringBuilder()
  let mut blanks = ""
  for ;; {
    if self.eof() {
      raise Truncated(at)
    }
    let c = self.cur()
    if c == 0x22 {
      out.write_string(blanks)
      self.bump()
      break
    }
    if c == 0x5c {
      out.write_string(blanks)
      blanks = ""
      let eat = self.at()
      self.bump()
      // A backslash at end of line joins the two lines with no space at all,
      // which is the only way to write a long line with no break in it (§7.3.1).
      if self.at_break() {
        let _ = self.brk()

        self.gap()
        continue
      }
      self.escape(out, eat)
      continue
    }
    if self.break_unit(c) {
      blanks = ""
      if c == 0x2028 || c == 0x2029 {
        // A specific break is content: nothing is folded away and the line that
        // follows it is not a continuation to be indented, because it does not
        // start a line as far as the value is concerned (§5.4 of 1.1).
        out.write_string(
          match self.take_break() {
            Some(text) => text
            None => ""
          },
        )
        self.gap()
      } else {
        out.write_string(self.fold(at, indent))
      }
      continue
    }
    if is_blank(c) {
      blanks = blanks + (if c == 0x20 { " " } else { "\t" })
      self.bump()
      continue
    }
    out.write_string(blanks)
    blanks = ""
    out.write_char(self.src[self.pos].unsafe_to_char())
    self.bump()
  }
  out.to_string()
}

///|
/// One escape past the backslash (§5.7).
fn Reader::escape(
  self : Reader,
  out : StringBuilder,
  at : At,
) -> Unit raise Refused {
  if self.eof() {
    raise Truncated(at)
  }
  let e = self.cur()
  self.bump()
  match e {
    0x30 => out.write_char('\u{00}')
    0x61 => out.write_char('\u{07}')
    0x62 => out.write_char('\u{08}')
    0x74 | 0x09 => out.write_char('\t')
    0x6e => out.write_char('\n')
    0x76 => out.write_char('\u{0b}')
    0x66 => out.write_char('\u{0c}')
    0x72 => out.write_char('\r')
    0x65 => out.write_char('\u{1b}')
    0x20 => out.write_char(' ')
    0x22 => out.write_char('"')
    0x2f => out.write_char('/')
    0x5c => out.write_char('\\')
    0x4e => out.write_char('\u{85}')
    0x5f => out.write_char('\u{a0}')
    0x4c => out.write_char('\u{2028}')
    0x50 => out.write_char('\u{2029}')
    0x78 => self.hex(out, 2, at)
    0x75 => self.hex(out, 4, at)
    0x55 => self.hex(out, 8, at)
    _ => raise BadEscape(at)
  }
}

///|
/// `n` hexadecimal digits as the character they name.
fn Reader::hex(
  self : Reader,
  out : StringBuilder,
  n : Int32,
  at : At,
) -> Unit raise Refused {
  let mut v = 0
  for i = 0; i < n; i = i + 1 {
    guard nibble(self.cur()) is Some(d) else { raise BadEscape(at) }
    v = (v << 4) | d
    self.bump()
  }
  // A scalar escape names a code point; anything past the Unicode range, or a lone
  // surrogate, names nothing.
  if v > 0x10ffff || (v >= 0xd800 && v <= 0xdfff) {
    raise BadEscape(at)
  }
  out.write_char(v.unsafe_to_char())
}

///|
/// A hexadecimal digit's value.
fn nibble(c : Int32) -> Int32? {
  if c >= 0x30 && c <= 0x39 {
    Some(c - 0x30)
  } else if c >= 0x61 && c <= 0x66 {
    Some(c - 0x61 + 10)
  } else if c >= 0x41 && c <= 0x46 {
    Some(c - 0x41 + 10)
  } else {
    None
  }
}

///|
/// The line break inside a quoted or plain scalar, folded (§6.5): one break becomes
/// a space, and each break after the first stays a break.
fn Reader::fold(self : Reader, at : At, indent : Int32) -> String raise Refused {
  let breaks : Array[String] = []
  for ;; {
    // A tab is separation here, not indentation: it is skipped with the blanks,
    // which is what every reader in the field does with a document that puts one
    // at the start of a continuation line (§6.1 says it should be refused).
    self.gap()
    match self.take_break() {
      Some(text) => breaks.push(text)
      None => break
    }
  }
  if self.eof() {
    raise Truncated(at)
  }
  if breaks.length() > 0 && self.indent() <= indent {
    // A quoted scalar that runs on is a continuation of the node it belongs to, so
    // it has to be indented past that node's block (§7.3.1). A tab is not
    // indentation (§5.5), so a continuation line written with nothing but tabs
    // under a node at column zero has not been indented at all.
    raise BadIndent(self.at())
  }
  if self.at_marker() || self.at_end_marker() {
    // A quoted scalar may not swallow a document marker (§9.1.1).
    raise Unexpected(self.at(), self.printable())
  }
  folded(breaks)
}

///|
/// What a run of breaks stands for inside a scalar.
///
/// One generic break is a space, and further ones are line feeds — except a
/// specific break, LS or PS, which is content: it is never folded into a space, and
/// it is kept as itself (§5.4 of 1.1, §6.5).
fn folded(breaks : Array[String]) -> String {
  if breaks.length() == 0 {
    return ""
  }
  let out = StringBuilder()
  let mut i = 0
  if breaks[0] == "\n" {
    if breaks.length() == 1 {
      out.write_char(' ')
      return out.to_string()
    }
    i = 1
  }
  for k = i; k < breaks.length(); k = k + 1 {
    out.write_string(breaks[k])
  }
  out.to_string()
}

///|
/// A plain scalar (§7.3.3): no quotes, so no escapes, and it ends at the first
/// thing that means something else.
///
/// In block context it may run over several lines, each more indented than its
/// parent, and those breaks fold as they do in a quoted scalar. In flow context a
/// comma or a bracket ends it, but it may still cross lines: a long key is often
/// written that way.
