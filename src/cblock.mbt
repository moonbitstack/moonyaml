// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::dblock_seq(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Node raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  let items : Array[Node] = []
  for ;; {
    let before : Array[String] = []
    self.dpreamble(before)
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
    self.gap()
    if self.spent_line() {
      self.gap()
      self.note()
      let _ = self.brk()

      self.skip()
      if self.eof() || self.column() <= indent {
        items.push({ ..Node::of_kind(Null, ""), before, })
        continue
      }
      items.push(self.dnode(indent, depth + 1, before~))
    } else {
      items.push(self.dnode(indent, depth + 1, before~))
    }
  }
  Node::seq(items)
}

///|
/// A block mapping, with its comments and its explicit keys.
fn Reader::dblock_map(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Node raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  let pairs : Array[(Node, Node)] = []
  let merges : Array[(At, Node)] = []
  for ;; {
    let before : Array[String] = []
    self.dpreamble(before)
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
    if self.at_explicit_key() {
      self.bump()
      self.gap()
      let key = if self.spent_line() {
        // The key is on the lines under the `?`, and a sequence there may start
        // in the column of the `?` itself, which is what makes a sequence a key
        // without the indent a value would need (§8.2.2).
        self.gap()
        self.note()
        let _ = self.brk()
        self.skip()
        if self.eof() || self.at_marker() || self.at_end_marker() {
          Node::of_kind(Null, "")
        } else if self.column() == indent && self.at_item() {
          self.dblock_seq(indent, depth + 1)
        } else if self.column() > indent {
          self.dnode(indent, depth + 1, dedent=true)
        } else {
          Node::of_kind(Null, "")
        }
      } else {
        self.dnode(indent, depth + 1, before~)
      }
      self.skip()
      let value = if self.column() == indent && self.at_value_sep() {
        self.bump()
        self.gap()
        if self.spent_line() {
          self.dpair_value(indent, depth)
        } else {
          self.dnode(indent, depth + 1, dedent=true)
        }
      } else {
        Node::of_kind(Null, "")
      }
      pairs.push((key, value))
      continue
    }
    if self.at_item() {
      break
    }
    let kp = self.props(indent)
    self.gap()
    let key = match self.dkey(indent, depth, at, kp, before) {
      Some(key) => key
      // Nothing where a key should be: the mapping ended on a line of its own.
      None => break
    }
    self.bump()
    // A bare `<<` is the merge key in the versions that have one.
    if self.schema.merge &&
      !(key.style is Single || key.style is Double) &&
      key.text == "<<" {
      merges.push((at, self.dpair_value(indent, depth)))
      continue
    }
    let value = self.dpair_value(indent, depth)
    pairs.push((key, value))
  }
  if merges.length() > 0 {
    for pair in merged_pairs(merges) {
      pairs.push(pair)
    }
  }
  Node::map(pairs)
}

///|
/// The key of an implicit pair, with the properties written in front of it.
///
/// A key may be a scalar, an alias, or a flow collection — `[a, b]: c` is a
/// mapping whose key is a sequence (§7.3.3, §7.4.2) — and it is one line long
/// whichever it is. `None` means the line holds no pair at all, which is where a
/// block mapping ends.
fn Reader::dkey(
  self : Reader,
  indent : Int32,
  depth : Int32,
  at : At,
  kp : Props,
  before : Array[String],
) -> Node? raise Refused {
  if self.cur() == 0x2a {
    if kp.anchor is Some(_) || kp.tag is Some(_) {
      raise Unexpected(at, '*')
    }
    let name = self.dalias()
    self.gap()
    guard self.at_value_sep() else { raise Unexpected(at, self.printable()) }
    return Some({ ..Node::of_kind(Alias(name), ""), before, })
  }
  if self.cur() == 0x5b || self.cur() == 0x7b {
    if !self.schema.flow {
      raise Disallowed(self.at(), "flow style")
    }
    let node = if self.cur() == 0x5b {
      self.dflow_seq(indent, depth + 1)
    } else {
      self.dflow_map(indent, depth + 1)
    }
    self.gap()
    guard self.at_value_sep() else { raise Unexpected(at, self.printable()) }
    return Some({ ..node, tag: kp.tag, anchor: kp.anchor, before, })
  }
  let style = match self.cur() {
    0x27 => ScalarStyle::Single
    0x22 => ScalarStyle::Double
    _ => Plain
  }
  let (text, quoted) = self.scalar_text(Mode::Key, indent)
  if self.line != at.line {
    raise Unexpected(self.at(), '\n')
  }
  self.gap()
  if !self.at_value_sep() {
    if text.length() == 0 && !quoted && kp.tag is None && kp.anchor is None {
      return None
    }
    raise Unexpected(at, self.printable())
  }
  let kind = self.dkind(text, quoted, kp.tag, at)
  Some({
    kind,
    text,
    style,
    flow: false,
    anchor: kp.anchor,
    tag: kp.tag,
    before,
    after: None,
    explicit: false,
    closed: false,
  })
}

///|
/// The pairs a merge key brought in, at the place the key was.
fn merged_pairs(merges : Array[(At, Node)]) -> Array[(Node, Node)] {
  let out : Array[(Node, Node)] = []
  for (_, source) in merges {
    match source.kind {
      Mapping(pairs) =>
        for pair in pairs {
          out.push(pair)
        }
      Sequence(items) =>
        for item in items {
          match item.kind {
            Mapping(pairs) =>
              for pair in pairs {
                out.push(pair)
              }
            _ => ()
          }
        }
      _ => ()
    }
  }
  out
}

///|
/// The value of a pair whose `:` is behind the cursor.
fn Reader::dpair_value(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Node raise Refused {
  self.gap()
  if self.spent_line() {
    self.gap()
    self.note()
    let _ = self.brk()

    let before = self.dcomments()
    if self.eof() || self.at_marker() || self.at_end_marker() {
      Node::of_kind(Null, "")
    } else if self.column() > indent {
      self.dnode(indent, depth + 1, dedent=true, before~)
    } else if self.column() == indent && self.at_item() {
      { ..self.dblock_seq(indent, depth + 1), before, }
    } else {
      Node::of_kind(Null, "")
    }
  } else {
    self.dnode(indent, depth + 1, inline=true, dedent=true)
  }
}

///|
/// A flow sequence, whose entries may each be a single pair of its own.
