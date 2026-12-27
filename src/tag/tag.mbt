// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Open extension contract for constructing and representing tagged YAML nodes.
///
/// Third-party callers implement `TagResolver` and register it with
/// [`TagRegistry`] to support custom domain tags (such as `!env`, `!Ref`,
/// `!Sub`) or standard YAML extension tags without modifying `moonyaml`.
pub(open) trait TagResolver {
  /// Construct a resolved node for `tag`, or return `None` to decline.
  fn resolve_node(Self, tag : String, node : @moonyaml.Node, at : @moonyaml.At) -> @moonyaml.Node? raise @moonyaml.Refused
  /// Represent a node back as `(tag, raw_node)`, or return `None` to decline.
  fn represent_node(Self, node : @moonyaml.Node) -> (String, @moonyaml.Node)?
}

///|
/// Registry mapping YAML tags to [`TagResolver`] implementations.
pub struct TagRegistry {
  resolvers : Map[String, &TagResolver]
  order : Array[(String, &TagResolver)]
}

///|
/// Create an empty [`TagRegistry`].
pub fn TagRegistry::new() -> TagRegistry {
  { resolvers: Map([]), order: [], }
}

///|
/// Create a [`TagRegistry`] preloaded with standard YAML extension tags:
/// `!!binary`, `!!set`, `!!omap`, and `!!pairs`.
pub fn TagRegistry::with_standard() -> TagRegistry {
  let reg = TagRegistry::new()
  let bin : BinaryTag = BinaryTag::{ }
  let set : SetTag = SetTag::{ }
  let omap : OmapTag = OmapTag::{ }
  let pairs : PairsTag = PairsTag::{ }
  reg.register("tag:yaml.org,2002:binary", bin)
  reg.register("!!binary", bin)
  reg.register("tag:yaml.org,2002:set", set)
  reg.register("!!set", set)
  reg.register("tag:yaml.org,2002:omap", omap)
  reg.register("!!omap", omap)
  reg.register("tag:yaml.org,2002:pairs", pairs)
  reg.register("!!pairs", pairs)
  reg
}

///|
/// Register a resolver for `tag` (overwriting any previous binding for `tag`).
pub fn TagRegistry::register(
  self : TagRegistry,
  tag : String,
  resolver : &TagResolver,
) -> Unit {
  self.resolvers[tag] = resolver
  self.order.push((tag, resolver))
}

///|
/// Resolve a single node's tag through the registry, leaving untagged or
/// unrecognized nodes intact.
pub fn TagRegistry::resolve(
  self : TagRegistry,
  node : @moonyaml.Node,
  at~ : @moonyaml.At = { at: 0, line: 1, column: 1, },
) -> @moonyaml.Node raise @moonyaml.Refused {
  match node.tag {
    Some(tag) =>
      match self.resolvers.get(tag) {
        Some(resolver) =>
          match resolver.resolve_node(tag, node, at) {
            Some(resolved) => resolved
            None => node
          }
        None => node
      }
    None => node
  }
}

///|
/// Recursively resolve tags across an entire CST `Node` tree.
pub fn TagRegistry::resolve_all(
  self : TagRegistry,
  node : @moonyaml.Node,
  at~ : @moonyaml.At = { at: 0, line: 1, column: 1, },
) -> @moonyaml.Node raise @moonyaml.Refused {
  let walked = match node.kind {
    Sequence(items) => {
      let out : Array[@moonyaml.Node] = []
      for item in items {
        out.push(self.resolve_all(item, at~))
      }
      { ..node, kind: Sequence(out), }
    }
    Mapping(pairs) => {
      let out : Array[(@moonyaml.Node, @moonyaml.Node)] = []
      for pair in pairs {
        out.push((self.resolve_all(pair.0, at~), self.resolve_all(pair.1, at~)))
      }
      { ..node, kind: Mapping(out), }
    }
    _ => node
  }
  self.resolve(walked, at~)
}

