// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::flow_seq(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Json raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  let at = self.at()
  self.bump()
  let out : Array[Json] = []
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
      // An entry is never empty: `[, a]` and `[a, , b]` are both faults (§7.4.1).
      raise Unexpected(self.at(), ',')
    }
    if self.at_explicit_key() {
      // `? key : value` names its key explicitly, which is how a single pair may
      // have a key that runs over a line (§7.4.4).
      let kat = self.at()
      self.bump()
      self.flow_gap(indent, 0x5d)
      let key = if self.cur() is (0x3a | 0x2c | 0x5d) {
        Json::null()
      } else {
        self.flow_node(indent, depth + 1)
      }
      self.flow_gap(indent, 0x5d)
      let value = if self.cur() == 0x3a {
        self.bump()
        self.flow_gap(indent, 0x5d)
        if self.cur() is (0x2c | 0x5d) {
          Json::null()
        } else {
          self.flow_node(indent, depth + 1)
        }
      } else {
        Json::null()
      }
      let pair : Map[String, Json] = Map([(key_of(key, kat), value)])
      out.push(Json::object(pair))
      self.flow_gap(indent, 0x5d)
    } else {
      let kline = self.line
      let mut entry = self.flow_node(indent, depth + 1)
      self.flow_gap(indent, 0x5d)
      if self.cur() == 0x3a {
        if self.line != kline {
          // An implicit key is one line long: a `:` on the line under one is a
          // fault, not a mapping the reader should guess at (§7.4.1).
          raise Unexpected(self.at(), ':')
        }
        // `[a: b]` is a one-pair mapping, which is where a block mapping would
        // have been if the sequence were not flow (§7.4.1).
        let kat = self.at()
        self.bump()
        self.flow_gap(indent, 0x5d)
        let value = if self.cur() == 0x2c || self.cur() == 0x5d {
          Json::null()
        } else {
          self.flow_node(indent, depth + 1)
        }
        let pair : Map[String, Json] = Map([(key_of(entry, kat), value)])
        entry = Json::object(pair)
        self.flow_gap(indent, 0x5d)
      }
      out.push(entry)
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
  Json::array(out)
}

///|
/// A document marker where a flow collection is still open is a fault: `---` and
/// `...` only mean anything at the start of a line, in block context (§9.1.1).
fn Reader::no_marker(self : Reader, at : At) -> Unit raise Refused {
  if self.at_marker() || self.at_end_marker() {
    raise Unexpected(at, '-')
  }
}

///|
/// A flow mapping `{a: 1, b: 2}` (§7.4.2), which may span lines.
fn Reader::flow_map(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Json raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  let at = self.at()
  self.bump()
  let out : Map[String, Json] = Map([])
  let merges : Array[(At, Json)] = []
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
    // A bare `<<` is the merge key in the versions that have one; a quoted one
    // is the string it spells.
    if self.schema.merge && self.cur() == 0x3c && self.ahead(1) == 0x3c {
      let mat = self.at()
      self.bump()
      self.bump()
      self.flow_gap(indent, 0x7d)
      if self.cur() != 0x3a {
        raise Unexpected(self.at(), self.printable())
      }
      self.bump()
      self.flow_gap(indent, 0x7d)
      let value = if self.cur() == 0x2c || self.cur() == 0x7d {
        Json::null()
      } else {
        self.flow_node(indent, depth + 1)
      }
      merges.push((mat, value))
    } else {
      let kat = self.at()
      if self.at_explicit_key() {
        self.bump()
        self.gap()
      }
      let key = key_of(self.flow_node(indent, depth + 1), kat)
      self.flow_gap(indent, 0x7d)
      let value = if self.cur() == 0x3a {
        self.bump()
        self.flow_gap(indent, 0x7d)
        if self.cur() == 0x2c || self.cur() == 0x7d {
          Json::null()
        } else {
          self.flow_node(indent, depth + 1)
        }
      } else {
        // `{a, b}` is a set: keys with null values (§7.4.2).
        Json::null()
      }
      match (out.get(key), self.flavor.duplicates) {
        (Some(_), First) => ()
        (Some(_), Reject) => raise Repeated(kat, key)
        _ => out[key] = value
      }
    }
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
  Json::object(merged(out, merges))
}

///|
/// Skip to the next token inside a flow collection, where a line break may not
/// take the content back under the block that holds the collection (§7.4.1).
///
/// The closing bracket is exempt: it may sit in the column of the key that opened
/// the collection, which is how most files in the wild are written.
fn Reader::flow_gap(
  self : Reader,
  indent : Int32,
  close : Int32,
) -> Unit raise Refused {
  let line = self.line
  self.skip()
  if self.line != line &&
    !self.eof() &&
    self.indent() <= indent &&
    self.cur() != close {
    // A tab is separation, not indentation (§5.5): a continuation line written
    // with tabs alone has not been indented past the block that holds the
    // collection, however far across the page it ends up.
    raise BadIndent(self.at())
  }
}

///|
/// One node inside a flow collection, where indentation carries no meaning and the
/// terminators are the flow indicators.
fn Reader::flow_node(
  self : Reader,
  indent : Int32,
  depth : Int32,
) -> Json raise Refused {
  if depth > self.flavor.depth {
    raise TooDeep(self.at())
  }
  self.spend(self.at())
  self.skip()
  if self.cur() == 0x2a {
    return self.refer()
  }
  let props = self.props(-1)
  self.skip()
  let at = self.at()
  let value = match self.cur() {
    0x5b =>
      if !self.schema.flow {
        raise Disallowed(self.at(), "flow style")
      } else {
        self.flow_seq(indent, depth)
      }
    0x7b =>
      if !self.schema.flow {
        raise Disallowed(self.at(), "flow style")
      } else {
        self.flow_map(indent, depth)
      }
    _ => {
      // A property with no node behind it stands for the empty scalar: `{foo: !!str,}`
      // is a mapping whose first value is the empty string (§7.4.2).
      let empty = (props.tag is Some(_) || props.anchor is Some(_)) &&
        self.cur() is (0x2c | 0x5b | 0x5d | 0x7b | 0x7d | 0x3a | -1)
      if empty {
        self.resolve("", false, props.tag, at)
      } else {
        let (text, quoted) = self.scalar_text(Mode::Flow, -1)
        self.resolve(text, quoted, props.tag, at)
      }
    }
  }
  match props.anchor {
    Some(name) => self.anchors[name] = value
    None => ()
  }
  value
}

// -- scalars ------------------------------------------------------------------

///|
/// Where a scalar is being read, which decides what ends it.
///
/// A `,` ends a scalar inside a flow collection and is an ordinary character in a
/// block one; a bare `[` likewise. A mapping key is one line and ends at its `: `,
/// which is neither of the other two.
priv enum Mode {
  Block
  Flow
  Key
}

///|
/// The text of a scalar at the cursor and whether it was quoted, which is what
/// decides between the string `"1"` and the number `1`.
