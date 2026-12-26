///|
/// Wikilink resolution and validation.
///
/// Wikilinks (`[[target]]` or `[[target|display]]`) are resolved against the
/// content graph during validation. An unresolved link fails `check` and
/// produces a build warning unless strict wikilinks are enabled.
/// The resolved link carries the target page's canonical URL so
/// the render step never needs to do path arithmetic.

///|
/// A raw wikilink extracted from markdown source.
pub(all) struct RawWikilink {
  target : String
  display : String? // None means use target as display text
  source_file : String
}

///|
/// A resolved wikilink with a validated target URL.
///
/// The builder also records an ordinary Markdown link to a published note
/// source, such as `[Setup](Setup%20Guide.md)`, so links, backlinks and the
/// graph share one list. Then `raw.target` is the authored destination,
/// `raw.display` the link text, and `markdown_link` is true: the URL is the
/// only identity, never a name lookup of the destination.
pub(all) struct ResolvedWikilink {
  raw : RawWikilink
  url : String
  title : String
  markdown_link : Bool
}

///|
/// Resolution error: the target did not match any content page.
pub(all) struct ResolutionError {
  link : RawWikilink
  ambiguous : Bool
  message : String
}

// ── helpers ───────────────────────────────────────────────────────────────────

///|
/// Canonical page key; heading fragments do not change page ownership.
pub fn lookup_key(target : String) -> String {
  let page = match target.split_once("#") {
    Some((page, _)) => page.to_owned()
    None => target
  }
  // Keep qualified spelling distinct from an unrelated flat slug.
  if page.contains("/") {
    @slug.path_to_slug(page)
  } else {
    @slug.filename_to_slug(page)
  }
}

///|
/// The published fragment for a wikilink's text after `#`. Obsidian nests
/// headings as `Heading#Subheading`, and the last one names the target. A `#`
/// with a space on either side is part of the heading text instead, so
/// `C# basics` and `Issue #5` keep linking to those headings. `^id` names a
/// block, published as the id `^id`.
pub fn fragment_for(heading : String) -> String? {
  let mut start = 0
  for i in 0..<heading.length() {
    if heading[i] == '#' &&
      i > 0 &&
      i + 1 < heading.length() &&
      !heading[i - 1].to_char().unwrap_or(' ').is_whitespace() &&
      !heading[i + 1].to_char().unwrap_or(' ').is_whitespace() {
      start = i + 1
    }
  }
  let last = heading[start:].trim().to_owned()
  if last.is_empty() || last.iter().all(c => c == '#') {
    None
  } else if last.has_prefix("^") {
    Some(last)
  } else {
    Some(@markdown.heading_anchor(last))
  }
}

///|
fn with_heading_fragment(url : String, target : String) -> String {
  match target.split_once("#") {
    None => url
    Some((_, heading)) => {
      // A supplied heading replaces an existing URL fragment, retaining queries.
      let base = match url.split_once("#") {
        Some((base, _)) => base.to_owned()
        None => url
      }
      match fragment_for(heading.to_owned()) {
        Some(fragment) => base + "#" + fragment
        None => base
      }
    }
  }
}

// ── public API ────────────────────────────────────────────────────────────────

///|
/// Extract rendered wikilinks using the same parsed syntax as Markdown output.
/// `source_file` is embedded in each link for resolution diagnostics.
pub fn extract(content : String, source_file : String) -> Array[RawWikilink] {
  @markdown.extract_wikilink_targets(content).map(fn(pair) {
    let (target, display) = pair
    { target, display, source_file, }
  })
}

///|
/// Resolve wikilinks against a page index (slug → url map).
/// Returns resolved links and any links whose targets are not in the index.
///
/// Structural guarantee: unresolved links are returned as hard errors, not
/// silently converted to dead hrefs. The caller decides whether to abort
/// the build or collect them for reporting.
pub fn resolve(
  links : Array[RawWikilink],
  index : Map[String, String],
) -> (Array[ResolvedWikilink], Array[ResolutionError]) {
  let resolved : Array[ResolvedWikilink] = []
  let errors : Array[ResolutionError] = []
  let mut i = 0
  while i < links.length() {
    let link = links[i]
    if index.contains("\u{0}ambiguous:" + lookup_key(link.target)) {
      errors.push({
        link,
        ambiguous: true,
        message: "ambiguous target '" +
        link.target +
        "'; use a collection-qualified or folder-qualified path",
      })
      i = i + 1
      continue
    }
    // Same-note fragments need no page lookup; heading existence is not checked.
    let destination = if link.target.has_prefix("#") {
      if link.target[1:].trim().is_empty() {
        None
      } else {
        Some("")
      }
    } else {
      index.get(lookup_key(link.target))
    }
    match destination {
      Some(url) => {
        let title = match link.display {
          Some(d) => d
          None => link.target
        }
        resolved.push({
          raw: link,
          url: with_heading_fragment(url, link.target),
          title,
          markdown_link: false,
        })
      }
      None =>
        errors.push({
          link,
          ambiguous: false,
          message: "target '" + link.target + "' not found in page index",
        })
    }
    i = i + 1
  }
  (resolved, errors)
}
