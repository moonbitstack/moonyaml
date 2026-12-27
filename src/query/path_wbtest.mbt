// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "query_nodes supports RFC 6901 pointer escapes and wildcard" {
  let doc = @moonyaml.parse(
    "\"a/b\": 1\n\"c~d\": 2\nitems:\n  - name: one # keep\n  - name: two\n"[:],
  )
  assert_eq(query_nodes(doc, "/a~1b")[0].text, "1")
  assert_eq(query_nodes(doc, "/c~0d")[0].text, "2")
  assert_eq(query_nodes(doc, "/items/0/name")[0].text, "one")
  let names = query_nodes(doc, "/items/*/name")
  assert_eq(names.length(), 2)
  assert_eq(names[0].text, "one")
  assert_eq(names[1].text, "two")
}

///|
test "apply_patch replaces matching paths while preserving comments" {
  let src = "# top\nitems:\n  - name: one # first\n  - name: two # second\n"
  let doc = @moonyaml.parse(src[:])
  let n = apply_patch(doc, "/items/*/name", @moonyaml.Node::scalar("same"))
  assert_eq(n, 2)
  let out = @moonyaml.emit(doc)
  assert_eq(
    out, "# top\nitems:\n  - name: same # first\n  - name: same # second\n",
  )
}
