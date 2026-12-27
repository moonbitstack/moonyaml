// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv enum Frame {
  Enter(@moonyaml.Node)
  CloseSeq
  CloseMap
  CloseDoc(Bool)
}

///|
/// Constant-memory lazy pull cursor over a YAML stream.
///
/// Each document slice between top-level `---` / `...` boundaries is parsed
/// on demand and walked with an explicit stack, so streaming thousands of
/// concatenated documents keeps peak memory proportional to one document.
struct EventReader {
  src : StringView
  flavor : @moonyaml.Flavor
  schema : @moonyaml.Schema
  mut pos : Int32
  mut line : Int32
  mut started : Bool
  mut ended : Bool
  stack : Array[Frame]
}

///|
/// Create a pull reader over `src`.
pub fn EventReader::new(
  src : StringView,
  flavor~ : @moonyaml.Flavor = @moonyaml.strict,
  schema~ : @moonyaml.Schema = @moonyaml.core,
) -> EventReader {
  {
    src,
    flavor,
    schema,
    pos: 0,
    line: 1,
    started: false,
    ended: false,
    stack: [],
  }
}

///|
/// Pull the next [`Event`], or `None` after [`Event::StreamEnd`].
pub fn EventReader::next(self : EventReader) -> Event? raise @moonyaml.Refused {
  if !self.started {
    self.started = true
    return Some(StreamStart({ at: 0, line: 1, column: 1, }))
  }
  while self.stack.length() == 0 {
    if self.ended {
      return None
    }
    match self.next_doc_chunk() {
      None => {
        self.ended = true
        return Some(StreamEnd({ at: self.pos, line: self.line, column: 1, }))
      }
      Some((chunk, start_at)) => {
        let trimmed = trim_blank_lines(chunk)
        if trimmed.length() == 0 {
          continue
        }
        let doc = @moonyaml.parse(chunk, flavor=self.flavor, schema=self.schema)
        self.stack.push(CloseDoc(doc.closed))
        self.stack.push(Enter(doc))
        return Some(DocStart(at=start_at, explicit=doc.explicit))
      }
    }
  }
  let frame = self.stack.pop().unwrap()
  let at : @moonyaml.At = { at: self.pos, line: self.line, column: 1, }
  match frame {
    CloseDoc(explicit) => Some(DocEnd(at~, explicit~))
    CloseSeq => Some(SeqEnd(at))
    CloseMap => Some(MapEnd(at))
    Enter(node) =>
      match node.kind {
        Alias(name) => Some(Alias(at~, name~))
        Sequence(items) => {
          self.stack.push(CloseSeq)
          for i = items.length() - 1; i >= 0; i = i - 1 {
            self.stack.push(Enter(items[i]))
          }
          Some(SeqStart(at~, flow=node.flow, anchor=node.anchor, tag=node.tag))
        }
        Mapping(pairs) => {
          self.stack.push(CloseMap)
          for i = pairs.length() - 1; i >= 0; i = i - 1 {
            self.stack.push(Enter(pairs[i].1))
            self.stack.push(Enter(pairs[i].0))
          }
          Some(MapStart(at~, flow=node.flow, anchor=node.anchor, tag=node.tag))
        }
        _ =>
          Some(
            Scalar(
              at~,
              value=node.text,
              style=node.style,
              anchor=node.anchor,
              tag=node.tag,
            ),
          )
      }
  }
}

///|
/// Drain all remaining events into an array.
pub fn EventReader::collect(
  self : EventReader,
) -> Array[Event] raise @moonyaml.Refused {
  let out : Array[Event] = []
  while true {
    match self.next() {
      Some(ev) => out.push(ev)
      None => break
    }
  }
  out
}

///|
/// Slice the next document chunk separated by column-0 `---` or `...` markers.
fn EventReader::next_doc_chunk(
  self : EventReader,
) -> (StringView, @moonyaml.At)? {
  let len = self.src.length()
  while self.pos < len && is_empty_line(self.src, self.pos) {
    self.advance_line()
  }
  if self.pos >= len {
    return None
  }
  let start_pos = self.pos
  let start_at : @moonyaml.At = { at: start_pos, line: self.line, column: 1, }
  let mut saw_content = false
  if is_marker_line(self.src, self.pos, 0x2d) {
    self.advance_line()
  }
  while self.pos < len {
    if is_marker_line(self.src, self.pos, 0x2e) {
      let end_pos = self.next_line_pos(self.pos)
      self.pos = end_pos
      self.line = self.line + 1
      return Some((self.src[start_pos:end_pos], start_at))
    }
    if saw_content && is_marker_line(self.src, self.pos, 0x2d) {
      return Some((self.src[start_pos:self.pos], start_at))
    }
    if !is_empty_line(self.src, self.pos) {
      saw_content = true
    }
    self.advance_line()
  }
  Some((self.src[start_pos:self.pos], start_at))
}

///|
fn EventReader::advance_line(self : EventReader) -> Unit {
  self.pos = self.next_line_pos(self.pos)
  self.line = self.line + 1
}

///|
fn EventReader::next_line_pos(self : EventReader, from : Int32) -> Int32 {
  let len = self.src.length()
  let mut i = from
  while i < len {
    let c = self.src[i].to_int()
    if c == 0x0a {
      return i + 1
    }
    if c == 0x0d {
      return if i + 1 < len && self.src[i + 1].to_int() == 0x0a {
        i + 2
      } else {
        i + 1
      }
    }
    i = i + 1
  }
  len
}

///|
fn is_marker_line(src : StringView, pos : Int32, ch : Int32) -> Bool {
  let len = src.length()
  if pos + 3 > len {
    return false
  }
  if src[pos].to_int() != ch ||
    src[pos + 1].to_int() != ch ||
    src[pos + 2].to_int() != ch {
    return false
  }
  if pos + 3 == len {
    return true
  }
  let after = src[pos + 3].to_int()
  after == 0x20 || after == 0x09 || after == 0x0a || after == 0x0d
}

///|
fn is_empty_line(src : StringView, pos : Int32) -> Bool {
  let len = src.length()
  let mut i = pos
  while i < len {
    let c = src[i].to_int()
    if c == 0x20 || c == 0x09 {
      i = i + 1
    } else if c == 0x0a || c == 0x0d {
      return true
    } else {
      return false
    }
  }
  true
}

///|
fn trim_blank_lines(s : StringView) -> StringView {
  let mut a = 0
  let mut b = s.length()
  while a < b &&
        (
          s[a].to_int() == 0x20 ||
          s[a].to_int() == 0x09 ||
          s[a].to_int() == 0x0a ||
          s[a].to_int() == 0x0d
        ) {
    a = a + 1
  }
  while b > a &&
        (
          s[b - 1].to_int() == 0x20 ||
          s[b - 1].to_int() == 0x09 ||
          s[b - 1].to_int() == 0x0a ||
          s[b - 1].to_int() == 0x0d
        ) {
    b = b - 1
  }
  s[a:b]
}
