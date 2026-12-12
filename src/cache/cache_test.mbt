///|
test "cache render and parse roundtrip including unicode and control chars" {
  let source = @cache.render({
    version: @cache.CACHE_VERSION,
    entries: [
      { slug: "posts/hello", fingerprint: "123" },
      { slug: "😀/é", fingerprint: "a\b\u000c\n\r\t/\"\\\u001b" },
    ],
  })
  let parsed = @cache.parse(source)
  assert_eq(parsed.version, @cache.CACHE_VERSION)
  assert_eq(parsed.entries.length(), 2)
  assert_eq(parsed.entries[0].slug, "posts/hello")
  assert_eq(parsed.entries[0].fingerprint, "123")
  assert_eq(parsed.entries[1].slug, "😀/é")
  assert_eq(parsed.entries[1].fingerprint, "a\b\u000c\n\r\t/\"\\\u001b")
}

///|
test "cache v2 accepts standard JSON key order and unicode escapes" {
  let parsed = @cache.parse(
    "{\"entries\":[{\"fingerprint\":\"\\u0041\\u001b\",\"slug\":\"note\"}],\"version\":2}",
  )
  assert_eq(parsed.version, 2)
  assert_eq(parsed.entries.length(), 1)
  assert_eq(parsed.entries[0].slug, "note")
  assert_eq(parsed.entries[0].fingerprint, "A\u001b")
}

///|
test "cache v2 rejects version overflow, floats, and invalid JSON" {
  for bad in [
    "{\"version\":4294967297,\"entries\":[]}",
    "{\"version\":-1,\"entries\":[]}",
    "{\"version\":2.5,\"entries\":[]}",
    "{\"version\":\"2\",\"entries\":[]}",
    "{\"version\":2,\"entries\":[],\"extra\":1}",
    "{\"version\":2}",
    "{\"entries\":[]}",
    "{\"version\":2,\"entries\":{}}",
    "{\"version\":2,\"entries\":[{\"slug\":\"a\"}]}",
    "{\"version\":2,\"entries\":[{\"slug\":1,\"fingerprint\":\"x\"}]}",
    "{\"version\":2,\"entries\":[{\"slug\":\"a\",\"fingerprint\":\"x\",\"extra\":1}]}",
    "[]",
    "{invalid",
    "{\"version\":2,\"entries\":[]} trailing",
  ] {
    let rejected = try {
      ignore(@cache.parse(bad))
      false
    } catch {
      @cache.ParseFailure(_) => true
    }
    assert_true(rejected, msg=bad)
  }
}

///|
test "render_store includes cache v3 version without writing output" {
  let root = @fixtures.new_root("cache_render")
  defer @fixtures.remove_tree(root)
  let output_dir = root + "/missing"
  assert_true(!@fs.path_exists(output_dir))
  assert_eq(
    @cache.render_store(@cache.empty(output_dir)),
    "{\"version\":3,\"entries\":[]}",
  )
  assert_true(!@fs.path_exists(output_dir))
}

///|
test "render_store serializes current entries with standard JSON escaping" {
  let store = @cache.empty("./dist")
  @cache.remember(store, "posts/with\"quotes", "old")
  @cache.remember(store, "posts/with\"quotes", "new\\fingerprint")
  @cache.remember(store, "about", "456")
  assert_eq(
    @cache.render_store(store),
    @cache.render({
      version: @cache.CACHE_VERSION,
      entries: [
        { slug: "posts/with\"quotes", fingerprint: "new\\fingerprint" },
        { slug: "about", fingerprint: "456" },
      ],
    }),
  )
}

///|
test "fingerprint changes with source content and preserves unicode" {
  let same_a = @cache.fingerprint_for_source(
    "content/a.md", "---\ntitle: A\n---\nBody 🚀",
  )
  let same_b = @cache.fingerprint_for_source(
    "content/a.md", "---\ntitle: A\n---\nBody 🚀",
  )
  let changed = @cache.fingerprint_for_source(
    "content/a.md", "---\ntitle: A\n---\nBody!",
  )
  assert_eq(same_a, same_b)
  assert_true(same_a != changed)
}

///|
test "cache remember, lookup, and should_skip" {
  let store = @cache.empty("./dist")
  @cache.remember(store, "hello", "one")
  @cache.remember(store, "hello", "two")
  @cache.remember(store, "about", "three")
  assert_eq(@cache.lookup(store, "hello"), Some("two"))
  assert_eq(@cache.lookup(store, "about"), Some("three"))
  assert_eq(@cache.lookup(store, "missing"), None)
  let root = @fixtures.new_root("cache_skip")
  defer @fixtures.remove_tree(root)
  let file = root + "/index.html"
  assert_false(@cache.should_skip(store, "hello", "two", root, false))
  assert_false(@cache.should_skip(store, "hello", "two", file, false))
  @fs.write_string_to_file(file, "hello")
  assert_false(@cache.should_skip(store, "hello", "two", file, true))
  assert_false(@cache.should_skip(store, "hello", "different", file, false))
  assert_true(@cache.should_skip(store, "hello", "two", file, false))
}

///|
test "error_text formats all cache error variants" {
  assert_eq(@cache.error_text(@cache.ReadError("e")), "read failed: e")
  assert_eq(@cache.error_text(@cache.ParseError("e")), "parse failed: e")
  assert_eq(@cache.error_text(@cache.WriteError("e")), "write failed: e")
}
