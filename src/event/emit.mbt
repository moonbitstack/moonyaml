// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
priv enum Ctx {
  Seq(Int32)
  MapKey(Int32)
  MapVal(Int32)
}

///|
/// Push-based streaming YAML event writer.
struct EventWriter {
  buf : StringBuilder
  indent : Int32
  stack : Array[Ctx]
  mut depth : Int32
}

///|
/// Create a streaming event writer with the given indentation width.
pub fn EventWriter::new(indent~ : Int32 = 2) -> EventWriter {
  { buf: StringBuilder(), indent, stack: [], depth: 0, }
}

///|
/// Emit one [`Event`] directly into the output buffer.
pub fn EventWriter::emit(self : EventWriter, event : Event) -> Unit {
  match event {
    StreamStart(_) | StreamEnd(_) => ()
    DocStart(explicit~, ..) => if explicit { self.buf.write_string("---\n") }
    DocEnd(explicit~, ..) => if explicit { self.buf.write_string("...\n") }
    Scalar(value~, style~, anchor~, tag~, ..) => {
      let rendered = format_props(anchor, tag) + format_scalar(value, style)
      self.write_value(rendered)
    }
    Alias(name~, ..) => self.write_value("*" + name)
    SeqStart(anchor~, tag~, ..) => {
      let props = format_props(anchor, tag)
      if props.length() > 0 {
        self.write_prefix()
        self.buf.write_string(props.trim_end().to_owned())
        self.buf.write_char('\n')
      } else {
        self.open_nested()
      }
      let col = self.depth * self.indent
      self.depth = self.depth + 1
      self.stack.push(Seq(col))
    }
    SeqEnd(_) => {
      if self.stack.length() > 0 {
        let _ = self.stack.pop()
      }
      if self.depth > 0 {
        self.depth = self.depth - 1
      }
      self.finish_container()
    }
    MapStart(anchor~, tag~, ..) => {
      let props = format_props(anchor, tag)
      if props.length() > 0 {
        self.write_prefix()
        self.buf.write_string(props.trim_end().to_owned())
        self.buf.write_char('\n')
      } else {
        self.open_nested()
      }
      let col = self.depth * self.indent
      self.depth = self.depth + 1
      self.stack.push(MapKey(col))
    }
    MapEnd(_) => {
      if self.stack.length() > 0 {
        let _ = self.stack.pop()
      }
      if self.depth > 0 {
        self.depth = self.depth - 1
      }
      self.finish_container()
    }
  }
}

///|
/// Return the serialized YAML stream written so far.
pub fn EventWriter::finish(self : EventWriter) -> String {
  self.buf.to_string()
}

///|
fn EventWriter::open_nested(self : EventWriter) -> Unit {
  if self.stack.length() == 0 {
    return
  }
  let top = self.stack[self.stack.length() - 1]
  match top {
    Seq(col) => {
      write_spaces(self.buf, col)
      self.buf.write_string("-\n")
    }
    MapVal(_) => self.buf.write_char('\n')
    MapKey(_) => ()
  }
}

///|
fn EventWriter::write_prefix(self : EventWriter) -> Unit {
  if self.stack.length() == 0 {
    return
  }
  let top = self.stack[self.stack.length() - 1]
  match top {
    Seq(col) => {
      write_spaces(self.buf, col)
      self.buf.write_string("- ")
    }
    MapKey(col) => write_spaces(self.buf, col)
    MapVal(_) => self.buf.write_char(' ')
  }
}

///|
fn EventWriter::write_value(self : EventWriter, text : String) -> Unit {
  if self.stack.length() == 0 {
    self.buf.write_string(text)
    self.buf.write_char('\n')
    return
  }
  let idx = self.stack.length() - 1
  match self.stack[idx] {
    Seq(col) => {
      write_spaces(self.buf, col)
      self.buf.write_string("- ")
      self.buf.write_string(text)
      self.buf.write_char('\n')
    }
    MapKey(col) => {
      write_spaces(self.buf, col)
      self.buf.write_string(text)
      self.buf.write_char(':')
      self.stack[idx] = MapVal(col)
    }
    MapVal(col) => {
      self.buf.write_char(' ')
      self.buf.write_string(text)
      self.buf.write_char('\n')
      self.stack[idx] = MapKey(col)
    }
  }
}

///|
fn EventWriter::finish_container(self : EventWriter) -> Unit {
  if self.stack.length() == 0 {
    return
  }
  let idx = self.stack.length() - 1
  match self.stack[idx] {
    MapVal(col) => self.stack[idx] = MapKey(col)
    _ => ()
  }
}

///|
fn format_props(anchor : String?, tag : String?) -> String {
  let out = StringBuilder()
  match anchor {
    Some(a) => {
      out.write_char('&')
      out.write_string(a)
      out.write_char(' ')
    }
    None => ()
  }
  match tag {
    Some(t) => {
      out.write_string(t)
      out.write_char(' ')
    }
    None => ()
  }
  out.to_string()
}

///|
fn format_scalar(value : String, style : @moonyaml.ScalarStyle) -> String {
  match style {
    Single => "'" + value.replace_all(old="'", new="''") + "'"
    Double => "\"" + escape_double(value) + "\""
    _ => value
  }
}

///|
fn escape_double(s : String) -> String {
  let out = StringBuilder()
  for c in s {
    match c {
      '"' => out.write_string("\\\"")
      '\\' => out.write_string("\\\\")
      '\n' => out.write_string("\\n")
      '\r' => out.write_string("\\r")
      '\t' => out.write_string("\\t")
      _ => out.write_char(c)
    }
  }
  out.to_string()
}

///|
fn write_spaces(out : StringBuilder, n : Int32) -> Unit {
  for _ in 0..<n {
    out.write_char(' ')
  }
}
