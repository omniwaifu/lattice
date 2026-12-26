///|
/// An absolute base URL may mount the publication under a path. No origin lookup
/// or network request is involved; explicit schemes and network URLs are skipped.
fn local_link_base_path(base : String) -> String {
  match base.split_once("://") {
    Some((_, rest)) =>
      match rest.split_once("/") {
        Some((_, path)) =>
          ("/" + path.to_owned()).trim_end(chars="/").to_owned()
        None => ""
      }
    None =>
      if base.has_prefix("/") && !base.has_prefix("//") {
        base.trim_end(chars="/").to_owned()
      } else {
        ""
      }
  }
}

///|
/// Keep internal graph identities publication-relative. Add the configured
/// mount only at the HTML boundary, preserving same-page fragments.
fn mounted_href(base : String, url : String) -> String {
  if url.has_prefix("/") {
    base + url
  } else {
    url
  }
}

///|
/// The publication mount for generated navigation, e.g. `/wiki`, or empty.
fn site_mount(site : @config.SiteConfig) -> String {
  local_link_base_path(site.base_url)
}

///|
fn published_destination(
  link : @markdown.LinkDestination,
  path : String,
  sources : Map[String, String],
  base : String,
) -> String {
  if !link.is_image &&
    markdown_source_link(link.target, path, sources) is Some(url) {
    mounted_href(base, url)
  } else {
    link.target
  }
}

///|
/// Normalize URL segments before mapping them into the output directory. Reject
/// encoded separators and backslashes rather than inventing server semantics.
fn local_link_path(
  path : String,
  reject_dots~ : Bool = false,
) -> Result[String, String] {
  if path.contains("//") {
    return Err("repeated path separators are not supported")
  }
  let parts : Array[String] = []
  let mut directory = false
  for raw in path.split("/") {
    let segment = @percent.decode(raw) catch {
      _ => return Err("malformed percent encoding")
    }
    if segment.contains("/") ||
      segment.contains("\\") ||
      segment.iter().any(c => c.is_ascii_control()) {
      return Err(
        "encoded separators, backslashes and control characters are not supported",
      )
    }
    if reject_dots && (segment == "." || segment == "..") {
      return Err("dot path segments are not allowed in redirects")
    }
    directory = segment == "" || segment == "." || segment == ".."
    match segment {
      "" | "." => ()
      ".." => {
        let _ = parts.pop()
      }
      _ => parts.push(segment)
    }
  }
  let normalized = "/" + parts.join("/")
  Ok(if directory && normalized != "/" { normalized + "/" } else { normalized })
}

///|
let outside_base_path = "destination is outside the configured publication base path"

///|
fn local_link_destination(
  target : String,
  source_url : String,
  base : String,
) -> Result[(String, String?)?, String] {
  let target = target.trim().to_owned()
  if target.has_prefix("//") {
    return Ok(None)
  }
  let first = target
    .split("#")
    .next()
    .unwrap_or("")
    .to_owned()
    .split("?")
    .next()
    .unwrap_or("")
    .to_owned()
    .split("/")
    .next()
    .unwrap_or("")
    .to_owned()
  if first.split_once(":") is Some((scheme, _)) {
    if scheme.iter().next() is Some(initial) &&
      initial.is_ascii_alphabetic() &&
      scheme
      .iter()
      .all(c => {
        c.is_ascii_alphabetic() ||
        c.is_ascii_digit() ||
        c == '+' ||
        c == '-' ||
        c == '.'
      }) {
      let lower = scheme.to_lower()
      if lower == "http" || lower == "https" {
        let rest = target[scheme.length() + 1:].to_owned()
        if !rest.has_prefix("//") {
          // Obsidian opens `https:/host/x`, but a browser treats it as a path on a
          // site served over the same scheme. Report it; never rewrite or fetch it.
          return Err(
            "'" +
            scheme.to_owned() +
            ":' needs '//' before the host, or browsers can resolve it on this site; did you mean '" +
            scheme.to_owned() +
            "://" +
            rest.trim_start(chars="/\\").to_owned() +
            "'?",
          )
        }
      }
      return Ok(None)
    }
    return Err(
      "an ambiguous colon in the first URL segment must be percent-encoded",
    )
  }
  if target.iter().any(c => c.is_ascii_control()) {
    return Err("control characters in URLs are not supported")
  }
  if target.contains("\\") {
    return Err("backslash URL resolution is not supported")
  }
  let (before_fragment, fragment) = match target.split_once("#") {
    Some((page, fragment)) => {
      let decoded = @percent.decode(fragment) catch {
        _ => return Err("malformed fragment percent encoding")
      }
      (page.to_owned(), if decoded == "" { None } else { Some(decoded) })
    }
    None => (target, None)
  }
  let path = match before_fragment.split_once("?") {
    Some((path, _)) => path.to_owned()
    None => before_fragment
  }
  let mounted = base + source_url
  let absolute = if path == "" {
    mounted
  } else if path.has_prefix("/") {
    path
  } else {
    let parts = mounted.split("/").map(part => part.to_owned()).collect()
    let _ = parts.pop()
    parts.join("/") + "/" + path
  }
  let normalized = match local_link_path(absolute) {
    Ok(path) => path
    Err(error) => return Err(error)
  }
  let base = match local_link_path(base) {
    Ok(path) => path.trim_end(chars="/").to_owned()
    Err(error) => return Err(error)
  }
  if base != "" && normalized != base && !normalized.has_prefix(base + "/") {
    return Err(outside_base_path)
  }
  let relative = normalized[base.length():].to_owned()
  Ok(Some((if relative == "" { "/" } else { relative }, fragment)))
}

