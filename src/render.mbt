// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn write_literal(out : StringBuilder, s : String, column : Int32) -> Unit {
  let mut end = s.length()
  let mut trailing = 0
  while end > 0 && s[end - 1].to_int() == 0x0a {
    end = end - 1
    trailing = trailing + 1
  }
  out.write_string(
    match trailing {
      0 => "|-"
      1 => "|"
      _ => "|+"
    },
  )
  let body = s[0:end].to_owned()
  let mut start = 0
  for i = 0; i <= body.length(); i = i + 1 {
    if i == body.length() || body[i].to_int() == 0x0a {
      out.write_char('\n')
      if i > start {
        pad(out, column)
        out.write_string(body[start:i].to_owned())
      }
      start = i + 1
    }
  }
  for i = 1; i < trailing; i = i + 1 {
    out.write_char('\n')
  }
}

///|
/// Whether a value is written on the same line as the key or item that owns it.
fn inline(value : Json) -> Bool {
  match value {
    Array(items) => items.length() == 0
    Object(members) => members.length() == 0
    _ => true
  }
}

///|
/// A value that fits on one line: a scalar, or the flow form of an empty
/// collection — which is the only way block style can express one.
fn write_inline(
  out : StringBuilder,
  value : Json,
  style : Style,
  rules : Rules,
) -> Unit {
  match value {
    Array(_) => out.write_string("[]")
    Object(_) => out.write_string("{}")
    _ => write_scalar(out, value, style, rules)
  }
}

///|
fn pad(out : StringBuilder, n : Int32) -> Unit {
  for _ in 0..<n {
    out.write_char(' ')
  }
}

// -- anchors -------------------------------------------------------------------

///|
/// What the writer knows about the tree it is writing, beyond the text so far.
priv struct Out {
  buf : StringBuilder
  style : Style
  rules : Rules
  // A subtree's text to the anchor that names it, and the anchors already written.
  counts : Map[String, Int32]
  bound : Map[String, String]
  mut next : Int32
}

///|
fn Out::new(style : Style, value : Json, rules : Rules) -> Out {
  let counts : Map[String, Int32] = Map([])
  tally(counts, value)
  { buf: StringBuilder(), style, rules, counts, bound: Map([]), next: 0, }
}

///|
/// Count the collection subtrees a document holds, by their text, so the writer
/// knows which ones repeat.
fn tally(counts : Map[String, Int32], value : Json) -> Unit {
  match value {
    Array(items) =>
      if items.length() > 0 {
        let k = @moonjson.dumps(value)
        counts[k] = match counts.get(k) {
          Some(n) => n + 1
          None => 1
        }
        for item in items {
          tally(counts, item)
        }
      }
    Object(members) =>
      if members.length() > 0 {
        let k = @moonjson.dumps(value)
        counts[k] = match counts.get(k) {
          Some(n) => n + 1
          None => 1
        }
        for _, item in members {
          tally(counts, item)
        }
      }
    _ => ()
  }
}

///|
/// The reference to write in front of a repeated subtree: `*a1` where it has been
/// written, `&a1` where it has not, or nothing at all.
fn Out::anchor(self : Out, value : Json) -> String {
  let style = self.style
  if !style.anchors {
    return ""
  }
  let k = @moonjson.dumps(value)
  let repeats = match self.counts.get(k) {
    Some(n) => n > 1
    None => false
  }
  if !repeats {
    return ""
  }
  match self.bound.get(k) {
    Some(name) => "*" + name
    None => {
      let name = "a" + self.next.to_string()
      self.next = self.next + 1
      self.bound[k] = name
      "&" + name
    }
  }
}