///|
/// Represent a node using the first registered resolver that claims it.
pub fn TagRegistry::represent(
  self : TagRegistry,
  node : @moonyaml.Node,
) -> @moonyaml.Node {
  for entry in self.order {
    match entry.1.represent_node(node) {
      Some((tag, raw)) => return { ..raw, tag: Some(tag), }
      None => ()
    }
  }
  node
}

///|
/// Standard YAML `!!binary` tag validator/codec backed by `moonbase/base64`.
#derive(Default, Eq)
pub(all) struct BinaryTag {}

///|
pub fn BinaryTag::decode_bytes(
  text : StringView,
  at~ : @moonyaml.At = { at: 0, line: 1, column: 1, },
) -> Bytes raise @moonyaml.Refused {
  @base64.decode(text, whitespace=true) catch {
    _ => raise @moonyaml.Refused::BadTag(at, "tag:yaml.org,2002:binary")
  }
}

///|
pub fn BinaryTag::encode_bytes(data : BytesView) -> String {
  @base64.encode(data)
}

///|
pub impl TagResolver for BinaryTag with fn resolve_node(_self, tag, node, at) {
  if tag != "tag:yaml.org,2002:binary" && tag != "!!binary" {
    return None
  }
  match node.kind {
    Str(s) => {
      let _ = BinaryTag::decode_bytes(s[:], at~)
      Some(node)
    }
    _ => raise @moonyaml.Refused::BadTag(at, tag)
  }
}

///|
pub impl TagResolver for BinaryTag with fn represent_node(_self, _node) {
  None
}

///|
/// Standard YAML `!!set` tag: a mapping whose values are null.
#derive(Default, Eq)
pub(all) struct SetTag {}

///|
pub impl TagResolver for SetTag with fn resolve_node(_self, tag, node, at) {
  if tag != "tag:yaml.org,2002:set" && tag != "!!set" {
    return None
  }
  match node.kind {
    Mapping(pairs) => {
      for pair in pairs {
        match pair.1.kind {
          Null => ()
          _ => raise @moonyaml.Refused::BadTag(at, tag)
        }
      }
      Some(node)
    }
    _ => raise @moonyaml.Refused::BadTag(at, tag)
  }
}

///|
pub impl TagResolver for SetTag with fn represent_node(_self, _node) {
  None
}

///|
/// Standard YAML `!!omap` tag: a sequence of unique single-entry mappings.
#derive(Default, Eq)
pub(all) struct OmapTag {}

///|
pub impl TagResolver for OmapTag with fn resolve_node(_self, tag, node, at) {
  if tag != "tag:yaml.org,2002:omap" && tag != "!!omap" {
    return None
  }
  match node.kind {
    Sequence(items) => {
      let seen : Map[String, Bool] = Map([])
      for item in items {
        match item.kind {
          Mapping(pairs) if pairs.length() == 1 => {
            let k = pairs[0].0.text
            if seen.contains(k) {
              raise @moonyaml.Refused::Repeated(at, k)
            }
            seen[k] = true
          }
          _ => raise @moonyaml.Refused::BadTag(at, tag)
        }
      }
      Some(node)
    }
    _ => raise @moonyaml.Refused::BadTag(at, tag)
  }
}

///|
pub impl TagResolver for OmapTag with fn represent_node(_self, _node) {
  None
}

///|
/// Standard YAML `!!pairs` tag: a sequence of single-entry mappings.
#derive(Default, Eq)
pub(all) struct PairsTag {}

///|
pub impl TagResolver for PairsTag with fn resolve_node(_self, tag, node, at) {
  if tag != "tag:yaml.org,2002:pairs" && tag != "!!pairs" {
    return None
  }
  match node.kind {
    Sequence(items) => {
      for item in items {
        match item.kind {
          Mapping(pairs) if pairs.length() == 1 => ()
          _ => raise @moonyaml.Refused::BadTag(at, tag)
        }
      }
      Some(node)
    }
    _ => raise @moonyaml.Refused::BadTag(at, tag)
  }
}

///|
pub impl TagResolver for PairsTag with fn represent_node(_self, _node) {
  None
}