///|
fn check_output_local_links(
  collections : Array[CollectionSources],
  source_urls : Map[String, String],
  config : BuildConfig,
  output : OutputPlan,
  violations : Array[@lint.LintViolation],
  markdown_sources~ : Map[String, String] = Map([]),
  parsed~ : ParsedSources? = None,
  failures~ : PageFailures? = None,
) -> Unit {
  let files : Map[String, OutputContents] = Map([])
  let owners : Map[String, OutputOrigin] = Map([])
  for i = 0; i < output.files.length(); i = i + 1 {
    let (path, contents) = output.files[i]
    files.set(output_path_key(path), contents)
    owners.set(output_path_key(path), output.origins[i])
  }
  // Only this explicitly retained publication asset is eligible. Never accept
  // arbitrary old output files, which may be stale or previously private pages.
  let stylesheet = output_path_key(config.output_dir + "/style.css")
  if !files.contains(stylesheet) &&
    output.excluded.any(entry => {
      entry.path == "style.css" &&
      entry.kind == "generated" &&
      entry.reason == "existing optional stylesheet retained"
    }) {
    let exists = @fs.is_file(stylesheet) catch { _ => false }
    if exists {
      files.set(stylesheet, OptionalText(""))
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
      let source_url = match source_urls.get(source.path) {
        Some(url) => url
        None => continue
      }
      let source_path = output_path_key(
        config.output_dir + public_url_output_path(source_url),
      )
      // Audit only authored pages that retain final ownership of their canonical route.
      let owned = match owners.get(source_path) {
        Some(Page(path)) => path == source.path
        _ => false
      }
      // A note set aside for its own errors still has links worth auditing.
      let set_aside = failures is Some(failures) &&
        failures.sources.contains(source.path)
      if !owned && !set_aside && output.audience is None {
        continue
      }
      let body = match
        parse_frontmatter_cached(
          parsed,
          source.path,
          source.content,
          allow_missing_frontmatter=config.site.allow_missing_frontmatter ==
            Some(true),
        ) {
        Ok(fm) => fm.body
        Err(_) => continue
      }
      let mut has_base = false
      if files.get(source_path) is Some(Text(html)) {
        let _ = published_html_fragments(html, on_tag=fn(_, tag, _, _) {
          if tag == "base" {
            has_base = true
          }
        })
      }
      let seen : Map[@markdown.LinkDestination, Bool] = Map([])
      for link in @markdown.link_destinations(body, include_images=true) {
        if seen.contains(link) {
          continue
        }
        seen.set(link, true)
        let target = link.target
        let destination = published_destination(
          link,
          source.path,
          markdown_sources,
          base,
        )
        let resolved = local_link_destination(destination, source_url, base)
        let error = match resolved {
          Err(error) => Some(error)
          Ok(None) => None
          Ok(Some((url, fragment))) =>
            if has_base {
              Some("HTML base elements are outside this local URL audit")
            } else {
              let exact = output_path_key(config.output_dir + url)
              let index = output_path_key(
                config.output_dir +
                url.trim_end(chars="/").to_owned() +
                "/index.html",
              )
              let path = if files.contains(exact) && !url.has_suffix("/") {
                exact
              } else {
                index
              }
              match files.get(path) {
                _ if failures is Some(failures) &&
                  (!files.contains(path) || fragment is Some(_)) &&
                  failures.unknown(url, heading=fragment is Some(_)) => None
                None if link.is_image =>
                  Some(
                    unpublished_media_reason(
                      config,
                      source.path,
                      link,
                      url,
                      base,
                    ),
                  )
                None =>
                  Some(
                    "destination '" + url + "' is not in the publication plan",
                  )
                Some(contents) =>
                  if fragment is Some(fragment) &&
                    (
                      path.to_lower().has_suffix(".html") ||
                      path.to_lower().has_suffix(".htm")
                    ) {
                    let html = match contents {
                      Text(html) | OptionalText(html) => html
                      Binary(bytes) => @utf8.decode_lossy(bytes)
                    }
                    if published_html_fragments(html).contains(fragment) {
                      None
                    } else {
                      Some(
                        "fragment '" +
                        fragment +
                        "' not found in published page '" +
                        url +
                        "'",
                      )
                    }
                  } else {
                    None
                  }
              }
            }
        }
        if error is Some(error) {
          // Do not invent a source location when the same spelling occurs in code,
          // metadata or several links. The file and exact destination remain actionable.
          let (line, column) = local_link_location(source.content, target)
          violations.push({
            path: source.path,
            line,
            column,
            kind: @lint.BrokenLocalLink,
            message: "local link '" + target + "': " + error,
          })
        }
      }
    }
  }
}

