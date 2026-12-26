///|
/// Explicit export selection. Private exports are plaintext, not access control.
#derive(Eq)
pub(all) enum Audience {
  Public
  Private
}

///|
pub extend Audience with Eq::{equal, not_equal}

///|
/// Source identities for boundary checks. Never retain excluded page content.
priv struct PublicProjection {
  denied_names : Map[String, Bool]
  denied_paths : Map[String, Bool]
  denied_sources : Map[String, Bool]
  // Includes skipped drafts and collection exclusions as well as visibility denials.
  denied_templates : Map[String, Bool]
}

///|
fn PublicProjection::new() -> PublicProjection {
  {
    denied_names: Map([]),
    denied_paths: Map([]),
    denied_sources: Map([]),
    denied_templates: Map([]),
  }
}

///|
fn public_url_output_path(url : String) -> String {
  if url == "/404.html" {
    url
  } else {
    url + "index.html"
  }
}

///|
fn public_route_key(url : String) -> String {
  let directory = url.has_suffix("/")
  let url = url.trim_end(chars="/").to_owned()
  if directory {
    url + "/index.html"
  } else if url.has_suffix("/index.html") {
    url
  } else if url.has_suffix(".html") || url.has_suffix(".htm") {
    url
  } else {
    url + "/index.html"
  }
}

///|
/// Collection exclusions supply identities from discovery alone. Never open
/// omitted files to classify their metadata.
fn PublicProjection::deny_source(
  self : PublicProjection,
  config : BuildConfig,
  path : String,
  slug : String,
  url : String,
) -> Unit {
  self.denied_names.set(@wikilink.lookup_key(slug), true)
  self.denied_paths.set(public_route_key(url), true)
  self.denied_sources.set(source_link_key(path), true)
  self.denied_templates.set(template_source_key(path), true)
  // Local Markdown source spellings are identities too, even when an
  // explicitly copied asset would otherwise satisfy the same URL. This is a
  // filesystem name, not a URL: authored links are decoded before comparison,
  // so a literal `%` in the filename must not be decoded here.
  let relative = relative_path(path, config.content_dir)
  if relative != ".." &&
    !relative.has_prefix("../") &&
    !@path.Path(relative).is_absolute() {
    let route = "/" +
      relative
      .split("/")
      .filter(part => part != "" && part != ".")
      .map(part => part.to_owned())
      .collect()
      .join("/")
    self.denied_paths.set(public_route_key(route), true)
    self.denied_paths.set(route, true)
  }
  let canonical_source = url.trim_end(chars="/").to_owned() + ".md"
  self.denied_paths.set(public_route_key(canonical_source), true)
}

