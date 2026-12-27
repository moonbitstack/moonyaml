// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::stream(self : Reader) -> Array[Json] raise Refused {
  let out : Array[Json] = []
  for ;; {
    self.skip()
    if self.eof() {
      break
    }
    // Content that is neither a marker nor a directive, where a document may not
    // begin, is a document that did not stop where it said it did.
    if !self.fresh && !self.at_marker() {
      raise Trailing(self.at())
    }
    match self.document() {
      Some(root) => out.push(root)
      None => ()
    }
  }
  out
}

///|
/// One document: its directives, an optional `---`, its root node, and an optional
/// `...` (§9.1.2, §9.1.3).
///
/// `None` where the stream held nothing to read — a `...` with no document before
/// it ends an empty stream, and an empty stream has no documents.
fn Reader::document(self : Reader) -> Json? raise Refused {
  self.handles.clear()
  self.anchors.clear()
  self.fresh = false
  self.versioned = false
  let mut marked = false
  let mut directed = false
  let mut inline_root = false
  for ;; {
    self.skip()
    if self.cur() == 0x25 {
      self.directive()
      directed = true
      continue
    }
    if self.marker("---") {
      marked = true
      // A node may follow on the same line — `--- |` opens a block scalar there,
      // but a block collection may not start there (§9.1.2): its keys would have
      // nowhere to line up.
      self.gap()
      inline_root = !(self.eof() || self.at_note() || self.at_break())
    }
    break
  }
  if self.cur() == 0x25 {
    // A directive may not follow the document it would belong to (§6.8.1).
    raise Trailing(self.at())
  }
  self.skip()
  if self.cur() == 0x25 {
    // A directive belongs before the document, not inside it (§6.8.1), and `%`
    // is a reserved indicator that may not begin a plain scalar (§5.3).
    raise Trailing(self.at())
  }
  if directed && !marked && (self.eof() || self.at_end_marker()) {
    // Directives without a document are a fault: a preamble to nothing.
    raise Truncated(self.at())
  }
  // Nothing at all to read: not a marker, not a directive, not a node.
  let empty = self.eof() || self.at_end_marker() || (marked && self.at_marker())
  let root = if empty {
    Json::null()
  } else {
    self.node(-1, 0, inline=inline_root)
  }
  self.skip()
  let mut ended = false
  if self.at_end_marker() {
    let _ = self.marker("...")
    // `...` ends the document and the line it is on (§9.1.1).
    self.gap()
    if !(self.eof() || self.at_note() || self.at_break()) {
      raise Unexpected(self.at(), self.printable())
    }
    self.note()
    let _ = self.brk()
    ended = true
  }
  if empty && !marked && !directed {
    // A `...` with no document before it ends an empty stream, and a stream may
    // begin again after it.
    self.fresh = ended
    return None
  }
  self.fresh = ended
  Some(root)
}

///|
/// Whether the cursor is on a line break.
fn Reader::node(
  self : Reader,
  indent : Int32,
  depth : Int32,
  inline~ : Bool = false,
  dedent~ : Bool = false,
) -> Json raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  self.spend(self.at())
  self.gap()
  // Where the node begins, properties included: a mapping keyed by this node
  // starts in the column the node starts in, not where its tag or anchor ended.
  if self.cur() == 0x2a {
    if !self.schema.anchors {
      raise Disallowed(self.at(), "an alias")
    }
    // An alias may be the key of the mapping this node is — `*a : 1` — in which
    // case the mapping starts where the alias does, not where its parent does.
    if self.alias_line() {
      return self.block_map(self.column(), depth)
    }
    return self.refer()
  }
  let start = (self.pos, self.line, self.bol)
  let opened = self.column()
  let props = self.props(indent, dedent~)
  // A property may sit on a line of its own, but the node it belongs to still
  // has to be indented past the block that contains it (§6.9).
  let after = self.line
  let moved = after != start.1
  // A mapping keyed by this node starts in the column this node starts in: the
  // column of its first character, which is a property when one is written there.
  let col = if moved { self.column() } else { opened }
  // A node that moved to its own line is no longer inline: nothing on that line
  // came before it.
  let value = self.body(
    indent,
    depth,
    props.tag,
    col,
    start,
    inline && !moved,
    moved,
  )
  match props.anchor {
    Some(name) => self.anchors[name] = value
    None => ()
  }
  value
}

