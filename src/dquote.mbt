// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn dquote_single(text : String) -> String {
  let out = StringBuilder()
  out.write_char('\'')
  for i = 0; i < text.length(); i = i + 1 {
    if text[i].to_int() == 0x27 {
      out.write_char('\'')
    }
    out.write_char(text[i].unsafe_to_char())
  }
  out.write_char('\'')
  out.to_string()
}

///|
/// A double-quoted spelling of `text`, with the escapes a document needs.
fn dquote_double(text : String) -> String {
  let out = StringBuilder()
  out.write_char('"')
  for i = 0; i < text.length(); i = i + 1 {
    let c = text[i].to_int()
    if c == 0x22 {
      out.write_string("\\\"")
    } else if c == 0x5c {
      out.write_string("\\\\")
    } else if c == 0x0a {
      out.write_string("\\n")
    } else if c == 0x09 {
      out.write_string("\\t")
    } else if c == 0x0d {
      out.write_string("\\r")
    } else if c < 0x20 {
      out.write_string("\\x")
      out.write_string(hex_of(c))
    } else {
      out.write_char(text[i].unsafe_to_char())
    }
  }
  out.write_char('"')
  out.to_string()
}

///|
/// Two hexadecimal digits, lower case.
fn hex_of(c : Int32) -> String {
  let digits = "0123456789abcdef"
  let high = digits[c / 16 % 16].unsafe_to_char()
  let low = digits[c % 16].unsafe_to_char()
  "\{high}\{low}"
}

///|
/// A block scalar's body: one line of content per line, indented by `indent`.
///
/// The text is what a reader gave back, so the line breaks it holds are content.
/// A literal scalar keeps them by putting each line on its own line; a folded
/// scalar's break between two ordinary lines would read back as a space, so a
/// break the content really holds is written as an empty line (§6.5). An empty
/// line carries no indentation, so a body never ends in white space.
///
/// The body always ends with the break that closes its last content line, which
/// is also the break that starts whatever is written next — `-` is what takes
/// that break off again on the way back in, so the writer never has to skip it.
fn block_body(text : String, indent : String, folded : Bool) -> String {
  let out = StringBuilder()
  let lines = text.split("\n").to_array()
  // The break after the final content line is not part of the text.
  let mut last = lines.length() - 1
  if lines[last].length() == 0 {
    last = last - 1
  }
  let mut pending = 0
  let mut started = false
  let mut more_before = false
  for i = 0; i <= last; i = i + 1 {
    let line = lines[i]
    if line.length() == 0 {
      pending = pending + 1
      continue
    }
    let more = is_blank(line[0].to_int())
    let blanks = if folded && started && !more_before && !more {
      pending + 1
    } else {
      pending
    }
    for k = 0; k < blanks; k = k + 1 {
      out.write_char('\n')
    }
    out.write_string(indent)
    out.write_string(line.to_owned())
    out.write_char('\n')
    pending = 0
    started = true
    more_before = more
  }
  // Whatever is still pending is the trailing break a `+` keeps and a `-` strips.
  for k = 0; k < pending; k = k + 1 {
    out.write_char('\n')
  }
  out.to_string()
}

///|
/// A tag as it is written: a tag in the standard prefix keeps the `!!` shorthand
/// a reader resolves it to, a local tag is already written in full, and anything
/// else has to be spelled out between `!<` and `>`.
fn tag_text(tag : String) -> String {
  let standard = "tag:yaml.org,2002:"
  if tag.has_prefix(standard) {
    "!!" + tag[standard.length():].to_owned()
  } else if tag.has_prefix("!") {
    tag
  } else {
    "!<" + tag + ">"
  }
}

///|
/// The properties a node carries: its tag and its anchor, in that order, with a
/// single space between them and nothing at either end.
fn props_text(node : Node) -> String {
  let parts : Array[String] = []
  match node.tag {
    Some(tag) => parts.push(tag_text(tag))
    None => ()
  }
  match node.anchor {
    Some(name) => parts.push("&" + name)
    None => ()
  }
  parts.join(" ")
}

///|
/// The properties followed by the space that separates them from what they
/// describe: nothing at all when the node carries none.
fn props_prefix(node : Node) -> String {
  let text = props_text(node)
  if text.length() == 0 {
    text
  } else {
    text + " "
  }
}

///|
/// The properties written after something that already ended: nothing, or a
/// space and then the properties, so a line never ends in white space.
fn props_after(out : StringBuilder, node : Node) -> Unit {
  let text = props_text(node)
  if text.length() > 0 {
    out.write_char(' ')
    out.write_string(text)
  }
}

