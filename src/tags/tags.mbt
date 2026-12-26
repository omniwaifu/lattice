///|
/// Typed tag extraction + rendering artifacts.
///
/// Tags are only extracted from typed frontmatter array fields (`Array[String]`)
/// and are normalized to URL slugs.
pub(all) struct TagRef {
  value : String
  slug : String
}

///|
pub(all) struct TaggedPage {
  title : String
  url : String
  slug : String
}

///|
pub(all) struct TagPage {
  tag : String
  slug : String
  pages : Array[TaggedPage]
}

///|
pub(all) struct TagSummary {
  tag : String
  slug : String
  count : Int32
}

///|
pub(all) struct TagIndex {
  tags : Array[TagSummary]
}

///|
pub fn tag_url(slug : String) -> String {
  "/tags/" + slug + "/"
}

///|
/// Obsidian accepts frontmatter tags with or without a leading `#`; both name
/// the same tag, so the marker is neither displayed nor part of the route.
fn authored_tag(raw : String) -> String {
  let trimmed = @strutil.trim(raw)
  if trimmed.has_prefix("#") {
    @strutil.trim(@strutil.substr(trimmed, 1, trimmed.length()))
  } else {
    trimmed
  }
}

///|
/// Every nested route segment must name a real directory below `/tags/`.
fn route_segment_error(slug : String) -> String? {
  let mut error = None
  for segment in slug.split("/") {
    if segment == "." || segment == ".." {
      return Some("a dot path component")
    }
    if segment == "" {
      error = Some("an empty path component")
    }
  }
  error
}

///|
/// Extract tags from frontmatter field `tags_field`.
///
/// - Missing field: empty tag list.
/// - Present field must be `Array[String]`.
/// - A leading `#` is dropped; the route comes from `@slug.label_to_slug`.
pub fn extract(
  fm : @frontmatter.Frontmatter,
  tags_field : String,
) -> Result[Array[TagRef], String] {
  match fm.fields.get(tags_field) {
    None => Ok([])
    Some(value) =>
      match value {
        @frontmatter.FArray(items) => {
          let seen : Map[String, Bool] = Map([])
          let tags : Array[TagRef] = []
          let mut i = 0
          while i < items.length() {
            match items[i] {
              @frontmatter.FStr(raw) => {
                let tag_value = authored_tag(raw)
                if tag_value.length() > 0 {
                  let tag_slug = @slug.label_to_slug(tag_value)
                  // Validate after extension stripping and normalization.
                  if route_segment_error(tag_slug) is Some(problem) {
                    return Err("tag '" + tag_value + "' has " + problem)
                  }
                  if !seen.contains(tag_slug) {
                    seen.set(tag_slug, true)
                    tags.push({ value: tag_value, slug: tag_slug, })
                  }
                }
              }
              _ =>
                return Err("expected Array[String], found non-string element")
            }
            i = i + 1
          }
          Ok(tags)
        }
        _ => Err("expected Array[String]")
      }
  }
}

///|
pub fn render_page_tags(tags : Array[TagRef], base~ : String = "") -> String {
  if tags.length() == 0 {
    return ""
  }
  let out = StringBuilder()
  out.write_string("<section>\n<h2>Tags</h2>\n<ul>\n")
  let mut i = 0
  while i < tags.length() {
    let tag = tags[i]
    out.write_string("<li>")
    out.write_string(@html.anchor(mounted(base, tag_url(tag.slug)), tag.value))
    out.write_string("</li>\n")
    i = i + 1
  }
  out.write_string("</ul>\n</section>\n")
  out.to_string()
}

///|
pub fn render_tag_page(page : TagPage, base~ : String = "") -> String {
  let out = StringBuilder()
  out.write_string("<main>\n")
  out.write_string("<h1>Tag: ")
  out.write_string(@strutil.escape_html_body(page.tag))
  out.write_string("</h1>\n")
  out.write_string("<p>")
  out.write_string(page.pages.length().to_string())
  out.write_string(" page(s)</p>\n")
  out.write_string("<ul>\n")
  let mut i = 0
  while i < page.pages.length() {
    let p = page.pages[i]
    out.write_string("<li>")
    out.write_string(@html.anchor(mounted(base, p.url), p.title))
    out.write_string(" <code>")
    out.write_string(@strutil.escape_html_body(p.slug))
    out.write_string("</code></li>\n")
    i = i + 1
  }
  out.write_string("</ul>\n</main>\n")
  out.to_string()
}

///|

///|
/// Generated links carry the publication mount (`/wiki`); URLs stay relative
/// to the publication root everywhere else.
fn mounted(base : String, url : String) -> String {
  if url.has_prefix("/") {
    base + url
  } else {
    url
  }
}

///|
pub fn render_tag_index(index : TagIndex, base~ : String = "") -> String {
  let out = StringBuilder()
  out.write_string("<main>\n")
  out.write_string("<h1>Tags</h1>\n")
  if index.tags.length() == 0 {
    out.write_string("<p>No tags found.</p>\n")
    out.write_string("</main>\n")
    return out.to_string()
  }
  out.write_string("<ul>\n")
  let mut i = 0
  while i < index.tags.length() {
    let t = index.tags[i]
    out.write_string("<li>")
    out.write_string(@html.anchor(mounted(base, tag_url(t.slug)), t.tag))
    out.write_string(" (")
    out.write_string(t.count.to_string())
    out.write_string(")</li>\n")
    i = i + 1
  }
  out.write_string("</ul>\n")
  out.write_string("</main>\n")
  out.to_string()
}
