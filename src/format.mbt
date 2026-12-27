// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn bare(s : String, rules : Rules) -> Bool {
  if s.length() == 0 {
    return false
  }
  match s {
    "~"
    | "null"
    | "Null"
    | "NULL"
    | "true"
    | "True"
    | "TRUE"
    | "false"
    | "False"
    | "FALSE" => return false
    // `...` at the left margin ends the document, so a document that is this
    // string has to be quoted to be one.
    "..." => return false
    _ => ()
  }
  if rules.yes_no &&
    (
      s == "yes" ||
      s == "no" ||
      s == "on" ||
      s == "off" ||
      s == "Yes" ||
      s == "No" ||
      s == "On" ||
      s == "Off" ||
      s == "YES" ||
      s == "NO" ||
      s == "ON" ||
      s == "OFF"
    ) {
    return false
  }
  if rules.letters && (s == "y" || s == "n" || s == "Y" || s == "N") {
    return false
  }
  // Anything the core schema would read back as a number has to be quoted, or the
  // reader would hand the caller a number where a string was written.
  if number(s, rules) is Some(_) {
    return false
  }
  if is_blank(s[0].to_int()) || is_blank(s[s.length() - 1].to_int()) {
    return false
  }
  // The characters YAML reserves at the start of a scalar.
  for c in "-?:,[]{}#&*!|>'\"%@`" {
    if s[0].to_int() == c.to_int() {
      return false
    }
  }
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    // A control character cannot be written as it is; nor can the three that a
    // 1.1-era reader folds into a space, which would change the value rather
    // than refuse it.
    if c < 0x20 || (c >= 0x7f && c <= 0x9f) || c == 0x2028 || c == 0x2029 {
      return false
    }
    if c == ':'.to_int() && (i + 1 == s.length() || is_blank(s[i + 1].to_int())) {
      return false
    }
    if c == '#'.to_int() && i > 0 && is_blank(s[i - 1].to_int()) {
      return false
    }
  }
  true
}

///|
/// A string in double quotes, with the escapes YAML defines.
fn quoted(out : StringBuilder, s : String) -> Unit {
  out.write_char('"')
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    match c {
      0x22 => out.write_string("\\\"")
      0x5c => out.write_string("\\\\")
      0x0a => out.write_string("\\n")
      0x0d => out.write_string("\\r")
      0x09 => out.write_string("\\t")
      0x85 => out.write_string("\\N")
      0x2028 => out.write_string("\\L")
      0x2029 => out.write_string("\\P")
      _ =>
        if c < 0x20 || (c >= 0x7f && c <= 0x9f) {
          out.write_string("\\x")
          two_hex(out, c)
        } else {
          out.write_char(s[i].unsafe_to_char())
        }
    }
  }
  out.write_char('"')
}

///|
/// A string in single quotes, where the only thing to escape is a quote.
fn single_quoted(out : StringBuilder, s : String) -> Unit {
  out.write_char('\'')
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    if c == 0x27 {
      out.write_string("''")
    } else {
      out.write_char(s[i].unsafe_to_char())
    }
  }
  out.write_char('\'')
}

///|
/// A byte as two hex digits.
fn two_hex(out : StringBuilder, c : Int32) -> Unit {
  let digits = "0123456789abcdef"
  out.write_char(digits[(c >> 4) & 0xf].unsafe_to_char())
  out.write_char(digits[c & 0xf].unsafe_to_char())
}

///|
/// A number as YAML writes it: a whole value without a fractional part, so a
/// port is `8080` rather than `8080.0`.
fn write_number(out : StringBuilder, n : Double) -> Unit {
  if n == n.floor() && n.abs() < 1.0e15 {
    out.write_string(n.to_int64().to_string())
    return
  }
  write_number_text(out, n.to_string())
}

///|
/// A number's own text, with the dot 1.0 and 1.1 want in a float's mantissa:
/// those rules read `1e30` as a string, and 1.2 does not mind the dot. The text a
/// value carries is written here too, since a number wide enough to keep its
/// digits is written as it was read.
fn write_number_text(out : StringBuilder, text : String) -> Unit {
  guard exponent_at(text) is Some(at) else {
    out.write_string(text)
    return
  }
  let dot = index_of_unit(text, 0x2e)
  if dot >= 0 && dot < at {
    out.write_string(text)
  } else {
    out.write_string(text.exact_view(start=0, end=at).to_owned())
    out.write_string(".0")
    out.write_string(text.exact_view(start=at, end=text.length()).to_owned())
  }
}

