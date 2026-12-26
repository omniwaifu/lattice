///|
/// A recursive vault collection whose notes link each other by source path.
fn source_links_fixture(name : String) -> @builder.BuildConfig raise {
  let config = publication_fixture(name)
  let notes = config.content_dir + "/posts"
  @fs.write_string_to_file(
    config.collections_path.unwrap(),
    "[posts]\nschema = title:Optional[String],date:Optional[Date],draft:Optional[Bool]\nrecursive = true\ndir = " +
    notes +
    "\n",
  )
  @fs.create_dir(notes + "/Cloud")
  @fs.write_string_to_file(
    notes + "/Cloud/index.md",
    "---\ntitle: Cloud\n---\n## Setup\n\n[Up](../alpha.md) [Lab](../R%20&%20D.md#lab)\n",
  )
  @fs.write_string_to_file(
    notes + "/R & D.md",
    "---\ntitle: R and D\n---\n## Lab\n\nText.\n",
  )
  @fs.write_string_to_file(
    notes + "/Hidden.md",
    "---\ntitle: Hidden\ndraft: true\n---\nDraft.\n",
  )
  @fs.write_string_to_file(
    notes + "/alpha.md",
    "---\ntitle: Alpha\ndate: 2026-01-02\n---\n" +
    "[Cloud](./Cloud/index.md#setup) [Missing](Missing.md) [Draft](Hidden.md) " +
    "[Wrong fragment](Cloud/index.md#nope) [Page URL](../beta/) `[Code](beta.md)`\n",
  )
  config
}

///|
test "links to Markdown sources publish as page URLs" {
  let config = source_links_fixture("source_links")
  defer publication_cleanup(config)
  let built = @builder.build(config, @cache.empty(config.output_dir))
  assert_eq(built.errors, 0)
  let alpha = @fs.read_file_to_string(
    config.output_dir + "/posts/alpha/index.html",
  )
  assert_true(
    alpha.contains("<a href=\"/posts/cloud/index/#setup\">Cloud</a>"),
    msg=alpha,
  )
  assert_true(
    alpha.contains("<a href=\"/posts/cloud/index/#nope\">Wrong fragment</a>"),
  )
  // Unresolved and unpublished sources are left as written.
  assert_true(alpha.contains("<a href=\"Missing.md\">Missing</a>"))
  assert_true(alpha.contains("<a href=\"Hidden.md\">Draft</a>"))
  assert_true(alpha.contains("<a href=\"../beta/\">Page URL</a>"))
  assert_true(alpha.contains("<code>[Code](beta.md)</code>"))
  let cloud = @fs.read_file_to_string(
    config.output_dir + "/posts/cloud/index/index.html",
  )
  assert_true(cloud.contains("<a href=\"/posts/alpha/\">Up</a>"), msg=cloud)
  assert_true(
    cloud.contains("<a href=\"/posts/r-&amp;-d/#lab\">Lab</a>"),
    msg=cloud,
  )
}

///|
test "the local link audit judges source links by their published page" {
  let config = source_links_fixture("source_links_audit")
  defer publication_cleanup(config)
  let messages = @builder.check(config, local_links=true).violations.map(v => {
    v.message
  })
  let expected = [
    "local link 'Cloud/index.md#nope': fragment 'nope' not found in published page '/posts/cloud/index/'",
    "local link 'Hidden.md': destination '/posts/alpha/Hidden.md' is not in the publication plan",
    "local link 'Missing.md': destination '/posts/alpha/Missing.md' is not in the publication plan",
  ]
  assert_eq(messages.length(), expected.length(), msg=messages.join("\n"))
  for message in expected {
    assert_true(messages.contains(message), msg=message)
  }
  // With drafts included, the draft becomes a published target.
  let drafts = @builder.check(
      { ..config, include_drafts: true, },
      local_links=true,
    ).violations
  assert_eq(drafts.length(), 2)
}
