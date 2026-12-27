// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// What a YAML version resolves an unquoted scalar to.
#derive(Eq, Debug)
pub(all) struct Rules {
  /// `yes`/`no`/`on`/`off` are booleans (YAML 1.1 §10.3).
  yes_no : Bool
  /// `y`/`n`, in either case, are booleans.
  letters : Bool
  /// A `0` prefix means octal: `014` is twelve (1.1 §10.3).
  octal : Bool
  /// `0b1010` is ten (1.1 §10.3).
  binary : Bool
  /// `1_000` is a thousand (1.1 §10.3).
  underscores : Bool
  /// `1:30` is ninety and `1:30.5` is ninety and a half (1.1 §10.3).
  sexagesimal : Bool
  /// A float carries a dot in its mantissa: `1.5e3` is a number and `1e3` is a string.
  dots : Bool
  /// Every scalar is a string, whatever it looks like — StrictYAML's first rule.
  strings : Bool
  /// NEL (`U+0085`), LS (`U+2028`) and PS (`U+2029`) end a line.
  breaks : Bool
  /// A scalar tagged `!!timestamp` is read as ISO 8601 text.
  timestamp : Bool
}

///|
pub extend Rules with Debug::{to_repr}

///|
pub extend Rules with Eq::{not_equal, equal}

///|
/// YAML 1.2's core schema: `true`/`false`, `null`, and §10.3 numbers.
pub let core_rules : Rules = {
  yes_no: false,
  letters: false,
  octal: false,
  binary: false,
  underscores: false,
  sexagesimal: false,
  dots: false,
  strings: false,
  breaks: false,
  timestamp: false,
}

///|
/// YAML 1.1's type resolution (§10.3 of the 1.1 specification).
pub let legacy_rules : Rules = {
  yes_no: true,
  letters: false,
  octal: true,
  binary: true,
  underscores: true,
  sexagesimal: true,
  dots: true,
  strings: false,
  breaks: true,
  timestamp: true,
}

///|
/// YAML 1.0's type resolution: 1.1 plus single letters `y` and `n`.
pub let ancient_rules : Rules = { ..legacy_rules, letters: true, }

///|
/// What a YAML version does that the scanner cannot decide for it.
pub(all) struct Schema {
  /// A scalar as the value it denotes.
  resolve : (String, Bool, String?, At, Rules) -> Json raise Refused
  /// How this version resolves a scalar.
  rules : Rules
  /// Whether a `<<` key merges its value into the mapping around it.
  merge : Bool
  /// Whether a node may carry a tag.
  tags : Bool
  /// Whether a node may be named by an anchor and referred to by an alias.
  anchors : Bool
  /// Whether a collection may be written in flow style.
  flow : Bool
  /// The prefix a `!!` handle names when the document did not redefine it.
  secondary : String
  /// The prefix a `!` handle names when the document did not redefine it.
  primary : String
}

///|
/// The failsafe schema of YAML 1.2.2 §10.1: every scalar stays a string.
pub let failsafe : Schema = {
  resolve: resolve_failsafe,
  rules: { ..core_rules, strings: true, },
  merge: false,
  tags: true,
  anchors: true,
  flow: true,
  secondary: "tag:yaml.org,2002:",
  primary: "!",
}

///|
/// The JSON schema of YAML 1.2.2 §10.2: only exact JSON scalar spellings.
pub let json_schema : Schema = {
  resolve: resolve_json_schema,
  rules: core_rules,
  merge: false,
  tags: true,
  anchors: true,
  flow: true,
  secondary: "tag:yaml.org,2002:",
  primary: "!",
}

///|
/// The core schema of YAML 1.2.2 §10.3: what this package reads by default.
pub let core : Schema = {
  resolve: resolve_rules,
  rules: core_rules,
  merge: false,
  tags: true,
  anchors: true,
  flow: true,
  secondary: "tag:yaml.org,2002:",
  primary: "!",
}

///|
/// Resolve a scalar under the failsafe schema (§10.1): always a string unless
/// explicitly tagged with a non-str core tag.
fn resolve_failsafe(
  text : String,
  _quoted : Bool,
  tag : String?,
  at : At,
  _rules : Rules,
) -> Json raise Refused {
  match tag {
    None | Some("tag:yaml.org,2002:str") => Json::string(text)
    Some(t) => raise BadTag(at, t)
  }
}

