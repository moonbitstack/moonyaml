// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::plain(
  self : Reader,
  mode : Mode,
  indent : Int32,
) -> String raise Refused {
  let out = StringBuilder()
  let mut first = true
  for ;; {
    let start = self.pos
    while !self.eof() {
      let c = self.cur()
      if self.break_unit(c) {
        break
      }
      // ` #` begins a comment; a `#` glued to a character is part of the value.
      if c == 0x23 && self.pos > start && is_blank(self.ahead(-1)) {
        break
      }
      if c == 0x23 && self.pos == start && !first {
        break
      }
      // `: ` ends a plain scalar wherever it appears, which is what makes
      // `a: b: c` a fault rather than a guess. In flow context a colon is only an
      // indicator when something ends the scalar after it; `a:b` and `:x` are
      // text (§7.3.3).
      if c == 0x3a {
        let next = self.ahead(1)
        let blank = self.separated(next)
        let indicator = mode is Flow &&
          next is (0x2c | 0x5b | 0x5d | 0x7b | 0x7d)
        if blank || indicator {
          break
        }
      }
      if mode is Flow &&
        (c == 0x2c || c == 0x5b || c == 0x5d || c == 0x7b || c == 0x7d) {
        break
      }
      self.bump()
    }
    let piece = trim_unit(self.src[start:self.pos].to_owned())
    if piece.length() > 0 {
      if !first {
        out.write_char(' ')
      }
      out.write_string(piece)
      first = false
    } else if first && mode is Flow {
      // Nothing plain starts with an indicator, and an empty entry is a fault —
      // except that a `:` may stand where a key was not written, which is a pair
      // with an empty key rather than an empty entry (§7.4.2).
      let c = self.cur()
      if c == 0x2c || c == 0x5d || c == 0x7d {
        raise Unexpected(self.at(), self.printable())
      }
    }
    // A key is one line; anything else may continue on the next.
    if mode is Key {
      break
    }
    let save = (self.pos, self.line, self.bol)
    let breaks : Array[String] = []
    let mut commented = false
    for ;; {
      self.gap()
      if self.at_note() {
        // A comment ends the scalar; the line under it cannot continue it.
        commented = true
        break
      }
      match self.take_break() {
        Some(text) => breaks.push(text)
        None => break
      }
    }
    if commented || breaks.length() == 0 || self.eof() {
      self.pos = save.0
      self.line = save.1
      self.bol = save.2
      break
    }
    // A document marker at the start of a line ends the scalar, and one inside a
    // scalar is a fault: `...` means what it says wherever it appears.
    if self.at_marker() || self.at_end_marker() {
      self.pos = save.0
      self.line = save.1
      self.bol = save.2
      break
    }
    if mode is Block {
      if self.indent() <= indent || self.opens_pair(indent) {
        self.pos = save.0
        self.line = save.1
        self.bol = save.2
        break
      }
    } else {
      // In flow context the scalar continues while the next line still reads as
      // text rather than as the collection's own punctuation.
      let c = self.cur()
      if c == 0x2c || c == 0x5d || c == 0x7d || c == 0x3a || self.at_note() {
        self.pos = save.0
        self.line = save.1
        self.bol = save.2
        break
      }
    }
    // One break continues the same line with a space, which the next piece writes;
    // anything more stands, and a line that starts again does not want that space.
    let text = folded(breaks)
    if text != " " {
      out.write_string(text)
      first = true
    }
  }
  out.to_string()
}

///|
/// Whether the line at the cursor is a `key:` line rather than the continuation of
/// a plain scalar, which is what stops a scalar from swallowing the rest of a
/// mapping.
fn Reader::opens_pair(self : Reader, indent : Int32) -> Bool {
  let save = (self.pos, self.line, self.bol)
  let mut found = false
  while !self.eof() {
    let c = self.cur()
    if self.break_unit(c) {
      break
    }
    if c == 0x3a && self.separated(self.ahead(1)) {
      found = true
      break
    }
    self.bump()
  }
  self.pos = save.0
  self.line = save.1
  self.bol = save.2
  found && indent >= 0
}

///|
/// Whether a code unit is a space or a tab.
