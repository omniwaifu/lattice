///|
test "prepare_output parses each discovered source file at most once across all phases" {
  let prefix = "./_tmp_parsed_source_wb_"
  let mut suffix = 0
  while @fs.path_exists(prefix + suffix.to_string()) {
    suffix = suffix + 1
  }
  let root = prefix + suffix.to_string()
  let content = root + "/content"
  for
    dir in [
      root,
      content,
      content + "/posts",
      content + "/standalone",
      content + "/data",
      content + "/static",
      root + "/templates",
    ] {
    @fs.create_dir(dir)
  }
  @fs.write_string_to_file(
    content + "/posts/alpha.md",
    "---\ntitle: Alpha\ndate: 2026-01-02\nvisibility: public\naliases: [First Note]\nredirect_from: [/old-alpha/]\ntags: [guide]\n---\nSee [[beta]] and [about](../standalone/about.md).\n",
  )
  @fs.write_string_to_file(
    content + "/posts/beta.md",
    "---\ntitle: Beta\ndate: 2026-01-03\nvisibility: public\ntags: [guide]\n---\nBack to [[First Note]].\n",
  )
  @fs.write_string_to_file(
    content + "/posts/draft-note.md",
    "---\ntitle: Draft\ndate: 2026-01-04\nvisibility: public\ndraft: true\n---\nHidden draft.\n",
  )
  @fs.write_string_to_file(
    content + "/posts/secret.md",
    "---\ntitle: Secret\ndate: 2026-01-05\nvisibility: private\n---\nPrivate note.\n",
  )
  @fs.write_string_to_file(
    content + "/standalone/about.md",
    "---\ntitle: About\nvisibility: public\n---\nStandalone page.\n",
  )
  @fs.write_string_to_file(
    content + "/index.md",
    "---\ntitle: Home\nvisibility: public\n---\nWelcome to [[alpha]].\n",
  )
  @fs.write_string_to_file(
    content + "/404.md",
    "---\ntitle: Missing\nvisibility: public\n---\nCustom 404.\n",
  )
  @fs.write_string_to_file(
    root + "/templates/page.html",
    "<html><head><title>{{title}}</title></head><body>{{content}}{{backlinks}}</body></html>\n",
  )
  @fs.write_string_to_file(
    root + "/collections.cfg",
    "[posts]\nschema = title:String,date:Date,tags:Optional[Array[String]]\ndir = " +
    content +
    "/posts\n",
  )
  let site_cfg = "title = Parsed Cache Test\nbase_url = https://example.test\n" +
    "templates_dir = " +
    root +
    "/templates\n" +
    "data_dir = " +
    content +
    "/data\n" +
    "collections_file = " +
    root +
    "/collections.cfg\n" +
    "output_dir = " +
    root +
    "/dist\n" +
    "wikilink_aliases = true\n" +
    "static_allowlist = []\n" +
    "content_index_file = content-index.json\n"
  @fs.write_string_to_file(root + "/site.cfg", site_cfg)
  let site = @config.parse(site_cfg).unwrap()
  let config : BuildConfig = {
    content_dir: content,
    output_dir: root + "/dist",
    config_path: root + "/site.cfg",
    site,
    collections_path: Some(root + "/collections.cfg"),
    force_rebuild: true,
    include_drafts: false,
  }

  // 7 total .md files on disk: alpha, beta, draft-note, secret, about, index, 404.
  let parsed = ParsedSources::new(allow_missing_frontmatter=false)
  let output = OutputPlan::new(
    config.output_dir,
    fresh_output=true,
    audience=Some(Public),
  )
  let result = prepare_output(
    config,
    @cache.empty(config.output_dir),
    output,
    strict_wikilinks=true,
    strict_local_links=true,
    check_template_refs=true,
    parsed=Some(parsed),
  )
  assert_eq(result.diagnostics.filter(d => d.severity == @diagnostic.Error).map(d => d.message), [])
  assert_eq(result.errors, 0)
  assert_eq(parsed.parse_count, 7)
}
