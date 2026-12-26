///|
test "Int bounds and values compare exactly across the 64-bit range" {
  let schema : @schema.Schema = {
    name: "events",
    fields: [
      {
        name: "created",
        field_type: TInt(Some(1000000000000L), Some(9223372036854775807L)),
        required: true,
      },
      {
        name: "offset",
        field_type: TOptional(TInt(None, None)),
        required: false,
      },
    ],
  }
  let ok = @frontmatter.parse(
    "---\ncreated: 1765929600000\noffset: -9223372036854775808\n---\n",
  ).unwrap()
  assert_eq(@schema.validate(ok, schema).length(), 0)
  // 2^53 + 1 is below the bound by one: a double comparison would accept it.
  let edge : @schema.Schema = {
    name: "edge",
    fields: [
      {
        name: "n",
        field_type: TInt(Some(9007199254740994L), None),
        required: true,
      },
    ],
  }
  let below = @frontmatter.parse("---\nn: 9007199254740993\n---\n").unwrap()
  assert_eq(@schema.validate(below, edge).map(e => e.message), [
    "expected Int in range [9007199254740994, ∞), got: 9007199254740993",
  ])
}
