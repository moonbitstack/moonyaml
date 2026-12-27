// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::directive(self : Reader) -> Unit raise Refused {
  let at = self.at()
  self.bump()
  let name = self.until_gap()
  let mut known = true
  match name {
    "YAML" => {
      if self.versioned {
        raise Unexpected(at, '%')
      }
      self.versioned = true
      self.gap()
      let version = self.until_gap()
      match version_of(version) {
        Some((major, _)) =>
          if major != 1 {
            raise BadTag(at, "%YAML " + version)
          }
        None => raise BadTag(at, "%YAML " + version)
      }
    }
    "TAG" => {
      self.gap()
      let handle = self.until_gap()
      self.gap()
      let prefix = self.until_gap()
      if !is_handle(handle) || prefix.length() == 0 {
        raise BadTag(at, "%TAG " + handle)
      }
      self.handles[handle] = prefix
    }
    _ =>
      // A directive this reader does not know is ignored, with its parameters and
      // its comment, and the document is read as if it were not there (§6.8.1).
      known = false
  }
  if known {
    self.gap()
    if !(self.eof() || self.at_note() || self.at_break()) {
      raise Unexpected(self.at(), self.printable())
    }
  } else {
    // The rest of the line, whatever it says, is this directive's parameter.
    while !self.eof() && !self.at_break() {
      self.bump()
    }
  }
  self.note()
  let _ = self.brk()
}

///|
/// Whether a `%TAG` handle has the shape §6.8.2.2 gives it: `!`, `!!`, or `!name!`.
fn is_handle(handle : String) -> Bool {
  if handle.length() == 0 || handle[0].to_int() != 0x21 {
    return false
  }
  if handle == "!" || handle == "!!" {
    return true
  }
  handle[handle.length() - 1].to_int() == 0x21 &&
  index_of_unit(handle[1:handle.length() - 1].to_owned(), 0x21) < 0
}

///|
/// The run of non-space, non-break characters at the cursor.
fn Reader::until_gap(self : Reader) -> String {
  let start = self.pos
  while !self.eof() && !self.separated(self.cur()) {
    self.bump()
  }
  self.src[start:self.pos].to_owned()
}

// -- nodes --------------------------------------------------------------------

///|
/// The properties a node may carry in front of it: an anchor, a tag, or both in
/// either order (§6.9).
priv struct Props {
  anchor : String?
  tag : String?
  /// Whether the properties the reader stopped at belong to the first key of the
  /// mapping that follows rather than to the mapping itself.
  key_line : Bool
}

///|
/// Read whatever anchor and tag sit at the cursor.
fn Reader::props(
  self : Reader,
  indent : Int32,
  dedent~ : Bool = false,
) -> Props raise Refused {
  let mut anchor = None
  let mut tag = None
  let mut moved = false
  let mut key_line = false
  for ;; {
    if self.cur() == 0x26 {
      let at = self.at()
      if !self.schema.anchors {
        raise Disallowed(at, "an anchor")
      }
      if anchor is Some(_) {
        // A node has one anchor and one tag, at most (§6.9.1). A second one on a
        // line of its own is not this node's: it belongs to the node's content,
        // which in block context is a mapping whose first key is anchored.
        if moved {
          break
        }
        raise Unexpected(at, '&')
      }
      self.bump()
      let name = self.until_anchor()
      if name.length() == 0 {
        raise BadAnchor(at, "")
      }
      anchor = Some(name)
    } else if self.cur() == 0x21 {
      let at = self.at()
      if !self.schema.tags {
        raise Disallowed(at, "a tag")
      }
      if tag is Some(_) {
        if moved {
          break
        }
        raise Unexpected(at, '!')
      }
      tag = Some(self.tag())
    } else {
      break
    }
    // A property may be followed by the node on the same line or the next one.
    let save = (self.pos, self.line, self.bol)
    self.gap()
    self.note()
    if self.brk() {
      self.skip()
      // The node is on a following line. If that line is not indented past the
      // block this node belongs to, there is no node: the property stands for an
      // empty one, and the cursor goes back to the break so the caller can see
      // the rest of the line for what it is.
      //
      // The exception is a sequence entry in the column of the key that holds it:
      // `key: &a` then `- one` is legal (§8.2.1), and `dedent` is how the caller
      // that knows it is holding a value says so.
      let col = self.column()
      let stops = self.eof() ||
        self.at_marker() ||
        self.at_end_marker() ||
        col < indent ||
        (col == indent && !(dedent && self.at_item()))
      if stops {
        self.pos = save.0
        self.line = save.1
        self.bol = save.2
        break
      }
      moved = true
      // Another property, on its own line, is part of this node's properties —
      // unless the line it is on is a `key:` line, which makes it the first key's
      // (`&a4 !!map` above `&a5 !!str key5: value` is a mapping with two
      // properties and a key with two of its own, §8.2.1).
      if self.cur() != 0x26 && self.cur() != 0x21 {
        break
      }
      if self.key_line() {
        key_line = true
        break
      }
    } else if self.pos == save.0 {
      break
    }
  }
  { anchor, tag, key_line, }
}

