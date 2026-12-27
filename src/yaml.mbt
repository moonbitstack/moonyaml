// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// The version a stream declares in its first `%YAML` directive, if it declares one.
pub fn declared_version(src : StringView) -> (Int32, Int32)? {
  let mut i = 0
  let mut col = 0
  while i < src.length() {
    let c = src[i].to_int()
    if c == 0x0a || c == 0x0d {
      col = 0
      i = i + 1
      continue
    }
    if col == 0 {
      if c == 0x2d &&
        i + 2 < src.length() &&
        src[i + 1].to_int() == 0x2d &&
        src[i + 2].to_int() == 0x2d {
        return None
      }
      if c == 0x25 && i + 4 < src.length() {
        let word = src[i:i + 5].to_owned()
        if word == "%YAML" {
          let mut j = i + 5
          while j < src.length() &&
                (src[j].to_int() == 0x20 || src[j].to_int() == 0x09) {
            j = j + 1
          }
          let start = j
          while j < src.length() &&
                src[j].to_int() != 0x20 &&
                src[j].to_int() != 0x09 &&
                src[j].to_int() != 0x0a &&
                src[j].to_int() != 0x0d {
            j = j + 1
          }
          return version_of(src[start:j].to_owned())
        }
      }
    }
    col = col + 1
    i = i + 1
  }
  None
}

///|
fn version_of(version : String) -> (Int32, Int32)? {
  let dot = index_of_unit(version, 0x2e)
  if dot < 1 || dot == version.length() - 1 {
    return None
  }
  match
    (digits_of(version[0:dot]), digits_of(version[dot + 1:version.length()])) {
    (Some(a), Some(b)) => Some((a, b))
    _ => None
  }
}

///|
fn digits_of(s : StringView) -> Int32? {
  if s.length() == 0 {
    return None
  }
  let mut n = 0
  for i = 0; i < s.length(); i = i + 1 {
    let c = s[i].to_int()
    if c < 0x30 || c > 0x39 {
      return None
    }
    n = n * 10 + (c - 0x30)
  }
  Some(n)
}

///|
/// The one document in `src`.
///
/// Raises [`Refused::Trailing`] if a second document follows.
pub fn loads(
  src : StringView,
  flavor~ : Flavor = strict,
  schema~ : Schema = core,
) -> Json raise Refused {
  if flavor.max_bytes > 0 && src.length() > flavor.max_bytes {
    raise Exceeded(
      at={ at: 0, line: 1, column: 1, },
      limit=flavor.max_bytes,
      got=src.length(),
    )
  }
  let docs = loads_all(src, flavor~, schema~)
  match docs.length() {
    0 => Json::null()
    1 => docs[0]
    _ => raise Trailing(here(src, docs.length()))
  }
}

///|
/// Every document in `src`, in order.
pub fn loads_all(
  src : StringView,
  flavor~ : Flavor = strict,
  schema~ : Schema = core,
) -> Array[Json] raise Refused {
  if flavor.max_bytes > 0 && src.length() > flavor.max_bytes {
    raise Exceeded(
      at={ at: 0, line: 1, column: 1, },
      limit=flavor.max_bytes,
      got=src.length(),
    )
  }
  Reader::new(src, flavor, schema).stream()
}

///|
/// The one document in `src`, decoded as UTF-8.
pub fn load(
  src : BytesView,
  flavor~ : Flavor = strict,
  schema~ : Schema = core,
  bom~ : Bool = true,
) -> Json raise Refused {
  if flavor.max_bytes > 0 && src.length() > flavor.max_bytes {
    raise Exceeded(
      at={ at: 0, line: 1, column: 1, },
      limit=flavor.max_bytes,
      got=src.length(),
    )
  }
  loads(text(src, bom), flavor~, schema~)
}

///|
/// Every document in `src`, decoded as UTF-8.
pub fn load_all(
  src : BytesView,
  flavor~ : Flavor = strict,
  schema~ : Schema = core,
  bom~ : Bool = true,
) -> Array[Json] raise Refused {
  if flavor.max_bytes > 0 && src.length() > flavor.max_bytes {
    raise Exceeded(
      at={ at: 0, line: 1, column: 1, },
      limit=flavor.max_bytes,
      got=src.length(),
    )
  }
  loads_all(text(src, bom), flavor~, schema~)
}

///|
fn text(src : BytesView, bom : Bool) -> String raise Refused {
  @utf8.decode(src, ignore_bom=bom) catch {
    _ => raise BadUtf8({ at: 0, line: 1, column: 1, })
  }
}

///|
fn here(src : StringView, line : Int32) -> At {
  { at: src.length(), line, column: 1, }
}
