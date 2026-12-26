///|
priv struct RedirectClaim {
  source : String
  line : Int32?
  route : String
  target : String
}

///|
/// Redirects are publication-relative URL paths. Decode once, before comparing
/// ownership, so a link and its redirect always refer to the same file.
fn redirect_destination(route : String) -> Result[String, String] {
  if !route.has_prefix("/") ||
    route.contains("?") ||
    route.contains("#") ||
    route.iter().any(c => c.is_whitespace()) {
    return Err(
      "expected a path starting with / without whitespace, query or fragment",
    )
  }
  local_link_path(route, reject_dots=true).map(redirect_url_to_output_path)
}

///|
/// Reserve authored and generated output first, including paths reused from
/// cache. A redirect can add a route only while that destination is free.
fn plan_redirects(
  config : BuildConfig,
  output : OutputPlan,
  collections : Array[CollectionSources],
  source_urls : Map[String, String],
  source_marks : Map[String, (String, Int32)],
  parsed : ParsedSources,
  diagnostics : Array[@diagnostic.Diagnostic],
) -> Int32 {
  let claims : Array[RedirectClaim] = []
  let files : Map[String, Bool] = Map([])
  for coll in collections {
    for src in coll.sources {
      guard source_urls.get(src.path) is Some(url) else { continue }
      guard source_marks.get(url) is Some((path, _)) else { continue }
      files.set(path, true)
      if is_root_page_for_site(config.site, src.slug) &&
        url == collection_page_url(coll.definition.name, src.slug) {
        files.set(output_path_key(root_page_output_path(config)), true)
      }
      guard parsed.parse_text(src.path, src.content) is Ok(fm) else { continue }
      let routes = extract_redirect_paths(fm)
      if routes.is_empty() {
        continue
      }
      let line = fm.field_line("redirect_from")
      for route in routes {
        claims.push({ source: src.path, line, route, target: url, })
      }
    }
  }
  if claims.is_empty() {
    return 0
  }
  files.set(output_path_key(config.output_dir + "/style.css"), true)
  for (file, _) in output.files {
    files.set(file, true)
  }
  // Include parent directories of cached files as well as the planned files.
  for path in files.keys() {
    output.add_directory(@path.Path(path).dirname().to_string())
  }
  claims.sort_by((left, right) => compare_code_units(left.source, right.source))
  let owners : Map[String, RedirectClaim] = Map([])
  for claim in claims {
    let destination = match redirect_destination(claim.route) {
      Ok(path) => path
      Err(message) => {
        diagnostics.push(
          build_error(
            Some(claim.source),
            claim.line,
            None,
            "redirect_from '" + claim.route + "': " + message,
            kind=@lint.OutputConflict,
          ),
        )
        continue
      }
    }
    let path = output.contained_path(
      config.output_dir + "/" + destination,
      false,
    ) catch {
      @fs.IOError(message) => {
        diagnostics.push(
          build_error(
            Some(claim.source),
            claim.line,
            None,
            "redirect_from: " + message,
            kind=@lint.OutputConflict,
          ),
        )
        continue
      }
    }
    if owners.get(path) is Some(first) {
      if first.target != claim.target {
        diagnostics.push(
          build_warning(
            Some(claim.source),
            claim.line,
            None,
            "duplicate redirect source '" +
            claim.route +
            "' already points to " +
            first.target +
            " from " +
            first.source +
            "; ignoring claim for " +
            claim.target,
            warning=DuplicateRedirect,
          ),
        )
      }
      continue
    }
    let mut parent = path
    while parent != output.root && !files.contains(parent) {
      let next = @path.Path(parent).dirname().to_string()
      if next == parent {
        break
      }
      parent = next
    }
    if files.contains(parent) || output.directory_index.contains(path) {
      diagnostics.push(
        build_error(
          Some(claim.source),
          claim.line,
          None,
          "redirect_from '" +
          claim.route +
          "' conflicts with another output at " +
          (if files.contains(parent) { parent } else { path }),
          kind=@lint.OutputConflict,
        ),
      )
      continue
    }
    let html = render_redirect_page(
      @strutil.absolute_url(config.site.base_url, claim.target),
    )
    output.write_text(path, html) catch {
      @fs.IOError(message) => {
        diagnostics.push(
          build_error(
            Some(claim.source),
            claim.line,
            None,
            "redirect_from: " + message,
            kind=@lint.OutputConflict,
          ),
        )
        continue
      }
    }
    owners.set(path, claim)
    files.set(path, true)
  }
  owners.length()
}
