///|
/// A URL the site published before, with its position in the file listing it.
priv struct PreviousUrl {
  url : String
  line : Int32
}

///|
/// Read previously published URLs from a sitemap, or from plain text with one
/// URL or root-relative path per line. Nothing is fetched, so a sitemap index
/// is refused rather than treated as an empty list.
fn parse_previous_urls(
  text : String,
) -> Result[Array[PreviousUrl], (Int32?, String)] {
  let text = text
    .strip_prefix("\u{feff}")
    .map(rest => rest.to_owned())
    .unwrap_or(text)
  let found : Array[PreviousUrl] = []
  if text.trim_start().has_prefix("<") {
    if text.contains("<sitemapindex") {
      return Err(
        (None, "this is a sitemap index; pass one of the sitemaps it lists"),
      )
    }
    let mut cursor = 0
    let mut line = 1
    fn line_at(position : Int32, from : Int32, line : Int32) -> Int32 {
      line + text[from:position].iter().filter(c => c == '\n').count()
    }

    while cursor < text.length() {
      let start = @strutil.find_str(text, cursor, "<loc>", text.length())
      if start < 0 {
        break
      }
      let comment = @strutil.find_str(text, cursor, "<!--", text.length())
      if comment >= 0 && comment < start {
        let end = @strutil.find_str(text, comment + 4, "-->", text.length())
        if end < 0 {
          break
        }
        line = line_at(end + 3, cursor, line)
        cursor = end + 3
        continue
      }
      let end = @strutil.find_str(text, start, "</loc>", text.length())
      if end < 0 {
        return Err((Some(line_at(start, cursor, line)), "unclosed <loc>"))
      }
      line = line_at(start, cursor, line)
      cursor = start
      let raw = text[start + 5:end].trim().to_owned()
      let url = match raw.strip_prefix("<![CDATA[") {
        Some(rest) => rest.trim_end(chars="]>").trim().to_owned()
        None => @strutil.strip_html_tags(raw).trim().to_owned()
      }
      found.push({ url, line, })
      line = line_at(end, cursor, line)
      cursor = end
    }
  } else {
    let mut line = 0
    for raw in text.split("\n") {
      line = line + 1
      let url = raw.trim().to_owned()
      if url != "" {
        found.push({ url, line, })
      }
    }
  }
  if found.is_empty() {
    return Err(
      (
        None,
        "no URLs found; expected a sitemap with <loc> entries, or one URL per line",
      ),
    )
  }
  for entry in found {
    if previous_url_path(entry.url) is None {
      return Err(
        (
          Some(entry.line),
          "'" + entry.url + "' is not an http(s) URL or a path starting with /",
        ),
      )
    }
  }
  Ok(found)
}

///|
/// The path of a previous URL, keeping any query. Its host is ignored, so a list
/// from an old domain can be checked against the site that replaces it.
fn previous_url_path(url : String) -> String? {
  let lower = url.to_lower()
  let path = if lower.has_prefix("https://") || lower.has_prefix("http://") {
    guard url.split_once("://") is Some((_, rest)) else { return None }
    match rest.find("/") {
      Some(slash) => rest[slash:].to_owned()
      None =>
        match rest.find("?") {
          Some(query) => "/" + rest[query:].to_owned()
          None => "/"
        }
    }
  } else if url.has_prefix("/") && !url.has_prefix("//") {
    url
  } else {
    return None
  }
  Some(path.split("#").next().unwrap_or("").to_owned())
}

///|
/// Report previously published URLs that neither a planned file nor a redirect
/// would still serve. `output` must be a complete plan.
fn check_previous_urls(
  path : String,
  urls : Array[PreviousUrl],
  config : BuildConfig,
  output : OutputPlan,
  failures~ : PageFailures? = None,
) -> Array[@diagnostic.Diagnostic] {
  let found : Array[@diagnostic.Diagnostic] = []
  let files : Map[String, Bool] = Map([])
  // Notes by the last segment of their route, to recognize a moved page.
  let names : Map[String, Array[String]] = Map([])
  for index, file in output.files {
    let key = output_path_key(file.0)
    files.set(key, true)
    if output.origins[index] is Page(source) && key.has_suffix("/index.html") {
      let name = @path.Path(@path.Path(key).dirname().to_string())
        .basename()
        .to_owned()
      let sources = names.get_or_init(name, () => [])
      if !sources.contains(source) {
        sources.push(source)
      }
    }
  }
  let base = local_link_base_path(config.site.base_url)
  let seen : Map[String, Bool] = Map([])
  for entry in urls {
    guard previous_url_path(entry.url) is Some(full) else { continue }
    if seen.contains(full) {
      continue
    }
    seen.set(full, true)
    let problem = if full.contains("?") {
      Some(
        "depends on a query string, which a static site cannot serve or redirect",
      )
    } else {
      match local_link_destination(full, "/", base) {
        Err(error) if error == outside_base_path =>
          Some("is outside this site's base path '" + base + "'")
        Err(error) => Some("cannot be checked: " + error)
        Ok(None) => None
        Ok(Some((url, _))) => {
          let exact = output_path_key(config.output_dir + url)
          let directory = output_path_key(
            config.output_dir +
            url.trim_end(chars="/").to_owned() +
            "/index.html",
          )
          if (files.contains(exact) && !url.has_suffix("/")) ||
            files.contains(directory) ||
            (failures is Some(failures) && failures.unknown(url, heading=false)) {
            None
          } else {
            let route = full[base.length():].to_owned()
            let name = @path.Path(url.trim_end(chars="/").to_owned())
              .basename()
              .to_owned()
            let name = name
              .strip_suffix(".html")
              .map(v => v.to_owned())
              .unwrap_or(name)
            let target = match names.get(name) {
              Some([source]) => "'" + source + "', which has the same name"
              _ => "the note that replaces it"
            }
            Some(
              "would no longer exist; add redirect_from: [" +
              route +
              "] to " +
              target,
            )
          }
        }
      }
    }
    if problem is Some(problem) {
      found.push(
        build_error(
          Some(path),
          Some(entry.line),
          None,
          "previous URL '" + entry.url + "' " + problem,
          kind=@lint.MissingPreviousUrl,
        ),
      )
    }
  }
  found
}
