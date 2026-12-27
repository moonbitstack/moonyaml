// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::dflow_seq(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Node raise Refused {
  let at = self.at()
  self.bump()
  let items : Array[Node] = []
  for ;; {
    self.flow_gap(indent, 0x5d)
    if self.eof() {
      raise Truncated(at)
    }
    self.no_marker(at)
    if self.cur() == 0x5d {
      self.bump()
      break
    }
    if self.cur() == 0x2c {
      raise Unexpected(self.at(), ',')
    }
    if self.at_explicit_key() {
      // `[? key : value]` is a single pair written out, which is a one-pair
      // mapping like any other (§7.4.4).
      self.bump()
      self.flow_gap(indent, 0x5d)
      let key = if self.cur() is (0x3a | 0x2c | 0x5d) {
        Node::of_kind(Null, "")
      } else {
        self.dflow_node(indent, depth + 1)
      }
      self.flow_gap(indent, 0x5d)
      let value = if self.cur() == 0x3a {
        self.bump()
        self.flow_gap(indent, 0x5d)
        if self.cur() is (0x2c | 0x5d) {
          Node::of_kind(Null, "")
        } else {
          self.dflow_node(indent, depth + 1)
        }
      } else {
        Node::of_kind(Null, "")
      }
      items.push({ ..Node::map([(key, value)]), flow: true, })
      self.flow_gap(indent, 0x5d)
    } else if self.at_empty_key() {
      // `[: value]` is a single pair whose key was not written (§7.4.1).
      self.bump()
      self.flow_gap(indent, 0x5d)
      let value = if self.cur() is (0x2c | 0x5d) {
        Node::of_kind(Null, "")
      } else {
        self.dflow_node(indent, depth + 1)
      }
      items.push({
        ..Node::map([(Node::of_kind(Null, ""), value)]),
        flow: true,
      })
      self.flow_gap(indent, 0x5d)
    } else {
      let kline = self.line
      let mut entry = self.dflow_node(indent, depth + 1)
      self.flow_gap(indent, 0x5d)
      // `[a: b]` is a one-pair mapping, which is where a block mapping would have
      // been if the sequence were not flow, and its key is one line long (§7.4.1).
      if self.cur() == 0x3a && self.line == kline {
        self.bump()
        self.flow_gap(indent, 0x5d)
        let value = if self.cur() is (0x2c | 0x5d) {
          Node::of_kind(Null, "")
        } else {
          self.dflow_node(indent, depth + 1)
        }
        entry = { ..Node::map([(entry, value)]), flow: true, }
        self.flow_gap(indent, 0x5d)
      }
      items.push(entry)
    }
    if self.eof() {
      raise Truncated(at)
    }
    if self.cur() == 0x2c {
      self.bump()
    } else if self.cur() != 0x5d {
      raise Unexpected(self.at(), self.printable())
    }
  }
  { ..Node::seq(items), flow: true, }
}

