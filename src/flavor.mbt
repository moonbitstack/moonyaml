// Copyright 2026 Leo Cheng
// SPDX-License-Identifier: Apache-2.0

///|
/// What to do when a mapping names the same key twice.
#derive(Eq, Debug)
pub(all) enum Duplicates {
  /// The last value written for a key is the one the mapping has.
  Last
  /// The first value written for a key is the one the mapping has.
  First
  /// A repeated key is refused, with the position of the second one.
  Reject
}

///|
pub extend Duplicates with Debug::{to_repr}

///|
pub extend Duplicates with Eq::{not_equal, equal}

///|
/// How a document is read: the limits, and what to do with a duplicate key.
#derive(Eq, Debug)
pub(all) struct Flavor {
  /// How deep a document may nest. See [`depth`].
  depth : Int32
  /// What a key written twice means. See [`Duplicates`].
  duplicates : Duplicates
  /// Whether an alias may be resolved at all.
  aliases : Bool
  /// How many nodes the aliases of one document may expand to. See [`budget`].
  budget : Int32
  /// Maximum input size in code units or bytes (`<= 0` disables the check).
  max_bytes : Int32
}

///|
pub extend Flavor with Debug::{to_repr}

///|
pub extend Flavor with Eq::{not_equal, equal}

///|
/// How deep a document may nest.
pub let depth : Int32 = 500

///|
/// How many nodes the aliases in one document may expand to.
pub let budget : Int32 = 10_000_000

///|
/// Maximum input size allowed by [`strict`].
pub let max_bytes : Int32 = 64 * 1024 * 1024

///|
/// The preset: refuse what is ambiguous, take the last of a repeated key,
/// expand aliases within the budget.
pub let strict : Flavor = {
  depth,
  duplicates: Last,
  aliases: true,
  budget,
  max_bytes,
}

///|
/// A flavor by name, every knob with the preset's value.
pub fn Flavor::new(
  depth~ : Int32 = depth,
  duplicates~ : Duplicates = Last,
  aliases~ : Bool = true,
  budget~ : Int32 = budget,
  max_bytes~ : Int32 = max_bytes,
) -> Flavor {
  { depth, duplicates, aliases, budget, max_bytes, }
}

///|
/// Three-layer knob arbitration for [`Flavor`]: Preset < Config < Flat.
#callsite(autofill(loc))
pub fn Flavor::resolve(
  flavor? : Flavor,
  depth? : Int32,
  duplicates? : Duplicates,
  aliases? : Bool,
  budget? : Int32,
  max_bytes? : Int32,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[Flavor] = Ignore,
  loc~ : SourceLoc,
) -> Flavor {
  let merge = @moonknob.Merge::new(wins)
  let base = match flavor {
    Some(f) => f
    None => strict
  }
  let merged : Flavor = {
    depth: merge.pick("depth", base.depth, depth),
    duplicates: merge.pick("duplicates", base.duplicates, duplicates),
    aliases: merge.pick("aliases", base.aliases, aliases),
    budget: merge.pick("budget", base.budget, budget),
    max_bytes: merge.pick("max_bytes", base.max_bytes, max_bytes),
  }
  clash.settle(base, merged, merge.names().to_owned(), "Flavor::resolve", loc~)
}

///|
/// How a collection is laid out.
#derive(Eq, Debug)
pub(all) enum Layout {
  /// One entry per line, indented.
  Block
  /// `{a: 1}` and `[1, 2]`, which is JSON's own shape.
  Flow
  /// Flow for a collection of scalars that fits in one line, block otherwise.
  Auto
}

///|
pub extend Layout with Debug::{to_repr}

///|
pub extend Layout with Eq::{not_equal, equal}

///|
/// Which quote a string gets when it needs one.
#derive(Eq, Debug)
pub(all) enum Quotes {
  /// Quote only a string that would otherwise read as something else.
  Minimal
  /// Every string that has to be quoted gets `'`.
  Single
  /// Every string that has to be quoted gets `"`, escapes and all.
  Double
}

///|
pub extend Quotes with Debug::{to_repr}

///|
pub extend Quotes with Eq::{not_equal, equal}

///|
/// How a document is written.
#derive(Eq, Debug)
pub(all) struct Style {
  /// Spaces per level.
  indent : Int32
  /// The column past which a collection is no longer written on one line.
  width : Int32
  /// How a collection is laid out. See [`Layout`].
  layout : Layout
  /// Which quote a string gets when it needs one. See [`Quotes`].
  quotes : Quotes
  /// Whether a repeated subtree is emitted with `&a0` and `*a0`.
  anchors : Bool
  /// Whether mapping keys are written in sorted order.
  sort : Bool
}

///|
pub extend Style with Debug::{to_repr}

///|
pub extend Style with Eq::{not_equal, equal}

///|
/// How much a nested level is indented.
pub let indent : Int32 = 2

///|
/// The column a writer folds at.
pub let width : Int32 = 80

///|
/// The preset: two-space block style, folded at 80 columns, minimal quotes.
pub let style : Style = {
  indent,
  width,
  layout: Block,
  quotes: Minimal,
  anchors: true,
  sort: false,
}

///|
/// The same document, all in flow style — the form JSON shares.
pub let flow : Style = { ..style, layout: Flow, anchors: false, }

///|
/// A style by name, every knob with the preset's value.
pub fn Style::new(
  indent~ : Int32 = indent,
  width~ : Int32 = width,
  layout~ : Layout = Block,
  quotes~ : Quotes = Minimal,
  anchors~ : Bool = true,
  sort~ : Bool = false,
) -> Style {
  { indent, width, layout, quotes, anchors, sort, }
}

///|
/// Three-layer knob arbitration for [`Style`]: Preset < Config < Flat.
#callsite(autofill(loc))
pub fn Style::resolve(
  base_style? : Style,
  indent? : Int32,
  width? : Int32,
  layout? : Layout,
  quotes? : Quotes,
  anchors? : Bool,
  sort? : Bool,
  wins~ : @moonknob.Wins = Extra,
  clash~ : @moonknob.OnClash[Style] = Ignore,
  loc~ : SourceLoc,
) -> Style {
  let merge = @moonknob.Merge::new(wins)
  let base = match base_style {
    Some(s) => s
    None => style
  }
  let merged : Style = {
    indent: merge.pick("indent", base.indent, indent),
    width: merge.pick("width", base.width, width),
    layout: merge.pick("layout", base.layout, layout),
    quotes: merge.pick("quotes", base.quotes, quotes),
    anchors: merge.pick("anchors", base.anchors, anchors),
    sort: merge.pick("sort", base.sort, sort),
  }
  clash.settle(base, merged, merge.names().to_owned(), "Style::resolve", loc~)
}
