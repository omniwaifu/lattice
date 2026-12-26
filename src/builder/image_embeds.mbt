///|
fn image_embed_target_supported(target : String) -> Bool {
  if target.is_empty() ||
    target.has_prefix("/") ||
    target.contains("\\") ||
    target.contains(":") ||
    target.contains("|") ||
    target.contains("#") ||
    target.contains("?") ||
    target.iter().any(fn(c) { c.is_control() }) {
    return false
  }
  if target
    .split("/")
    .any(fn(part) { part == ".." || part == "." || part.is_empty() }) {
    return false
  }
  let lower = target.to_lower()
  [".png", ".jpg", ".jpeg", ".gif", ".webp", ".avif", ".bmp"].any(fn(ext) {
    lower.has_suffix(ext)
  })
}

///|
fn image_asset_url(relative_path : String) -> String {
  "/" +
  relative_path.split("/").map(fn(part) { @percent.encode(part) }).join("/")
}

///|
/// Use only the existing static snapshot: no vault-wide discovery or new copy
/// policy. A blank destination records ambiguity instead of choosing by order.
fn register_image_assets(
  config : BuildConfig,
  index : Map[String, String],
  collections : Array[CollectionSources],
  parsed~ : ParsedSources? = None,
) -> Unit {
  if !collections
    .iter()
    .flat_map(c => c.sources.iter())
    .any(fn(source) {
      match
        parse_frontmatter_cached(
          parsed,
          source.path,
          source.content,
          allow_missing_frontmatter=config.site.allow_missing_frontmatter ==
            Some(true),
        ) {
        Ok(fm) => !@markdown.extract_image_embeds(fm.body).is_empty()
        Err(_) => false
      }
    }) {
    return
  }
  let static_dir = static_dir_name(config.site)
  guard @assets.read_static_selected(
      config.content_dir,
      static_dir,
      config.site.static_allowlist,
    )
    is Ok(selection) else {
    return
  }
  let assets = selection.assets
  let qualified_prefix = output_path_key(static_dir) + "/"
  for asset in assets {
    let path = output_path_key(static_dir + "/" + asset.relative_path)
    if !image_embed_target_supported(path) {
      continue
    }
    let url = image_asset_url(path)
    let parts = asset.relative_path.split("/").to_array()
    let basename = parts[parts.length() - 1].to_owned()
    for target in [asset.relative_path, basename] {
      if target.has_prefix(qualified_prefix) {
        continue
      }
      let key = @markdown.image_embed_key(target)
      match index.get(key) {
        None => index.set(key, url)
        Some(previous) => if previous != url { index.set(key, "") }
      }
    }
  }
  // Fully qualified published paths win over coincidentally identical
  // static-relative names, so every ambiguous basename has an escape hatch.
  for asset in assets {
    let path = output_path_key(static_dir + "/" + asset.relative_path)
    if image_embed_target_supported(path) {
      index.set(@markdown.image_embed_key(path), image_asset_url(path))
    }
  }
}

///|
/// The body is a suffix of the original source, including for BOM-only notes.
/// Tag every candidate with its position in one diagnostic-only Markdown pass.
/// Parsing distinguishes real embeds from escaped markers and code examples.
/// Trust only locations that still match the unmodified parse, in AST order.
fn image_embed_locations(
  source : String,
  body : String,
  targets : Array[String],
) -> Array[(Int32?, Int32?)] {
  let positions : Map[String, (Int32?, Int32?)] = Map([])
  let tagged = StringBuilder()
  let offset = source.length() - body.length()
  let mut line = 1
  let mut line_start = 0
  let mut cursor = offset
  for i = 0; i < source.length(); i = i + 1 {
    if source[i] == '\n' {
      line += 1
      line_start = i + 1
    } else if i >= offset && source[i] == '!' && source[i:].has_prefix("![[") {
      let id = i.to_string()
      positions.set(id, (Some(line), Some(i - line_start + 1)))
      tagged.write_view(source[cursor:i + 3])
      tagged.write_string(id)
      tagged.write_char(':')
      cursor = i + 3
    }
  }
  tagged.write_view(source[cursor:])
  let marked = @markdown.extract_image_embeds(tagged.to_string())
  let locations : Array[(Int32?, Int32?)] = []
  for i, target in targets {
    if marked.length() == targets.length() &&
      marked[i].split_once(":") is Some((id, text)) &&
      @strutil.trim(text.to_owned()) == target {
      locations.push(positions.get(id.to_owned()).unwrap_or((None, None)))
    } else {
      locations.push((None, None))
    }
  }
  locations
}

///|
fn check_image_embeds(
  collections : Array[CollectionSources],
  config : BuildConfig,
  index : Map[String, String],
  output : OutputPlan,
  violations : Array[@lint.LintViolation],
  unsupported_only~ : Bool = false,
  parsed~ : ParsedSources? = None,
) -> Unit {
  let final_assets : Map[String, Bool] = Map([])
  for i = 0; i < output.files.length(); i = i + 1 {
    let (path, contents) = output.files[i]
    let relative = relative_path(path, output.root)
    let is_asset = match (output.origins[i], contents) {
      (StaticAsset(_), Binary(_)) => true
      _ => false
    }
    final_assets.set(image_asset_url(relative), is_asset)
  }
  for source in collections.iter().flat_map(c => c.sources.iter()) {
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
    let targets = @markdown.extract_image_embeds(fm.body)
    let mut locations : Array[(Int32?, Int32?)] = []
    for i, target in targets {
      if unsupported_only && image_embed_target_supported(target) {
        continue
      }
      let key = @markdown.image_embed_key(target)
      let message = if !image_embed_target_supported(target) {
        Some(
          "unsupported target; use a local PNG, JPEG, GIF, WebP, AVIF or BMP path without a fragment",
        )
      } else {
        match index.get(key) {
          None =>
            Some("attachment not found in the configured static directory")
          Some("") =>
            Some("ambiguous attachment name; use a static-root-qualified path")
          Some(url) =>
            if final_assets.get(url) == Some(true) {
              None
            } else {
              Some(
                "destination is not a retained static asset in the publication plan",
              )
            }
        }
      }
      if message is Some(message) {
        if locations.is_empty() {
          locations = image_embed_locations(source.content, fm.body, targets)
        }
        let (line, column) = locations[i]
        violations.push({
          path: source.path,
          line,
          column,
          kind: @lint.BrokenWikilink,
          message: "image embed " + key + ": " + message,
        })
      }
    }
  }
}
