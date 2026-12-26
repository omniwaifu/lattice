///|
/// A recursive vault collection with a Templates folder, whose notes hold
/// placeholders that fail any schema, and an archived note beside a kept one.
fn collection_exclude_fixture(
  name : String,
  exclude : String?,
) -> @builder.BuildConfig raise {
  let config = publication_fixture(name)
  let posts = config.content_dir + "/posts"
  @fs.write_string_to_file(
    config.collections_path.unwrap(),
    "[posts]\nschema = title:String,date:Optional[Date]\nrecursive = true\ndir = " +
    posts +
    "\n" +
    (match exclude {
      Some(value) => "exclude = " + value + "\n"
      None => ""
    }),
  )
  for dir in ["Templates", "Templates/Nested", "Templates2", "Archive"] {
    @fs.create_dir(posts + "/" + dir)
  }
  for
    file in [
      (
        "Templates/Daily.md", "---\ntitle: {{title}}\ndate: {{date}}\n---\n[[{{yesterday}}]]\n",
      ),
      ("Templates/Nested/Meeting.md", "No frontmatter at all.\n"),
      // Whole path segments only: these two share a prefix, not a folder.
      ("Templates.md", "---\ntitle: Template guide\n---\nKept.\n"),
      ("Templates2/keep.md", "---\ntitle: Kept sibling\n---\nKept.\n"),
      ("Archive/old.md", "---\ntitle: Old\ndate: not a date\n---\nArchived.\n"),
      ("Archive/new.md", "---\ntitle: New\n---\nCurrent.\n"),
    ] {
    @fs.write_string_to_file(posts + "/" + file.0, file.1)
  }
  config
}

///|
test "collection exclude skips folders and files before validation and publication" {
  let unfiltered = collection_exclude_fixture("exclude_control", None)
  defer publication_cleanup(unfiltered)
  let control = @builder.check(unfiltered).violations
  // Without exclude, every placeholder note is a source with errors.
  for
    path in [
      "Templates/Daily.md", "Templates/Nested/Meeting.md", "Archive/old.md",
    ] {
    assert_true(control.any(v => v.path.has_suffix("/posts/" + path)), msg=path)
  }

  let config = collection_exclude_fixture(
    "exclude",
    Some("Templates/, Archive/old.md"),
  )
  defer publication_cleanup(config)
  let checked = @builder.check(config)
  assert_eq(checked.violations.map(v => v.path + ": " + v.message), [])
  assert_eq(checked.warnings.map(w => w.path), [])

  let inventory = @builder.inventory(config, fresh_output=true)
  assert_true(inventory.ready)
  let excluded = inventory.entries.filter(entry => entry.status == "excluded")
  assert_eq(excluded.map(entry => (entry.path, entry.reason)), [
    (
      "posts/archive/old/index.html", "excluded by the collection's exclude setting",
    ),
    (
      "posts/templates/daily/index.html", "excluded by the collection's exclude setting",
    ),
    (
      "posts/templates/nested/meeting/index.html", "excluded by the collection's exclude setting",
    ),
  ])
  for entry in excluded {
    assert_true(entry.source.unwrap_or("").contains("/posts/"), msg=entry.path)
  }
  let planned = inventory.entries
    .filter(entry => entry.status != "excluded")
    .map(entry => entry.path)
  for
    path in [
      "posts/templates/index.html", "posts/templates2/keep/index.html", "posts/archive/new/index.html",
    ] {
    assert_true(planned.contains(path), msg=path)
  }

  let built = @builder.build(
    config,
    @cache.empty(config.output_dir),
    fresh_output=true,
  )
  assert_eq(built.errors, 0)
  for
    path in [
      "posts/templates/daily", "posts/templates/nested", "posts/archive/old",
    ] {
    assert_false(@fs.path_exists(config.output_dir + "/" + path), msg=path)
  }
  for path in ["posts/templates", "posts/templates2/keep", "posts/archive/new"] {
    assert_true(
      @fs.path_exists(config.output_dir + "/" + path + "/index.html"),
      msg=path,
    )
  }
  let index = @fs.read_file_to_string(config.output_dir + "/search-index.json")
  assert_false(
    index.contains("{{"),
    msg="excluded template text reached the search index",
  )
}

