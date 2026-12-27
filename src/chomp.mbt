// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::block_parts(
  self : Reader,
  indent : Int32,
  folded : Bool,
) -> (String, Int32) raise Refused {
  self.bump()
  // `-` strips the trailing breaks, `+` keeps them all, neither keeps one (§8.1.1.2).
  let mut chomp = 0
  let mut explicit = 0
  for ;; {
    let c = self.cur()
    if c == 0x2d {
      chomp = -1
      self.bump()
    } else if c == 0x2b {
      chomp = 1
      self.bump()
    } else if c >= 0x31 && c <= 0x39 {
      explicit = c - 0x30
      self.bump()
    } else {
      break
    }
  }
  self.gap()
  self.note()
  if !self.brk() && !self.eof() {
    raise Unexpected(self.at(), self.printable())
  }
  // The content's indentation is the first non-empty line's, unless the header said
  // otherwise; empty lines before it may be wider and do not set it.
  let mut width = if explicit > 0 { indent + explicit } else { -1 }
  let lines : Array[String] = []
  // The break each line ended with, in the same order: 1.1 keeps LS and PS as
  // content, so a block scalar is rebuilt out of the breaks the document had and not
  // out of line feeds alone (§5.4).
  let ends : Array[String] = []
  let leading : Array[String] = []
  // The widest empty line seen before the content's indentation is known: §8.1.1.1
  // makes a leading empty line wider than the first content line a fault.
  let mut widest = 0
  for ;; {
    if self.eof() {
      break
    }
    if self.column() == 0 && (self.at_marker() || self.at_end_marker()) {
      // A document marker in the first column ends the scalar: at the root there is
      // no indentation to be wider than it (§9.1.1).
      break
    }
    let bol = self.pos
    let mut col = 0
    if width < 0 && self.cur() == 0x09 {
      raise BadIndent(self.at())
    }
    while self.cur() == 0x20 && (width < 0 || col < width) {
      self.bump()
      col = col + 1
    }
    if self.at_break() {
      // An empty line: it belongs to the scalar whatever its width.
      let end = match self.take_break() {
        Some(text) => text
        None => "\n"
      }
      if width < 0 {
        leading.push(end)
        if col > widest {
          widest = col
        }
      } else {
        lines.push("")
        ends.push(end)
      }
      continue
    }
    if self.eof() {
      // The text ended on a line that held nothing but the indentation of a
      // content line that never came: it is an empty line, and an empty line is a
      // break the chomping indicator decides the fate of (§8.1.1.2).
      if width < 0 {
        leading.push("\n")
      }
      break
    }
    if width < 0 {
      if col <= indent {
        self.pos = bol
        break
      }
      if col < widest {
        raise BadIndent(self.at())
      }
      width = col
      for text in leading {
        lines.push("")
        ends.push(text)
      }
      leading.clear()
    } else if col < width {
      self.pos = bol
      break
    }
    let start = self.pos
    while !self.eof() && !self.at_break() {
      self.bump()
    }
    lines.push(self.src[start:self.pos].to_owned())
    ends.push(
      match self.take_break() {
        Some(text) => text
        None => "\n"
      },
    )
  }
  if width < 0 {
    // Nothing but empty lines: the scalar is however many breaks chomping keeps.
    return (chomped("", leading, chomp), chomp)
  }
  let out = StringBuilder()
  let pending : Array[String] = []
  // The break that ended the last content line, which is the one that introduces
  // whatever follows it.
  let mut prev = ""
  let mut more_before = false
  let mut started = false
  for i = 0; i < lines.length(); i = i + 1 {
    let line = lines[i]
    if line.length() == 0 {
      pending.push(ends[i])
      continue
    }
    let more = is_blank(line[0].to_int())
    if !started {
      // Leading empty lines are breaks, however many there were.
      for text in pending {
        out.write_string(text)
      }
      started = true
    } else if folded &&
      pending.length() == 0 &&
      !more_before &&
      !more &&
      prev == "\n" {
      // Two ordinary lines: the break between them folds into a space (§6.5).
      out.write_char(' ')
    } else {
      // Otherwise the break stands. A blank line is itself a break, a more-indented
      // line keeps the break that introduces it too (§8.1.3), and an LS or a PS is
      // content that no folding may take away (§5.4).
      let keep = if !folded {
        true
      } else {
        more_before || more || prev != "\n"
      }
      if keep {
        out.write_string(prev)
      }
      for text in pending {
        out.write_string(text)
      }
    }
    out.write_string(line)
    more_before = more
    prev = ends[i]
    pending.clear()
  }
  let body = out.to_string()
  // What the chomping indicator decides the fate of, in the order it was written.
  let trailing : Array[String] = []
  if body.length() > 0 {
    trailing.push(prev)
  }
  for text in pending {
    trailing.push(text)
  }
  (chomped(body, trailing, chomp), chomp)
}

///|
/// A block scalar as the value it is: a string, or whatever a tag in front of it
/// says it is (§8.1).
fn Reader::block_scalar(
  self : Reader,
  indent : Int32,
  folded : Bool,
  tag : String?,
) -> Json raise Refused {
  let at = self.at()
  let (text, _) = self.block_parts(indent, folded)
  self.resolve(text, true, tag, at)
}

///|
/// The body with its trailing line breaks as the chomping indicator asks: `-` none,
/// `+` all of them, and neither exactly one (§8.1.1.2).
fn chomped(body : String, trailing : Array[String], chomp : Int32) -> String {
  // Clipping keeps the final line break of the *content*; a scalar with no
  // content lines has no such break to keep, so it is empty.
  let keep = match chomp {
    -1 => 0
    1 => trailing.length()
    _ => if trailing.length() > 0 && body.length() > 0 { 1 } else { 0 }
  }
  let out = StringBuilder()
  out.write_string(body)
  for i = 0; i < keep; i = i + 1 {
    out.write_string(trailing[i])
  }
  out.to_string()
}

// -- resolution ---------------------------------------------------------------

///|
/// A scalar as the value it denotes, under the rules the schema carries.
///
/// A quoted scalar is always a string: that is the whole point of quoting it, and
/// it is what makes `version: 1.0` a number and `version: "1.0"` a string.
///
/// This is the resolver every version in this library shares; a version differs in
/// its [`Rules`], and a dialect that differs in more than its types supplies a
/// function of its own through [`Schema::resolve`].
