///|
test "source link keys identify one file across path spellings" {
  let key = source_link_key("notes/b.md")
  for spelling in ["./notes/a/../b.md", "notes//b.md", "./notes/./b.md"] {
    assert_eq(source_link_key(spelling), key, msg=spelling)
  }
  assert_true(key.has_prefix("/"), msg=key)
  assert_eq(source_link_key("/vault/./Docker/../index.md"), "/vault/index.md")
}

///|
test "Markdown links to published sources resolve from the linking file" {
  let published : Map[String, String] = Map([
    (
      "/vault/Docker/Docker Compose Reference Docs.md", "/notes/docker/docker-compose-reference-docs/",
    ),
    ("/vault/Cloud/index.md", "/notes/cloud/index/"),
    ("/vault/index.md", "/notes/index/"),
  ])
  let from = "/vault/Docker/index.md"
  for
    case in [
      (
        "Docker Compose Reference Docs.md",
        Some("/notes/docker/docker-compose-reference-docs/"),
      ),
      (
        "./Docker%20Compose%20Reference%20Docs.md#Setup%20Notes",
        Some("/notes/docker/docker-compose-reference-docs/#Setup%20Notes"),
      ),
      ("../Cloud/index.md", Some("/notes/cloud/index/")),
      ("../index.md#", Some("/notes/index/#")),
      // Left as written for the local link audit.
      ("Missing.md", None),
      ("Docker Compose Reference Docs.MD", None),
      ("/vault/Cloud/index.md", None),
      ("https://example.test/Cloud/index.md", None),
      ("obsidian://open?file=index.md", None),
      ("../Cloud/index.md?raw=1", None),
      ("..\\Cloud\\index.md", None),
      ("%ZZ.md", None),
      ("..%2FCloud%2Findex.md", None),
      ("..%5CCloud%5Cindex.md", None),
      ("..//Cloud/index.md", None),
      ("../Cloud/", None),
      ("#Setup", None),
      ("", None),
    ] {
    assert_eq(markdown_source_link(case.0, from, published), case.1, msg=case.0)
  }
  // A source without a directory resolves against the working directory.
  assert_eq(
    markdown_source_link(
      "b.md",
      "a.md",
      Map([(source_link_key("b.md"), "/b/")]),
    ),
    Some("/b/"),
  )
}