///|
/// A scalar as this version's schema says it is.
fn Reader::resolve(
  self : Reader,
  text : String,
  quoted : Bool,
  tag : String?,
  at : At,
) -> Json raise Refused {
  (self.schema.resolve)(text, quoted, tag, at, self.schema.rules)
}

///|
/// What a node is made of, once its properties are off.
///
/// `col` is the column the node started in, `start` where its first character was,
/// and `inline` says the node follows something else on its line — after a `key:`,
/// where a block collection may not begin.
fn Reader::body(
  self : Reader,
  indent : Int32,
  depth : Int32,
  tag : String?,
  col : Int32,
  start : (Int32, Int32, Int32),
  inline : Bool,
  moved : Bool,
) -> Json raise Refused {
  match self.cur() {
    0x2a => {
      // A property on the line above binds to the mapping whose first key is the
      // alias: `top: &a` and then `  *x : v`. A property written in front of an
      // alias on the alias's own line is a fault, because an alias cannot be
      // anchored or tagged (§7.1).
      if moved && self.alias_line() {
        return self.block_map(self.column(), depth)
      }
      raise Unexpected(self.at(), '*')
    }
    0x26 | 0x21 =>
      // A property that is not this node's, on a line of its own: the mapping
      // whose first key carries it is the node.
      if self.key_line() {
        return self.block_map(self.column(), depth)
      } else {
        raise Unexpected(self.at(), self.printable())
      }
    0x5b | 0x7b => {
      // Flow style is a YAML feature some versions do without: StrictYAML reads
      // a bracket as a plain scalar character and nothing else.
      if !self.schema.flow {
        raise Disallowed(self.at(), "flow style")
      }
      // The collection may be the first key of the mapping the document is.
      if self.flow_key() {
        return self.block_map(self.column(), depth)
      }
      if self.cur() == 0x5b {
        self.flow_seq(indent, depth)
      } else {
        self.flow_map(indent, depth)
      }
    }
    0x7c => self.block_scalar(indent, false, tag)
    0x3e => self.block_scalar(indent, true, tag)
    _ => {
      // A `- ` here opens a block sequence; a plain or quoted token followed by
      // `: ` opens a block mapping; anything else is one scalar.
      if self.at_item() {
        if inline {
          // A block sequence may not begin on the line of the key that holds it.
          raise Unexpected(self.at(), '-')
        }
        return self.block_seq(col, depth)
      }
      if self.at_explicit_key() {
        if inline {
          raise Unexpected(self.at(), '?')
        }
        return self.block_map(col, depth)
      }
      let own = (self.pos, self.line, self.bol)
      let own_col = self.column()
      // The blanks a tag leaves behind are not part of the scalar, and a fault in
      // the scalar points at the character that is.
      self.gap()
      let at = self.at()
      let (text, quoted) = self.scalar_text(Mode::Block, indent)
      let tail = (self.pos, self.line, self.bol)
      self.gap()
      if self.at_value_sep() {
        if inline {
          // A block mapping may not begin on the line of the key that holds it.
          raise Unexpected(self.at(), ':')
        }
        // Back to where this pair began: a property written in front of a key is
        // part of the mapping, not part of the key.
        let back = if moved { own } else { start }
        self.pos = back.0
        self.line = back.1
        self.bol = back.2
        return self.block_map(if moved { own_col } else { col }, depth)
      }
      self.pos = tail.0
      self.line = tail.1
      self.bol = tail.2
      if self.eof() && !quoted && text.length() == 0 {
        return Json::null()
      }
      self.resolve(text, quoted, tag, at)
    }
  }
}

///|
/// Whether a block sequence entry starts at the cursor: a `-` that is on its own or
/// followed by a space, rather than the start of a number like `-1`.
fn Reader::at_item(self : Reader) -> Bool {
  self.cur() == 0x2d && self.separated(self.ahead(1))
}

