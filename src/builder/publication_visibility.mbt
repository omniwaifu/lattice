///|
/// Keep the compatibility publication guard separate from
/// draft readiness and vault organization; neither grants publication consent.
priv enum PublicationVisibility {
  Public
  Private
}

///|
fn publication_visibility(
  fm : @frontmatter.Frontmatter,
) -> Result[PublicationVisibility, String] {
  match fm.fields.get("visibility") {
    None | Some(@frontmatter.FStr("public")) => Ok(Public)
    Some(@frontmatter.FStr("private")) => Ok(Private)
    _ => Err("visibility: expected exactly public or private (a string)")
  }
}

///|
fn publication_visibility_violation(
  path : String,
  source : String,
  allow_missing_frontmatter~ : Bool = false,
  private_export~ : Bool = false,
  parsed~ : ParsedSources? = None,
) -> @lint.LintViolation? {
  let (line, message) = match
    parse_frontmatter_cached(parsed, path, source, allow_missing_frontmatter~) {
    Err(msg) => {
      // Preserve the existing diagnostics for unrelated parse failures. They
      // still block publication in the ordinary document validation pipeline.
      if !private_export &&
        !(msg is @frontmatter.DuplicateField(_, "visibility")) {
        return None
      }
      msg.location(offset=1)
    }
    Ok(fm) => {
      let message = match publication_visibility(fm) {
        Ok(Public) => return None
        Ok(Private) => {
          if private_export {
            return None
          }
          "visibility: private cannot be published without an explicit audience; use a curated public source tree or an explicit export (drafts are not a privacy boundary)"
        }
        Err(message) => message
      }
      (fm.field_line("visibility"), message)
    }
  }
  Some({
    path,
    line,
    column: None,
    kind: @lint.PublicationVisibilityError,
    message,
  })
}

///|
/// Guard every collected Markdown source before deriving indexes or considering
/// cache hits. Without an explicit audience, reject the whole preparation,
/// including hidden drafts, rather than filtering pages while copying assets.
fn publication_visibility_violations(
  config : BuildConfig,
  collections : Array[CollectionSources],
  private_export~ : Bool,
  parsed~ : ParsedSources? = None,
) -> Array[@lint.LintViolation] {
  let violations : Array[@lint.LintViolation] = []
  for collection in collections {
    for source in collection.sources {
      if publication_visibility_violation(
          source.path,
          source.content,
          allow_missing_frontmatter=config.site.allow_missing_frontmatter ==
            Some(true),
          private_export~,
          parsed~,
        )
        is Some(violation) {
        violations.push(violation)
      }
    }
  }
  violations
}
