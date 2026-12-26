///|
/// Notes set aside because of their own errors, so the rest of the site can be
/// prepared and audited. Whatever such a note would have published is unknown:
/// its page and headings, its redirects, and the generated pages it feeds.
priv struct PageFailures {
  sources : Map[String, String]
  urls : Map[String, Bool]
  collections : Map[String, Bool]
  /// Something could not be judged, so the audit is not exhaustive.
  mut inconclusive : Bool
}

///|
fn PageFailures::new() -> PageFailures {
  {
    sources: Map([]),
    urls: Map([]),
    collections: Map([]),
    inconclusive: false,
  }
}

///|
fn PageFailures::record(
  self : PageFailures,
  site : @config.SiteConfig,
  collection : String,
  source : SourceFile,
  url : String,
) -> Unit {
  self.sources.set(source.path, source.content)
  self.urls.set(url, true)
  if is_root_page_for_site(site, source.slug) {
    self.urls.set("/", true)
  }
  self.collections.set(collection, true)
}

///|
/// Whether a missing route or heading may only be missing because of a note set
/// aside. The note's own route is certain; anything else it may have published
/// marks the audit inconclusive.
fn PageFailures::unknown(
  self : PageFailures,
  url : String,
  heading~ : Bool,
) -> Bool {
  let route = match url.strip_suffix("index.html") {
    Some(directory) if directory.has_suffix("/") => directory.to_owned()
    _ => if url.has_suffix("/") { url } else { url + "/" }
  }
  if self.urls.contains(route) && !heading {
    return true
  }
  let bare = route.trim(chars="/").to_owned()
  let mut unknown = self.urls.contains(route) ||
    route == "/tags/" ||
    route.has_prefix("/tags/") ||
    route == "/feed.xml/" ||
    route == "/feed.json/"
  for name, _ in self.collections {
    let index = collection_index_url(name)
    unknown = unknown ||
      route == index ||
      route.has_prefix(index + "page/") ||
      route.has_prefix(index + "archive/") ||
      (
        route.strip_prefix(index) is Some(rest) &&
        is_archive_year(rest.to_owned())
      )
  }
  // The field may be unreadable when the frontmatter is what failed.
  for _, content in self.sources {
    unknown = unknown ||
      (
        bare != "" &&
        content.contains("redirect_from") &&
        content.contains(bare)
      )
  }
  unknown = unknown && !self.sources.is_empty()
  if unknown {
    self.inconclusive = true
  }
  unknown
}

///|
/// Archives are published by year and month, as `2026/` and `2026/04/`.
fn is_archive_year(rest : String) -> Bool {
  match rest.split_once("/") {
    Some((year, _)) =>
      year.length() == 4 && year.iter().all(c => c.is_ascii_digit())
    None => false
  }
}

///|
/// Errors in individual notes stop `check` before a complete plan exists.
/// Prepare the site again without those notes, and add what the audits of that
/// plan find to `diagnostics`. Returns whether every check could be completed.
fn audit_despite_failures(
  config : BuildConfig,
  diagnostics : Array[@diagnostic.Diagnostic],
  local_links : Bool,
  parsed : ParsedSources?,
  previous~ : (String, Array[PreviousUrl])? = None,
) -> Bool {
  let failures = PageFailures::new()
  let output = OutputPlan::new(config.output_dir)
  let partial = prepare_output(
    config,
    @cache.empty(config.output_dir),
    output,
    strict_wikilinks=true,
    strict_local_links=local_links,
    check_template_refs=true,
    check_mode=true,
    parsed~,
    failures=Some(failures),
  )
  for found in partial.diagnostics {
    let mut known = false
    for index, reported in diagnostics {
      if reported.severity != found.severity ||
        reported.code != found.code ||
        reported.path != found.path ||
        reported.line != found.line ||
        reported.column != found.column {
        continue
      }
      if reported.message == found.message {
        known = true
      } else if found.message.has_prefix(
          reported.message + "; Nearby valid targets",
        ) {
        // The complete plan can offer a suggestion the first pass could not.
        diagnostics[index] = found
        known = true
      }
    }
    if !known {
      diagnostics.push(found)
    }
  }
  if !output.complete {
    return false
  }
  if previous is Some((path, urls)) {
    diagnostics.append(
      check_previous_urls(path, urls, config, output, failures=Some(failures)),
    )
  }
  // The generated indexes were prepared after all, only without these notes.
  let retained = diagnostics.filter(d => d.code != Some("W002"))
  diagnostics.clear()
  for diagnostic in retained {
    diagnostics.push(diagnostic)
  }
  // Links cannot be read past broken frontmatter or an unclosed comment, nor
  // media sources in a shortcode that does not parse.
  let unread = failures.sources
    .iter()
    .any(entry => {
      parsed is Some(parsed) && parsed.parse_text(entry.0, entry.1) is Err(_)
    }) ||
    diagnostics.any(d => {
      d.severity == @diagnostic.Error &&
      (
        d.kind == Some(@lint.UnclosedComment) ||
        d.kind == Some(@lint.ShortcodeError)
      )
    })
  !failures.inconclusive && !unread
}