///|
/// Where the exponent of a number in scientific notation begins, if there is one.
fn exponent_at(text : String) -> Int32? {
  for i = 0; i < text.length(); i = i + 1 {
    let c = text[i].to_int()
    if c == 0x65 || c == 0x45 {
      return Some(i)
    }
  }
  None
}

///|
/// A string with the quotes the style asks for, given whether plain would do.
fn write_text(
  out : StringBuilder,
  s : String,
  style : Style,
  rules : Rules,
) -> Unit {
  let plain = bare(s, rules)
  match style.quotes {
    Minimal => if plain { out.write_string(s) } else { quoted(out, s) }
    Double => quoted(out, s)
    Single =>
      if plain {
        out.write_string(s)
      } else if has_control(s) || index_of_unit(s, 0x0a) >= 0 {
        // A single-quoted scalar cannot hold a control character, and a block is
        // the only form that keeps a line break readable.
        quoted(out, s)
      } else {
        single_quoted(out, s)
      }
  }
}

///|
/// Whether a string holds a character no single-quoted scalar may carry.
fn has_control(s : String) -> Bool {
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    if c < 0x20 || (c >= 0x7f && c <= 0x9f) || c == 0x2028 || c == 0x2029 {
      return true
    }
  }
  false
}

///|
/// A scalar, quoted only when plain would read back as something else.
fn write_scalar(
  out : StringBuilder,
  value : Json,
  style : Style,
  rules : Rules,
) -> Unit {
  match value {
    Null => out.write_string("null")
    True => out.write_string("true")
    False => out.write_string("false")
    Number(n, repr~) =>
      // A number that arrived with its own text — an integer wider than a double
      // holds — is written as that text, or the digits it stands for would be
      // rounded away on the way out.
      match repr {
        Some(text) => write_number_text(out, text)
        None => write_number(out, n)
      }
    String(s) => write_text(out, s, style, rules)
    _ => out.write_string("null")
  }
}

///|
/// A plain scalar folded at spaces so that no line runs past `width`.
///
/// A plain scalar's line breaks read back as spaces (§6.5), so folding one at a
/// space is the one place a writer can wrap a long line without changing it. It is
/// done only where that is exactly true: single spaces inside, none at either end.
///
/// `column` is where the continuation lines start, `start` is the column the text
/// itself begins in — the two differ for a scalar that shares a line with the key
/// or the dash that owns it.
fn write_folded(
  out : StringBuilder,
  s : String,
  column : Int32,
  width : Int32,
  rules~ : Rules,
  start~ : Int32 = column,
) -> Unit {
  if width <= 0 || start + s.length() <= width || !foldable(s, rules) {
    out.write_string(s)
    return
  }
  let mut col = start
  let mut begin = 0
  let mut fresh = true
  for i = 0; i <= s.length(); i = i + 1 {
    if i == s.length() || (s[i].to_int() == 0x20 && i > begin) {
      let piece = s[begin:i].to_owned()
      if !fresh && col + 1 + piece.length() > width {
        out.write_char('\n')
        pad(out, column)
        col = column
        fresh = true
      } else if !fresh {
        out.write_char(' ')
        col = col + 1
      }
      out.write_string(piece)
      col = col + piece.length()
      fresh = false
      begin = i + 1
    }
  }
}

///|
/// Whether a scalar can be folded without changing what it says.
fn foldable(s : String, rules : Rules) -> Bool {
  if !bare(s, rules) || s.length() == 0 {
    return false
  }
  if is_blank(s[0].to_int()) || is_blank(s[s.length() - 1].to_int()) {
    return false
  }
  let mut i = 0
  while i < s.length() {
    if s[i].to_int() == 0x20 {
      if i + 1 < s.length() && s[i + 1].to_int() == 0x20 {
        return false
      }
    }
    i = i + 1
  }
  true
}

///|
/// A string that is better written as a literal block scalar than escaped into
/// one quoted line: the shell script, the PEM key, the message of the day.
///
/// It has to have a line break to be worth it, and it has to carry nothing a
/// literal block cannot hold — a carriage return, a control character, or a line
/// that begins with space, which would need an explicit indentation indicator to
/// survive the round trip.
fn literal_of(value : Json) -> String? {
  guard value is String(s) else { return None }
  if index_of_unit(s, 0x0a) < 0 {
    return None
  }
  let mut bol = true
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    if c == 0x0a {
      bol = true
      continue
    }
    if c < 0x20 || c == 0x7f {
      return None
    }
    if bol && is_blank(c) {
      return None
    }
    bol = false
  }
  Some(s)
}

///|
/// A literal block scalar: the header on the current line, then the content on the
/// lines under it at `column`.
///
/// The chomping indicator carries the trailing breaks exactly — `-` for none, none
/// for one, `+` for more — so what is read back is what was written.
