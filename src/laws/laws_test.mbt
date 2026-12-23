///|
test "moonyaml formal laws" {
  assert_eq(@laws.clamp_alias_budget(-2), 0)
  assert_eq(@laws.clamp_alias_budget(50000), 10000)
  assert_eq(@laws.clamp_alias_budget(64), 64)
  assert_eq(@laws.remaining_indent_cols(4, 20), 16)
  assert_true(@laws.valid_yaml_minor(2))
}
