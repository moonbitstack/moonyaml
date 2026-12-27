// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// -- writing -------------------------------------------------------------------

///|
/// A block at `column`, which is the number of spaces its own lines begin with.
fn block(out : Out, value : Json, column : Int32) -> Unit {
  let style = out.style
  let rules = out.rules
  let step = style.indent
  match value {
    Object(members) => {
      let names = members.keys().collect()
      if style.sort {
        names.sort()
      }
      let mut first = true
      for name in names {
        let held = members.get(name).unwrap()
        if !first {
          out.buf.write_char('\n')
          pad(out.buf, column)
        }
        first = false
        write_text(out.buf, name, { ..style, quotes: Minimal, }, rules)
        out.buf.write_char(':')
        let anchor = if held is Object(_) || held is Array(_) {
          out.anchor(held)
        } else {
          ""
        }
        if anchor.length() > 0 && anchor[0].to_int() == 0x2a {
          out.buf.write_char(' ')
          out.buf.write_string(anchor)
          continue
        }
        if anchor.length() > 0 {
          out.buf.write_char(' ')
          out.buf.write_string(anchor)
        }
        if literal_of(held) is Some(text) {
          if anchor.length() > 0 {
            out.buf.write_char('\n')
            pad(out.buf, column + step)
          } else {
            out.buf.write_char(' ')
          }
          write_literal(out.buf, text, column + step)
        } else if inline(held) {
          out.buf.write_char(' ')
          // A scalar that will not fit on the key's line is folded, which is the
          // one line break a plain scalar reads back as the space it replaced.
          // Only a scalar that is plain can be folded: one that has to be quoted
          // is quoted, however long the line it makes, because a fold is a
          // change of line breaks and not of quoting.
          if held is String(text) &&
            bare(text, rules) &&
            style.width > 0 &&
            column + name.length() + 2 + text.length() > style.width {
            write_folded(
              out.buf,
              text,
              column + step,
              style.width,
              rules~,
              start=column + name.length() + 2,
            )
          } else {
            write_inline(out.buf, held, style, rules)
          }
        } else if style.layout is Auto &&
          fits(held, style, column + step, rules) {
          out.buf.write_char(' ')
          out.buf.write_string(flow_text(held, style, rules))
        } else if style.layout is Flow {
          out.buf.write_char(' ')
          out.buf.write_string(flow_text(held, style, rules))
        } else {
          out.buf.write_char('\n')
          pad(out.buf, column + step)
          block(out, held, column + step)
        }
      }
    }
    Array(items) => {
      let mut first = true
      for item in items {
        if !first {
          out.buf.write_char('\n')
          pad(out.buf, column)
        }
        first = false
        let anchor = if item is Object(_) || item is Array(_) {
          out.anchor(item)
        } else {
          ""
        }
        out.buf.write_string("- ")
        if anchor.length() > 0 && anchor[0].to_int() == 0x2a {
          out.buf.write_string(anchor)
          continue
        }
        if anchor.length() > 0 {
          out.buf.write_string(anchor)
          out.buf.write_char('\n')
          pad(out.buf, column + 2)
        }
        if literal_of(item) is Some(text) {
          write_literal(out.buf, text, column + 2)
        } else if inline(item) {
          write_inline(out.buf, item, style, rules)
        } else if style.layout is Auto && fits(item, style, column + 2, rules) {
          out.buf.write_string(flow_text(item, style, rules))
        } else if style.layout is Flow {
          out.buf.write_string(flow_text(item, style, rules))
        } else {
          // A nested block under a `-` begins on the same line, indented to
          // just past the dash, which is how every hand-written file does it.
          block(out, item, column + 2)
        }
      }
    }
    _ =>
      if literal_of(value) is Some(text) {
        write_literal(out.buf, text, column + step)
      } else if value is String(s) && bare(s, rules) {
        write_folded(out.buf, s, column, style.width, rules~, start=column + 2)
      } else {
        write_scalar(out.buf, value, style, rules)
      }
  }
}

///|
/// Whether a collection should be written in flow style under `Auto`: it holds
/// nothing but scalars, and the whole of it fits past `column`.
fn fits(value : Json, style : Style, column : Int32, rules : Rules) -> Bool {
  if !flat(value) {
    return false
  }
  flow_text(value, style, rules).length() + column <= style.width
}

///|
/// Whether a value is a collection of scalars, with no collection under it.
fn flat(value : Json) -> Bool {
  match value {
    Array(items) => {
      for item in items {
        if !(item is String(_) ||
          item is Number(_, ..) ||
          item is True ||
          item is False ||
          item is Null) {
          return false
        }
      }
      true
    }
    Object(members) => {
      for _, item in members {
        if !(item is String(_) ||
          item is Number(_, ..) ||
          item is True ||
          item is False ||
          item is Null) {
          return false
        }
      }
      true
    }
    _ => false
  }
}

