// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::key_line(self : Reader) -> Bool {
  let n = self.src.length()
  let mut i = self.pos
  // The properties a key may carry, if any.
  for ;; {
    while i < n &&
          (self.src[i].to_int() == 0x20 || self.src[i].to_int() == 0x09) {
      i = i + 1
    }
    if i < n && self.src[i].to_int() == 0x26 {
      i = i + 1
      while i < n && !self.ends_token(self.src[i].to_int()) {
        i = i + 1
      }
      continue
    }
    if i < n && self.src[i].to_int() == 0x21 {
      if i + 1 < n && self.src[i + 1].to_int() == 0x3c {
        i = i + 2
        while i < n &&
              self.src[i].to_int() != 0x3e &&
              !self.break_unit(self.src[i].to_int()) {
          i = i + 1
        }
        if i < n && self.src[i].to_int() == 0x3e {
          i = i + 1
        }
      } else {
        i = i + 1
        while i < n && !self.ends_token(self.src[i].to_int()) {
          i = i + 1
        }
      }
      continue
    }
    break
  }
  // A quoted key is one line long, and may be followed by blanks and a `:`.
  if i < n && (self.src[i].to_int() == 0x22 || self.src[i].to_int() == 0x27) {
    let quote = self.src[i].to_int()
    i = i + 1
    let mut closed = false
    while i < n && !closed {
      let c = self.src[i].to_int()
      if self.break_unit(c) {
        return false
      }
      i = i + 1
      if c == 0x5c && quote == 0x22 {
        i = i + 1
      } else if c == quote {
        if quote == 0x27 && i < n && self.src[i].to_int() == 0x27 {
          i = i + 1
        } else {
          closed = true
        }
      }
    }
    if !closed {
      return false
    }
    while i < n &&
          (self.src[i].to_int() == 0x20 || self.src[i].to_int() == 0x09) {
      i = i + 1
    }
    return i < n && self.src[i].to_int() == 0x3a
  }
  // A plain key ends at a `:` that a blank or the end of the line follows. A
  // colon anywhere else is part of the key, which is how `http://a: 1` reads.
  let mut any = false
  while i < n {
    let c = self.src[i].to_int()
    if self.break_unit(c) {
      return false
    }
    let next = if i + 1 < n { self.src[i + 1].to_int() } else { -1 }
    // A colon at the start of the line is a pair whose key was not written, which
    // is a key line like any other (§8.2.2).
    if c == 0x3a && self.separated(next) {
      return true
    }
    if c == 0x23 && any && self.src[i - 1].to_int() is (0x20 | 0x09) {
      return false
    }
    any = true
    i = i + 1
  }
  false
}

///|
/// Whether the cursor sits on the `: ` that separates a key from its value.
fn Reader::at_value_sep(self : Reader) -> Bool {
  self.cur() == 0x3a && self.separated(self.ahead(1))
}

///|
/// An alias `*name`, which is the node its anchor named (§7.1).
///
/// The expansion is counted against the flavor's budget, because an alias may name
/// a node that itself holds aliases and a dozen lines can otherwise expand to
/// billions of them.
fn Reader::block_seq(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Json raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  let out : Array[Json] = []
  for ;; {
    self.skip()
    if self.eof() || self.at_marker() || self.at_end_marker() {
      break
    }
    if self.column() != indent || !self.at_item() {
      if self.column() > indent && self.tabbed() {
        raise BadIndent(self.at())
      }
      break
    }
    if self.tabbed() {
      raise BadIndent(self.at())
    }
    self.bump()
    // The entry's value may sit on this line, compactly nested, or on the lines
    // under it. Either way it is bounded by this sequence's own indentation.
    self.gap()
    if self.spent_line() {
      self.gap()
      self.note()
      let _ = self.brk()

      self.skip()
      if self.eof() || self.column() <= indent {
        out.push(Json::null())
        continue
      }
      out.push(self.node(indent, depth + 1))
    } else {
      out.push(self.node(indent, depth + 1))
    }
  }
  Json::array(out)
}