///|
/// An anchor or alias name: anything up to whitespace or a flow indicator (§6.9.2).
fn Reader::until_anchor(self : Reader) -> String {
  let start = self.pos
  while !self.eof() {
    let c = self.cur()
    if c == 0x20 || c == 0x09 || self.break_unit(c) {
      break
    }
    if c is (0x2c | 0x5b | 0x5d | 0x7b | 0x7d) {
      break
    }
    self.bump()
  }
  self.src[start:self.pos].to_owned()
}

///|
/// A tag: `!`, `!local`, `!!core`, `!handle!suffix` or `!<verbatim>` (§6.8.2, §6.9.1),
/// resolved through the document's `%TAG` handles to the full tag it names.
fn Reader::tag(self : Reader) -> String raise Refused {
  let at = self.at()
  self.bump()
  if self.cur() == 0x3c {
    self.bump()
    let start = self.pos
    while !self.eof() && self.cur() != 0x3e {
      self.bump()
    }
    if self.eof() {
      raise Truncated(at)
    }
    let verbatim = self.src[start:self.pos].to_owned()
    self.bump()
    return verbatim
  }
  let start = self.pos
  while !self.eof() {
    let c = self.cur()
    if c == 0x20 || c == 0x09 || self.break_unit(c) {
      break
    }
    if c is (0x2c | 0x5b | 0x5d | 0x7b | 0x7d) {
      break
    }
    self.bump()
  }
  let body = self.src[start:self.pos].to_owned()
  // `!!x` is the secondary handle; `!h!x` a named one; `!x` the primary.
  if body.length() > 0 && body[0].to_int() == 0x21 {
    let suffix = unescape_tag(body[1:].to_owned())
    return prefix_of(self.handles, "!!", self.schema.secondary) + suffix
  }
  let bang = index_of_unit(body, 0x21)
  if bang >= 0 {
    let handle = "!" + body[0:bang].to_owned() + "!"
    let suffix = unescape_tag(body[bang + 1:].to_owned())
    match self.handles.get(handle) {
      Some(p) => return p + suffix
      None => raise BadTag(at, handle)
    }
  }
  prefix_of(self.handles, "!", self.schema.primary) + unescape_tag(body)
}

///|
/// A tag's suffix with its percent escapes read back (§6.8.2.2).
///
/// The shorthand a tag is written in (`!e!tag%21`) is a URI, so a character that
/// has to be escaped to spell it — `!`, `#`, a space — arrives escaped, and the
/// tag it names is the one with the character in it. The escape is a byte, so a
/// multi-byte character is a run of them, and the run is read back as text.
fn unescape_tag(text : String) -> String {
  if index_of_unit(text, 0x25) < 0 {
    return text
  }
  let bytes : Array[Byte] = []
  let mut i = 0
  while i < text.length() {
    let c = text[i].to_int()
    if c == 0x25 && i + 2 < text.length() {
      let high = nibble(text[i + 1].to_int())
      let low = nibble(text[i + 2].to_int())
      match (high, low) {
        (Some(h), Some(l)) => {
          bytes.push(((h << 4) | l).to_byte())
          i = i + 3
          continue
        }
        _ => ()
      }
    }
    bytes.push(c.to_byte())
    i = i + 1
  }
  @utf8.decode(Bytes::from_array(bytes)) catch {
    _ => text
  }
}

///|
/// The prefix a handle names, or the default when the document did not redefine it.
fn prefix_of(
  handles : Map[String, String],
  handle : String,
  fallback : String,
) -> String {
  match handles.get(handle) {
    Some(p) => p
    None => fallback
  }
}

///|
/// The index of the code unit `u` in `s`, or `-1`.
fn index_of_unit(s : String, u : Int32) -> Int32 {
  for i = 0; i < s.length(); i = i + 1 {
    if s[i].to_int() == u {
      return i
    }
  }
  -1
}

///|
/// A node in block context, everything on it indented further than `indent`.
///
/// `depth` bounds nesting; a document that nests past the flavor's limit is refused
/// rather than driving the reader's own recursion into the ground.
