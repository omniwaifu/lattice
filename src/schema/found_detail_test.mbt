///|
test "type errors name the value found and how to write vault mistakes" {
  let text : @schema.FieldType = TString(None, None)
  let schema : @schema.Schema = {
    name: "notes",
    fields: [
      { name: "tags", field_type: TOptional(TArray(text)), required: false, },
      { name: "aliases", field_type: TOptional(TArray(text)), required: false, },
      { name: "created", field_type: TOptional(text), required: false, },
      {
        name: "isbn",
        field_type: TOptional(TInt(None, None)),
        required: false,
      },
      { name: "rating", field_type: TOptional(text), required: false, },
      {
        name: "counts",
        field_type: TOptional(TArray(TInt(None, None))),
        required: false,
      },
    ],
  }
  let fm = @frontmatter.parse(
    "---\ntags: \"#note\"\naliases:\ncreated: 2023-09-12\nisbn: 12345678901234567890\nrating: 4.5\ncounts: many\n---\n",
  ).unwrap()
  let messages = @schema.validate(fm, schema).map(e => {
    e.field + ": " + e.message
  })
  for
    expected in [
      // Obsidian accepts a single tag; the schema needs a list.
      "tags: expected Array[String] but got incompatible value: found the text \"#note\"; write a list: [\"#note\"]",
      // An empty Obsidian property is an empty value, not an absent field.
       "aliases: expected Array[String] but got incompatible value: found an empty value; write [] or remove the field",
      "created: expected String but got incompatible value: found the date 2023-09-12; declare Date (YYYY-MM-DD values are parsed as dates even when double-quoted)",
      "isbn: expected Int but got incompatible value: found the text \"12345678901234567890\"; whole numbers outside the signed 64-bit range are read as text, so declare String",
      "rating: expected String but got incompatible value: found the number 4.5; quote it to keep it as text",
      // No list is suggested when a one-item list would still be invalid.
       "counts: expected Array[Int] but got incompatible value: found the text \"many\"",
    ] {
    assert_true(messages.contains(expected), msg=messages.join("\n"))
  }
  assert_eq(messages.length(), 6)
}

///|
test "found values are truncated to 30 characters and JSON-escaped" {
  let schema : @schema.Schema = {
    name: "notes",
    fields: [{ name: "count", field_type: TInt(None, None), required: true, }],
  }
  let fm = @frontmatter.parse(
    "---\ncount: \"a \\\"quoted\\\" value that runs well past thirty characters\"\n---\n",
  ).unwrap()
  assert_eq(
    @schema.validate(fm, schema)[0].message,
    "expected Int but got incompatible value: found the text \"a \\\"quoted\\\" value that runs wel...\"",
  )
}
