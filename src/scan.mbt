// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Where the reader is, and what the stream has told it so far.
///
/// The cursor is a character offset rather than a line index because YAML's block
/// scalars, multi-line flow collections and folded plain scalars all cross line
/// boundaries: a reader that splits into lines first cannot express them.
priv struct Reader {
  src : StringView
  mut pos : Int32
  mut line : Int32
  // Offset of the first character of the current line, so a column is a subtraction.
  mut bol : Int32
  flavor : Flavor
  // Which YAML version is reading: what a scalar resolves to, and what is
  // allowed besides. See `Schema`.
  schema : Schema
  anchors : Map[String, Json]
  // `%TAG` handle to prefix, per document (YAML 1.2.2 §6.8.2).
  handles : Map[String, String]
  // Nodes produced so far, against the alias budget.
  mut spent : Int32
  // Whether a document may begin here without a `---`. True at the start of the
  // stream and after a `...`; false once a root node has been read, which is what
  // makes a stray line after a document a fault rather than a second document.
  mut fresh : Bool
  // Whether this document has already carried a `%YAML` directive (§6.8.1 allows
  // one).
  mut versioned : Bool
}

///|
fn Reader::new(src : StringView, flavor : Flavor, schema : Schema) -> Reader {
  {
    src,
    pos: 0,
    line: 1,
    bol: 0,
    flavor,
    schema,
    anchors: Map([]),
    handles: Map([]),
    spent: 0,
    fresh: true,
    versioned: false,
  }
}

// -- the cursor ---------------------------------------------------------------

///|
fn Reader::at(self : Reader) -> At {
  { at: self.pos, line: self.line, column: self.pos - self.bol + 1, }
}

///|
fn Reader::eof(self : Reader) -> Bool {
  self.pos >= self.src.length()
}

///|
/// The code unit at the cursor, or `-1` at end of stream.
fn Reader::cur(self : Reader) -> Int32 {
  if self.pos < self.src.length() {
    self.src[self.pos].to_int()
  } else {
    -1
  }
}

///|
/// The code unit `k` past the cursor, or `-1`.
fn Reader::ahead(self : Reader, k : Int32) -> Int32 {
  if self.pos + k < self.src.length() {
    self.src[self.pos + k].to_int()
  } else {
    -1
  }
}

///|
/// The column the cursor is in, counting from zero, which is what indentation is
/// compared against.
fn Reader::column(self : Reader) -> Int32 {
  self.pos - self.bol
}

///|
/// Advance one character, keeping the line count right.
fn Reader::bump(self : Reader) -> Unit {
  if self.pos >= self.src.length() {
    return
  }
  let c = self.src[self.pos].to_int()
  self.pos = self.pos + 1
  if c == 0x0a {
    self.line = self.line + 1
    self.bol = self.pos
  } else if c == 0x0d {
    // A lone CR ends a line too (§5.4); CRLF counts once.
    if self.cur() != 0x0a {
      self.line = self.line + 1
      self.bol = self.pos
    }
  } else if self.break_unit(c) {
    self.line = self.line + 1
    self.bol = self.pos
  }
}

///|
/// Whether a code unit ends a line under this version.
///
/// A line feed and a carriage return end one everywhere. YAML 1.1 also read the
/// three characters Unicode calls line breaks — NEL (`U+0085`), LS (`U+2028`) and
/// PS (`U+2029`) — as ending a line, so a document written on a mainframe or with
/// a word processor's paragraph marks was one document and not one long line
/// (§5.4). 1.2 narrowed a break back to the first two, so they are ordinary
/// characters there.
fn Reader::break_unit(self : Reader, u : Int32) -> Bool {
  if u == 0x0a || u == 0x0d {
    true
  } else {
    self.schema.rules.breaks && (u == 0x85 || u == 0x2028 || u == 0x2029)
  }
}

///|
/// Whether a code unit separates tokens: a blank, a line break, or the end of the
/// stream.
fn Reader::separated(self : Reader, u : Int32) -> Bool {
  u == -1 || u == 0x20 || u == 0x09 || self.break_unit(u)
}

///|
/// One line break, consumed, as the text it stands for inside scalar content.
///
/// A generic break — CRLF, CR, LF, and in 1.1 NEL — is normalised to a line feed;
/// a specific one, LS or PS, is content and is kept as itself (§5.4 of 1.1). `None`
/// where the cursor is on anything else.
fn Reader::take_break(self : Reader) -> String? {
  match self.cur() {
    0x0d => {
      self.bump()
      if self.cur() == 0x0a {
        self.bump()
      }
      Some("\n")
    }
    0x0a => {
      self.bump()
      Some("\n")
    }
    c =>
      if self.break_unit(c) {
        self.bump()
        // NEL is a generic break, so it stands for a line feed; LS and PS are
        // specific ones, and inside scalar content they are kept as themselves.
        Some(if c == 0x85 { "\n" } else { c.unsafe_to_char().to_string() })
      } else {
        None
      }
  }
}

///|
/// Consume one line break, if the cursor is on one.
fn Reader::brk(self : Reader) -> Bool {
  self.take_break() is Some(_)
}

///|
/// Skip spaces and tabs, which separate tokens but never carry structure — only a
/// space counts as indentation (§5.5), and a tab where indentation is expected is
/// caught by the caller comparing columns.
fn Reader::gap(self : Reader) -> Unit {
  while self.cur() == 0x20 || self.cur() == 0x09 {
    self.bump()
  }
}

