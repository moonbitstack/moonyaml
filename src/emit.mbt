// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Render a CST `Node` back to YAML text, preserving comments, anchors, styles,
/// and the optional closing `...` document end marker.
pub fn emit(node : Node, indent~ : Int32 = 2, from~ : Int32 = 0) -> String {
  let out = StringBuilder()
  let body = emit_body(node, indent, from)
  out.write_string(body)
  if node.closed {
    out.write_string(spaces(from))
    out.write_string("...")
    out.write_char('\n')
  }
  out.to_string()
}

///|
/// The document itself, without the `...` that may close it.
fn emit_body(node : Node, indent : Int32, from : Int32) -> String {
  let out = StringBuilder()
  for comment in node.before {
    write_comment(out, comment, from)
  }
  if node.explicit {
    out.write_string(spaces(from))
    out.write_string("---")
    out.write_char('\n')
  }
  match node.kind {
    Sequence(_) | Mapping(_) =>
      if node.flow {
        out.write_string(spaces(from))
        out.write_string(props_prefix(node))
        out.write_string(inline_text(node).unwrap_or("[]"))
        write_note(out, node)
        out.write_char('\n')
      } else {
        // A block collection's properties take a line of their own, so they
        // describe the collection rather than whatever it holds (§8.2.2).
        if props_text(node).length() > 0 {
          out.write_string(spaces(from))
          out.write_string(props_text(node))
          out.write_char('\n')
        }
        write_block(out, node, indent, from)
      }
    _ => {
      out.write_string(spaces(from))
      out.write_string(props_prefix(node))
      let mut block = false
      match node.style {
        Literal(_) | Folded(_) => {
          block = true
          write_block_scalar(out, node, from + indent, from - 1)
        }
        _ => out.write_string(scalar_written(node, from + indent))
      }
      write_note(out, node)
      if !block {
        out.write_char('\n')
      }
    }
  }
  out.to_string()
}

///|
/// The chomping indicator a block scalar was written with.
fn chomp_mark(chomp : Int32) -> String {
  if chomp < 0 {
    "-"
  } else if chomp > 0 {
    "+"
  } else {
    ""
  }
}

///|
/// `n` spaces.
fn spaces(n : Int32) -> String {
  let out = StringBuilder()
  for i = 0; i < n; i = i + 1 {
    out.write_char(' ')
  }
  out.to_string()
}

///|
/// A block collection, one entry per line, with its entries starting in column
/// `at`: the root sits at zero, and a nested block is one indent further in than
/// the key that holds it.
fn write_block(
  out : StringBuilder,
  node : Node,
  indent : Int32,
  at : Int32,
  on_dash~ : Bool = false,
) -> Unit {
  let inner = at
  let mut first = true
  match node.kind {
    Sequence(items) => {
      if items.length() == 0 {
        out.write_string(spaces(at))
        out.write_string("[]")
        out.write_char('\n')
        return
      }
      for item in items {
        for comment in item.before {
          write_comment(out, comment, inner)
        }
        if first && on_dash {
          // The `-` that opened this entry is the first line's indentation.
        } else {
          out.write_string(spaces(inner))
        }
        first = false
        out.write_char('-')
        match inline_text(item) {
          Some(text) =>
            if text.length() == 0 && props_text(item).length() == 0 {
              out.write_char('\n')
            } else {
              out.write_char(' ')
              out.write_string(props_prefix(item))
              out.write_string(text)
              write_note(out, item)
              out.write_char('\n')
            }
          None =>
            match item.style {
              Literal(_) | Folded(_) => {
                // The indicator shares the `-` line and the body starts under it.
                out.write_char(' ')
                out.write_string(props_prefix(item))
                write_block_scalar(out, item, inner + indent, inner)
              }
              _ =>
                match item.kind {
                  Sequence(_) =>
                    if props_text(item).length() == 0 {
                      // A sequence in a sequence shares the `-` line: `- - one`.
                      out.write_char(' ')
                      write_block(
                        out,
                        item,
                        indent,
                        inner + indent,
                        on_dash=true,
                      )
                    } else {
                      // Its properties take the `-` line, so the entries movein.
                      out.write_char(' ')
                      out.write_string(props_text(item))
                      out.write_char('\n')
                      write_block(out, item, indent, inner + indent)
                    }
                  Mapping(_) =>
                    if props_text(item).length() == 0 {
                      // A block mapping under a `-` starts on the `-` line, which
                      // is what makes `- key: value` a list of mappings.
                      out.write_char(' ')
                      write_block(
                        out,
                        item,
                        indent,
                        inner + indent,
                        on_dash=true,
                      )
                    } else {
                      // A tag or an anchor describes the mapping, so it takes the
                      // `-` line and the mapping starts under it (§8.2.1).
                      out.write_char(' ')
                      out.write_string(props_text(item))
                      out.write_char('\n')
                      write_block(out, item, indent, inner + indent)
                    }
                  _ => {
                    out.write_char('\n')
                    block_or_scalar(out, item, indent, inner + indent)
                  }
                }
            }
        }
      }
    }
    Mapping(pairs) => {
      if pairs.length() == 0 {
        out.write_string(spaces(at))
        out.write_string("{}")
        out.write_char('\n')
        return
      }
      for pair in pairs {
        let key = pair.0
        let value = pair.1
        for comment in key.before {
          write_comment(out, comment, inner)
        }
        if first && on_dash {
          // The `-` that opened this entry is the first line's indentation.
        } else {
          out.write_string(spaces(inner))
        }
        first = false
        // A key that is a collection is written explicitly, which is the one form
        // that never leaves the reader guessing where the key ends (§8.2.2).
        let key_form = match key.kind {
          Sequence(_) | Mapping(_) => None
          _ => inline_text(key)
        }
        match key_form {
          Some(text) => {
            out.write_string(props_prefix(key))
            out.write_string(text)
            // A name runs to the next token, so an alias key needs the space that
            // keeps its `:` out of the name (§7.1).
            if key.kind is Alias(_) {
              out.write_char(' ')
            }
            out.write_char(':')
          }
          None => {
            out.write_char('?')
            write_key(out, key, indent, inner + indent)
            out.write_string(spaces(inner))
            out.write_char(':')
          }
        }
        match inline_text(value) {
          Some(text) =>
            if text.length() == 0 && props_text(value).length() == 0 {
              write_note(out, key)
              out.write_char('\n')
            } else {
              out.write_char(' ')
              out.write_string(props_prefix(value))
              out.write_string(text)
              write_note(out, value)
              out.write_char('\n')
            }
          None =>
            match value.style {
              Literal(_) | Folded(_) => {
                // The indicator belongs on the key's line, and the body under it.
                out.write_char(' ')
                out.write_string(props_prefix(value))
                write_block_scalar(out, value, inner + indent, inner)
              }
              _ => {
                // A block collection's properties belong on the key's line too, so
                // the anchor is the map's rather than its first key's (§8.2.1).
                props_after(out, value)
                write_note(out, key)
                out.write_char('\n')
                block_or_scalar(out, value, indent, inner + indent)
              }
            }
        }
      }
    }
    _ => ()
  }
}

