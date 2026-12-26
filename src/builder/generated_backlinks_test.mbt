///|
test "a page template with a bare backlinks slot still renders the 404 page" {
  let config = publication_fixture("generated_backlinks")
  defer publication_cleanup(config)
  @fs.write_string_to_file(
    config.content_dir + "/../templates/page.html",
    "<html><head><title>{{title}}</title></head><body>{{content}}<aside>{{backlinks}}</aside></body></html>\n",
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/beta.md",
    "---\ntitle: Beta\ndate: 2026-02-03\n---\nSee [[alpha]].\n",
  )
  assert_eq(@builder.check(config).violations.map(v => v.message), [])
  let built = @builder.build(config, @cache.empty(config.output_dir))
  assert_eq(built.errors, 0)
  let not_found = @fs.read_file_to_string(config.output_dir + "/404.html")
  assert_true(not_found.contains("<aside></aside>"), msg=not_found)
  let alpha = @fs.read_file_to_string(
    config.output_dir + "/posts/alpha/index.html",
  )
  assert_true(alpha.contains("href=\"/posts/beta/\""), msg=alpha)
}
