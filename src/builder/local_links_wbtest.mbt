///|
test "local URLs resolve from published routes and mounted base paths" {
  assert_eq(
    local_link_destination(
      "../target/?q=1#r%C3%A9sum%C3%A9", "/notes/source/", "/wiki",
    ),
    Ok(Some(("/notes/target/", Some("résumé")))),
  )
  assert_eq(
    local_link_destination("#time:now", "/notes/source/", "/wiki"),
    Ok(Some(("/notes/source/", Some("time:now")))),
  )
  assert_eq(
    local_link_destination("?q=mailto:x#here", "/notes/source/", ""),
    Ok(Some(("/notes/source/", Some("here")))),
  )
  assert_eq(
    local_link_destination("/wiki/notes/%74arget/", "/notes/source/", "/wiki"),
    Ok(Some(("/notes/target/", None))),
  )
  assert_eq(
    local_link_destination("../../../outside/", "/notes/source/", "/wiki"),
    Err("destination is outside the configured publication base path"),
  )
  assert_eq(
    local_link_destination("../target%2Findex.html", "/notes/source/", ""),
    Err(
      "encoded separators, backslashes and control characters are not supported",
    ),
  )
  for
    url in [
      "https://example.test/missing", "//example.test/missing", "mailto:reader@example.test",
      "data:text/plain,hello",
    ] {
    assert_eq(local_link_destination(url, "/notes/source/", ""), Ok(None))
  }
}

///|
test "publication base paths include root-relative configuration" {
  assert_eq(local_link_base_path("/wiki/"), "/wiki")
  assert_eq(local_link_base_path("https://example.test/wiki/"), "/wiki")
  assert_eq(local_link_base_path("/"), "")
  assert_eq(
    local_link_path("/wiki//target/"),
    Err("repeated path separators are not supported"),
  )
}

///|
test "origin bases and terminal dot segments preserve URL semantics" {
  assert_eq(local_link_base_path("https://example.test/"), "")
  for
    path in [
      "/static/manual.pdf/.", "/static/manual.pdf/%2e", "/static/manual.pdf/sub/..",
    ] {
    assert_eq(local_link_path(path), Ok("/static/manual.pdf/"))
  }
  assert_eq(local_link_path("/notes/source/../target/.."), Ok("/notes/"))
}

///|
test "http and https links without slashes are reported with the intended URL" {
  let missing = fn(
    scheme : String,
    url : String,
  ) -> Result[(String, String?)?, String] {
    Err(
      "'" +
      scheme +
      ":' needs '//' before the host, or browsers can resolve it on this site; did you mean '" +
      url +
      "'?",
    )
  }
  assert_eq(
    local_link_destination(
      "https:/github.com/rich-iannone/pointblank", "/notes/source/", "",
    ),
    missing("https", "https://github.com/rich-iannone/pointblank"),
  )
  // No slash at all resolves from the current page; the scheme's spelling is kept.
  assert_eq(
    local_link_destination("HTTP:example.test/a?b#c", "/notes/source/", "/wiki"),
    missing("HTTP", "HTTP://example.test/a?b#c"),
  )
  assert_eq(
    local_link_destination("https:\\\\example.test/", "/notes/source/", ""),
    missing("https", "https://example.test/"),
  )
  // Explicit hosts, and other schemes that never take one, are still not audited.
  for
    url in [
      "https://example.test/", "HTTPS://example.test/", "http:///example.test/",
      "mailto:reader@example.test", "file:/tmp/notes.txt", "obsidian:open",
    ] {
    assert_eq(local_link_destination(url, "/notes/source/", ""), Ok(None))
  }
}

///|
test "local link location falls back to the destination after the link text" {
  // The text repeats the destination, so the bare spelling has two positions.
  let content = "---\ntitle: T\n---\nIntro\n- [https:/a.test/x](https:/a.test/x)\n"
  assert_eq(
    local_link_location(content, "https:/a.test/x"),
    (Some(5), Some(21)),
  )
  assert_eq(local_link_location("[a b](<a b>)", "a b"), (Some(1), Some(8)))
  // Two links to the same destination have no single position.
  assert_eq(
    local_link_location(
      "[a](https:/a.test)\n[b](https:/a.test)\n", "https:/a.test",
    ),
    (None, None),
  )
  assert_eq(local_link_location("[a](x)", ""), (None, None))
}
