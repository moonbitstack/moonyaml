// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn number(s : String, rules : Rules) -> Double? {
  if s.length() == 0 {
    return None
  }
  let text = if rules.underscores { strip_underscores(s) } else { s }
  let mut i = 0
  let mut sign = 1.0
  if text[0].to_int() == 0x2d {
    sign = -1.0
    i = 1
  } else if text[0].to_int() == 0x2b {
    i = 1
  }
  if i >= text.length() {
    return None
  }
  let rest = text[i:].to_owned()
  if i == 0 {
    match rest {
      ".nan" | ".NaN" | ".NAN" => return Some(@double.not_a_number)
      _ => ()
    }
  }
  match rest {
    ".inf" | ".Inf" | ".INF" => return Some(sign * @double.infinity)
    _ => ()
  }
  if rules.sexagesimal {
    match base_sixty(rest) {
      Some(n) => return Some(sign * n)
      None => ()
    }
  }
  // `0o` and `0x` are whole integers or nothing; `0b` and a bare `0` are the older
  // spellings the rules switch on. A schema that spells octal as a leading zero is
  // older than the `0o` spelling, so it does not have it: `0o14` is the string it
  // looks like under 1.1's rules (YAML 1.1 §10.3 has no such form).
  if rest.length() > 2 && rest[0].to_int() == 0x30 {
    let radix = match rest[1].to_int() {
      0x6f | 0x4f => if rules.octal { 0 } else { 8 }
      0x78 | 0x58 => 16
      0x62 | 0x42 => if rules.binary { 2 } else { 0 }
      _ => 0
    }
    if radix != 0 {
      match digits_in(rest[2:], radix) {
        Some(n) => return Some(sign * n)
        None => return None
      }
    }
    if rules.octal && rest[1].to_int() >= 0x30 && rest[1].to_int() <= 0x37 {
      match digits_in(rest[1:], 8) {
        Some(n) => return Some(sign * n)
        None => return None
      }
    }
  }
  // The grammar of §10.2.1.3: digits, an optional fraction, an optional exponent.
  // The value is then the nearest double to the text, which is a conversion that
  // has to be done exactly — multiplying a mantissa by ten in a loop accumulates
  // an error, and `1e30` has to come back as the double `1e30` names.
  let mut digits = false
  let mut dot = false
  while i < text.length() && ascii_digit(text[i].to_int()) {
    digits = true
    i = i + 1
  }
  if i < text.length() && text[i].to_int() == 0x2e {
    dot = true
    i = i + 1
    while i < text.length() && ascii_digit(text[i].to_int()) {
      digits = true
      i = i + 1
    }
  }
  if !digits {
    return None
  }
  if i < text.length() && (text[i].to_int() == 0x65 || text[i].to_int() == 0x45) {
    // YAML 1.0 and 1.1 want the mantissa to carry a dot, which is why `1e3` is a
    // string there and a number in 1.2.
    if rules.dots && !dot {
      return None
    }
    i = i + 1
    if i < text.length() &&
      (text[i].to_int() == 0x2b || text[i].to_int() == 0x2d) {
      i = i + 1
    }
    let mut any = false
    while i < text.length() && ascii_digit(text[i].to_int()) {
      any = true
      i = i + 1
    }
    if !any {
      return None
    }
  }
  if i != text.length() {
    return None
  }
  Some(@string.parse_double(text)) catch {
    _ => None
  }
}

///|
/// Whether a code point is `0` to `9`.
fn ascii_digit(c : Int32) -> Bool {
  c >= 0x30 && c <= 0x39
}

///|
/// A number with its digit separators taken out.
fn strip_underscores(s : String) -> String {
  if index_of_unit(s, 0x5f) < 0 {
    return s
  }
  let out = StringBuilder()
  for i = 0; i < s.length(); i = i + 1 {
    if s[i].to_int() != 0x5f {
      out.write_char(s[i].unsafe_to_char())
    }
  }
  out.to_string()
}

///|
/// A run of digits in a radix, or `None` if there is anything else in it.
fn digits_in(s : StringView, radix : Int32) -> Double? {
  if s.length() == 0 {
    return None
  }
  let mut acc = 0.0
  for i = 0; i < s.length(); i = i + 1 {
    guard nibble(s[i].to_int()) is Some(d) else { return None }
    if d >= radix {
      return None
    }
    acc = acc * radix.to_double() + d.to_double()
  }
  Some(acc)
}

///|
/// A base-60 number of the form YAML 1.1 gives: `1:30` is ninety, `1:30:30` is five
/// thousand four hundred and thirty, and the last part may carry a fraction. The
/// parts are not restricted to two digits, which is what makes `1:234` ambiguous —
/// 1.1 resolves it as a number, and so does this.
fn base_sixty(text : String) -> Double? {
  let colon = index_of_unit(text, 0x3a)
  if colon <= 0 {
    return None
  }
  let mut total = 0.0
  let mut start = 0
  for i = 0; i <= text.length(); i = i + 1 {
    if i == text.length() || text[i].to_int() == 0x3a {
      let part = text[start:i].to_owned()
      if part.length() == 0 {
        return None
      }
      let value = if i == text.length() {
        match plain_decimal(part) {
          Some(v) => v
          None => return None
        }
      } else {
        match digits_in(part[:], 10) {
          Some(v) => v
          None => return None
        }
      }
      total = total * 60.0 + value
      start = i + 1
    }
  }
  Some(total)
}

///|
/// A decimal number, sign and fraction included, with nothing else in it.
fn plain_decimal(s : String) -> Double? {
  if s.length() == 0 {
    return None
  }
  let mut i = 0
  let mut sign = 1.0
  if s[0].to_int() == 0x2d {
    sign = -1.0
    i = 1
  } else if s[0].to_int() == 0x2b {
    i = 1
  }
  let mut value = 0.0
  let mut digits = false
  while i < s.length() && s[i].to_int() >= 0x30 && s[i].to_int() <= 0x39 {
    value = value * 10.0 + (s[i].to_int() - 0x30).to_double()
    digits = true
    i = i + 1
  }
  if i < s.length() && s[i].to_int() == 0x2e {
    i = i + 1
    let mut frac = 0.0
    let mut scale = 1.0
    while i < s.length() && s[i].to_int() >= 0x30 && s[i].to_int() <= 0x39 {
      frac = frac * 10.0 + (s[i].to_int() - 0x30).to_double()
      scale = scale * 10.0
      digits = true
      i = i + 1
    }
    value = value + frac / scale
  }
  if !digits || i != s.length() {
    return None
  }
  Some(sign * value)
}
