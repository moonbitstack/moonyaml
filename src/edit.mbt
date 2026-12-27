// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Look up a direct child by mapping key (`node["key"]`).
#alias("_[_]")
pub fn Node::at_key(self : Node, key : String) -> Node? {
  match self.kind {
    Mapping(pairs) => {
      for pair in pairs {
        if pair.0.text == key {
          return Some(pair.1)
        }
      }
      None
    }
    _ => None
  }
}

///|
/// Look up a nested node by key path or decimal sequence index.
pub fn Node::get_path(self : Node, path : ArrayView[String]) -> Node? {
  let mut cur = self
  for seg in path {
    match cur.kind {
      Mapping(pairs) => {
        let mut found : Node? = None
        for pair in pairs {
          if pair.0.text == seg {
            found = Some(pair.1)
            break
          }
        }
        match found {
          Some(next) => cur = next
          None => return None
        }
      }
      Sequence(items) =>
        match parse_index(seg[:]) {
          Some(idx) if idx >= 0 && idx < items.length() => cur = items[idx]
          _ => return None
        }
      _ => return None
    }
  }
  Some(cur)
}

///|
/// Replace an existing node at `path`, preserving surrounding comments,
/// anchors, tags, and scalar/collection styles of untouched nodes.
///
/// Returns `true` if a node at `path` was found and updated.
pub fn Node::set_path(
  self : Node,
  path : ArrayView[String],
  value : Node,
) -> Bool {
  if path.length() == 0 {
    return false
  }
  let head = path[0]
  if path.length() == 1 {
    match self.kind {
      Mapping(pairs) => {
        for i = 0; i < pairs.length(); i = i + 1 {
          if pairs[i].0.text == head {
            let old = pairs[i].1
            let patched : Node = {
              ..value,
              before: if value.before.length() > 0 {
                value.before
              } else {
                old.before
              },
              after: match value.after {
                Some(_) => value.after
                None => old.after
              },
              anchor: match value.anchor {
                Some(_) => value.anchor
                None => old.anchor
              },
              tag: match value.tag {
                Some(_) => value.tag
                None => old.tag
              },
            }
            pairs[i] = (pairs[i].0, patched)
            return true
          }
        }
        false
      }
      Sequence(items) =>
        match parse_index(head[:]) {
          Some(idx) if idx >= 0 && idx < items.length() => {
            let old = items[idx]
            items[idx] = {
              ..value,
              before: if value.before.length() > 0 {
                value.before
              } else {
                old.before
              },
              after: match value.after {
                Some(_) => value.after
                None => old.after
              },
            }
            true
          }
          _ => false
        }
      _ => false
    }
  } else {
    match step_child(self, head) {
      Some(child) => child.set_path(path[1:], value)
      None => false
    }
  }
}

///|
/// Update `path` in-place, creating intermediate mapping nodes when missing.
/// Returns `self` so edits can be chained.
pub fn Node::upsert_path(
  self : Node,
  path : ArrayView[String],
  value : Node,
) -> Node {
  if path.length() == 0 {
    return value
  }
  let head = path[0]
  if path.length() == 1 {
    match self.kind {
      Mapping(pairs) => {
        for i = 0; i < pairs.length(); i = i + 1 {
          if pairs[i].0.text == head {
            let old = pairs[i].1
            pairs[i] = (
              pairs[i].0,
              {
                ..value,
                before: if value.before.length() > 0 {
                  value.before
                } else {
                  old.before
                },
                after: match value.after {
                  Some(_) => value.after
                  None => old.after
                },
              },
            )
            return self
          }
        }
        pairs.push((Node::scalar(head), value))
        self
      }
      Sequence(items) =>
        match parse_index(head[:]) {
          Some(idx) if idx >= 0 && idx < items.length() => {
            items[idx] = value
            self
          }
          _ => self
        }
      _ => self
    }
  } else {
    match self.kind {
      Mapping(pairs) => {
        for pair in pairs {
          if pair.0.text == head {
            let _ = pair.1.upsert_path(path[1:], value)
            return self
          }
        }
        let child = Node::map([])
        let _ = child.upsert_path(path[1:], value)
        pairs.push((Node::scalar(head), child))
        self
      }
      Sequence(items) =>
        match parse_index(head[:]) {
          Some(idx) if idx >= 0 && idx < items.length() => {
            let _ = items[idx].upsert_path(path[1:], value)
            self
          }
          _ => self
        }
      _ => self
    }
  }
}

///|
/// Remove the mapping entry or sequence item at `path`.
/// Returns `true` if an entry was removed.
pub fn Node::remove_path(self : Node, path : ArrayView[String]) -> Bool {
  if path.length() == 0 {
    return false
  }
  let head = path[0]
  if path.length() == 1 {
    match self.kind {
      Mapping(pairs) => {
        for i = 0; i < pairs.length(); i = i + 1 {
          if pairs[i].0.text == head {
            let _ = pairs.remove(i)
            return true
          }
        }
        false
      }
      Sequence(items) =>
        match parse_index(head[:]) {
          Some(idx) if idx >= 0 && idx < items.length() => {
            let _ = items.remove(idx)
            true
          }
          _ => false
        }
      _ => false
    }
  } else {
    match step_child(self, head) {
      Some(child) => child.remove_path(path[1:])
      None => false
    }
  }
}

///|
/// Rename `old_key` to `new_key` inside the mapping located at `path`
/// (pass `[]` to rename on the root mapping), preserving the key's comments,
/// style, and value verbatim.
pub fn Node::rename_key(
  self : Node,
  path : ArrayView[String],
  old_key : String,
  new_key : String,
) -> Bool {
  let target = match self.get_path(path) {
    Some(n) => n
    None => return false
  }
  match target.kind {
    Mapping(pairs) => {
      for i = 0; i < pairs.length(); i = i + 1 {
        if pairs[i].0.text == old_key {
          let k = pairs[i].0
          let renamed : Node = { ..k, kind: Str(new_key), text: new_key, }
          pairs[i] = (renamed, pairs[i].1)
          return true
        }
      }
      false
    }
    _ => false
  }
}

///|
fn step_child(node : Node, seg : String) -> Node? {
  match node.kind {
    Mapping(pairs) => {
      for pair in pairs {
        if pair.0.text == seg {
          return Some(pair.1)
        }
      }
      None
    }
    Sequence(items) =>
      match parse_index(seg[:]) {
        Some(idx) if idx >= 0 && idx < items.length() => Some(items[idx])
        _ => None
      }
    _ => None
  }
}

///|
fn parse_index(s : StringView) -> Int32? {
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
