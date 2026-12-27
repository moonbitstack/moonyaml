// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
struct RefTag {}

///|
impl TagResolver for RefTag with fn resolve_node(_self, tag, node, _at) {
  if tag != "!Ref" {
    return None
  }
  let open = String::from_array(['$', '{'])
  Some(@moonyaml.Node::scalar(open + node.text + "}").tagged("!Ref"))
}

///|
impl TagResolver for RefTag with fn represent_node(_self, node) {
  if node.text.has_prefix("${") && node.text.has_suffix("}") {
    let inner = node.text[2:node.text.length() - 1].to_owned()
    Some(("!Ref", @moonyaml.Node::scalar(inner)))
  } else {
    None
  }
}

///|
test "standard extension tags validate binary, set, omap, pairs" {
  let reg = TagRegistry::with_standard()
  let encoded = BinaryTag::encode_bytes(b"hello")
  let bin = @moonyaml.Node::scalar(encoded).tagged("tag:yaml.org,2002:binary")
  let _ = reg.resolve(bin)
  assert_eq(BinaryTag::decode_bytes(encoded[:]), b"hello")
  let bad_bin = @moonyaml.Node::scalar("!!!not-base64!!!").tagged("!!binary")
  let bad_ok = try {
    let _ = reg.resolve(bad_bin)
    false
  } catch {
    @moonyaml.Refused::BadTag(_, _) => true
    _ => false
  }
  assert_eq(bad_ok, true)
  let set_node = @moonyaml.Node::map([
    (@moonyaml.Node::scalar("a"), @moonyaml.Node::of_kind(Null, "")),
    (@moonyaml.Node::scalar("b"), @moonyaml.Node::of_kind(Null, "")),
  ]).tagged("!!set")
  let _ = reg.resolve(set_node)
  let omap_dup = @moonyaml.Node::seq([
    @moonyaml.Node::map([
      (@moonyaml.Node::scalar("a"), @moonyaml.Node::scalar("1")),
    ]),
    @moonyaml.Node::map([
      (@moonyaml.Node::scalar("a"), @moonyaml.Node::scalar("2")),
    ]),
  ]).tagged("!!omap")
  let dup_ok = try {
    let _ = reg.resolve(omap_dup)
    false
  } catch {
    @moonyaml.Refused::Repeated(_, "a") => true
    _ => false
  }
  assert_eq(dup_ok, true)
  let pairs_node = @moonyaml.Node::seq([
    @moonyaml.Node::map([
      (@moonyaml.Node::scalar("a"), @moonyaml.Node::scalar("1")),
    ]),
    @moonyaml.Node::map([
      (@moonyaml.Node::scalar("a"), @moonyaml.Node::scalar("2")),
    ]),
  ]).tagged("!!pairs")
  let _ = reg.resolve(pairs_node)
}

///|
test "custom TagResolver round-trips !Ref" {
  let reg = TagRegistry::new()
  reg.register("!Ref", RefTag::{ })
  let doc = @moonyaml.parse("bucket: !Ref MyBucket\n"[:])
  let resolved = reg.resolve_all(doc)
  assert_eq(resolved["bucket"].unwrap().text, "${MyBucket}")
  let back = reg.represent(resolved["bucket"].unwrap())
  assert_eq(back.tag, Some("!Ref"))
  assert_eq(back.text, "MyBucket")
}
