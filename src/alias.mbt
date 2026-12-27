// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
fn Reader::refer(self : Reader) -> Json raise Refused {
  let at = self.at()
  self.bump()
  let name = self.until_anchor()
  if !self.flavor.aliases {
    raise BadAnchor(at, name)
  }
  guard self.anchors.get(name) is Some(node) else { raise BadAnchor(at, name) }
  let remaining = self.flavor.budget - self.spent
  if remaining <= 0 {
    raise Exceeded(at~, limit=self.flavor.budget, got=self.spent + 1)
  }
  let n = weight_within(node, remaining)
  if n > remaining {
    let got = if self.spent <= 2147483647 - n {
      self.spent + n
    } else {
      2147483647
    }
    raise Exceeded(at~, limit=self.flavor.budget, got~)
  }
  self.spent = self.spent + n
  node
}

///|
/// Charge one node against the alias budget, so a document without aliases is
/// bounded too.
fn Reader::spend(self : Reader, at : At) -> Unit raise Refused {
  if self.spent >= self.flavor.budget {
    let got = if self.spent < 2147483647 { self.spent + 1 } else { self.spent }
    raise Exceeded(at~, limit=self.flavor.budget, got~)
  }
  self.spent = self.spent + 1
}

///|
/// Count nodes in `v`, stopping early as soon as the count exceeds `limit`.
fn weight_within(v : Json, limit : Int32) -> Int32 {
  match v {
    Array(items) => {
      let mut n = 1
      for it in items {
        if n > limit {
          return n
        }
        let sub = weight_within(it, limit - n + 1)
        if sub > limit - n {
          return limit + 1
        }
        n = n + sub
      }
      n
    }
    Object(fields) => {
      let mut n = 1
      for _, it in fields {
        if n > limit {
          return n
        }
        let sub = weight_within(it, limit - n + 1)
        if sub > limit - n {
          return limit + 1
        }
        n = n + sub
      }
      n
    }
    _ => 1
  }
}

// -- block collections --------------------------------------------------------

///|
/// A block sequence whose `-` indicators sit in column `indent` (§8.2.1).
fn merged(
  out : Map[String, Json],
  merges : Array[(At, Json)],
) -> Map[String, Json] raise Refused {
  if merges.length() == 0 {
    return out
  }
  let folded = Map([])
  for (at, source) in merges {
    merge_into(folded, source, at)
  }
  let joined = Map([])
  for k, v in folded {
    joined[k] = match out.get(k) {
      Some(explicit) => explicit
      None => v
    }
  }
  for k, v in out {
    if !joined.contains(k) {
      joined[k] = v
    }
  }
  joined
}

///|
/// A merge source folded into the mapping around it (YAML 1.1 §7.1): a mapping's
/// pairs, or a sequence of mappings taken in order. A key already in the
/// mapping is left alone — that is what makes an explicit key win.
fn merge_into(
  out : Map[String, Json],
  source : Json,
  at : At,
) -> Unit raise Refused {
  match source {
    Object(fields) =>
      for k, v in fields {
        if !out.contains(k) {
          out[k] = v
        }
      }
    Array(items) =>
      for item in items {
        merge_into(out, item, at)
      }
    // A mapping whose key is a collection has no `Json` form: the tree's keys are
    // strings, and a sequence is not a string. `parse` keeps such a document;
    // `loads` says so rather than inventing a spelling for the key.
    _ => raise Disallowed(at, "a key that is a collection")
  }
}

///|
/// A mapping key as the string it keys by.
///
/// YAML allows any node to be a key; `Json` has only string keys, so a collection
/// used as one is refused rather than silently stringified into something no
/// caller could look up.
fn key_of(v : Json, at : At) -> String raise Refused {
  match v {
    String(s) => s
    Number(n, ..) => n.to_string()
    True => "true"
    False => "false"
    Null => "null"
    // A mapping whose key is a collection has no `Json` form: the tree's keys are
    // strings, and a sequence is not a string. `parse` keeps such a document;
    // `loads` says so rather than inventing a spelling for the key.
    _ => raise Disallowed(at, "a key that is a collection")
  }
}

///|
/// The character at the cursor, for an error message.
