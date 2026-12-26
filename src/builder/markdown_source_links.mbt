///|
/// Source identity for link lookup: the absolute, normalized path, as public
/// source selection uses. Collection, root, standalone and 404 sources may be
/// configured with relative or absolute directories, so `./notes/a/../b.md`,
/// `notes/b.md` and its absolute spelling all match.
fn source_link_key(path : String) -> String {
  public_source_path_key(path)
}

///|
/// Published page URLs by source path, for every source whose page this build or
/// check publishes. Drafts are absent unless included; public audiences select
/// sources before this point, so excluded notes are never link targets.
fn published_markdown_sources(
  collections : Array[CollectionSources],
  config : BuildConfig,
  parsed~ : ParsedSources? = None,
) -> Map[String, String] {
  let sources : Map[String, String] = Map([])
  for collection in collections {
    for source in collection.sources {
      if source_is_visible(
          source,
          config.include_drafts,
          allow_missing_frontmatter=config.site.allow_missing_frontmatter ==
            Some(true),
          parsed~,
        ) {
        sources.set(
          source_link_key(source.path),
          authored_source_url(collection.definition.name, source.slug),
        )
      }
    }
  }
  sources
}

///|
/// Resolve a relative Markdown source link against the linking file's directory,
/// returning `(normalized_source_key, fragment)` when the target spells a
/// relative `.md` file path. Shared by rendering and public-boundary auditing so
/// both evaluate the exact same source target.
fn markdown_source_path(
  target : String,
  source_path : String,
  lenient~ : Bool = false,
) -> (String, String?)? {
  if target == "" ||
    target.has_prefix("/") ||
    target.has_prefix("#") ||
    target.has_prefix("?") {
    return None
  }
  let (path, fragment) = match target.split_once("#") {
    Some((path, fragment)) => (path.to_owned(), Some(fragment.to_owned()))
    None => (target, None)
  }
  if path.contains("?") || path.contains("\\") {
    return None
  }
  // A colon before the first slash is a scheme (`https:`, `obsidian:`) or ambiguous.
  if path.split("/").next() is Some(first) && first.contains(":") {
    return None
  }
  // Leave syntax the local link audit rejects as written, so it is reported
  // rather than normalized away: repeated separators, and segments that decode
  // to a separator or backslash. The public boundary audit passes `lenient`
  // to still recognize which source such a link names.
  if !lenient {
    if path.contains("//") {
      return None
    }
    for segment in path.split("/") {
      let decoded = @percent.decode(segment.to_owned()) catch {
        _ => return None
      }
      if decoded.contains("/") || decoded.contains("\\") {
        return None
      }
    }
  }
  let decoded = @percent.decode(path) catch { _ => return None }
  if !decoded.to_lower().has_suffix(".md") ||
    decoded.iter().any(c => c.is_ascii_control()) {
    return None
  }
  let directory = match source_path.rev_find("/") {
    Some(end) => source_path[:end].to_owned()
    None => "."
  }
  Some((source_link_key(directory + "/" + decoded), fragment))
}

///|
/// The page URL for an ordinary Markdown link written as a path to another
/// Markdown source, as Obsidian and GitHub write them: `[Docker](Docker.md)` or
/// `[Cloud](./Cloud/index.md#setup)`. The path is relative to the linking file and
/// may be percent-encoded. The fragment is kept as written.
///
/// Root-relative paths, schemes, queries and links to sources this publication
/// does not include are left as written, so they stay visible to the local link
/// audit rather than being guessed.
fn markdown_source_link(
  target : String,
  source_path : String,
  published_sources : Map[String, String],
) -> String? {
  guard markdown_source_path(target, source_path) is Some((key, fragment)) else {
    return None
  }
  guard published_sources.get(key) is Some(url) else { return None }
  match fragment {
    Some(fragment) => Some(url + "#" + fragment)
    None => Some(url)
  }
}

///|
/// Every Markdown link in `body` that names a published source, resolved once
/// by `markdown_source_link`. The page's rendered hrefs, its outgoing graph
/// edges and its backlinks on other pages all read this list, so they agree.
/// One entry per occurrence, in document order; the link text is the title.
fn resolve_markdown_source_links(
  body : String,
  source_path : String,
  published_sources : Map[String, String],
) -> Array[@wikilink.ResolvedWikilink] {
  if published_sources.is_empty() {
    return []
  }
  let links : Array[@wikilink.ResolvedWikilink] = []
  for link in @markdown.extract_links(body) {
    let (target, text) = link
    if markdown_source_link(target, source_path, published_sources) is Some(url) {
      links.push({
        raw: { target, display: Some(text), source_file: source_path, },
        url,
        title: text,
        markdown_link: true,
      })
    }
  }
  links
}

///|
/// The page URL a resolved link names, without its fragment.
fn resolved_link_page(link : @wikilink.ResolvedWikilink) -> String {
  match link.url.split_once("#") {
    Some((page, _)) => page.to_owned()
    None => link.url
  }
}
