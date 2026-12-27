///|
/// Clamp a YAML alias expansion budget to `[0, 10000]`.
pub fn clamp_alias_budget(
  n : Int32,
) -> Int32 where {
  proof_ensure: r => valid_alias_budget(r),
} {
  if n < 0 {
    0
  } else if n > 10000 {
    10000
  } else {
    n
  }
}

///|
/// Compute the remaining indentation columns from `col` to `limit`.
pub fn remaining_indent_cols(
  col : Int32,
  limit : Int32,
) -> Int32 where {
  proof_require: col >= 0 && limit >= 0 && col <= limit,
  proof_ensure: r => r >= 0 && col + r == limit,
} {
  limit - col
}

///|
/// Verify that a YAML 1.x minor version lies in `[0, 2]`.
pub fn valid_yaml_minor(
  minor : Int32,
) -> Bool where {
  proof_require: minor >= 0 && minor <= 2,
  proof_ensure: r => r,
} {
  minor >= 0 && minor <= 2
}

///|
/// Monotonic alias expansion budget accounting: spending `delta` nodes never
/// decreases usage, never overflows past `limit`, and conserves the delta.
pub fn spend_alias_budget(
  used : Int32,
  delta : Int32,
  limit : Int32,
) -> Int32 where {
  proof_require: used >= 0 &&
  delta >= 0 &&
  limit >= 0 &&
  used <= limit &&
  delta <= limit - used,
  proof_ensure: r => budget_conserved(used, delta, r, limit),
} {
  used + delta
}

///|
/// Block indentation stack push preserves strict monotonic increase.
pub fn push_indent_col(
  top : Int32,
  next : Int32,
) -> Int32 where {
  proof_require: top >= -1 && next > top && next <= 4096,
  proof_ensure: r => r > top && r >= 0 && r <= 4096,
} {
  next
}

///|
/// CST byte span length is non-negative, ordered, and bounded by input length.
pub fn valid_cst_span(
  start : Int32,
  stop : Int32,
  len : Int32,
) -> Int32 where {
  proof_require: start >= 0 && stop >= start && stop <= len,
  proof_ensure: r => r >= 0 && start + r == stop && stop <= len,
} {
  stop - start
}
