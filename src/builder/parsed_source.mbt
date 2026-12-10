///|
/// Shared per-pass frontmatter parse cache keyed by normalized source path.
/// Ensures each discovered Markdown source is parsed at most once across
/// discovery, visibility classification, indexing, rendering, and auditing.
priv struct ParsedSources {
  allow_missing_frontmatter : Bool
  entries : Map[String, Result[@frontmatter.Frontmatter, @frontmatter.ParseError]]
  mut parse_count : Int
}

///|
fn ParsedSources::new(
  allow_missing_frontmatter? : Bool = false,
) -> ParsedSources {
  { allow_missing_frontmatter, entries: Map([]), parse_count: 0 }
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
      let result = @frontmatter.parse_detailed(
        content,
        allow_missing_frontmatter=self.allow_missing_frontmatter,
      )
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