///|
/// The position of a link destination when its spelling has one source location.
/// A link whose text repeats its destination, `[https:/x](https:/x)`, is located
/// by the `](` that opens the destination.
fn local_link_location(content : String, target : String) -> (Int32?, Int32?) {
  if target == "" {
    return (None, None)
  }
  if content.split(target).count() == 2 {
    return line_col_of_first(content, target)
  }
  for opener in ["](", "](<"] {
    let needle = opener + target
    if content.split(needle).count() == 2 {
      return match line_col_of_first(content, needle) {
        (Some(line), Some(column)) =>
          (Some(line), Some(column + opener.length()))
        located => located
      }
    }
  }
  (None, None)
}

///|
/// Collapse `.` and `..` segments of a filesystem path without touching disk.
fn normalize_vault_path(path : String) -> String {
  @path.Path(path).normalize().to_string().trim_end(chars="/").to_owned()
}

///|
/// `file` relative to `root` with `/` separators, when it lies inside `root`.
/// Lexical, like the rest of the portable filesystem API: symlinks are not
/// resolved.
fn path_within(root : String, file : String) -> String? {
  try {
    let base = @path.Path(root).resolve().normalize()
    let relative = @path.Path(file)
      .resolve()
      .normalize()
      .relative(base~)
      .to_string()
      .replace_all(old="\\", new="/")
    if relative == "" ||
      relative == "." ||
      relative == ".." ||
      relative.has_prefix("../") ||
      @path.Path(relative).is_absolute() {
      None
    } else {
      Some(relative)
    }
  } catch {
    _ => None
  }
}

///|
/// Why a local image or video will not load, distinguishing a missing file from
/// one that exists in the vault but is not published at the linked URL. A
/// relative path is looked up from the note's folder, as Obsidian does; a
/// root-relative one in the content directory. If nothing is there, the same
/// path is tried in the static directory, so `/map.png` can name the published
/// `/static/map.png`. Only existence is read; nothing is copied or fetched.
fn unpublished_media_reason(
  config : BuildConfig,
  source_path : String,
  link : @markdown.LinkDestination,
  url : String,
  base : String,
) -> String {
  let noun = if link.is_video { "video" } else { "image" }
  let authored = link.target
    .trim()
    .split("#")
    .next()
    .unwrap_or("")
    .to_owned()
    .split("?")
    .next()
    .unwrap_or("")
    .to_owned()
  let decoded = @percent.decode(authored) catch { _ => authored }
  // `url` is already decoded, normalized and relative to the base path.
  let candidate = if authored.has_prefix("/") {
    config.content_dir + url
  } else {
    let folder = match source_path.rev_find("/") {
      Some(slash) => source_path[:slash].to_owned()
      None => "."
    }
    folder + "/" + decoded
  }
  let expected = normalize_vault_path(candidate)
  let static_dir = static_dir_name(config.site)
  let static_root = @strutil.join_path(config.content_dir, static_dir)
  let in_static = normalize_vault_path(
    static_root + "/" + (if authored.has_prefix("/") { url } else { decoded }),
  )
  fn is_file(path : String) -> Bool {
    @fs.is_file(path) catch {
      _ => false
    }
  }
  let file = if is_file(expected) {
    expected
  } else if path_within(static_root, in_static) is Some(_) && is_file(in_static) {
    in_static
  } else {
    return "\{noun} '\{url}' is not in the publication plan and no file exists at '\{expected}'"
  }
  match path_within(static_root, file) {
    None =>
      "\{noun} '\{url}' exists at '\{file}' but is outside the static directory '\{static_dir}', so it is not published"
    Some(relative) =>
      if config.site.static_allowlist is Some(list) && !list.contains(relative) {
        "\{noun} '\{url}' exists at '\{file}' but static_allowlist does not publish it"
      } else {
        let prefix = normalize_vault_path(static_dir)
        if prefix.has_prefix("/") || prefix.has_prefix("..") {
          "\{noun} '\{url}' is not where the static directory is published"
        } else {
          let published = mounted_href(
            base,
            "/" + @strutil.join_path(prefix, relative),
          )
          "'\{file}' is published at '\{published}', not at '\{mounted_href(base, url)}'; link the published path"
        }
      }
  }
}
