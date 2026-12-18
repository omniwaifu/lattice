///|
/// Shared per-pass frontmatter parse cache keyed by normalized source path.
/// Ensures each discovered Markdown source is parsed at most once across
/// discovery, visibility classification, indexing, rendering, and auditing.
priv struct ParsedSources {
  allow_missing_frontmatter : Bool
  tags_field : String
  entries : Map[String, Result[@frontmatter.Frontmatter, @frontmatter.ParseError]]
  mut parse_count : Int
}

///|
fn ParsedSources::new(
  allow_missing_frontmatter? : Bool = false,
  tags_field? : String = "tags",
) -> ParsedSources {
  { allow_missing_frontmatter, tags_field, entries: Map([]), parse_count: 0 }
}

///|
fn ParsedSources::key(path : String) -> String {
  @path.Path(path).normalize().to_string()
}

///|
fn ParsedSources::parse_text(
  self : ParsedSources,
  path : String,
  content : String,
) -> Result[@frontmatter.Frontmatter, @frontmatter.ParseError] {
  let key = ParsedSources::key(path)
  match self.entries.get(key) {
    Some(cached) => cached
    None => {
      // Every consumer, from schema checks to tag pages and exports, reads the
      // configured tags field through this cache, so `tags: foo` is `[foo]` once.
      let result = @frontmatter.parse_detailed(
        content,
        allow_missing_frontmatter=self.allow_missing_frontmatter,
      ).map(fm => fm.scalar_as_list(self.tags_field))
      self.parse_count = self.parse_count + 1
      self.entries.set(key, result)
      result
    }
  }
}

///|
fn parse_frontmatter_cached(
  parsed : ParsedSources?,
  path : String,
  content : String,
  allow_missing_frontmatter? : Bool = false,
) -> Result[@frontmatter.Frontmatter, @frontmatter.ParseError] {
  match parsed {
    Some(cache) => cache.parse_text(path, content)
    None =>
      @frontmatter.parse_detailed(
        content,
        allow_missing_frontmatter~,
      )
  }
}