///|
fn project_public_sources(
  sources : Array[SourceFile],
  collection : String,
  config : BuildConfig,
  output : OutputPlan,
  diagnostics : Array[@diagnostic.Diagnostic],
  parsed~ : ParsedSources? = None,
) -> Array[SourceFile] {
  guard output.public_projection is Some(projection) else { return sources }
  let selected : Array[SourceFile] = []
  for source in sources {
    let fm = match
      parse_frontmatter_cached(
        parsed,
        source.path,
        source.content,
        allow_missing_frontmatter=config.site.allow_missing_frontmatter ==
          Some(true),
      ) {
      Ok(fm) => fm
      Err(message) => {
        let (line, message) = message.location(offset=1)
        diagnostics.push(
          @diagnostic.of_lint_violation({
            path: source.path,
            line,
            column: None,
            kind: @lint.PublicationVisibilityError,
            message: "public audience: cannot classify frontmatter: " + message,
          }),
        )
        continue
      }
    }
    let reason = match fm.fields.get("visibility") {
      Some(@frontmatter.FStr("public")) => {
        if !config.include_drafts && is_draft(fm) {
          projection.denied_templates.set(
            template_source_key(source.path),
            true,
          )
        }
        selected.push(source)
        continue
      }
      Some(@frontmatter.FStr("private")) =>
        "visibility: private excluded from public audience"
      None => "visibility: missing; explicit public visibility required"
      _ => {
        diagnostics.push(
          @diagnostic.of_lint_violation({
            path: source.path,
            line: fm.field_line("visibility"),
            column: None,
            kind: @lint.PublicationVisibilityError,
            message: "visibility: expected exactly public or private (a string)",
          }),
        )
        continue
      }
    }
    let url = if collection == "_404" {
      "/404.html"
    } else {
      authored_source_url(collection, source.slug)
    }
    output.exclude_page(
      source.path,
      config.output_dir + public_url_output_path(url),
      reason,
    )
    projection.deny_source(config, source.path, source.slug, url)
    // Home-page copies and aliases can otherwise mask an excluded source.
    if is_root_page_for_site(config.site, source.slug) {
      projection.denied_paths.set("/index.html", true)
    }
    if fm.fields.get("aliases") is Some(@frontmatter.FArray(aliases)) {
      for alternate in aliases {
        if alternate is @frontmatter.FStr(name) {
          projection.denied_names.set(
            @wikilink.lookup_key(name.trim().to_owned()),
            true,
          )
        }
      }
    }
    for route in extract_redirect_paths(fm) {
      if redirect_destination(route) is Ok(path) {
        projection.denied_paths.set("/" + path, true)
      }
    }
  }
  selected
}

///|
/// The 404 is an audit source but never a page-index or backlink candidate.
/// Project the snapshot before loading templates, including in public mode.
fn snapshot_404(
  config : BuildConfig,
  output : OutputPlan,
  diagnostics : Array[@diagnostic.Diagnostic],
  parsed~ : ParsedSources? = None,
) -> Array[SourceFile] {
  let path = config.content_dir + "/404.md"
  if !@fs.path_exists(path) {
    return []
  }
  let content = @files.read_text(path) catch {
    @fs.IOError(message) => {
      diagnostics.push(
        build_io_error(Some(path), None, None, "cannot read 404.md: " + message),
      )
      return []
    }
  }
  let source : SourceFile = {
    path,
    filename: "404.md",
    slug: "404",
    content,
    fingerprint: "",
    stamp: 0L,
    link_targets: [],
  }
  project_public_sources([source], "_404", config, output, diagnostics, parsed~)
}

///|
fn with_404(
  collections : Array[CollectionSources],
  selected : Array[SourceFile],
) -> Array[CollectionSources] {
  if selected.is_empty() {
    return collections
  }
  let result = collections.copy()
  result.push({
    definition: {
      name: "_404",
      schema: standalone_default_schema(),
      content_dir: "",
      template: None,
      page_size: None,
      recursive: false,
      sort_order: @collections.DateDesc,
      description: None,
      exclude: [],
    },
    sources: selected,
  })
  result
}

