// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::dnote(self : Reader) -> String {
  if !self.at_note() {
    return ""
  }
  self.bump()
  let start = self.pos
  while !self.eof() && self.cur() != 0x0a && self.cur() != 0x0d {
    self.bump()
  }
  trim_unit(self.src[start:self.pos].to_owned())
}

///|
/// Skip the blank lines the cursor sits on, and only those: a comment is content
/// here.
///
/// The cursor ends on the first character that is not a blank — not at the start
/// of its line — because that is where the caller has to look to know how far the
/// line is indented (§8.2.1), and the indentation of the line before it says
/// nothing about it.
fn Reader::dblank(self : Reader) -> Unit {
  for ;; {
    self.gap()
    if !self.brk() {
      break
    }
  }
}

///|
/// The comments above the next node, with the blank lines between them stepped
/// over in either order.
///
/// `dcomments` stops at a blank line, which is what the caller after a value
/// needs; above a node a blank line detaches nothing, so a `# note`, a blank line
/// and then a sequence entry are still a comment on that entry.
fn Reader::dpreamble(self : Reader, before : Array[String]) -> Unit {
  for ;; {
    let at = self.pos
    for note in self.dcomments() {
      before.push(note)
    }
    self.dblank()
    if self.pos == at {
      break
    }
  }
}

///|
/// The comment lines between here and the next node, in order.
///
/// A blank line between a comment and the node under it does not detach the
/// comment: it is still the comment above that node, which is where a writer would
/// put it back.
fn Reader::dcomments(self : Reader) -> Array[String] {
  let out : Array[String] = []
  for ;; {
    self.gap()
    if self.at_note() {
      out.push(self.dnote())
      let _ = self.brk()
      self.dblank()
      continue
    }
    break
  }
  out
}

///|
/// The kind a scalar has, given how it was written and what tag, if any, was put
/// in front of it.
fn Reader::dkind(
  self : Reader,
  text : String,
  quoted : Bool,
  tag : String?,
  at : At,
) -> Kind raise Refused {
  match self.resolve(text, quoted, tag, at) {
    Null => Null
    True => Bool(true)
    False => Bool(false)
    Number(n, ..) => Number(n)
    String(s) => Str(s)
    _ => Str(text)
  }
}

///|
/// An alias `*name`, kept as the reference it is.
fn Reader::dalias(self : Reader) -> String raise Refused {
  let at = self.at()
  if !self.schema.anchors {
    raise Disallowed(at, "an alias")
  }
  self.bump()
  let name = self.until_anchor()
  if name.length() == 0 {
    raise BadAnchor(at, "")
  }
  name
}

///|
/// A node, with the properties and comments written around it.
fn Reader::dnode(
  self : Reader,
  indent : Int32,
  depth : Int32,
  inline~ : Bool = false,
  dedent~ : Bool = false,
  before~ : Array[String] = [],
) -> Node raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  self.spend(self.at())
  let before = before + self.dcomments()
  self.gap()
  let start = (self.pos, self.line, self.bol)
  let opened = self.column()
  if self.cur() == 0x2a {
    // An alias may be the key of a pair — `*a : 1` — in which case the mapping
    // starts where the alias does (§7.1).
    if self.alias_line() {
      return { ..self.dblock_map(self.column(), depth), before, }
    }
    let name = self.dalias()
    self.gap()
    let after = if self.at_note() {
      let note = self.dnote()
      let _ = self.brk()
      Some(note)
    } else {
      None
    }
    return {
      kind: Alias(name),
      text: "",
      style: Plain,
      flow: false,
      anchor: None,
      tag: None,
      before,
      after,
      explicit: false,
      closed: false,
    }
  }
  let props = self.props(indent, dedent~)
  let moved = self.line != start.1
  let col = if moved { self.column() } else { opened }
  // A property on the line above the first key describes the mapping, and the
  // properties written on the key's own line describe the key: going back to the
  // start of that line is what lets the mapping read them there (§8.2.1).
  if props.key_line {
    let col = self.column()
    self.pos = self.bol
    let node = { ..self.dblock_map(col, depth), tag: props.tag, }
    return match props.anchor {
      Some(name) => { ..node.anchored(name), before, }
      None => { ..node, before, }
    }
  }
  // A tag or an anchor written in front of a key describes the key, not the
  // mapping it starts (§8.2.1): `!!str a: b` is a mapping whose key is a string,
  // while a property on a line of its own, above the first key, describes the
  // mapping. Going back to where the properties began is what lets the mapping
  // read them for its first key, and is why nothing is attached here.
  if !moved &&
    (props.anchor is Some(_) || props.tag is Some(_)) &&
    self.cur() != 0x5b &&
    self.cur() != 0x7b &&
    self.key_line() {
    self.pos = start.0
    self.line = start.1
    self.bol = start.2
    return { ..self.dblock_map(opened, depth), before, }
  }
  let node = self.dbody(
    indent,
    depth,
    props.tag,
    col,
    start,
    inline && !moved,
    moved,
    before,
  )
  match props.anchor {
    Some(name) => node.anchored(name)
    None => node
  }
}

