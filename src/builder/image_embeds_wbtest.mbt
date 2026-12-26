///|
test "image validation follows final static ownership" {
  let config : BuildConfig = {
    content_dir: "./_tmp_image_source",
    output_dir: "./_tmp_image_output",
    config_path: "",
    site: @config.parse("title = Test\nbase_url = https://example.test\n").unwrap(),
    collections_path: None,
    force_rebuild: false,
    include_drafts: false,
  }
  let collections = alias_test_sources([("note", "[]")])
  let source = collections[0].sources[0]
  collections[0].sources[0] = {
    ..source,
    content: "---\ntitle: Note\n---\n![[figure.png]]\n",
  }
  let index : Map[String, String] = Map([
    ("![[figure.png]]", "/static/figure.png"),
  ])
  let output = OutputPlan::new(config.output_dir)
  let path = config.output_dir + "/static/figure.png"
  output.write_bytes(
    path,
    b"image",
    origin=StaticAsset("content/static/figure.png"),
  )
  let violations : Array[@lint.LintViolation] = []
  check_image_embeds(collections, config, index, output, violations)
  assert_eq(violations.length(), 0)
  output.write_text(path, "generated replacement")
  check_image_embeds(collections, config, index, output, violations)
  assert_eq(violations.length(), 1)
  assert_true(violations[0].message.contains("not a retained static asset"))
}

///|
test "image diagnostic locations ignore code and escaped markers" {
  let source = "---\ntitle: Note\n---\n`![[missing.png]]`\n\n~~~\n![[missing.png]]\n~~~\n\nText ![[missing.png]]\n"
  assert_eq(
    image_embed_locations(source, @frontmatter.parse(source).unwrap().body, [
      "missing.png",
    ])[0],
    (Some(10), Some(6)),
  )
}

///|
test "image diagnostic locations retain multiline code context" {
  let source = "---\ntitle: Note\n---\n`before\n![[missing.png]]\nafter`\n\n![[missing.png]]\n"
  assert_eq(
    image_embed_locations(source, @frontmatter.parse(source).unwrap().body, [
      "missing.png",
    ])[0],
    (Some(8), Some(1)),
  )
}

///|
test "image diagnostics locate repeated targets across escapes and retained footnotes" {
  let body = "![[same.png]] and ![[same.png]]\n\n" +
    "\\![[same.png]] and ⛄ ![[other.png]]\n\nFootnote[^a].\n\n[^a]: ![[same.png]]"
  let targets = @markdown.extract_image_embeds(body)
  assert_eq(targets, ["same.png", "same.png", "other.png", "same.png"])
  assert_eq(image_embed_locations(body, body, targets), [
    (Some(1), Some(1)),
    (Some(1), Some(19)),
    (Some(3), Some(22)),
    (Some(7), Some(7)),
  ])
}
