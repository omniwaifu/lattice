///|
/// Path context for published notes whose display titles collide, by page URL.
///
/// Lists that name other notes (backlinks, related notes, archives, the local
/// graph and the map) show it beside the title, so two notes called `Docker`
/// can be told apart. Titles and URLs stay as authored. Within a group sharing
/// one title, each note's folder is its context when the folders alone tell
/// them apart (`GCP` and `Cloud`); otherwise its path without `.md` is
/// (`Docker/index` and `Docker/Docker`). Only notes selected for publication
/// count: a draft, excluded or unselected private twin never adds context to a
/// title. Final output ownership is not known yet, so a note whose page a
/// static file later replaces still counts.
fn title_contexts(
  collections : Array[CollectionSources],
  config : BuildConfig,
  parsed~ : ParsedSources? = None,
) -> Map[String, String] {
  let allow_missing_frontmatter = config.site.allow_missing_frontmatter ==
    Some(true)
  // Title -> (page URL, note path) in source order.
  let groups : Map[String, Array[(String, String)]] = Map([])
  for collection in collections {
    for source in collection.sources {
      if !source_is_visible(
          source,
          config.include_drafts,
          allow_missing_frontmatter~,
          parsed~,
        ) {
        continue
      }
      guard parse_frontmatter_cached(
          parsed,
          source.path,
          source.content,
          allow_missing_frontmatter~,
        )
        is Ok(fm) else {
        continue
      }
      let title = extract_title(
        fm,
        fallback=title_fallback_for(config.site.title_fallback, source),
      )
      let note = (
        authored_source_url(collection.definition.name, source.slug),
        note_path(collection.definition.content_dir, source),
      )
      match groups.get(title) {
        Some(notes) => notes.push(note)
        None => groups.set(title, [note])
      }
    }
  }
  let contexts : Map[String, String] = Map([])
  for notes in groups.values() {
    if notes.length() < 2 {
      continue
    }
    let folders = notes.map(note => parent_folder(note.1))
    let paths = notes.map(note => note.1)
    // Notes in different collections can share a path; their URLs differ.
    let chosen = if folders.all(folder => folder != "") && all_distinct(folders) {
      folders
    } else if all_distinct(paths) {
      paths
    } else {
      notes.map(note => note.0)
    }
    for i = 0; i < notes.length(); i = i + 1 {
      contexts.set(notes[i].0, chosen[i])
    }
  }
  contexts
}

///|
/// A note's path below its collection directory as spelled on disk, without
/// the Markdown extension: `Tools/Web Browsers/index`.
fn note_path(content_dir : String, source : SourceFile) -> String {
  let base = public_source_path_key(content_dir) + "/"
  let full = public_source_path_key(source.path)
  let relative = if full.has_prefix(base) {
    full[base.length():].to_owned()
  } else {
    source.filename
  }
  if relative.to_lower().has_suffix(".md") {
    relative[:relative.length() - 3].to_owned()
  } else {
    relative
  }
}

///|
fn parent_folder(path : String) -> String {
  match path.rev_find("/") {
    Some(end) => path[:end].to_owned()
    None => ""
  }
}

///|
fn all_distinct(values : Array[String]) -> Bool {
  let seen : Map[String, Bool] = Map([])
  for value in values {
    if seen.contains(value) {
      return false
    }
    seen.set(value, true)
  }
  true
}

///|
/// The context shown after a note's link in a list, or nothing.
fn note_path_html(path : String?) -> String {
  match path {
    Some(path) =>
      " <small class=\"note-path\">" + @html.escape_html_body(path) + "</small>"
    None => ""
  }
}
