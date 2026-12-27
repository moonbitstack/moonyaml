// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

// A document as it was written, not only as it reads.
//
// `Json` is what a configuration file means: a mapping is a map, a sequence is an
// array, and there is no room in either for the comment above a key, the flow
// style a short list was written in, or the tag that says `!!set`. That is the
// right type for a program that wants the value. It is the wrong type for a tool
// that has to write the file back, which is what this file is for: a tree that
// keeps the style, the anchor, the tag and the comments, and can be written back
// as the document it came from.

///|
/// How a scalar was written.
///
/// A block scalar carries the chomping indicator that was written with it, because
/// `|` and `|-` are different strings at the end of a line.
#derive(Eq)
pub(all) enum ScalarStyle {
  /// Nothing around it: `one`.
  Plain
  /// `'one'`, where a backslash is a backslash.
  Single
  /// `"one"`, the only form with escapes.
  Double
  /// `|` with its chomping indicator: the breaks are content, one per line.
  Literal(Int32)
  /// `>` with its chomping indicator: the breaks fold, and a blank line spells one.
  Folded(Int32)
}
// `Eq` on a public enum is only useful when the methods are methods, and saying
// so here is what the compiler now asks for instead of promoting them silently.

///|
pub extend ScalarStyle with Eq::{not_equal, equal}

///|
/// What a node is.
///
/// An alias is a node of its own rather than a copy of what it names: a document
/// with an anchor and three aliases is three references, and writing it back as
/// twelve copies would be a different document.
pub(all) enum Kind {
  /// An empty node: `~`, `null`, or nothing written at all.
  Null
  /// A boolean, which only `true` and `false` are under the core schema.
  Bool(Bool)
  /// A number, held as the double it denotes.
  Number(Double)
  /// A string: everything that is not one of the above and was not tagged.
  Str(String)
  /// A sequence, in block or flow style.
  Sequence(Array[Node])
  /// A mapping, as the pairs it was written with: order is part of it, and a
  /// repeated key is kept twice.
  Mapping(Array[(Node, Node)])
  /// A reference to a node written earlier, by the anchor it was given.
  Alias(String)
}

///|
/// One node of a document.
pub(all) struct Node {
  /// What the node is.
  kind : Kind
  /// A scalar as it was written, before resolution: `014`, `yes`, `~`.
  ///
  /// Keeping the spelling is what makes a round trip a round trip: `014` read as
  /// twelve and written as `12` would be the same value in a different document.
  text : String
  /// How a scalar was written. Meaningless for a collection.
  style : ScalarStyle
  /// Whether a collection was written in flow style.
  flow : Bool
  /// The `&name` the node was given, if it was given one.
  anchor : String?
  /// The tag written in front of the node, resolved through the document's
  /// `%TAG` handles — `tag:yaml.org,2002:str` rather than `!!str`.
  tag : String?
  /// The comment lines written above this node, without their `#`.
  before : Array[String]
  /// The comment at the end of this node's last line, without its `#`.
  after : String?
  /// Whether the document this node heads was opened by an explicit `---`.
  ///
  /// The markers are the frame of a document rather than its content (§9.1.1),
  /// but they are written as deliberately as anything else, and a document that
  /// had them gets them back. Both are false for every node that is not a
  /// document's root.
  explicit : Bool
  /// Whether the document was closed by an explicit `...`.
  closed : Bool
}

///|
/// A plain scalar, which is how most of YAML is written.
pub fn Node::scalar(text : String) -> Node {
  {
    kind: Str(text),
    text,
    style: Plain,
    flow: false,
    anchor: None,
    tag: None,
    before: [],
    after: None,
    explicit: false,
    closed: false,
  }
}

///|
/// A scalar of a known kind, keeping the spelling it was read from.
pub fn Node::of_kind(kind : Kind, text : String) -> Node {
  {
    kind,
    text,
    style: Plain,
    flow: false,
    anchor: None,
    tag: None,
    before: [],
    after: None,
    explicit: false,
    closed: false,
  }
}

///|
/// A block sequence.
pub fn Node::seq(items : Array[Node]) -> Node {
  {
    kind: Sequence(items),
    text: "",
    style: Plain,
    flow: false,
    anchor: None,
    tag: None,
    before: [],
    after: None,
    explicit: false,
    closed: false,
  }
}

///|
/// A block mapping.
pub fn Node::map(pairs : Array[(Node, Node)]) -> Node {
  {
    kind: Mapping(pairs),
    text: "",
    style: Plain,
    flow: false,
    anchor: None,
    tag: None,
    before: [],
    after: None,
    explicit: false,
    closed: false,
  }
}

