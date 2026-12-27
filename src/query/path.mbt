// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Parse an RFC 6901 JSON Pointer (`"/a/b/0"`) or wildcard path (`"/items/*/name"`)
/// into unescaped segments.
///
/// Escapes `~1` -> `/` and `~0` -> `~` per RFC 6901 §4. A bare `"*"` segment
/// matches every entry of a mapping or every element of a sequence.
fn parse_pointer(path : StringView) -> Array[String] {
  if path.length() == 0 {
    return []
  }
  let start = if path[0].to_int() == 0x2f { 1 } else { 0 }
  let parts : Array[String] = []
  let buf = StringBuilder()
  let mut i = start
  while i < path.length() {
    let c = path[i].to_int()
    if c == 0x2f {
      parts.push(buf.to_string())
      buf.reset()
      i = i + 1
    } else if c == 0x7e && i + 1 < path.length() {
      let next = path[i + 1].to_int()
      if next == 0x31 {
        buf.write_char('/')
        i = i + 2
      } else if next == 0x30 {
        buf.write_char('~')
        i = i + 2
      } else {
        buf.write_char('~')
        i = i + 1
      }
    } else {
      buf.write_char(path[i].unsafe_to_char())
      i = i + 1
    }
  }
  parts.push(buf.to_string())
  parts
}

///|
/// Query all CST nodes matching an RFC 6901 pointer or wildcard path (`*`).
pub fn query_nodes(
  root : @moonyaml.Node,
  path : StringView,
) -> Array[@moonyaml.Node] {
  let segs = parse_pointer(path)
  let out : Array[@moonyaml.Node] = []
  collect_matches(root, segs[:], out)
  out
}

///|
fn collect_matches(
  node : @moonyaml.Node,
  segs : ArrayView[String],
  out : Array[@moonyaml.Node],
) -> Unit {
  if segs.length() == 0 {
    out.push(node)
    return
  }
  let head = segs[0]
  let tail = segs[1:]
  match node.kind {
    Mapping(pairs) =>
      if head == "*" {
        for pair in pairs {
          collect_matches(pair.1, tail, out)
        }
      } else {
        for pair in pairs {
          if pair.0.text == head {
            collect_matches(pair.1, tail, out)
          }
        }
      }
    Sequence(items) =>
      if head == "*" {
        for item in items {
          collect_matches(item, tail, out)
        }
      } else {
        match decimal_index(head[:]) {
          Some(idx) if idx >= 0 && idx < items.length() =>
            collect_matches(items[idx], tail, out)
          _ => ()
        }
      }
    _ => ()
  }
}

///|
/// Patch every CST node matching `path` with `value`, preserving comments,
/// anchors, tags, quotes, and layout of all surrounding nodes.
///
/// Returns the number of matched nodes replaced.
pub fn apply_patch(
  root : @moonyaml.Node,
  path : StringView,
  value : @moonyaml.Node,
) -> Int32 {
  let segs = parse_pointer(path)
  if segs.length() == 0 {
    return 0
  }
  patch_at(root, segs[:], value)
}

///|
fn merge_meta(old : @moonyaml.Node, fresh : @moonyaml.Node) -> @moonyaml.Node {
  {
    ..fresh,
    before: if fresh.before.length() > 0 {
      fresh.before
    } else {
      old.before
    },
    after: match fresh.after {
      Some(_) => fresh.after
      None => old.after
    },
    anchor: match fresh.anchor {
      Some(_) => fresh.anchor
      None => old.anchor
    },
    tag: match fresh.tag {
      Some(_) => fresh.tag
      None => old.tag
    },
  }
}

///|
fn patch_at(
  node : @moonyaml.Node,
  segs : ArrayView[String],
  value : @moonyaml.Node,
) -> Int32 {
  let head = segs[0]
  if segs.length() == 1 {
    let mut count = 0
    match node.kind {
      Mapping(pairs) =>
        for i = 0; i < pairs.length(); i = i + 1 {
          if head == "*" || pairs[i].0.text == head {
            pairs[i] = (pairs[i].0, merge_meta(pairs[i].1, value))
            count = count + 1
          }
        }
      Sequence(items) =>
        if head == "*" {
          for i = 0; i < items.length(); i = i + 1 {
            items[i] = merge_meta(items[i], value)
            count = count + 1
          }
        } else {
          match decimal_index(head[:]) {
            Some(idx) if idx >= 0 && idx < items.length() => {
              items[idx] = merge_meta(items[idx], value)
              count = 1
            }
            _ => ()
          }
        }
      _ => ()
    }
    count
  } else {
    let tail = segs[1:]
    let mut count = 0
    match node.kind {
      Mapping(pairs) =>
        for pair in pairs {
          if head == "*" || pair.0.text == head {
            count = count + patch_at(pair.1, tail, value)
          }
        }
      Sequence(items) =>
        if head == "*" {
          for item in items {
            count = count + patch_at(item, tail, value)
          }
        } else {
          match decimal_index(head[:]) {
            Some(idx) if idx >= 0 && idx < items.length() =>
              count = count + patch_at(items[idx], tail, value)
            _ => ()
          }
        }
      _ => ()
    }
    count
  }
}

///|
fn decimal_index(s : StringView) -> Int32? {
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
