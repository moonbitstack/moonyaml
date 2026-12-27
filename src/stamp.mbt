// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv struct Stamp {
  src : StringView
  mut pos : Int32
}

///|
fn Stamp::new(src : StringView) -> Stamp {
  { src, pos: 0, }
}

///|
fn Stamp::done(self : Stamp) -> Bool {
  self.pos >= self.src.length()
}

///|
fn Stamp::at(self : Stamp, u : Int32) -> Bool {
  !self.done() && self.src[self.pos].to_int() == u
}

///|
/// Consume the character at the cursor if it is `u`.
fn Stamp::take(self : Stamp, u : Int32) -> Bool {
  if self.at(u) {
    self.pos = self.pos + 1
    true
  } else {
    false
  }
}

///|
/// One to `most` decimal digits at the cursor, as the number they spell.
fn Stamp::number(
  self : Stamp,
  least : Int32,
  most : Int32,
) -> Result[Int32, Int32] {
  let start = self.pos
  let mut value = 0
  while !self.done() &&
        self.pos - start < most &&
        ascii_digit(self.src[self.pos].to_int()) {
    value = value * 10 + (self.src[self.pos].to_int() - 0x30)
    self.pos = self.pos + 1
  }
  if self.pos - start < least {
    Err(start)
  } else {
    Ok(value)
  }
}

///|
/// A field as it is written in the ISO 8601 form: zero-padded to `width` digits.
fn padded(out : StringBuilder, value : Int32, width : Int32) -> Unit {
  let mut scale = 1
  for _ in 1..<width {
    scale = scale * 10
  }
  let mut step = scale
  while step > 1 {
    out.write_char((value / step % 10 + 0x30).unsafe_to_char())
    step = step / 10
  }
  out.write_char((value % 10 + 0x30).unsafe_to_char())
}

///|
/// How many days the month of a year has, which is the one thing about a date that a
/// reader of it has to know beyond the digits.
fn days_in(year : Int32, month : Int32) -> Int32 {
  match month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    _ =>
      // A year divisible by four is a leap year, except a century, except one
      // divisible by four hundred.
      if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) {
        29
      } else {
        28
      }
  }
}

///|
/// The point in time a `!!timestamp` names, written the ISO 8601 way.
///
/// The tree this library produces holds JSON values and JSON has no date, so the
/// value of a timestamp is its text: the fields zero-padded, the fraction without the
/// trailing zeros that carry no meaning, and the zone as `Z` or as an offset, so that
/// two spellings of one moment read the same. The calendar is checked as it is read,
/// and a date that never happened is a fault rather than a value.
///
/// The spellings are the ones yaml.org/type/timestamp.html lists: `2001-12-15T02:59:43.1Z`,
/// `2001-12-14t21:59:43.10-05:00`, `2001-12-14 21:59:43.10 -5`, and a bare
/// `2002-12-14`. The offset is kept rather than applied: a value that cannot say
/// which zone it was written in would be a different value after the conversion.
fn timestamp_of(text : StringView) -> Result[String, Int32] {
  let stamp = Stamp::new(text)
  let year = match stamp.number(4, 4) {
    Ok(value) => value
    Err(off) => return Err(off)
  }
  if !stamp.take(0x2d) {
    return Err(stamp.pos)
  }
  let month_at = stamp.pos
  let month = match stamp.number(1, 2) {
    Ok(value) => value
    Err(off) => return Err(off)
  }
  if !stamp.take(0x2d) {
    return Err(stamp.pos)
  }
  let day_at = stamp.pos
  let day = match stamp.number(1, 2) {
    Ok(value) => value
    Err(off) => return Err(off)
  }
  if year < 1 {
    return Err(0)
  }
  if month < 1 || month > 12 {
    return Err(month_at)
  }
  if day < 1 || day > days_in(year, month) {
    return Err(day_at)
  }
  let out = StringBuilder()
  padded(out, year, 4)
  out.write_char('-')
  padded(out, month, 2)
  out.write_char('-')
  padded(out, day, 2)
  if stamp.done() {
    return Ok(out.to_string())
  }
  // A `T`, a `t`, or one or more blanks separate the date from the time.
  if stamp.at(0x54) || stamp.at(0x74) {
    stamp.pos = stamp.pos + 1
  } else if stamp.at(0x20) || stamp.at(0x09) {
    while stamp.at(0x20) || stamp.at(0x09) {
      stamp.pos = stamp.pos + 1
    }
  } else {
    return Err(stamp.pos)
  }
  let hour_at = stamp.pos
  let hour = match stamp.number(1, 2) {
    Ok(value) => value
    Err(off) => return Err(off)
  }
  if !stamp.take(0x3a) {
    return Err(stamp.pos)
  }
  let minute_at = stamp.pos
  let minute = match stamp.number(2, 2) {
    Ok(value) => value
    Err(off) => return Err(off)
  }
  if !stamp.take(0x3a) {
    return Err(stamp.pos)
  }
  let second_at = stamp.pos
  let second = match stamp.number(2, 2) {
    Ok(value) => value
    Err(off) => return Err(off)
  }
  if hour > 23 {
    return Err(hour_at)
  }
  if minute > 59 {
    return Err(minute_at)
  }
  if second > 59 {
    return Err(second_at)
  }
  out.write_char('T')
  padded(out, hour, 2)
  out.write_char(':')
  padded(out, minute, 2)
  out.write_char(':')
  padded(out, second, 2)
  if stamp.take(0x2e) {
    let start = stamp.pos
    while !stamp.done() && ascii_digit(stamp.src[stamp.pos].to_int()) {
      stamp.pos = stamp.pos + 1
    }
    let mut end = stamp.pos
    while end > start && stamp.src[end - 1].to_int() == 0x30 {
      end = end - 1
    }
    if end > start {
      out.write_char('.')
      out.write_string(stamp.src[start:end].to_owned())
    }
  }
  while stamp.at(0x20) || stamp.at(0x09) {
    stamp.pos = stamp.pos + 1
  }
  if stamp.take(0x5a) {
    out.write_char('Z')
  } else if stamp.at(0x2b) || stamp.at(0x2d) {
    let negative = stamp.at(0x2d)
    stamp.pos = stamp.pos + 1
    let zone_at = stamp.pos
    let hours = match stamp.number(1, 2) {
      Ok(value) => value
      Err(off) => return Err(off)
    }
    let mut minutes = 0
    if stamp.take(0x3a) {
      minutes = match stamp.number(2, 2) {
        Ok(value) => value
        Err(off) => return Err(off)
      }
    }
    if hours > 23 || minutes > 59 {
      return Err(zone_at)
    }
    if hours == 0 && minutes == 0 {
      // An offset of nothing is UTC whatever sign it was written with, and `Z` is
      // how ISO 8601 writes it.
      out.write_char('Z')
    } else {
      out.write_char(if negative { '-' } else { '+' })
      padded(out, hours, 2)
      out.write_char(':')
      padded(out, minutes, 2)
    }
  }
  if !stamp.done() {
    return Err(stamp.pos)
  }
  Ok(out.to_string())
}

///|
/// A numeric literal under the given rules, or `None` for anything that is not
/// wholly numeric so the caller falls back to a string.
///
/// YAML 1.2's core schema (§10.2.1.2, §10.2.1.3) has decimal, `0o` octal and `0x`
/// hexadecimal integers, floats with an optional exponent, and `.inf` and `.nan` in
/// either case. The rules add what the older versions had: a `0` prefix as octal,
/// `0b` as binary, underscores as digit separators, and base-60.
