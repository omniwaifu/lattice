///|
fn title_source(path : String, slug : String) -> SourceFile {
  let filename = match path.rev_find("/") {
    Some(i) => @strutil.substr(path, i + 1, path.length())
    None => path
  }
  {
    path,
    filename,
    slug,
    content: "",
    fingerprint: "",
    stamp: 0L,
    link_targets: [],
  }
}

///|
test "filename titles keep the name as written and name nested folder notes by folder" {
  for
    case in [
      ("vault/R-Books.md", "r-books", "R-Books"),
      ("vault/Daily/2021-05-04.md", "daily/2021-05-04", "2021-05-04"),
      (
        "vault/Developer Tools/Web Browsers/index.md", "developer-tools/web-browsers/index",
        "Web Browsers",
      ),
      ("vault/Tools/README.MD", "tools/readme", "Tools"),
      ("vault/Tools/Index.md", "tools/index", "Tools"),
      // A collection-root folder note keeps its stem: the directory above the
      // collection is a local checkout name, not part of the vault.
      ("/home/me/vault/index.md", "index", "index"),
      ("./notes//README.md", "readme", "README"),
      // Only folder notes are renamed.
      ("vault/Cloud/indexes.md", "cloud/indexes", "indexes"),
    ] {
    assert_eq(filename_title(title_source(case.0, case.1)), case.2, msg=case.0)
  }
}

///|
test "a usable string title wins over the filename fallback" {
  let parse = (text : String) => @frontmatter.parse(text).unwrap()
  assert_eq(
    extract_title(parse("---\ntitle: Kept\n---\n"), fallback=Some("file")),
    "Kept",
  )
  // Without the policy, nothing changes: blank is displayed, others are Untitled.
  assert_eq(extract_title(parse("---\ntitle: \"\"\n---\n")), "")
  assert_eq(extract_title(parse("---\ntitle: 42\n---\n")), "Untitled")
  assert_eq(extract_title(parse("---\ndate: 2026-01-01\n---\n")), "Untitled")
  // With it, a blank, non-string or missing title uses the filename.
  for
    text in [
      "---\ntitle: \"  \"\n---\n", "---\ntitle: 42\n---\n", "---\ntitle: [a]\n---\n",
      "---\ndate: 2026-01-01\n---\n",
    ] {
    assert_eq(
      extract_title(parse(text), fallback=Some("file")),
      "file",
      msg=text,
    )
  }
  assert_eq(title_fallback_for(None, title_source("v/a.md", "a")), None)
  assert_eq(
    title_fallback_for(Some(@config.UntitledTitle), title_source("v/a.md", "a")),
    None,
  )
  assert_eq(
    title_fallback_for(Some(@config.FilenameTitle), title_source("v/a.md", "a")),
    Some("a"),
  )
}
