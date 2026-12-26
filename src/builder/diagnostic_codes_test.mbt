///|
fn has_diagnostic_code(
  diagnostics : Array[@diagnostic.Diagnostic],
  code : String,
) -> Bool {
  diagnostics.any(fn(d) {
    d.severity == @diagnostic.Error && d.code == Some(code)
  })
}

///|
fn has_violation_kind(
  violations : Array[@lint.LintViolation],
  kind : @lint.ViolationType,
) -> Bool {
  violations.any(fn(v) { v.kind == kind })
}

///|
test "build and audience check pin diagnostic codes for schema, shortcode, and alt errors" {
  let base = public_audience_fixture("diag_doc_errors")
  defer publication_cleanup(base)
  let config = {
    ..base,
    site: @config.parse(
      @fs.read_file_to_string(base.config_path) +
      "static_allowlist = []\nrequire_image_alt = true\n",
    ).unwrap(),
  }
  @fs.write_string_to_file(
    config.content_dir + "/posts/missing_req.md",
    "---\ndate: 2026-01-02\nvisibility: public\n---\nMissing title.\n",
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/bad_date.md",
    "---\ntitle: Bad Date\ndate: not-a-date\nvisibility: public\n---\nBody.\n",
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/bad_shortcode.md",
    public_audience_source("public", "{{< unknown_sc >}}"),
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/no_alt.md",
    public_audience_source("public", "![](https://example.com/pic.png)"),
  )

  let built = @builder.build(
    config,
    @cache.empty(config.output_dir),
    fresh_output=true,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(built.errors > 0)
  assert_true(has_diagnostic_code(built.diagnostics, "E001"))
  assert_true(has_diagnostic_code(built.diagnostics, "E002"))
  assert_true(has_diagnostic_code(built.diagnostics, "E008"))
  assert_true(has_diagnostic_code(built.diagnostics, "E012"))
  assert_false(@fs.path_exists(config.output_dir))

  let checked = @builder.check(config, audience=Some(@builder.Audience::Public))
  assert_true(
    has_violation_kind(checked.violations, @lint.MissingRequiredFrontmatter),
  )
  assert_true(has_violation_kind(checked.violations, @lint.SchemaError))
  assert_true(has_violation_kind(checked.violations, @lint.ShortcodeError))
  assert_true(has_violation_kind(checked.violations, @lint.MissingImageAlt))
  assert_false(has_violation_kind(checked.violations, @lint.IOError))
  assert_false(@fs.path_exists(config.output_dir))
}

///|
test "unparseable frontmatter emits E003 in ordinary mode and fails closed with E015 in explicit audiences" {
  let pub_cfg = public_audience_fixture("diag_bad_fm_pub")
  defer publication_cleanup(pub_cfg)
  @fs.write_string_to_file(
    pub_cfg.content_dir + "/posts/bad_fm.md",
    "---\ntitle: Broken\nvisibility: public\nBody without closing delimiter.\n",
  )

  let ordinary_built = @builder.build(pub_cfg, @cache.empty(pub_cfg.output_dir))
  assert_true(has_diagnostic_code(ordinary_built.diagnostics, "E003"))
  let ordinary_checked = @builder.check(pub_cfg)
  assert_true(
    has_violation_kind(ordinary_checked.violations, @lint.FrontmatterError),
  )

  let pub_built = @builder.build(
    pub_cfg,
    @cache.empty(pub_cfg.output_dir),
    fresh_output=true,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(has_diagnostic_code(pub_built.diagnostics, "E015"))
  let pub_checked = @builder.check(
    pub_cfg,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(
    has_violation_kind(pub_checked.violations, @lint.PublicationVisibilityError),
  )
  assert_false(has_violation_kind(pub_checked.violations, @lint.IOError))

  let priv_cfg = private_audience_fixture("diag_bad_fm_priv")
  defer publication_cleanup(priv_cfg)
  @fs.write_string_to_file(
    priv_cfg.content_dir + "/posts/bad_fm.md",
    "---\ntitle: Broken\nvisibility: private\nBody without closing delimiter.\n",
  )
  let priv_checked = @builder.check(
    priv_cfg,
    audience=Some(@builder.Audience::Private),
  )
  assert_true(
    has_violation_kind(
      priv_checked.violations,
      @lint.PublicationVisibilityError,
    ),
  )
  assert_false(has_violation_kind(priv_checked.violations, @lint.IOError))
}

///|
test "build and audience check pin E004, E014, E015 link and boundary codes" {
  let config = public_audience_fixture("diag_link_errors")
  defer publication_cleanup(config)
  @fs.write_string_to_file(
    config.content_dir + "/posts/alpha.md",
    public_audience_source(
      "public", "Broken [[missing-note]], bad [local](/missing-page/), and secret [ref](./secret.md).",
    ),
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/secret.md",
    public_audience_source("private", "Private note."),
  )

  let built = @builder.build(
    config,
    @cache.empty(config.output_dir),
    fresh_output=true,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(built.errors > 0)
  assert_true(has_diagnostic_code(built.diagnostics, "E004"))
  assert_true(has_diagnostic_code(built.diagnostics, "E014"))
  assert_true(has_diagnostic_code(built.diagnostics, "E015"))
  assert_false(@fs.path_exists(config.output_dir))

  let checked = @builder.check(config, audience=Some(@builder.Audience::Public))
  assert_true(has_violation_kind(checked.violations, @lint.BrokenWikilink))
  assert_true(has_violation_kind(checked.violations, @lint.BrokenLocalLink))
  assert_true(
    has_violation_kind(checked.violations, @lint.PublicationVisibilityError),
  )
  assert_false(has_violation_kind(checked.violations, @lint.IOError))
  assert_false(@fs.path_exists(config.output_dir))
}

///|
test "build and audience check pin E006 template slot, E007 data, E009 collections, and E010 duplicate slug" {
  // E006: undeclared {{page.missing}} checked in audience check, plus missing template file in build
  let tpl_cfg = public_audience_fixture("diag_template_ref")
  defer publication_cleanup(tpl_cfg)
  @fs.write_string_to_file(
    tpl_cfg.content_dir + "/posts/alpha.md",
    public_audience_source("public", "Hello."),
  )
  @fs.write_string_to_file(
    tpl_cfg.site.templates_dir.unwrap() + "/page.html",
    "<html><body>{{page.undeclared_field}}{{content}}</body></html>",
  )
  let tpl_checked = @builder.check(
    tpl_cfg,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(
    has_violation_kind(tpl_checked.violations, @lint.TemplateSlotError),
  )
  assert_false(has_violation_kind(tpl_checked.violations, @lint.IOError))

  // E007: missing data slot during render
  let data_cfg = public_audience_fixture("diag_data_slot")
  defer publication_cleanup(data_cfg)
  @fs.write_string_to_file(
    data_cfg.content_dir + "/posts/alpha.md",
    public_audience_source("public", "Hello."),
  )
  @fs.write_string_to_file(
    data_cfg.site.templates_dir.unwrap() + "/page.html",
    "<html><body>{{data.missing.key}}{{content}}</body></html>",
  )
  let data_built = @builder.build(
    data_cfg,
    @cache.empty(data_cfg.output_dir),
    fresh_output=true,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(has_diagnostic_code(data_built.diagnostics, "E007"))
  let data_checked = @builder.check(
    data_cfg,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(has_violation_kind(data_checked.violations, @lint.DataError))
  assert_false(has_violation_kind(data_checked.violations, @lint.IOError))

  // E009: invalid collections config
  let coll_cfg = public_audience_fixture("diag_collections")
  defer publication_cleanup(coll_cfg)
  @fs.write_string_to_file(
    coll_cfg.collections_path.unwrap(),
    "[posts]\nschema = title:NotAType\n",
  )
  let coll_built = @builder.build(
    coll_cfg,
    @cache.empty(coll_cfg.output_dir),
    fresh_output=true,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(has_diagnostic_code(coll_built.diagnostics, "E009"))
  let coll_checked = @builder.check(
    coll_cfg,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(
    has_violation_kind(coll_checked.violations, @lint.CollectionsError),
  )
  assert_false(has_violation_kind(coll_checked.violations, @lint.IOError))

  // E010: duplicate slug between collection and standalone
  let dup_cfg = public_audience_fixture("diag_dup_slug")
  defer publication_cleanup(dup_cfg)
  @fs.write_string_to_file(
    dup_cfg.content_dir + "/posts/alpha.md",
    public_audience_source("public", "Post."),
  )
  @fs.write_string_to_file(
    dup_cfg.content_dir + "/standalone/alpha.md",
    public_audience_source("public", "Standalone conflict."),
  )
  let dup_built = @builder.build(
    dup_cfg,
    @cache.empty(dup_cfg.output_dir),
    fresh_output=true,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(has_diagnostic_code(dup_built.diagnostics, "E010"))
  let dup_checked = @builder.check(
    dup_cfg,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(has_violation_kind(dup_checked.violations, @lint.DuplicateSlug))
  assert_false(has_violation_kind(dup_checked.violations, @lint.IOError))
}

///|
test "private audience check classifies validation errors without writing output" {
  let config = private_audience_fixture("diag_classification")
  defer publication_cleanup(config)
  @fs.write_string_to_file(
    config.content_dir + "/posts/alpha.md",
    "---\ntitle: Private\ndate: bad-date\nvisibility: private\n---\nBody.\n",
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/bad_sc.md",
    public_audience_source("private", "{{< nope >}}"),
  )
  @fs.write_string_to_file(
    config.site.templates_dir.unwrap() + "/page.html",
    "<html><body>{{page.missing_field}}{{content}}</body></html>",
  )

  let checked = @builder.check(
    config,
    audience=Some(@builder.Audience::Private),
  )
  assert_true(has_violation_kind(checked.violations, @lint.SchemaError))
  assert_true(has_violation_kind(checked.violations, @lint.ShortcodeError))
  assert_true(has_violation_kind(checked.violations, @lint.TemplateSlotError))
  assert_false(has_violation_kind(checked.violations, @lint.IOError))
  assert_false(@fs.path_exists(config.output_dir))
}

///|
test "check --audience public matches publication blockers and leaves existing output untouched" {
  let config = public_audience_fixture("check_build_parity")
  defer publication_cleanup(config)
  @fs.write_string_to_file(
    config.content_dir + "/posts/alpha.md",
    public_audience_source(
      "public", "Links to [secret](./secret.md) and [[missing]].",
    ),
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/secret.md",
    public_audience_source("private", "Private."),
  )
  // Seed a pre-existing non-empty destination to verify check never touches it
  // and that once links are fixed, check still reports the fresh-output refusal.
  let checked_links = @builder.check(
    config,
    audience=Some(@builder.Audience::Public),
  )
  let built_links = @builder.build(
    config,
    @cache.empty(config.output_dir),
    fresh_output=true,
    audience=Some(@builder.Audience::Public),
  )
  assert_eq(
    checked_links.violations.length(),
    built_links.diagnostics
    .filter(d => d.severity == @diagnostic.Error)
    .length(),
  )
  assert_true(
    has_violation_kind(checked_links.violations, @lint.BrokenWikilink),
  )
  assert_true(
    has_violation_kind(
      checked_links.violations,
      @lint.PublicationVisibilityError,
    ),
  )
  assert_false(@fs.path_exists(config.output_dir))

  // Fix content, then seed an existing file in output_dir: both check and build refuse.
  @fs.write_string_to_file(
    config.content_dir + "/posts/alpha.md",
    public_audience_source("public", "Clean public content."),
  )
  @fs.create_dir(config.output_dir)
  @fs.write_string_to_file(config.output_dir + "/keep.txt", "EXISTING_SENTINEL")
  let before = publication_snapshot(config.output_dir)
  let checked_occupied = @builder.check(
    config,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(checked_occupied.violations.length() > 0)
  assert_eq(publication_snapshot(config.output_dir), before)
  let built_occupied = @builder.build(
    config,
    @cache.empty(config.output_dir),
    fresh_output=true,
    audience=Some(@builder.Audience::Public),
  )
  assert_true(built_occupied.errors > 0)
  assert_eq(publication_snapshot(config.output_dir), before)
}

///|
test "plain check lints broken wikilinks in excluded drafts without publishing them" {
  let config = publication_fixture("draft_wikilink_lint")
  defer publication_cleanup(config)
  @fs.write_string_to_file(
    config.content_dir + "/posts/draft-broken.md",
    "---\ntitle: Draft Broken\ndate: 2026-01-03\ndraft: true\n---\nSee [[missing-note]] and [[draft-ok]].\n",
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/draft-ok.md",
    "---\ntitle: Draft OK\ndate: 2026-01-04\ndraft: true\n---\nClean draft.\n",
  )

  let checked = @builder.check(config)
  assert_eq(checked.violations.length(), 1)
  assert_eq(checked.violations[0].kind, @lint.BrokenWikilink)
  assert_true(checked.violations[0].path.has_suffix("draft-broken.md"))
  assert_true(checked.violations[0].message.contains("[[missing-note]]"))
  assert_false(@fs.path_exists(config.output_dir))

  // Fixing the unresolved wikilink makes plain check pass even though draft-broken
  // links to draft-ok and neither draft is in the publication plan.
  @fs.write_string_to_file(
    config.content_dir + "/posts/draft-broken.md",
    "---\ntitle: Draft Broken\ndate: 2026-01-03\ndraft: true\n---\nSee [[draft-ok]].\n",
  )
  assert_eq(@builder.check(config).violations.length(), 0)
  let built = @builder.build(
    config,
    @cache.empty(config.output_dir),
    strict_wikilinks=true,
  )
  assert_eq(built.errors, 0)
  assert_false(
    @fs.path_exists(config.output_dir + "/posts/draft-broken/index.html"),
  )
  assert_false(
    @fs.path_exists(config.output_dir + "/posts/draft-ok/index.html"),
  )
}
