///|
test "schema fields with spaces validate their exact frontmatter keys" {
  let config = publication_fixture("spaced_fields")
  defer publication_cleanup(config)
  @fs.write_string_to_file(
    config.collections_path.unwrap(),
    "[posts]\nschema = title:String, date:Date, creation date:Optional[String], review date:Optional[Date]\ndir = " +
    config.content_dir +
    "/posts\n",
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/alpha.md",
    "---\ntitle: Alpha\ndate: 2026-01-02\ncreation date: 2021-05-01 20:04\nreview date: 2026-03-04\n---\nAlpha.\n",
  )
  assert_eq(@builder.check(config).violations.length(), 0)
  let built = @builder.build(config, @cache.empty(config.output_dir))
  assert_eq(built.errors, 0)

  // Declaring one spaced key admits only that exact key and type.
  @fs.write_string_to_file(
    config.content_dir + "/posts/beta.md",
    "---\ntitle: Beta\ndate: 2026-02-03\nmodification date: today\ncreation_date: 2021\nreview date: soon\n---\nBeta.\n",
  )
  let messages = @builder.check(config).violations
    .filter(v => v.path.has_suffix("/posts/beta.md"))
    .map(v => v.message)
  assert_eq(messages.length(), 3)
  for
    prefix in [
      "creation_date: unrecognized field", "modification date: unrecognized field",
      "review date: expected Date",
    ] {
    assert_true(messages.iter().any(m => m.has_prefix(prefix)), msg=prefix)
  }
}
