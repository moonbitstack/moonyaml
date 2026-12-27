// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
test "EventReader and EventWriter round-trip a document" {
  let src = "a: 1\nb:\n  - x\n  - y\n"
  let events = EventReader::new(src[:]).collect()
  let writer = EventWriter::new()
  for ev in events {
    writer.emit(ev)
  }
  let out = writer.finish()
  assert_eq(
    @moonyaml.loads(out[:]).stringify(),
    @moonyaml.loads(src[:]).stringify(),
  )
}

///|
test "EventReader streams 10000 concatenated documents lazily" {
  let sb = StringBuilder()
  for i = 0; i < 10_000; i = i + 1 {
    sb.write_string("---\n")
    sb.write_string("id: \{i}\n")
  }
  let src = sb.to_string()
  let reader = EventReader::new(src[:])
  let mut docs = 0
  while true {
    match reader.next() {
      Some(DocStart(..)) => docs = docs + 1
      Some(_) => ()
      None => break
    }
  }
  assert_eq(docs, 10_000)
}
