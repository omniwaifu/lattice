///|
/// Every filesystem template read uses the same source-selection policy.
priv struct TemplateInputs {
  directory : String
  excluded_sources : Map[String, Bool]?
  // Collection `exclude` roots, as template source keys. Flat discovery never
  // lists an excluded directory's files, so match Markdown below them here.
  excluded_roots : Array[String]
}

///|
/// Use a portable comparison for withheld inputs, including hosts that preserve
/// the spelling of directory entries while looking them up case-insensitively.
fn template_source_key(path : String) -> String {
  public_source_path_key(path).to_lower()
}

///|
/// Template names in authored pages and composition directives use portable,
/// canonical path segments. Inspect each child before traversing through it.
fn TemplateInputs::resolve(
  self : TemplateInputs,
  root : String,
  name : String,
) -> Result[String, String] {
  let mut path = root
  for part in name.split("/") {
    if part.is_empty() ||
      part.has_suffix(".") ||
      part.has_suffix(" ") ||
      part.iter().any(c => c == '\\' || c == ':' || c < ' ' || c == '\u007f') {
      return Err("expected a relative file path within the template directory")
    }
    path = path + "/" + part.to_owned()
    if !template_component_allowed(path) {
      return Err(
        "template path must stay within its directory and use ordinary files and directories: " +
        name,
      )
    }
  }
  if self.excluded_sources is Some(excluded) {
    let key = template_source_key(path)
    if excluded.contains(key) ||
      (
        key.has_suffix(".md") &&
        self.excluded_roots.any(root => key.has_prefix(root + "/"))
      ) {
      return Err("template input is excluded from the public audience: " + name)
    }
  }
  Ok(path)
}