///|
/// A block mapping whose keys sit in column `indent` (§8.2.2).
fn Reader::block_map(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Json raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  let out : Map[String, Json] = Map([])
  // What a `<<` key named, and where, held until the mapping is complete: an
  // explicit key is written after the merge that names it and still wins over
  // it, so the merge cannot be applied where it is read (YAML 1.1 §7.1).
  let merges : Array[(At, Json)] = []
  for ;; {
    self.skip()
    if self.eof() || self.at_marker() || self.at_end_marker() {
      break
    }
    if self.column() != indent {
      if self.column() > indent && self.tabbed() {
        raise BadIndent(self.at())
      }
      break
    }
    if self.tabbed() {
      raise BadIndent(self.at())
    }
    let at = self.at()
    let mut key = ""
    let mut value = Json::null()
    if self.at_explicit_key() {
      self.bump()
      self.gap()
      // An explicit key may be empty: `?` alone names the null key (§8.2.2).
      let k = if self.spent_line() {
        Json::null()
      } else {
        self.node(indent, depth + 1)
      }
      self.skip()
      // The `:` of an explicit pair may be on a line of its own, in column `indent`.
      if self.column() == indent && self.at_value_sep() {
        self.bump()
        self.gap()
        // After an explicit `:` a block collection may begin on the same line —
        // `: - one` — which an implicit pair may not do (§8.2.2).
        value = if self.spent_line() {
          self.pair_value(indent, depth)
        } else {
          self.node(indent, depth + 1, dedent=true)
        }
      }
      key = key_of(k, at)
    } else {
      if self.at_item() {
        break
      }
      // A key may carry a tag or an anchor of its own (§6.9).
      let kp = self.props(indent)
      self.gap()
      if self.cur() == 0x2a {
        // An alias may name a key — it names a node, and a node may be one — but
        // it is not itself a node, so it cannot carry properties.
        if kp.anchor is Some(_) || kp.tag is Some(_) {
          raise Unexpected(self.at(), '*')
        }
        let k = self.refer()
        self.gap()
        guard self.at_value_sep() else {
          raise Unexpected(at, self.printable())
        }
        self.bump()
        key = key_of(k, at)
        value = self.pair_value(indent, depth)
      } else if self.cur() == 0x5b || self.cur() == 0x7b {
        // A key may be a flow collection, which is a sequence or a mapping rather
        // than a scalar that happens to start with a bracket (§7.4.2).
        if !self.schema.flow {
          raise Disallowed(self.at(), "flow style")
        }
        let k = if self.cur() == 0x5b {
          self.flow_seq(indent, depth + 1)
        } else {
          self.flow_map(indent, depth + 1)
        }
        self.gap()
        guard self.at_value_sep() else {
          raise Unexpected(at, self.printable())
        }
        self.bump()
        key = key_of(k, at)
        value = self.pair_value(indent, depth)
      } else {
        let kline = self.line
        let (text, quoted) = self.scalar_text(Mode::Key, indent)
        if self.line != kline {
          // A key is one line; a quoted one that ran on is a fault (§7.4.2).
          raise Unexpected(self.at(), '\n')
        }
        // A quoted key keeps the space between it and its `:`, which a plain one
        // has already eaten as part of the token (§7.4.2).
        self.gap()
        guard self.at_value_sep() else {
          if text.length() == 0 &&
            !quoted &&
            kp.tag is None &&
            kp.anchor is None {
            break
          }
          raise Unexpected(at, self.printable())
        }
        self.bump()
        let k = self.resolve(text, quoted, kp.tag, at)
        match kp.anchor {
          Some(name) => self.anchors[name] = k
          None => ()
        }
        key = key_of(k, at)
        // A bare `<<` is the merge key in the versions that have one; in the
        // ones that do not, it is the string it looks like.
        if self.schema.merge && !quoted && text == "<<" {
          merges.push((at, self.pair_value(indent, depth)))
          continue
        }
        value = self.pair_value(indent, depth)
      }
    }
    match (out.get(key), self.flavor.duplicates) {
      (Some(_), First) => ()
      (Some(_), Reject) => raise Repeated(at, key)
      _ => out[key] = value
    }
  }
  Json::object(merged(out, merges))
}

///|
/// The value of a pair whose `:` is behind the cursor: on this line after the
/// gap, or on the lines under it, or nothing at all.
fn Reader::pair_value(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Json raise Refused {
  self.gap()
  if self.spent_line() {
    self.gap()
    self.note()
    let _ = self.brk()

    self.skip()
    if self.eof() || self.at_marker() || self.at_end_marker() {
      Json::null()
    } else if self.column() > indent {
      self.node(indent, depth + 1, dedent=true)
    } else if self.column() == indent && self.at_item() {
      // A block sequence may sit in its parent key's own column (§8.2.1), which
      // is how most configuration files in the wild are written.
      self.block_seq(indent, depth + 1)
    } else {
      Json::null()
    }
  } else {
    self.node(indent, depth + 1, inline=true, dedent=true)
  }
}

///|
/// The mapping, with its merge sources folded in.
///
/// Order is part of a document: the merged keys take the place the merge key had,
/// and an explicit key that repeats one overrides the value without moving it. That
/// is the order the document was written in, so a document read and written back
/// keeps the shape its author gave it.
