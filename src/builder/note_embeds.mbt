///|
/// Obsidian note embeds: `![[Note]]`, `![[Note#Heading]]` and `![[Note#^id]]`
/// show another published note, or part of it, inside a page.
///
/// An embed is also a link to that note (see `@markdown.extract_wikilink_targets`),
/// so resolution, the publication boundary, graph and fragment checks are the
/// link pipeline's. Rendering adds only what links cannot: the note must be in
/// the publication plan (a draft or withheld note is never shown, even by a
/// build that tolerates the dead link), embeds may not form a cycle, and the
/// shown content may not contain links that would resolve against the
/// embedding page instead of the note they were written in.
priv struct EmbedContext {
  // Published page URL to its source, for notes that may be shown.
  sources : Map[String, SourceFile]
  page_index : Map[String, String]
  markdown_sources : Map[String, String]
  base_url : String
  allow_missing_frontmatter : Bool
  title_fallback : @config.TitleFallback?
  parsed : ParsedSources?
}

///|
let max_embed_depth = 8

///|
fn embed_context(
  collections : Array[CollectionSources],
  config : BuildConfig,
  page_index : Map[String, String],
  markdown_sources : Map[String, String],
  parsed~ : ParsedSources? = None,
) -> EmbedContext {
  let allow_missing_frontmatter = config.site.allow_missing_frontmatter ==
    Some(true)
  let sources : Map[String, SourceFile] = Map([])
  for collection in collections {
    for source in collection.sources {
      if source_is_visible(
          source,
          config.include_drafts,
          allow_missing_frontmatter~,
          parsed~,
        ) {
        sources.set(
          authored_source_url(collection.definition.name, source.slug),
          source,
        )
      }
    }
  }
  {
    sources,
    page_index,
    markdown_sources,
    base_url: config.site.base_url,
    allow_missing_frontmatter,
    title_fallback: config.site.title_fallback,
    parsed,
  }
}

///|
/// A destination that the browser would resolve against the embedding page:
/// fragment-only or relative, as opposed to root-relative or absolute.
fn resolves_against_page(destination : String) -> Bool {
  if destination.is_empty() || destination.has_prefix("/") {
    return false
  }
  if destination.has_prefix("#") || destination.has_prefix("?") {
    return true
  }
  // An explicit scheme such as https: or mailto: is absolute.
  let mut i = 0
  while i < destination.length() {
    let c = destination[i]
    if c == ':' {
      return i == 0
    }
    if !((c >= 'a' && c <= 'z') ||
      (c >= 'A' && c <= 'Z') ||
      (i > 0 && ((c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.'))) {
      return true
    }
    i = i + 1
  }
  true
}

///|
/// Pre-render each note embed in `body` into the renderer's link map, under
/// `@markdown.note_embed_key`. `chain` lists the URLs of the notes being
/// embedded around this body, outermost first, ending with this body's own URL.
/// Problems inside nested embeds are reported at the page's own embed, which
/// is what shows the broken content there.
fn note_embed_html(
  context : EmbedContext,
  body : String,
  page_source : String,
  page_path : String,
  chain : Array[String],
  rendered : Map[String, String],
  diagnostics : Array[@diagnostic.Diagnostic],
  outer_raw~ : String? = None,
  shown~ : String? = None,
) -> Unit {
  if !body.contains("![[") {
    return
  }
  let top_level = outer_raw is None
  let error = fn(raw : String, message : String) {
    let reported = outer_raw.unwrap_or(raw)
    let (line, column) = line_col_of_first(page_source, "![[" + reported + "]]")
    let detail = if top_level {
      message
    } else {
      "![[" + raw + "]] inside it: " + message
    }
    diagnostics.push(
      build_error(
        Some(page_path),
        line,
        column,
        "note embed ![[" + reported + "]]: " + detail,
        kind=@lint.BrokenWikilink,
      ),
    )
  }
  if top_level {
    for raw in @markdown.inline_note_embeds(body) {
      error(raw, "an embed must be on a line of its own")
    }
  }
  let base = local_link_base_path(context.base_url)
  let seen : Map[String, Bool] = Map([])
  // Only the part of a nested note that is shown can embed further notes.
  for raw in @markdown.note_embeds_in(body, shown) {
    if seen.contains(raw) {
      continue
    }
    seen.set(raw, true)
    let target = @markdown.image_embed_target(raw)
    let (page, heading) = match target.split_once("#") {
      Some((page, heading)) => (page.to_owned(), Some(heading.to_owned()))
      None => (target, None)
    }
    let url = if page.trim().is_empty() {
      chain[chain.length() - 1]
    } else {
      // Unresolved and ambiguous targets are reported as links already.
      match context.page_index.get(@wikilink.lookup_key(target)) {
        Some(url) => url
        None => continue
      }
    }
    if chain.length() == 1 && chain[0] == url {
      error(raw, "a note cannot embed itself")
      continue
    }
    if chain.contains(url) {
      error(
        raw,
        "embeds would repeat forever: " + (chain + [url]).join(" → "),
      )
      continue
    }
    if chain.length() > max_embed_depth {
      error(
        raw,
        "embeds are nested more than " + max_embed_depth.to_string() + " deep",
      )
      continue
    }
    // Drafts and other unplanned notes are reported as links; never show them.
    guard context.sources.get(url) is Some(embedded) else { continue }
    guard parse_frontmatter_cached(
        context.parsed,
        embedded.path,
        embedded.content,
        allow_missing_frontmatter=context.allow_missing_frontmatter,
      )
      is Ok(fm) else {
      continue
    }
    let fragment = heading.bind(@wikilink.fragment_for)
    // Resolve the embedded note's links as its own page does.
    let (links, _) = @wikilink.resolve(
      @wikilink.extract(fm.body, embedded.path),
      context.page_index,
    )
    let resolved = links +
      resolve_markdown_source_links(
        fm.body,
        embedded.path,
        context.markdown_sources,
      )
    let links_map = build_wikilink_map(
      resolved,
      context.base_url,
      body=fm.body,
      page_index=context.page_index,
    )
    let own_url = mounted_href(base, url)
    for key, href in links_map {
      // A same-note link names the embedded note, not the embedding page.
      if href.has_prefix("#") {
        links_map.set(key, own_url + href)
      }
    }
    for destination in @markdown.note_embed_destinations(fm.body, fragment) {
      if resolves_against_page(destination) &&
        !links_map.contains(@markdown.markdown_link_key(destination)) {
        error(
          raw,
          "the embedded text links to '" +
          destination +
          "', which would resolve against this page; use a root-relative URL or a wikilink",
        )
      }
    }
    note_embed_html(
      context,
      fm.body,
      page_source,
      page_path,
      chain + [url],
      links_map,
      diagnostics,
      outer_raw=Some(outer_raw.unwrap_or(raw)),
      shown=fragment,
    )
    guard @markdown.render_note_embed(fm.body, fragment, links_map)
      is Some(html) else {
      continue
    }
    let title = extract_title(
      fm,
      fallback=title_fallback_for(context.title_fallback, embedded),
    )
    let href = match fragment {
      Some(fragment) => own_url + "#" + fragment
      None => own_url
    }
    rendered.set(
      @markdown.note_embed_key(raw),
      "<div class=\"note-embed\">\n<p class=\"note-embed-source\"><a href=\"" +
      @strutil.escape_html_attr(href) +
      "\">" +
      @strutil.escape_html_body(title) +
      "</a></p>\n" +
      html +
      "</div>\n",
    )
  }
}
