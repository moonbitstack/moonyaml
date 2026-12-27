// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// A single streaming YAML event produced by [`EventReader`] or consumed by
/// [`EventWriter`].
#non_exhaustive
pub(all) enum Event {
  /// Beginning of a YAML stream.
  StreamStart(@moonyaml.At)
  /// End of a YAML stream.
  StreamEnd(@moonyaml.At)
  /// Beginning of a document (`explicit` is `true` if opened with `---`).
  DocStart(at~ : @moonyaml.At, explicit~ : Bool)
  /// End of a document (`explicit` is `true` if closed with `...`).
  DocEnd(at~ : @moonyaml.At, explicit~ : Bool)
  /// Scalar value with preserved style, anchor, and tag.
  Scalar(
    at~ : @moonyaml.At,
    value~ : String,
    style~ : @moonyaml.ScalarStyle,
    anchor~ : String?,
    tag~ : String?,
  )
  /// Alias reference `*name`.
  Alias(at~ : @moonyaml.At, name~ : String)
  /// Start of a sequence (`flow` distinguishes `[]` from block `-`).
  SeqStart(at~ : @moonyaml.At, flow~ : Bool, anchor~ : String?, tag~ : String?)
  /// End of a sequence.
  SeqEnd(@moonyaml.At)
  /// Start of a mapping (`flow` distinguishes `{}` from block `k: v`).
  MapStart(at~ : @moonyaml.At, flow~ : Bool, anchor~ : String?, tag~ : String?)
  /// End of a mapping.
  MapEnd(@moonyaml.At)
}

///|
/// Source coordinate carried by this event.
pub fn Event::at(self : Event) -> @moonyaml.At {
  match self {
    StreamStart(at)
    | StreamEnd(at)
    | SeqEnd(at)
    | MapEnd(at)
    | DocStart(at~, ..)
    | DocEnd(at~, ..)
    | Scalar(at~, ..)
    | Alias(at~, ..)
    | SeqStart(at~, ..)
    | MapStart(at~, ..) => at
  }
}
