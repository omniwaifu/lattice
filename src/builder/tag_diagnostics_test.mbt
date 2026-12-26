///|
/// One authored mistake should produce one diagnostic. The tag catalog admits
/// only schema-valid notes, so a rejected note's own tags must not be reported
/// as dangling, and a mistyped tags field must not be reported twice.
fn tag_diagnostics_fixture(
  name : String,
  alpha : String,
) -> @builder.BuildConfig raise {
  let config = publication_fixture(name)
  @fs.write_string_to_file(
    config.collections_path.unwrap(),
    "[posts]\nschema = title:String,date:Date,tags:Optional[Array[String]]\ndir = " +
    config.content_dir +
    "/posts\n",
  )
  @fs.write_string_to_file(config.content_dir + "/posts/alpha.md", alpha)
  @fs.write_string_to_file(
    config.content_dir + "/posts/beta.md",
    "---\ntitle: Beta\ndate: 2026-02-03\ntags: [shared]\n---\nSee [[alpha]].\n",
  )
  config
}

///|
fn alpha_violations(result : @lint.LintResult) -> Array[@lint.LintViolation] {
  result.violations.filter(v => v.path.has_suffix("/posts/alpha.md"))
}

///|
fn alpha_build_errors(result : @builder.BuildResult) -> Array[String] {
  result.diagnostics
  .filter(d => {
    d.severity == @diagnostic.Error &&
    d.path.unwrap_or("").has_suffix("/posts/alpha.md")
  })
  .map(d => d.message)
}

///|
test "a schema error does not also report the note's own tags as dangling" {
  let config = tag_diagnostics_fixture(
    "schema_error_own_tags", "---\ntitle: Alpha\ndate: 2026-01-02\ncreated: 2024-01-01\ntags: [unique-alpha, shared]\n---\nAlpha.\n",
  )
  defer publication_cleanup(config)
  let violations = alpha_violations(@builder.check(config))
  assert_eq(violations.map(v => v.kind), [@lint.SchemaError])
  assert_true(violations[0].message.contains("created"))
  // Links to a schema-rejected note still resolve; only its own fields fail.
  assert_false(
    @builder.check(config).violations
    .iter()
    .any(v => {
      v.kind == @lint.BrokenWikilink || v.kind == @lint.DanglingTagReference
    }),
  )
  let errors = alpha_build_errors(
    @builder.build(config, @cache.empty(config.output_dir)),
  )
  assert_eq(errors.length(), 1)
  assert_true(errors[0].contains("created"))
}

///|
test "a scalar tags field is one tag" {
  let config = tag_diagnostics_fixture(
    "scalar_tags_one", "---\ntitle: Alpha\ndate: 2026-01-02\ntags: \"#note\"\n---\nAlpha.\n",
  )
  defer publication_cleanup(config)
  assert_eq(alpha_violations(@builder.check(config)).length(), 0)
  let result = @builder.build(config, @cache.empty(config.output_dir))
  assert_eq(alpha_build_errors(result).length(), 0)
  assert_true(
    @fs.read_file_to_string(config.output_dir + "/tags/note/index.html").contains(
      "/posts/alpha/",
    ),
  )
}

///|
test "a mistyped tags field is reported once" {
  let config = tag_diagnostics_fixture(
    "scalar_tags_once", "---\ntitle: Alpha\ndate: 2026-01-02\ntags: 42\n---\nAlpha.\n",
  )
  defer publication_cleanup(config)
  let violations = alpha_violations(@builder.check(config))
  assert_eq(violations.length(), 1)
  assert_eq(violations[0].kind, @lint.SchemaError)
  assert_true(violations[0].message.has_prefix("tags: "))
  let errors = alpha_build_errors(
    @builder.build(config, @cache.empty(config.output_dir)),
  )
  assert_eq(errors.length(), 1)
  assert_true(errors[0].contains("tags"))
}

///|
test "tag route errors the schema cannot see are still reported" {
  let config = tag_diagnostics_fixture(
    "tag_route_error_kept", "---\ntitle: Alpha\ndate: 2026-01-02\ntags: [\"Guides/../Other\", \"/lead\"]\n---\nAlpha.\n",
  )
  defer publication_cleanup(config)
  let violations = alpha_violations(@builder.check(config))
  assert_eq(violations.map(v => v.kind), [@lint.SchemaError])
  assert_true(violations[0].message.contains("dot path component"))
  let errors = alpha_build_errors(
    @builder.build(config, @cache.empty(config.output_dir)),
  )
  assert_eq(errors.length(), 1)
  assert_true(errors[0].contains("dot path component"))
}