///|
/// The content of a node, once its properties are off.
fn Reader::dbody(
  self : Reader,
  indent : Int32,
  depth : Int32,
  tag : String?,
  col : Int32,
  start : (Int32, Int32, Int32),
  inline : Bool,
  moved : Bool,
  before : Array[String],
) -> Node raise Refused {
  let at = self.at()
  let plain_of = fn(kind, text, style) -> Node {
    {
      kind,
      text,
      style,
      flow: false,
      anchor: None,
      tag,
      before,
      after: None,
      explicit: false,
      closed: false,
    }
  }
  match self.cur() {
    0x5b | 0x7b => {
      if !self.schema.flow {
        raise Disallowed(at, "flow style")
      }
      // A flow collection may be the key of a block mapping — `[a, b]: c` — and
      // then the mapping is the node, with the collection as its first key.
      if self.flow_key() {
        let node = self.dblock_map(col, depth)
        return { ..node, before, tag, }
      }
      let node = if self.cur() == 0x5b {
        self.dflow_seq(indent, depth)
      } else {
        self.dflow_map(indent, depth)
      }
      { ..node, before, tag, }
    }
    0x7c | 0x3e => {
      let folded = self.cur() == 0x3e
      let (text, chomp) = self.block_parts(indent, folded)
      let kind = self.dkind(text, true, tag, at)
      let style = if folded { Folded(chomp) } else { Literal(chomp) }
      plain_of(kind, text, style)
    }
    0x26 | 0x21 =>
      // A property that belongs to this node's content: a mapping whose first key
      // carries an anchor or a tag of its own.
      if self.key_line() {
        let node = self.dblock_map(col, depth)
        { ..node, before, tag, }
      } else {
        raise Unexpected(at, self.printable())
      }
    _ =>
      if self.at_item() {
        if inline {
          raise Unexpected(at, '-')
        }
        let node = self.dblock_seq(col, depth)
        { ..node, before, tag, }
      } else if self.at_explicit_key() {
        if inline {
          raise Unexpected(at, '?')
        }
        let node = self.dblock_map(col, depth)
        { ..node, before, tag, }
      } else {
        let own = (self.pos, self.line, self.bol)
        let own_col = self.column()
        let style = match self.cur() {
          0x27 => ScalarStyle::Single
          0x22 => ScalarStyle::Double
          _ => Plain
        }
        let (text, quoted) = self.scalar_text(Mode::Block, indent)
        let tail = (self.pos, self.line, self.bol)
        self.gap()
        if self.at_value_sep() {
          if inline {
            raise Unexpected(self.at(), ':')
          }
          let back = if moved { own } else { start }
          self.pos = back.0
          self.line = back.1
          self.bol = back.2
          let node = self.dblock_map(if moved { own_col } else { col }, depth)
          // Going back over the properties is how the first key gets them: they
          // were written in front of the key, not in front of the mapping.
          { ..node, before, tag: if moved { tag } else { None }, }
        } else {
          self.pos = tail.0
          self.line = tail.1
          self.bol = tail.2
          let after = self.dcomments()
          let kind = self.dkind(text, quoted, tag, at)
          {
            ..plain_of(kind, text, style),
            after: if after.length() > 0 {
              Some(after[0])
            } else {
              None
            },
          }
        }
      }
  }
}

///|
/// A block sequence, with its comments.
