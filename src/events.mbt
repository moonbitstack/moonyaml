// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Serialize a CST `Node` into its line-delimited YAML test-suite event stream.
pub fn Node::events(self : Node) -> String {
  let out = StringBuilder()
  write_event(out, 0, events_open(self))
  events_into(out, self, 1)
  write_event(out, 0, events_close(self))
  out.to_string()
}

///|
/// Every document's events, between the `+STR` and `-STR` that open and close a
/// stream — one line per event, which is what makes two streams comparable line
/// by line.
pub fn events_all(nodes : Array[Node]) -> String {
  let out = StringBuilder()
  write_event(out, 0, "+STR")
  for node in nodes {
    write_event(out, 1, events_open(node))
    events_into(out, node, 2)
    write_event(out, 1, events_close(node))
  }
  write_event(out, 0, "-STR")
  out.to_string()
}

///|
/// The event that opens a document, with the `---` the document was written under.
fn events_open(node : Node) -> String {
  if node.explicit {
    "+DOC ---"
  } else {
    "+DOC"
  }
}

///|
/// The event that closes a document, with the `...` that closed it.
fn events_close(node : Node) -> String {
  if node.closed {
    "-DOC ..."
  } else {
    "-DOC"
  }
}

///|
/// One event, indented `depth` spaces.
fn write_event(out : StringBuilder, depth : Int32, text : String) -> Unit {
  for i = 0; i < depth; i = i + 1 {
    out.write_char(' ')
  }
  out.write_string(text)
  out.write_char('\n')
}

///|
/// The events of one node and everything under it.
fn events_into(out : StringBuilder, node : Node, depth : Int32) -> Unit {
  let props = events_props(node)
  match node.kind {
    Sequence(items) => {
      write_event(out, depth, "+SEQ" + events_flow(node) + props)
      for item in items {
        events_into(out, item, depth + 1)
      }
      write_event(out, depth, "-SEQ")
    }
    Mapping(pairs) => {
      write_event(out, depth, "+MAP" + events_flow(node) + props)
      for pair in pairs {
        events_into(out, pair.0, depth + 1)
        events_into(out, pair.1, depth + 1)
      }
      write_event(out, depth, "-MAP")
    }
    Alias(name) => write_event(out, depth, "=ALI *" + name)
    _ =>
      write_event(
        out,
        depth,
        "=VAL" +
        props +
        " " +
        event_style(node.style).to_string() +
        event_text(node.text),
      )
  }
}

///|
/// ` []` or ` {}` for a collection written in flow style, and nothing otherwise.
fn events_flow(node : Node) -> String {
  if !node.flow {
    return ""
  }
  match node.kind {
    Sequence(_) => " []"
    Mapping(_) => " {}"
    _ => ""
  }
}

///|
/// ` &anchor <tag>`, in that order — the notation's own, and the order a reader
/// accepts them in either way (§6.9).
fn events_props(node : Node) -> String {
  let out = StringBuilder()
  match node.anchor {
    Some(name) => out.write_string(" &" + name)
    None => ()
  }
  match node.tag {
    Some(tag) => out.write_string(" <" + tag + ">")
    None => ()
  }
  out.to_string()
}

///|
/// The character the notation puts in front of a scalar to say how it was written.
fn event_style(style : ScalarStyle) -> Char {
  match style {
    Plain => ':'
    Single => '\''
    Double => '"'
    Literal(_) => '|'
    Folded(_) => '>'
  }
}

///|
/// A scalar's text, with the characters an event cannot hold on one line escaped.
fn event_text(text : String) -> String {
  let out = StringBuilder()
  for i = 0; i < text.length(); i = i + 1 {
    let c = text[i].to_int()
    if c == 0x5c {
      out.write_string("\\\\")
    } else if c == 0x00 {
      out.write_string("\\0")
    } else if c == 0x07 {
      out.write_string("\\a")
    } else if c == 0x08 {
      out.write_string("\\b")
    } else if c == 0x09 {
      out.write_string("\\t")
    } else if c == 0x0a {
      out.write_string("\\n")
    } else if c == 0x0b {
      out.write_string("\\v")
    } else if c == 0x0c {
      out.write_string("\\f")
    } else if c == 0x0d {
      out.write_string("\\r")
    } else if c == 0x1b {
      out.write_string("\\e")
    } else if c < 0x20 {
      out.write_string("\\x")
      out.write_string(hex_of(c))
    } else {
      out.write_char(text[i].unsafe_to_char())
    }
  }
  out.to_string()
}

// -- the value a tree stands for -------------------------------------------------

///|
/// A key as the string a `Json` object keys it by.
///
/// `Json` has only string keys, so a mapping written with a collection as its key
/// keeps that key as the JSON text of the collection: not the same document, but
/// not a silent collision either.