///|
/// Resolve a scalar under the JSON schema (§10.2): unquoted scalars must match
/// exact JSON literals (`null`, `true`, `false`, or JSON numbers); anything
/// ambiguous without quotes is refused.
fn resolve_json_schema(
  text : String,
  quoted : Bool,
  tag : String?,
  at : At,
  rules : Rules,
) -> Json raise Refused {
  match tag {
    Some(t) => return tagged(text, t, quoted, at, rules)
    None => ()
  }
  if quoted {
    return Json::string(text)
  }
  match text {
    "null" => Json::null()
    "true" => Json::boolean(true)
    "false" => Json::boolean(false)
    _ =>
      match plain_decimal(text) {
        Some(n) => Json::number(n, repr?=kept(text, rules, n))
        None => raise Disallowed(at, "ambiguous unquoted scalar `\{text}`")
      }
  }
}

///|
/// Resolve a scalar according to the schema's [`Rules`].
fn resolve_rules(
  text : String,
  quoted : Bool,
  tag : String?,
  at : At,
  rules : Rules,
) -> Json raise Refused {
  match tag {
    Some(t) => return tagged(text, t, quoted, at, rules)
    None => ()
  }
  if quoted {
    return Json::string(text)
  }
  untagged(text, rules)
}

///|
/// A scalar with no tag, resolved by what it looks like.
fn untagged(text : String, rules : Rules) -> Json {
  if rules.strings {
    return Json::string(text)
  }
  if text.length() == 0 || text == "~" {
    return Json::null()
  }
  match text {
    "null" | "Null" | "NULL" => return Json::null()
    "true" | "True" | "TRUE" => return Json::boolean(true)
    "false" | "False" | "FALSE" => return Json::boolean(false)
    _ => ()
  }
  if rules.yes_no {
    match text {
      "yes" | "Yes" | "YES" | "on" | "On" | "ON" => return Json::boolean(true)
      "no" | "No" | "NO" | "off" | "Off" | "OFF" => return Json::boolean(false)
      _ => ()
    }
  }
  if rules.letters {
    match text {
      "y" | "Y" => return Json::boolean(true)
      "n" | "N" => return Json::boolean(false)
      _ => ()
    }
  }
  match number(text, rules) {
    Some(n) => Json::number(n, repr?=kept(text, rules, n))
    None => Json::string(text)
  }
}

///|
/// Keep exact digit text for whole numbers of 16+ digits.
fn kept(text : String, rules : Rules, n : Double) -> String? {
  if n != n.floor() {
    return None
  }
  let digits = if rules.underscores { strip_underscores(text) } else { text }
  let mut i = 0
  let mut sign = ""
  if digits.length() > 0 &&
    (digits[0].to_int() == 0x2d || digits[0].to_int() == 0x2b) {
    sign = if digits[0].to_int() == 0x2d { "-" } else { "" }
    i = 1
  }
  if i >= digits.length() {
    return None
  }
  let mut begin = i
  while i < digits.length() {
    let c = digits[i].to_int()
    if c < 0x30 || c > 0x39 {
      return None
    }
    if begin == i && c == 0x30 && i + 1 < digits.length() {
      begin = i + 1
    }
    i = i + 1
  }
  let canonical = digits[begin:].to_owned()
  if canonical.length() < 16 {
    return None
  }
  Some(sign + canonical)
}

///|
/// A scalar under an explicit tag.
fn tagged(
  text : String,
  tag : String,
  quoted : Bool,
  at : At,
  rules : Rules,
) -> Json raise Refused {
  match tag {
    "tag:yaml.org,2002:str" => Json::string(text)
    "tag:yaml.org,2002:null" =>
      if text.length() == 0 ||
        text == "~" ||
        text == "null" ||
        text == "Null" ||
        text == "NULL" {
        Json::null()
      } else {
        raise Unexpected(at, '~')
      }
    "tag:yaml.org,2002:bool" =>
      match untagged(text, { ..rules, yes_no: true, }) {
        b if b is True || b is False => b
        _ => raise Unexpected(at, '?')
      }
    "tag:yaml.org,2002:int" | "tag:yaml.org,2002:float" =>
      match number(text, rules) {
        Some(n) => Json::number(n)
        None => raise Unexpected(at, '?')
      }
    "tag:yaml.org,2002:timestamp" =>
      if !rules.timestamp {
        if quoted {
          Json::string(text)
        } else {
          untagged(text, rules)
        }
      } else {
        match timestamp_of(text[:]) {
          Ok(written) => Json::string(written)
          Err(off) =>
            raise Unexpected(
              { at: at.at + off, line: at.line, column: at.column + off, },
              text[off].unsafe_to_char(),
            )
        }
      }
    "!" => Json::string(text)
    "?" => untagged(text, rules)
    "tag:yaml.org,2002:seq" | "tag:yaml.org,2002:map" => raise BadTag(at, tag)
    _ => if quoted { Json::string(text) } else { untagged(text, rules) }
  }
}