///|
/// Whether the first line of `text` that holds anything starts with a space, which
/// is the case a block scalar needs an explicit indentation indicator for.
fn starts_indented(text : String) -> Bool {
  for i = 0; i < text.length(); i = i + 1 {
    let c = text[i].to_int()
    if c == 0x0a {
      continue
    }
    return c == 0x20
  }
  false
}

///|
/// `text` with each break it holds spelled as the blank lines that fold back into
/// it, continuing at column `at`.
///
/// One break between two lines of a plain or quoted scalar folds to a space, so a
/// break the text really holds has to be written as two (§6.5). A run of `k`
/// breaks becomes `k + 1`.
fn folded_text(text : String, at : Int32) -> String {
  if index_of_unit(text, 0x0a) < 0 {
    return text
  }
  let out = StringBuilder()
  let mut i = 0
  while i < text.length() {
    if text[i].to_int() == 0x0a {
      let mut k = 0
      while i < text.length() && text[i].to_int() == 0x0a {
        k = k + 1
        i = i + 1
      }
      for _ in 0..<(k + 1) {
        out.write_char('\n')
      }
      if i < text.length() {
        out.write_string(spaces(at))
      }
      continue
    }
    out.write_char(text[i].unsafe_to_char())
    i = i + 1
  }
  out.to_string()
}

///|
/// A scalar as it is written in block context, continuing at column `at` when its
/// text holds a break.
fn scalar_written(node : Node, at : Int32) -> String {
  match node.style {
    Single => folded_text(dquote_single(node.text), at)
    Double => dquote_double(node.text)
    _ => if node.text.length() == 0 { "" } else { folded_text(node.text, at) }
  }
}

///|
/// A scalar on one line, in the style it was written.
fn scalar_text_of(node : Node) -> String {
  match node.style {
    Single => dquote_single(node.text)
    Double => dquote_double(node.text)
    _ =>
      if node.text.length() == 0 {
        // An empty plain scalar is written as nothing at all, which is how it read.
        ""
      } else {
        node.text
      }
  }
}

///|
/// A node that fits on one line, without its properties: a scalar, an alias, or a
/// flow collection of those. `None` means the node needs lines of its own.
fn inline_text(node : Node) -> String? {
  match node.kind {
    Sequence(items) if node.flow => {
      let parts : Array[String] = []
      for item in items {
        guard inline_text(item) is Some(text) else { return None }
        parts.push(props_prefix(item) + text)
      }
      Some("[" + parts.join(", ") + "]")
    }
    Mapping(pairs) if node.flow => {
      let parts : Array[String] = []
      for pair in pairs {
        guard inline_text(pair.0) is Some(k) else { return None }
        guard inline_text(pair.1) is Some(v) else { return None }
        let sep = if pair.0.kind is Alias(_) { " : " } else { ": " }
        parts.push(props_prefix(pair.0) + k + sep + props_prefix(pair.1) + v)
      }
      Some("{" + parts.join(", ") + "}")
    }
    Alias(name) => Some("*" + name)
    Sequence(_) | Mapping(_) => None
    _ =>
      match node.style {
        Literal(_) | Folded(_) => None
        // A scalar whose text holds a break is written over several lines, which
        // only a block context can do: it needs a column to continue at.
        _ =>
          if index_of_unit(node.text, 0x0a) >= 0 {
            None
          } else {
            Some(scalar_text_of(node))
          }
      }
  }
}

///|
/// A block scalar written where the cursor is: the indicator, then the body.
///
/// The body's own indentation is part of the scalar, so `body_at` is the column
/// every line of the content starts in, and `text` keeps whatever further
/// indentation the content itself had.
fn write_block_scalar(
  out : StringBuilder,
  node : Node,
  body_at : Int32,
  parent : Int32,
) -> Unit {
  let (chomp, folded) = match node.style {
    Literal(n) => (n, false)
    Folded(n) => (n, true)
    _ => (0, false)
  }
  out.write_char(if folded { '>' } else { '|' })
  // Content whose first line begins with a space needs an indentation indicator:
  // without one the reader takes that space for the indentation, and the value
  // that comes back is missing it (§8.1.1.1).
  let width = body_at - parent
  if starts_indented(node.text) && width > 0 && width < 10 {
    out.write_char((0x30 + width).unsafe_to_char())
  }
  out.write_string(chomp_mark(chomp))
  out.write_char('\n')
  out.write_string(block_body(node.text, spaces(body_at), folded))
}

///|
/// Emit a document as YAML, keeping the styles and comments it was read with.
///
/// `indent` is how far a nested block is indented, and `from` is how far the root
/// already is — a document embedded in another one needs the second.
///
/// A document that was written under an explicit `---` gets one back, on a line of
/// its own; the comments above it stay above it.
