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