///|
/// Whether an explicit key indicator `? ` starts at the cursor (§8.2.2).
fn Reader::at_explicit_key(self : Reader) -> Bool {
  self.cur() == 0x3f && self.separated(self.ahead(1))
}

///|
/// Whether a code unit separates tokens: a blank, a break, a flow indicator, or the
/// end of the stream.
fn Reader::ends_token(self : Reader, c : Int32) -> Bool {
  if c is (0x20 | 0x09 | 0x2c | 0x5b | 0x5d | 0x7b | 0x7d | -1) {
    true
  } else {
    self.break_unit(c)
  }
}

///|
/// Whether an alias at the cursor is the key of a pair: `*a : 1`.
///
/// A name may hold a `:` of its own — `&a:b` names a node `a:b` — so the name is
/// read first and only a `:` *after* it separates the key from its value. That is
/// why `*a:1` is one name and `*a : 1` is a pair (§7.1).
fn Reader::alias_line(self : Reader) -> Bool {
  if self.cur() != 0x2a {
    return false
  }
  let n = self.src.length()
  let mut i = self.pos + 1
  while i < n && !self.ends_token(self.src[i].to_int()) {
    i = i + 1
  }
  // Blanks may separate the name from the colon; a break may not, because a key
  // is one line long.
  while i < n && (self.src[i].to_int() == 0x20 || self.src[i].to_int() == 0x09) {
    i = i + 1
  }
  if !(i < n && self.src[i].to_int() == 0x3a) {
    return false
  }
  let next = if i + 1 < n { self.src[i + 1].to_int() } else { -1 }
  self.separated(next)
}

///|
/// Whether a `:` at the cursor is a pair whose key was not written.
///
/// In flow context a colon is an indicator only where nothing plain starts: a
/// blank, a break, the end of the collection, or the end of the text follows it
/// (§7.3.3). So `[: x]` has an empty key and `[:x]` has the scalar `:x` as its
/// only entry.
fn Reader::at_empty_key(self : Reader) -> Bool {
  self.cur() == 0x3a &&
  (self.separated(self.ahead(1)) || self.ahead(1) is (0x2c | 0x5d | 0x7d))
}

///|
/// Whether the flow collection at the cursor is the key of a pair rather than the
/// node itself: `[a, b]: c` is a mapping, `[a, b]` is a sequence.
///
/// The lookahead is needed because a collection is read the way its brackets say,
/// and which one it is only shows after the bracket that closes it. Quotes are
/// followed so that a `]` inside a string is not mistaken for the end.
fn Reader::flow_key(self : Reader) -> Bool {
  let n = self.src.length()
  let mut i = self.pos
  let mut depth = 0
  let mut quote = 0
  while i < n {
    let c = self.src[i].to_int()
    if quote != 0 {
      if c == 0x5c && quote == 0x22 {
        i = i + 2
        continue
      }
      if c == quote {
        quote = 0
      }
      i = i + 1
      continue
    }
    if c == 0x27 || c == 0x22 {
      quote = c
    } else if c == 0x5b || c == 0x7b {
      depth = depth + 1
    } else if c == 0x5d || c == 0x7d {
      depth = depth - 1
      if depth == 0 {
        // The collection ends here: a `:` after it, and a space or the end of the
        // line after that, makes it a key (§7.4.2).
        let mut j = i + 1
        while j < n &&
              (self.src[j].to_int() == 0x20 || self.src[j].to_int() == 0x09) {
          j = j + 1
        }
        if j < n && self.src[j].to_int() == 0x3a {
          let next = if j + 1 < n { self.src[j + 1].to_int() } else { -1 }
          return self.separated(next)
        }
        return false
      }
    }
    i = i + 1
  }
  false
}

///|
/// Whether the cursor sits at the start of a line holding one `key: value` pair.
///
/// A lookahead, which does not move the cursor. The reader has to ask it when a
/// node turns out to carry properties that belong to its first key rather than to
/// itself: `&node` on one line and `&key k: v` on the next is a mapping whose key
/// is anchored, and nothing else.