///|
/// A value in flow style, on one line.
fn flow_text(value : Json, style : Style, rules : Rules) -> String {
  let out = StringBuilder()
  flow_into(out, value, style, rules)
  out.to_string()
}

///|
fn flow_into(
  out : StringBuilder,
  value : Json,
  style : Style,
  rules : Rules,
) -> Unit {
  match value {
    Array(items) => {
      out.write_char('[')
      let mut first = true
      for item in items {
        if !first {
          out.write_string(", ")
        }
        first = false
        flow_into(out, item, style, rules)
      }
      out.write_char(']')
    }
    Object(members) => {
      out.write_char('{')
      let names = members.keys().collect()
      if style.sort {
        names.sort()
      }
      let mut first = true
      for name in names {
        if !first {
          out.write_string(", ")
        }
        first = false
        write_text(out, name, style, rules)
        out.write_string(": ")
        flow_into(out, members.get(name).unwrap(), style, rules)
      }
      out.write_char('}')
    }
    _ => write_scalar(out, value, style, rules)
  }
}

///|
/// Write a `Json` tree as a YAML document.
///
/// Block style by default, which is what a configuration file is written in and
/// what a person reads. A string is quoted only when plain would read back as
/// something else — a number, a boolean, a null, or not at all — so the output
/// looks like a file someone wrote rather than one a program emitted.
///
/// This is the reason to have a writer at all: a generator that builds YAML by
/// joining strings gets the escaping wrong the first time a value contains a
/// colon, and gets the indentation wrong the first time a value is a list.
///
/// `style` says how; `indent` and `sort` override the two knobs that change from
/// call to call. A flat parameter wins over the record — see "Configuration" in
/// the README.
pub fn dumps(
  value : Json,
  style~ : Style = style,
  rules~ : Rules = core_rules,
  indent? : Int32,
  sort? : Bool,
) -> String {
  let style = with_flat(style, indent?, sort?)
  guard style.indent >= 1 else {
    abort("yaml: an indent of \{style.indent} would not nest anything")
  }
  let out = Out::new(style, value, rules)
  if style.layout is Flow {
    flow_into(out.buf, value, style, rules)
    out.buf.write_char('\n')
    return out.buf.to_string()
  }
  match value {
    Object(members) =>
      if members.length() == 0 {
        out.buf.write_string("{}")
      } else {
        block(out, value, 0)
      }
    Array(items) =>
      if items.length() == 0 {
        out.buf.write_string("[]")
      } else {
        block(out, value, 0)
      }
    _ =>
      if value is String(s) {
        // A document that is one scalar has no key or dash to hang a block
        // scalar on, so it is written at the left margin — indented by one step,
        // because a plain or literal line at column zero would end the document
        // instead of continuing it.
        match literal_of(value) {
          Some(_) => write_literal(out.buf, s, style.indent)
          None =>
            if foldable(s, rules) {
              write_folded(out.buf, s, style.indent, style.width, rules~)
            } else {
              write_text(out.buf, s, style, rules)
            }
        }
      } else {
        write_scalar(out.buf, value, style, rules)
      }
  }
  out.buf.write_char('\n')
  out.buf.to_string()
}

///|
/// The style with the flat overrides applied.
fn with_flat(style : Style, indent? : Int32, sort? : Bool) -> Style {
  let mut out = style
  match indent {
    Some(n) => out = { ..out, indent: n, }
    None => ()
  }
  match sort {
    Some(b) => out = { ..out, sort: b, }
    None => ()
  }
  out
}

///|
/// The same, as UTF-8 bytes — the `s` on [`dumps`] is the one Python puts on
/// the form that answers a string.
pub fn dump(
  value : Json,
  style~ : Style = style,
  rules~ : Rules = core_rules,
  indent? : Int32,
  sort? : Bool,
) -> Bytes {
  @utf8.encode(dumps(value, style~, rules~, indent?, sort?)[:])
}

///|
/// A stream of documents, each opened by its own `---`.
///
/// The separator goes before each document rather than between them, which is the
/// one convention that stays correct under concatenation: two streams joined end to
/// end still read as their documents, and appending one is appending lines. A
/// reader of either convention reads this one — a marker before the first document
/// is not an error anywhere — so nothing is given up by choosing it.
pub fn dumps_all(
  values : ArrayView[Json],
  style~ : Style = style,
  rules~ : Rules = core_rules,
  indent? : Int32,
  sort? : Bool,
) -> String {
  let out = StringBuilder()
  for value in values {
    out.write_string("---\n")
    out.write_string(dumps(value, style~, rules~, indent?, sort?))
  }
  out.to_string()
}

///|
/// The same, as UTF-8 bytes.
pub fn dump_all(
  values : ArrayView[Json],
  style~ : Style = style,
  rules~ : Rules = core_rules,
  indent? : Int32,
  sort? : Bool,
) -> Bytes {
  @utf8.encode(dumps_all(values, style~, rules~, indent?, sort?)[:])
}
