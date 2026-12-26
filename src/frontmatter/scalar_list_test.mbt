///|
test "scalar_as_list reads one scalar string as a one-item list" {
  let fm = @frontmatter.parse(
    "---\ntags: research, notes\ntopics: solo\ncount: 3\n---\nBody\n",
  ).unwrap()
  let tags = fm.scalar_as_list("tags")
  // The value is never split, and other fields are untouched.
  assert_true(
    tags.fields.get("tags") is Some(FArray([FStr("research, notes")])),
  )
  assert_true(tags.fields.get("topics") is Some(FStr("solo")))
  assert_eq(tags.field_line("tags"), Some(2))
  assert_eq(tags.body, "Body\n")
  // The parse result itself is not mutated.
  assert_true(fm.fields.get("tags") is Some(FStr("research, notes")))
  // Lists, other scalar types and absent fields are left for the schema.
  assert_true(fm.scalar_as_list("count").fields.get("count") is Some(FInt(3)))
  assert_true(fm.scalar_as_list("missing").fields.get("missing") is None)
  // An empty property is not an empty tag.
  let empty = @frontmatter.parse("---\ntags:\n---\n").unwrap()
  assert_true(empty.scalar_as_list("tags").fields.get("tags") is Some(FStr("")))
  let listed = @frontmatter.parse("+++\ntags = [\"a\"]\n+++\n").unwrap()
  assert_true(
    listed.scalar_as_list("tags").fields.get("tags")
    is Some(FArray([FStr("a")])),
  )
}
