///|
/// One collection of notes as `(path below vault, frontmatter body)`.
fn title_context_collection(
  name : String,
  notes : Array[(String, String)],
) -> CollectionSources {
  {
    definition: {
      name,
      schema: { name, fields: [], },
      content_dir: "vault/" + name,
      template: None,
      page_size: None,
      recursive: true,
      sort_order: @collections.DateDesc,
      description: None,
      exclude: [],
    },
    sources: notes.map(note => {
      let (path, frontmatter) = note
      let filename = match path.rev_find("/") {
        Some(i) => path[i + 1:].to_owned()
        None => path
      }
      {
        path: "vault/" + name + "/" + path,
        filename,
        slug: @slug.path_to_slug(path),
        content: "---\n" + frontmatter + "\n---\nBody\n",
        fingerprint: "",
        stamp: 0L,
        link_targets: [],
      }
    }),
  }
}

///|
fn title_context_config(site : String) -> BuildConfig {
  {
    content_dir: "vault",
    output_dir: "output",
    config_path: "site.cfg",
    site: @config.parse(
      "title = Vault\nbase_url = https://example.test\n" + site,
    ).unwrap(),
    collections_path: None,
    force_rebuild: false,
    include_drafts: false,
  }
}

///|
test "title context names the folder only where published titles collide" {
  let notes = title_context_collection("notes", [
    // A folder note beside a same-named note: the folder is shared, so paths.
    ("Docker/index.md", "title: Docker"),
    ("Docker/Docker.md", "title: Docker"),
    // Same filename in different folders: the folders tell them apart.
    ("Tools/Web Browsers/Firefox.md", "title: Firefox"),
    ("Developer Tools/Web Browsers/Firefox.md", "title: Firefox"),
    // A top-level note has no folder, so the whole group uses paths.
    ("Setup.md", "title: Setup"),
    ("Cloud/Setup.md", "title: Setup"),
    // Unique titles, and a draft twin that is not published, get nothing.
    ("Python.md", "title: Python"),
    ("Old/Python.md", "title: Python\ndraft: true"),
  ])
  let contexts = title_contexts([notes], title_context_config(""))
  assert_eq(contexts.get("/notes/docker/index/"), Some("Docker/index"))
  assert_eq(contexts.get("/notes/docker/docker/"), Some("Docker/Docker"))
  assert_eq(
    contexts.get("/notes/tools/web-browsers/firefox/"),
    Some("Tools/Web Browsers"),
  )
  assert_eq(
    contexts.get("/notes/developer-tools/web-browsers/firefox/"),
    Some("Developer Tools/Web Browsers"),
  )
  assert_eq(contexts.get("/notes/setup/"), Some("Setup"))
  assert_eq(contexts.get("/notes/cloud/setup/"), Some("Cloud/Setup"))
  assert_eq(contexts.get("/notes/python/"), None)
  assert_eq(contexts.length(), 6)
  // Including drafts publishes the twin, which then needs context too.
  let drafts = title_contexts([notes], {
    ..title_context_config(""),
    include_drafts: true,
  })
  assert_eq(drafts.get("/notes/python/"), Some("Python"))
  assert_eq(drafts.get("/notes/old/python/"), Some("Old/Python"))
}

///|
test "title context spans collections and follows the filename fallback" {
  // The same path in two collections: only the URLs differ.
  let notes = title_context_collection("notes", [("Guide.md", "title: Guide")])
  let docs = title_context_collection("docs", [("Guide.md", "title: Guide")])
  let contexts = title_contexts([notes, docs], title_context_config(""))
  assert_eq(contexts.get("/notes/guide/"), Some("/notes/guide/"))
  assert_eq(contexts.get("/docs/guide/"), Some("/docs/guide/"))
  // Untitled notes collide as "Untitled" until titles come from filenames.
  let untitled = title_context_collection("notes", [
    ("a/Alpha.md", "date: 2026-01-01"),
    ("b/Beta.md", "date: 2026-01-02"),
  ])
  assert_eq(title_contexts([untitled], title_context_config("")).length(), 2)
  assert_eq(
    title_contexts(
      [untitled],
      title_context_config("title_fallback = filename\n"),
    ).length(),
    0,
  )
}

///|
test "note path html escapes the context and is empty without one" {
  assert_eq(note_path_html(None), "")
  assert_eq(
    note_path_html(Some("R&D/<Notes>")),
    " <small class=\"note-path\">R&amp;D/&lt;Notes&gt;</small>",
  )
}