///|
/// A node on lines of its own starting at column `at`, for a node whose
/// properties the caller has already written: a block collection, or a scalar
/// that cannot share a line with what introduced it.
fn block_or_scalar(
  out : StringBuilder,
  node : Node,
  indent : Int32,
  at : Int32,
) -> Unit {
  for comment in node.before {
    write_comment(out, comment, at)
  }
  match node.kind {
    Sequence(_) | Mapping(_) =>
      if node.flow {
        out.write_string(spaces(at))
        out.write_string(inline_text(node).unwrap_or("[]"))
        write_note(out, node)
        out.write_char('\n')
      } else {
        write_block(out, node, indent, at)
      }
    _ => {
      out.write_string(spaces(at))
      let mut block = false
      match node.style {
        Literal(_) | Folded(_) => {
          block = true
          write_block_scalar(out, node, at + indent, at)
        }
        _ => out.write_string(scalar_written(node, at + indent))
      }
      write_note(out, node)
      if !block {
        out.write_char('\n')
      }
    }
  }
}

///|
/// The key of an explicit pair: on the `?` line when it fits there, and on the
/// lines under it when it does not.
fn write_key(
  out : StringBuilder,
  key : Node,
  indent : Int32,
  at : Int32,
) -> Unit {
  match inline_text(key) {
    Some(text) => {
      out.write_char(' ')
      out.write_string(props_prefix(key))
      out.write_string(text)
      write_note(out, key)
      out.write_char('\n')
    }
    None => {
      props_after(out, key)
      out.write_char('\n')
      block_or_scalar(out, key, indent, at)
    }
  }
}

///|
/// A comment line at column `at`.
fn write_comment(out : StringBuilder, text : String, at : Int32) -> Unit {
  out.write_string(spaces(at))
  out.write_char('#')
  if text.length() > 0 {
    out.write_char(' ')
    out.write_string(text)
  }
  out.write_char('\n')
}

///|
/// The comment written beside `node`, if it had one.
fn write_note(out : StringBuilder, node : Node) -> Unit {
  match node.after {
    Some(note) => {
      out.write_string(" # ")
      out.write_string(note)
    }
    None => ()
  }
}

// -- the events a document stands for ------------------------------------------

///|
/// One document as the events a parser produces for it: `+DOC` down to `-DOC`,
/// with a `+MAP`/`+SEQ` for a collection, `=VAL` for a scalar and `=ALI` for a
/// reference, each nested one space further in than the event that opened it.
///
/// The notation is the YAML Test Suite's, which is where it is specified: the
/// style a scalar was written in is the character before its text (`:`, `'`, `"`,
/// `|`, `>`), a flow collection carries `{}` or `[]`, an anchor `&name` and a tag
/// `<tag>` come before the value, and control characters are escaped.
///
/// This is the document as a parse rather than as a value: a key that is not a
/// string, a key written twice, two documents in one stream — all of them have
/// events, and none of them has a `Json`. A caller who wants to know whether two
/// documents are the same *document* rather than the same value can compare these.
