///|
test "YAML rejects unsupported nesting, malformed quoted nodes, and block scalars" {
  for
    fields in [
      "title: Note\nauthor:\n  title: Dr.", "title: Note\nauthor:\n  draft: true",
      "title: Note\nauthor: {title: Dr.}", "!!str title: Note", "title: &saved Note",
      "title: Note\nauthors: [{name: Ada}]", "title: Note\nauthors:\n  - name: Ada",
      "tags:\n  - one\n    - two", "description: >-", "description: |", "title: \"unfinished",
      "title: \"finished\" trailing", "tags: ['finished' trailing]", "title: \"unknown \\q escape\"",
    ] {
    assert_true(
      @frontmatter.parse("---\n" + fields + "\n---\n") is Err(_),
      msg=fields,
    )
  }
}

///|
test "quoted keys share identity and double-quoted Unicode and hex escapes decode" {
  let fields = @frontmatter.parse(
      "---\n\"title\": \"\\u00e9 \\x41 🌿\"\n'odd: key': test\n---\n",
    ).unwrap().fields
  assert_true(fields.get("title") is Some(@frontmatter.FStr("é A 🌿")))
  assert_true(fields.get("odd: key") is Some(@frontmatter.FStr("test")))
  assert_true(
    @frontmatter.parse("---\ndraft: true\n\"dr\\u0061ft\": false\n---\n")
    is Err("line 2: duplicate draft field"),
  )
}