///|
/// Run before considering final ownership: superseded public prose can still be
/// present in search. A selected authored wiki target wins over excluded names;
/// direct local routes still enforce the separate static/redirect boundary.
fn check_public_boundary(
  collections : Array[CollectionSources],
  page_index : Map[String, String],
  markdown_sources : Map[String, String],
  config : BuildConfig,
  output : OutputPlan,
  diagnostics : Array[@diagnostic.Diagnostic],
  parsed~ : ParsedSources? = None,
) -> Unit {
  guard output.public_projection is Some(projection) else { return }
  let selected_urls : Map[String, Bool] = Map([])
  for collection in collections {
    for source in collection.sources {
      selected_urls.set(
        authored_source_url(collection.definition.name, source.slug),
        true,
      )
    }
  }
  let base = local_link_base_path(config.site.base_url)
  for collection in collections {
    for source in collection.sources {
      if !source_is_visible(
          source,
          config.include_drafts,
          allow_missing_frontmatter=config.site.allow_missing_frontmatter ==
            Some(true),
          parsed~,
        ) {
        continue
      }
      guard parse_frontmatter_cached(
          parsed,
          source.path,
          source.content,
          allow_missing_frontmatter=config.site.allow_missing_frontmatter ==
            Some(true),
        )
        is Ok(fm) else {
        continue
      }
      let url = if collection.definition.name == "_404" {
        "/404.html"
      } else {
        authored_source_url(collection.definition.name, source.slug)
      }
      for field in collection.definition.schema.fields {
        if fm.fields.get(field.name) is Some(value) {
          for target in public_typed_refs(field.field_type, value) {
            let key = @wikilink.lookup_key(target)
            let denied_route = match page_index.get(key) {
              Some(route) => public_route_denied(projection, route)
              None => false
            }
            if (projection.denied_names.contains(key) || denied_route) &&
              !selected_urls.contains(page_index.get(key).unwrap_or("")) {
              diagnostics.push(
                @diagnostic.of_lint_violation({
                  path: source.path,
                  line: fm.field_line(field.name),
                  column: None,
                  kind: @lint.PublicationVisibilityError,
                  message: field.name +
                  ": reference '" +
                  target +
                  "' crosses the public audience boundary",
                }),
              )
            }
          }
        }
      }
      for link in @wikilink.extract(fm.body, source.path) {
        let key = @wikilink.lookup_key(link.target)
        let denied_route = match page_index.get(key) {
          Some(route) => public_route_denied(projection, route)
          None => false
        }
        if (projection.denied_names.contains(key) || denied_route) &&
          !selected_urls.contains(page_index.get(key).unwrap_or("")) {
          diagnostics.push(
            @diagnostic.of_lint_violation({
              path: source.path,
              line: None,
              column: None,
              kind: @lint.PublicationVisibilityError,
              message: "[[" +
              link.target +
              "]]: reference crosses the public audience boundary",
            }),
          )
        }
      }
      for link in @markdown.link_destinations(fm.body, include_images=true) {
        let target = link.target
        let denied_source = match
          markdown_source_path(target, source.path, lenient=true) {
          // The same file may independently publish under a standalone root.
          Some((key, _)) =>
            projection.denied_sources.contains(key) &&
            !markdown_sources.contains(key)
          None => false
        }
        let destination = published_destination(
          link,
          source.path,
          markdown_sources,
          base,
        )
        let denied_route = match
          local_link_destination(destination, url, base) {
          Ok(Some((route, _))) => public_route_denied(projection, route)
          _ => false
        }
        if denied_source || denied_route {
          diagnostics.push(
            @diagnostic.of_lint_violation({
              path: source.path,
              line: None,
              column: None,
              kind: @lint.PublicationVisibilityError,
              message: "local link '" +
              target +
              "': reference crosses the public audience boundary",
            }),
          )
        }
      }
    }
  }
}

///|
fn public_typed_refs(
  field_type : @schema.FieldType,
  value : @frontmatter.FrontmatterValue,
) -> Array[String] {
  match (field_type, value) {
    (@schema.TOptional(inner), value) => public_typed_refs(inner, value)
    (@schema.TArray(inner), @frontmatter.FArray(values)) =>
      values
      .iter()
      .flat_map(value => public_typed_refs(inner, value).iter())
      .collect()
    (@schema.TRef(_), @frontmatter.FStr(target)) => [target]
    _ => []
  }
}

///|
/// Local links may resolve to either an exact file or a directory index. Deny
/// both candidates, independently of later static/redirect ownership.
fn public_route_denied(projection : PublicProjection, route : String) -> Bool {
  let exact = route.trim_end(chars="/").to_owned()
  projection.denied_paths.contains(exact) ||
  projection.denied_paths.contains(exact + "/index.html") ||
  projection.denied_paths.contains(public_route_key(route))
}

///|
/// Lexical identity only; symlinks and concurrent writers are outside this mode.
fn public_source_path_key(path : String) -> String {
  absolute_path(path)
}
