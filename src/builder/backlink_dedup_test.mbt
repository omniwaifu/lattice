///|
test "backlinks list each referring note once across repeated heading targets" {
  let config = publication_fixture("backlink_dedup")
  defer publication_cleanup(config)
  @fs.remove_file(config.site.templates_dir.unwrap() + "/page.html")
  @fs.write_string_to_file(
    config.content_dir + "/posts/alpha.md",
    "---\ntitle: Garden\ndate: 2026-01-02\n---\n[[Beta.md#Planting|care]] [[beta#Harvest|harvest]] [[BETA|overview]]\n",
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/gamma.md",
    "---\ntitle: Garden\ndate: 2026-01-04\n---\n[[beta]] [[Beta.md#Harvest]]\n",
  )
  @fs.write_string_to_file(
    config.content_dir + "/posts/beta.md",
    "---\ntitle: Beta\ndate: 2026-02-03\n---\n## Planting\n## Harvest\n",
  )
  let result = @builder.build(config, @cache.empty(config.output_dir))
  assert_eq(result.errors, 0)
  let beta = @fs.read_file_to_string(
    config.output_dir + "/posts/beta/index.html",
  )
  // Both referring notes are titled Garden, so each shows its path.
  assert_true(
    beta.contains(
      "<a href=\"/posts/alpha/\">Garden</a> <small class=\"note-path\">alpha</small><p class=\"backlink-context\">care harvest overview</p>",
    ),
  )
  assert_true(
    beta.contains(
      "<a href=\"/posts/gamma/\">Garden</a> <small class=\"note-path\">gamma</small><p class=\"backlink-context\">beta Beta.md#Harvest</p>",
    ),
  )
  assert_eq(beta.split("class=\"backlink-context\"").count(), 3)
  // The month archive lists both Garden posts with their paths.
  let archive = @fs.read_file_to_string(
    config.output_dir + "/posts/2026/01/index.html",
  )
  assert_true(
    archive.contains(">Garden</a> <small class=\"note-path\">alpha</small>"),
  )
  assert_true(
    archive.contains(">Garden</a> <small class=\"note-path\">gamma</small>"),
  )
}