///|
/// This node, anchored.
pub fn Node::anchored(self : Node, name : String) -> Node {
  { ..self, anchor: Some(name), }
}

///|
/// This node, tagged.
pub fn Node::tagged(self : Node, tag : String) -> Node {
  { ..self, tag: Some(tag), }
}

///|
/// This node, written in flow style.
pub fn Node::in_flow(self : Node, flow : Bool) -> Node {
  { ..self, flow, }
}

///|
/// This node, with the comments written around it.
pub fn Node::commented(
  self : Node,
  before~ : Array[String],
  after~ : String,
) -> Node {
  { ..self, before, after: Some(after), }
}

///|
/// This node, written in a particular scalar style.
pub fn Node::styled(self : Node, style : ScalarStyle) -> Node {
  { ..self, style, }
}

///|
/// Whether two documents would be written the same way.
///
/// The comparison a round trip is: read, write, read again, and the second tree is
/// the first one. Positions are not in the tree, so this is equality of content.
pub fn Node::same(self : Node, other : Node) -> Bool {
  if self.text != other.text ||
    self.style != other.style ||
    self.flow != other.flow ||
    self.anchor != other.anchor ||
    self.tag != other.tag ||
    self.before != other.before ||
    self.after != other.after ||
    self.explicit != other.explicit ||
    self.closed != other.closed {
    return false
  }
  match (self.kind, other.kind) {
    (Null, Null) => true
    (Alias(a), Alias(b)) => a == b
    (Bool(a), Bool(b)) => a == b
    (Number(a), Number(b)) => a == b
    (Str(a), Str(b)) => a == b
    (Sequence(a), Sequence(b)) =>
      a.length() == b.length() &&
      ({
        let mut ok = true
        for i = 0; i < a.length(); i = i + 1 {
          if !a[i].same(b[i]) {
            ok = false
          }
        }
        ok
      })
    (Mapping(a), Mapping(b)) =>
      a.length() == b.length() &&
      ({
        let mut ok = true
        for i = 0; i < a.length(); i = i + 1 {
          if !a[i].0.same(b[i].0) || !a[i].1.same(b[i].1) {
            ok = false
          }
        }
        ok
      })
    _ => false
  }
}

// -- reading ------------------------------------------------------------------

///|
/// The comment text at the cursor, without its `#`, or the empty string.
fn key_string(value : Json) -> String {
  match value {
    String(s) => s
    Number(n, ..) => n.to_string()
    True => "true"
    False => "false"
    Null => "null"
    _ => @moonjson.dumps(value)
  }
}

///|
/// The `Json` this document denotes, with its aliases expanded.
pub fn Node::to_json(self : Node) -> Json {
  self.to_json_with(Map([]))
}

///|
/// The `Json` this node denotes, resolving aliases through `anchors`.
fn Node::to_json_with(self : Node, anchors : Map[String, Json]) -> Json {
  let value = match self.kind {
    Null => Json::null()
    Bool(b) => Json::boolean(b)
    Number(n) => Json::number(n)
    Str(s) => Json::string(s)
    Alias(name) =>
      match anchors.get(name) {
        Some(v) => v
        None => Json::null()
      }
    Sequence(items) => {
      let out : Array[Json] = []
      for item in items {
        out.push(item.to_json_with(anchors))
      }
      Json::array(out)
    }
    Mapping(pairs) => {
      let out : Map[String, Json] = Map([])
      for pair in pairs {
        let k = key_string(pair.0.to_json_with(anchors))
        out[k] = pair.1.to_json_with(anchors)
      }
      Json::object(out)
    }
  }
  match self.anchor {
    Some(name) => {
      anchors[name] = value
      value
    }
    None => value
  }
}

///|
/// A tree for a `Json` value: the document a program would write for it.
pub fn Node::of_json(value : Json) -> Node {
  match value {
    Null => Node::of_kind(Null, "")
    True => Node::of_kind(Bool(true), "true")
    False => Node::of_kind(Bool(false), "false")
    Number(n, ..) => Node::of_kind(Number(n), n.to_string())
    String(s) => Node::of_kind(Str(s), s)
    Array(items) => Node::seq(items.map(fn(item) { Node::of_json(item) }))
    Object(fields) =>
      Node::map(
        fields
        .to_array()
        .map(fn(pair) {
          (Node::of_kind(Str(pair.0), pair.0), Node::of_json(pair.1))
        }),
      )
  }
}