///|
test "an excluded note is not a link target" {
  let config = collection_exclude_fixture(
    "exclude_links",
    Some("Templates, Archive"),
  )
  defer publication_cleanup(config)
  let posts = config.content_dir + "/posts"
  @fs.write_string_to_file(
    posts + "/alpha.md",
    "---\ntitle: Alpha\ndate: 2026-01-02\n---\nUses [[Daily]] and [[Templates]].\n",
  )
  // Templates.md resolves; the excluded template is missing, as if absent.
  let violations = @builder.check(config).violations
  assert_eq(violations.length(), 1)
  assert_true(violations[0].path.has_suffix("/posts/alpha.md"))
  assert_eq(
    violations[0].message,
    "[[Daily]]: target 'Daily' not found in page index",
  )
}

///|
test "a flat collection may exclude a file and an uninspected folder" {
  let config = publication_fixture("exclude_flat")
  defer publication_cleanup(config)
  let posts = config.content_dir + "/posts"
  @fs.create_dir(posts + "/Attachments")
  @fs.write_string_to_file(posts + "/Attachments/notes.md", "nested\n")
  @fs.write_string_to_file(posts + "/scratch.md", "no frontmatter\n")
  let before = @builder.check(config)
  assert_true(
    before.violations.any(v => v.path.has_suffix("/posts/scratch.md")),
  )
  assert_true(before.warnings.any(w => w.path.has_suffix("/posts/Attachments")))

  @fs.write_string_to_file(
    config.collections_path.unwrap(),
    "[posts]\nschema = title:String,date:Date\nexclude = scratch.md, Attachments\ndir = " +
    posts +
    "\n",
  )
  let after = @builder.check(config)
  assert_eq(after.violations.map(v => v.path + ": " + v.message), [])
  // A configured exclusion is deliberate, so it is not a coverage gap.
  assert_eq(after.warnings.map(w => w.path), [])
  let excluded = @builder.inventory(config, fresh_output=true).entries.filter(entry => {
    entry.status == "excluded"
  })
  // Flat collections never read below their directory, so only the file is listed.
  assert_eq(excluded.map(entry => entry.path), ["posts/scratch/index.html"])
}

///|
test "a file excluded by a collection rooted at the content directory is not a root page" {
  let config = publication_fixture("exclude_root")
  defer publication_cleanup(config)
  let content = config.content_dir
  @fs.write_string_to_file(
    config.collections_path.unwrap(),
    "[notes]\nschema = title:String,date:Optional[Date]\nrecursive = true\nexclude = posts, standalone, Scratch.md\ndir = " +
    content +
    "\n",
  )
  // Root discovery publishes unclaimed top-level Markdown as root pages.
  @fs.write_string_to_file(
    content + "/Scratch.md",
    "---\ntitle: {{title}}\ndate: {{date}}\n---\nSCRATCH_CANARY\n",
  )
  assert_eq(
    @builder.check(config).violations.map(v => v.path + ": " + v.message),
    [],
  )
  let rows = @builder.inventory(config, fresh_output=true).entries.filter(entry => {
    entry.source.unwrap_or("").has_suffix("/Scratch.md")
  })
  assert_eq(rows.map(entry => (entry.status, entry.path)), [
    ("excluded", "notes/scratch/index.html"),
  ])
  assert_eq(
    @builder.build(config, @cache.empty(config.output_dir), fresh_output=true).errors,
    0,
  )
  assert_false(@fs.path_exists(config.output_dir + "/scratch"))
  assert_false(@fs.path_exists(config.output_dir + "/notes/scratch"))
  // The configured standalone directory still publishes its pages.
  assert_true(@fs.path_exists(config.output_dir + "/about/index.html"))
}