///|
/// Whether a comment starts at the cursor.
///
/// A `#` only begins one at the start of a line or after a space (§6.2), so
/// `"value"#` is not a value with a comment after it but a fault — and a `#`
/// inside `foo#bar` is part of the scalar.
fn Reader::at_note(self : Reader) -> Bool {
  self.cur() == 0x23 && (self.pos == self.bol || is_blank(self.ahead(-1)))
}

///|
/// Skip a comment, if one starts here, up to but not including the line break.
fn Reader::note(self : Reader) -> Unit {
  if self.at_note() {
    while !self.eof() && !self.at_break() {
      self.bump()
    }
  }
}

///|
/// Skip to the first character of the next line that carries content, passing over
/// blank lines and comment-only lines. Leaves the cursor on that line's
/// indentation, so the caller reads a column.
fn Reader::skip(self : Reader) -> Unit {
  for ;; {
    self.gap()
    self.note()
    if !self.brk() {
      return
    }
  }
}

///|
/// Whether the rest of this line is blank or a comment.
fn Reader::spent_line(self : Reader) -> Bool {
  let save = (self.pos, self.line, self.bol)
  self.gap()
  let done = self.eof() || self.at_note() || self.at_break()
  self.pos = save.0
  self.line = save.1
  self.bol = save.2
  done
}

// -- the stream ---------------------------------------------------------------

///|
/// Every document in the stream (§9.1), in order.
fn Reader::at_break(self : Reader) -> Bool {
  self.break_unit(self.cur())
}

///|
/// Whether a document marker — `---` or `...` — starts at the cursor, which is only
/// a marker at the start of a line and followed by a space or a line break.
fn Reader::marker(self : Reader, want : String) -> Bool {
  if self.column() != 0 {
    return false
  }
  for i = 0; i < 3; i = i + 1 {
    if self.ahead(i) != want[i].to_int() {
      return false
    }
  }
  if !self.separated(self.ahead(3)) {
    return false
  }
  for i = 0; i < 3; i = i + 1 {
    self.bump()
  }
  true
}

///|
/// Whether a `---` starts here, without consuming it.
fn Reader::at_marker(self : Reader) -> Bool {
  self.column() == 0 &&
  self.ahead(0) == 0x2d &&
  self.ahead(1) == 0x2d &&
  self.ahead(2) == 0x2d &&
  self.separated(self.ahead(3))
}

///|
/// Whether a `...` starts here, without consuming it.
fn Reader::at_end_marker(self : Reader) -> Bool {
  self.column() == 0 &&
  self.ahead(0) == 0x2e &&
  self.ahead(1) == 0x2e &&
  self.ahead(2) == 0x2e &&
  self.separated(self.ahead(3))
}

///|
/// A `%YAML` or `%TAG` directive (§6.8).
///
/// `%YAML` is read and checked for a major version this reader speaks; a minor
/// version it does not know is allowed, as §6.8.1 requires. A directive name this
/// reader does not know is skipped, which §6.8.1 also requires — it is reserved for
/// a later revision, not a fault.
fn Reader::printable(self : Reader) -> Char {
  if self.eof() {
    ' '
  } else {
    self.src[self.pos].unsafe_to_char()
  }
}

// -- flow collections ---------------------------------------------------------

///|
/// A flow sequence `[a, b, c]` (§7.4.1), which may span lines.
fn is_blank(c : Int32) -> Bool {
  c == 0x20 || c == 0x09
}

///|
/// Whether the indentation in front of the cursor holds a tab, which §5.5 does not
/// count as indentation at all: a line indented with one is a fault.
fn Reader::tabbed(self : Reader) -> Bool {
  let mut i = self.bol
  while i < self.pos {
    if self.src[i].to_int() == 0x09 {
      return true
    }
    i = i + 1
  }
  false
}

///|
/// How far the line is indented: the spaces in front of the cursor, and nothing
/// else.
///
/// §5.5 is explicit that a tab is separation and never indentation, so a line
/// written with four tabs is not indented four columns — it is not indented at
/// all, and a continuation that needs to be past an indent of zero is not. Tabs
/// after the spaces are separation, and are what `gap` skips.
fn Reader::indent(self : Reader) -> Int32 {
  let mut i = self.bol
  let mut n = 0
  while i < self.pos && self.src[i].to_int() == 0x20 {
    n = n + 1
    i = i + 1
  }
  n
}

///|
/// Strip leading and trailing spaces and tabs.
fn trim_unit(s : String) -> String {
  let mut a = 0
  let mut b = s.length()
  while a < b && is_blank(s[a].to_int()) {
    a = a + 1
  }
  while b > a && is_blank(s[b - 1].to_int()) {
    b = b - 1
  }
  s[a:b].to_owned()
}

// -- block scalars ------------------------------------------------------------

///|
/// A literal `|` or folded `>` block scalar (§8.1), with its chomping indicator and
/// optional explicit indentation.
///
/// This is how a shell script or a PEM certificate goes into a configuration file
/// with its line breaks intact, and it is the reason this reader works on
/// characters: the content is defined by exact leading whitespace, which a reader
/// that trimmed lines first has already thrown away.
