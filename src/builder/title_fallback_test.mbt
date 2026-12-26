///|
fn title_fallback_site(
  config : @builder.BuildConfig,
  policy : String?,
) -> @builder.BuildConfig raise {
  let base = @fs.read_file_to_string(config.config_path)
  let text = match policy {
    Some(value) => base + "title_fallback = " + value + "\n"
    None => base
  }
  let site = match @config.parse(text) {
    Ok(site) => site
    Err(_) => abort("title fallback fixture has invalid site configuration")
  }
  { ..config, site, }
}

///|
/// A recursive vault-style collection without authored titles.
fn title_fallback_fixture(name : String) -> @builder.BuildConfig raise {
  let config = publication_fixture(name)
  // The collection below owns the canonical slug "index".
  @fs.remove_file(config.content_dir + "/index.md")
  let posts = config.content_dir + "/posts"
  @fs.write_string_to_file(
    config.collections_path.unwrap(),
    "[posts]\nschema = title:Optional[String],date:Optional[Date]\nrecursive = true\nsort = title:asc\ndir = " +
    posts +
    "\n",
  )
  @fs.create_dir(posts + "/Cloud")
  @fs.create_dir(posts + "/Tools")
  for
    file in [
      ("R & D notes.md", "---\ndate: 2026-03-01\n---\nLinks to [[alpha]].\n"),
      ("2021-05-04.md", "---\ntitle: \"  \"\n---\nDaily, see [[alpha]].\n"),
      ("Cloud/index.md", "---\ndate: 2026-04-01\n---\nCloud folder.\n"),
      ("Tools/README.MD", "---\ndate: 2026-04-02\n---\nTools folder.\n"),
      ("index.md", "---\ndate: 2026-04-03\n---\nCollection home note.\n"),
    ] {
    @fs.write_string_to_file(posts + "/" + file.0, file.1)
  }
  let root = config.config_path.replace(old="/site.cfg", new="")
  @fs.write_string_to_file(
    root + "/templates/page.html",
    "<html><head><title>{{title}}</title></head><body><h1>{{page_title}}</h1>{{content}}<nav>{{prev_post_title}}|{{next_post_title}}</nav>{{?backlinks}}{{backlinks}}{{/?backlinks}}</body></html>\n",
  )
  config
}

///|
fn title_fallback_page(
  config : @builder.BuildConfig,
  path : String,
) -> String raise {
  @fs.read_file_to_string(
    config.output_dir + "/posts/" + @slug.path_to_slug(path) + "/index.html",
  )
}

///|
fn title_fallback_output_mentions(
  dir : String,
  needle : String,
) -> Array[String] raise {
  let found : Array[String] = []
  for entry in @fs.read_dir(dir) {
    let path = dir + "/" + entry
    if @fs.is_dir(path) {
      found.append(title_fallback_output_mentions(path, needle))
    } else if !entry.has_suffix(".gz") &&
      @fs.read_file_to_string(path).contains(needle) {
      found.push(path)
    }
  }
  found
}

///|
test "filename titles replace Untitled for collection pages without a title" {
  let base = title_fallback_fixture("title_fallback")
  defer publication_cleanup(base)
  let off = title_fallback_site(base, None)
  let on = title_fallback_site(base, Some("filename"))

  // Display-only: validation and planned output do not depend on the policy.
  let off_check = @builder.check(off).violations.map(v => {
    v.path + ": " + v.message
  })
  assert_eq(off_check, [])
  assert_eq(@builder.check(on).violations.length(), 0)
  assert_eq(
    @builder.format_inventory_json(@builder.inventory(on)),
    @builder.format_inventory_json(@builder.inventory(off)),
  )

  let built = @builder.build(on, @cache.empty(on.output_dir))
  assert_eq(built.errors, 0)
  for
    expected in [
      // A missing title uses the filename as written; HTML stays escaped.
      ("R & D notes.md", "<h1>R &amp; D notes</h1>"),
      // A blank title is not a title.
      ("2021-05-04.md", "<h1>2021-05-04</h1>"),
      // Nested folder notes take the folder's name, in any case.
      ("Cloud/index.md", "<h1>Cloud</h1>"),
      ("Tools/README.MD", "<h1>Tools</h1>"),
      // At the collection root there is no vault folder to name.
      ("index.md", "<h1>index</h1>"),
      // An authored title still wins.
      ("alpha.md", "<h1>Alpha</h1>"),
    ] {
    let html = title_fallback_page(on, expected.0)
    assert_true(
      html.contains(expected.1),
      msg=expected.0 + " lacks " + expected.1,
    )
  }
  assert_true(
    title_fallback_page(on, "R & D notes.md").contains(
      "<title>R &amp; D notes | Publication Test</title>",
    ),
  )
  // Backlinks and prev/next navigation read the same titles.
  let alpha = title_fallback_page(on, "alpha.md")
  assert_true(alpha.contains(">2021-05-04</a>"), msg=alpha)
  assert_true(alpha.contains(">R &amp; D notes</a>"), msg=alpha)
  assert_eq(title_fallback_output_mentions(on.output_dir, "Untitled"), [])
}

///|
test "without title_fallback, missing titles keep the Untitled placeholder" {
  let off = title_fallback_site(
    title_fallback_fixture("title_untitled"),
    Some("untitled"),
  )
  defer publication_cleanup(off)
  assert_eq(@builder.build(off, @cache.empty(off.output_dir)).errors, 0)
  assert_true(
    title_fallback_page(off, "Cloud/index.md").contains("<h1>Untitled</h1>"),
  )
  // The blank authored title is displayed as written, as before.
  assert_true(title_fallback_page(off, "2021-05-04.md").contains("<h1>  </h1>"))
}

///|
test "filename titles do not satisfy a required title schema" {
  let on = title_fallback_site(
    title_fallback_fixture("title_required"),
    Some("filename"),
  )
  defer publication_cleanup(on)
  @fs.write_string_to_file(
    on.collections_path.unwrap(),
    "[posts]\nschema = title:String,date:Optional[Date]\nrecursive = true\ndir = " +
    on.content_dir +
    "/posts\n",
  )
  let missing = @builder.check(on).violations.filter(v => {
    v.message.contains("title")
  })
  // R & D notes, Cloud/index, Tools/README and index have no title at all.
  assert_eq(missing.length(), 4)
}

///|
test "changing title_fallback rebuilds unchanged pages incrementally" {
  let base = title_fallback_fixture("title_incremental")
  defer publication_cleanup(base)
  let off = title_fallback_site(base, None)
  let on = title_fallback_site(base, Some("filename"))
  assert_eq(@builder.build(off, @cache.empty(off.output_dir)).errors, 0)
  assert_true(
    title_fallback_page(off, "Cloud/index.md").contains("<h1>Untitled</h1>"),
  )
  // Only the in-memory policy changes; no source or config file is touched.
  // Page fingerprints include rendered HTML, so retitled pages are rewritten.
  let enabled = @builder.build(
    publication_incremental(on),
    publication_load_cache(on),
  )
  assert_eq(enabled.errors, 0)
  assert_true(
    title_fallback_page(on, "Cloud/index.md").contains("<h1>Cloud</h1>"),
  )
  let disabled = @builder.build(
    publication_incremental(off),
    publication_load_cache(off),
  )
  assert_eq(disabled.errors, 0)
  assert_true(
    title_fallback_page(off, "Cloud/index.md").contains("<h1>Untitled</h1>"),
  )
}