///|
/// A flow mapping.
fn Reader::dflow_map(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Node raise Refused {
  let at = self.at()
  self.bump()
  let pairs : Array[(Node, Node)] = []
  for ;; {
    self.flow_gap(indent, 0x7d)
    if self.eof() {
      raise Truncated(at)
    }
    self.no_marker(at)
    if self.cur() == 0x7d {
      self.bump()
      break
    }
    if self.cur() == 0x2c {
      raise Unexpected(self.at(), ',')
    }
    // `? ` introduces an explicit key, and `: ` on its own a key that was not
    // written: both are pairs with an empty side (§7.4.2).
    if self.at_explicit_key() {
      self.bump()
      self.flow_gap(indent, 0x7d)
    }
    let key = if self.cur() is (0x2c | 0x7d) || self.at_empty_key() {
      Node::of_kind(Null, "")
    } else {
      self.dflow_node(indent, depth + 1)
    }
    self.flow_gap(indent, 0x7d)
    let value = if self.cur() == 0x3a {
      self.bump()
      self.flow_gap(indent, 0x7d)
      if self.cur() is (0x2c | 0x7d) {
        Node::of_kind(Null, "")
      } else {
        self.dflow_node(indent, depth + 1)
      }
    } else {
      // `{a, b}` is a set: keys with empty values (§7.4.2).
      Node::of_kind(Null, "")
    }
    pairs.push((key, value))
    self.flow_gap(indent, 0x7d)
    if self.eof() {
      raise Truncated(at)
    }
    if self.cur() == 0x2c {
      self.bump()
    } else if self.cur() != 0x7d {
      raise Unexpected(self.at(), self.printable())
    }
  }
  { ..Node::map(pairs), flow: true, }
}

///|
/// One node inside a flow collection.
fn Reader::dflow_node(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Node raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  self.spend(self.at())
  self.flow_gap(indent, 0x00)
  if self.cur() == 0x2a {
    let name = self.dalias()
    return Node::of_kind(Alias(name), "")
  }
  let props = self.props(-1)
  self.flow_gap(indent, 0x00)
  let at = self.at()
  let node = match self.cur() {
    0x5b =>
      if !self.schema.flow {
        raise Disallowed(at, "flow style")
      } else {
        // A tag describes the collection whether or not anything is in it, so it
        // belongs on the node the collection makes (§6.9.1).
        let node = self.dflow_seq(indent, depth)
        { ..node, tag: props.tag, }
      }
    0x7b =>
      if !self.schema.flow {
        raise Disallowed(at, "flow style")
      } else {
        let node = self.dflow_map(indent, depth)
        { ..node, tag: props.tag, }
      }
    _ => {
      // A property with no node behind it stands for the empty scalar:
      // `{foo: !!str,}` is a mapping whose value is the empty string (§7.4.2).
      let bare = (props.tag is Some(_) || props.anchor is Some(_)) &&
        self.cur() is (0x2c | 0x5b | 0x5d | 0x7b | 0x7d | 0x3a | -1)
      if bare {
        let kind = self.dkind("", false, props.tag, at)
        return match props.anchor {
          Some(name) =>
            { ..Node::of_kind(kind, "").anchored(name), tag: props.tag, }
          None => { ..Node::of_kind(kind, ""), tag: props.tag, }
        }
      }
      let style = match self.cur() {
        0x27 => ScalarStyle::Single
        0x22 => ScalarStyle::Double
        _ => Plain
      }
      let (text, quoted) = self.scalar_text(Mode::Flow, -1)
      let kind = self.dkind(text, quoted, props.tag, at)
      {
        kind,
        text,
        style,
        flow: false,
        anchor: None,
        tag: props.tag,
        before: [],
        after: None,
        explicit: false,
        closed: false,
      }
    }
  }
  match props.anchor {
    Some(name) => node.anchored(name)
    None => node
  }
}

///|
/// One document, as a tree.
pub fn parse(
  src : StringView,
  flavor~ : Flavor = strict,
  schema~ : Schema = core,
) -> Node raise Refused {
  let docs = parse_all(src, flavor~, schema~)
  if docs.length() == 0 {
    Node::of_kind(Null, "")
  } else {
    docs[0]
  }
}

///|
/// Every document in the stream, as trees.
///
/// A stream with nothing in it holds no document, which is what `loads_all` says
/// too; `parse` is where a single document is owed, and it gives the null one.
pub fn parse_all(
  src : StringView,
  flavor~ : Flavor = strict,
  schema~ : Schema = core,
) -> Array[Node] raise Refused {
  let reader = Reader::new(src, flavor, schema)
  let out : Array[Node] = []
  let mut last = -1
  for ;; {
    if reader.eof() {
      break
    }
    // Every turn of this loop has to consume something, or a document that reads
    // as nothing would spin here for ever.
    if reader.pos == last {
      raise Unexpected(reader.at(), reader.printable())
    }
    last = reader.pos
    // A document's directives and anchors are its own: `%TAG` and `%YAML` are
    // read again for the next one (§6.8.1), and an alias does not reach past a
    // `...`.
    reader.handles.clear()
    reader.anchors.clear()
    reader.versioned = false
    // The frame of a stream — directives, `---`, `...`, comments and blank lines —
    // is not its content: a tree keeps what a document says, and the writer puts
    // the frame back from it. They may come in any order (§9.1.1), so they are
    // read in one loop, and what a `---` opened is decided where it ends.
    let mut marked = false
    let before : Array[String] = []
    let mut open = true
    while open {
      if reader.cur() == 0x25 {
        reader.directive()
        continue
      }
      if reader.at_marker() {
        // A second `---` before any content closes an empty document.
        if marked {
          out.push({ ..Node::of_kind(Null, ""), before, explicit: true, })
        }
        let _ = reader.marker("---")
        marked = true
        reader.gap()
        if !(reader.eof() || reader.at_note() || reader.at_break()) {
          // A node on the marker's own line: `--- "foo"` is a document.
          open = false
        }
        continue
      }
      if reader.at_end_marker() {
        let _ = reader.marker("...")
        reader.gap()
        if reader.at_note() {
          let _ = reader.dnote()
        }
        let _ = reader.brk()
        // A `---` that closed before it held anything held an empty document.
        if marked {
          out.push({
            ..Node::of_kind(Null, ""),
            before,
            explicit: true,
            closed: true,
          })
          marked = false
        }
        continue
      }
      let notes = reader.dcomments()
      let at = reader.pos
      for note in notes {
        before.push(note)
      }
      reader.dblank()
      if reader.pos != at || notes.length() > 0 {
        continue
      }
      open = false
    }
    if reader.eof() {
      // A stream that ends on its frame holds whatever the frame opened: a `---`
      // holds an empty document, and comments on their own hold nothing at all —
      // a comment is not a document, and a tree that invented one for it would
      // disagree with the value the same stream denotes.
      if marked {
        out.push({ ..Node::of_kind(Null, ""), before, explicit: true, })
      }
      break
    }
    let root = reader.dnode(-1, 0, before~)
    reader.skip()
    let mut closed = false
    if reader.at_end_marker() {
      let _ = reader.marker("...")
      reader.gap()
      if reader.at_note() {
        let _ = reader.dnote()
      }
      let _ = reader.brk()
      closed = true
    }
    out.push({ ..root, explicit: marked, closed, })
  }
  out
}

// -- writing ------------------------------------------------------------------

///|
/// A single-quoted spelling of `text`.
