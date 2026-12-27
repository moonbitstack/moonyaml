// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// Where in the source something is: the offset in code units, and the line and
/// column a person counts from one.
#derive(Eq, Debug)
pub(all) struct At {
  /// The offset in code units from the start of the text.
  at : Int32
  /// The line, counting from one.
  line : Int32
  /// The column, counting from one.
  column : Int32
}

///|
pub impl Show for At with fn output(self, logger) {
  logger.write_string("\{self.line}:\{self.column}")
}

///|
pub extend At with Debug::{to_repr}

///|
pub extend At with Show::{to_string, output}

///|
pub extend At with Eq::{not_equal, equal}

///|
/// Why a document was refused.
///
/// Anything that cannot resolve to one reading is an error with a position,
/// never a guess.
#derive(Eq, Debug)
pub(all) suberror Refused {
  /// A character that cannot stand where it was written.
  Unexpected(At, Char)
  /// The text ends inside a document: a quote, a bracket or a block scalar that
  /// was never closed.
  Truncated(At)
  /// A double-quoted escape that is not one of §5.7's.
  BadEscape(At)
  /// A line indented to a column that lines up with nothing.
  BadIndent(At)
  /// A tag nobody has, or a node tagged as something it cannot be.
  BadTag(At, String)
  /// An alias naming an anchor that was not written before it, or a cycle.
  BadAnchor(At, String)
  /// A key written twice, under `duplicates: Reject`.
  Repeated(At, String)
  /// A second document where one was asked for.
  Trailing(At)
  /// Nesting past [`Flavor::depth`].
  TooDeep(At)
  /// Aliases or input size expanding past a [`Flavor`] limit.
  Exceeded(at~ : At, limit~ : Int32, got~ : Int32)
  /// Not UTF-8, from the byte entry points.
  BadUtf8(At)
  /// A construct this version or schema does not allow.
  Disallowed(At, String)
}

///|
pub impl Show for Refused with fn output(self, logger) {
  match self {
    Unexpected(at, c) => logger.write_string("\{at}: unexpected '\{c}'")
    Truncated(at) => logger.write_string("\{at}: ends mid-document")
    BadEscape(at) => logger.write_string("\{at}: not an escape")
    BadIndent(at) => logger.write_string("\{at}: indentation does not line up")
    BadTag(at, t) => logger.write_string("\{at}: unknown tag `\{t}`")
    BadAnchor(at, a) => logger.write_string("\{at}: no anchor named `\{a}`")
    Repeated(at, k) =>
      logger.write_string("\{at}: the key `\{k}` is written twice")
    Trailing(at) => logger.write_string("\{at}: trailing content")
    TooDeep(at) => logger.write_string("\{at}: nested too deep")
    Exceeded(at~, limit~, got~) =>
      logger.write_string("\{at}: expands to \{got} nodes, over \{limit}")
    BadUtf8(at) => logger.write_string("\{at}: not UTF-8")
    Disallowed(at, what) =>
      logger.write_string("\{at}: \{what} is not allowed here")
  }
}

///|
pub extend Refused with Debug::{to_repr}

///|
pub extend Refused with Show::{to_string, output}

///|
pub extend Refused with Eq::{not_equal, equal}

///|
/// Where the refusal happened.
pub fn Refused::at(self : Refused) -> At {
  match self {
    Unexpected(at, _)
    | Truncated(at)
    | BadEscape(at)
    | BadIndent(at)
    | BadTag(at, _)
    | BadAnchor(at, _)
    | Repeated(at, _)
    | Trailing(at)
    | TooDeep(at)
    | BadUtf8(at)
    | Disallowed(at, _) => at
    Exceeded(at~, ..) => at
  }
}
