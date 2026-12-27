// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "Flavor::resolve and Style::resolve follow Preset < Config < Flat" {
  let cfg = Flavor::resolve(depth=120, duplicates=Reject)
  assert_eq(cfg.depth, 120)
  assert_eq(cfg.duplicates, Reject)
  assert_eq(cfg.budget, budget)
  let overridden = Flavor::resolve(flavor=cfg, depth=64, wins=Extra)
  assert_eq(overridden.depth, 64)
  assert_eq(overridden.duplicates, Reject)
  let base_wins = Flavor::resolve(flavor=cfg, depth=64, wins=Base)
  assert_eq(base_wins.depth, 120)
  let st = Style::resolve(indent=4, sort=true)
  assert_eq(st.indent, 4)
  assert_eq(st.sort, true)
  assert_eq(st.width, width)
  let st2 = Style::resolve(base_style=st, indent=2, wins=Extra)
  assert_eq(st2.indent, 2)
  assert_eq(st2.sort, true)
}

///|
test "failsafe keeps every scalar as string and json_schema rejects ambiguous plain scalars" {
  let fs = loads("a: true\nb: 123\nc: null\n"[:], schema=failsafe)
  assert_eq(fs.stringify(), "{\"a\":\"true\",\"b\":\"123\",\"c\":\"null\"}")
  let js_ok = loads(
    "\"a\": true\n\"b\": 42\n\"c\": null\n\"d\": \"hello\"\n"[:],
    schema=json_schema,
  )
  assert_eq(
    js_ok.stringify(),
    "{\"a\":true,\"b\":42,\"c\":null,\"d\":\"hello\"}",
  )
  let ambiguous = try {
    let _ = loads("\"a\": hello\n"[:], schema=json_schema)
    false
  } catch {
    Disallowed(_, _) => true
    _ => false
  }
  assert_eq(ambiguous, true)
}

///|
test "billion laughs bomb hits budget Exceeded immediately" {
  let bomb = "a: &a [lol, lol, lol, lol, lol, lol, lol, lol, lol]\n" +
    "b: &b [*a, *a, *a, *a, *a, *a, *a, *a, *a]\n" +
    "c: &c [*b, *b, *b, *b, *b, *b, *b, *b, *b]\n" +
    "d: &d [*c, *c, *c, *c, *c, *c, *c, *c, *c]\n" +
    "e: &e [*d, *d, *d, *d, *d, *d, *d, *d, *d]\n" +
    "f: &f [*e, *e, *e, *e, *e, *e, *e, *e, *e]\n" +
    "g: &g [*f, *f, *f, *f, *f, *f, *f, *f, *f]\n" +
    "h: &h [*g, *g, *g, *g, *g, *g, *g, *g, *g]\n" +
    "i: &i [*h, *h, *h, *h, *h, *h, *h, *h, *h]\n"
  let refused = try {
    let _ = loads(bomb[:], flavor=Flavor::new(budget=10_000))
    false
  } catch {
    Exceeded(limit~, got~, ..) => limit == 10_000 && got > 10_000
    _ => false
  }
  assert_eq(refused, true)
}

///|
test "self-referential anchor is refused" {
  let refused = try {
    let _ = loads("a: &self\n  child: *self\n"[:])
    false
  } catch {
    BadAnchor(_, _) => true
    _ => false
  }
  assert_eq(refused, true)
}

///|
test "max_bytes guard refuses oversized input with Exceeded" {
  let refused = try {
    let _ = loads("a: 1234567890\n"[:], flavor=Flavor::new(max_bytes=5))
    false
  } catch {
    Exceeded(limit~, ..) => limit == 5
    _ => false
  }
  assert_eq(refused, true)
}

///|
test "surgical CST edit API updates one line without disturbing comments" {
  let doc = parse(
    "# header\nservice:\n  # target image\n  image: app:v1 # pinned\n  replicas: 3\n"[:],
  )
  assert_eq(doc["service"].unwrap()["replicas"].unwrap().text, "3")
  assert_eq(doc.get_path(["service", "image"][:]).unwrap().text, "app:v1")
  assert_eq(doc.set_path(["service", "image"][:], Node::scalar("app:v2")), true)
  let out = emit(doc)
  assert_eq(
    out, "# header\nservice:\n  # target image\n  image: app:v2 # pinned\n  replicas: 3\n",
  )
  let _ = doc.upsert_path(["service", "env", "MODE"][:], Node::scalar("prod"))
  assert_eq(doc.get_path(["service", "env", "MODE"][:]).unwrap().text, "prod")
  assert_eq(doc.rename_key(["service"][:], "replicas", "count"), true)
  assert_eq(doc.get_path(["service", "count"][:]).unwrap().text, "3")
  assert_eq(doc.remove_path(["service", "env"][:]), true)
  assert_eq(doc.get_path(["service", "env"][:]) is None, true)
}

///|
test "surgical edit on 200-line commented YAML changes exactly one line" {
  let sb = StringBuilder()
  sb.write_string("items:\n")
  for i = 0; i < 100; i = i + 1 {
    sb.write_string("  # comment for entry \{i}\n")
    sb.write_string("  k\{i}: v\{i}\n")
  }
  let src = sb.to_string()
  let doc = parse(src[:])
  assert_eq(doc.set_path(["items", "k50"][:], Node::scalar("UPDATED")), true)
  let updated = emit(doc)
  let before = src.split("\n").collect()
  let after = updated.split("\n").collect()
  assert_eq(before.length(), after.length())
  let mut diffs = 0
  for i = 0; i < before.length(); i = i + 1 {
    if before[i] != after[i] {
      diffs = diffs + 1
    }
  }
  assert_eq(diffs, 1)
}
