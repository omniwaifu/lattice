///|
/// Marks a template part whose output is not known while scanning its text.
const TEMPLATE_VALUE_MARK : Char = '\u{1}'

///|
fn template_literal_text(
  parts : Array[@template.TemplatePart],
  buf : StringBuilder,
) -> Bool {
  for part in parts {
    match part {
      Text(text) => buf.write_string(text)
      ConditionalBlock(_, body)
      | FrontmatterConditionalBlock(_, body)
      | DataEachBlock(_, _, body)
      | FrontmatterEachBlock(_, body) => {
        buf.write_char(TEMPLATE_VALUE_MARK)
        if !template_literal_text(body, buf) {
          return false
        }
        buf.write_char(TEMPLATE_VALUE_MARK)
      }
      // Loading resolves these; an unresolved one could hold any markup.
      Include(_) | Layout(_) => return false
      _ => buf.write_char(TEMPLATE_VALUE_MARK)
    }
  }
  true
}

///|
/// IDs and anchor names that a page template writes, including its layouts,
/// which a GitHub-style heading alias in the page body must not take. `None`
/// when an `id` or `name` value is built from a slot, data or frontmatter, since
/// those IDs are unknown; such pages publish no aliases. A page without a
/// template uses Lattice's built-in shell, which has no IDs. IDs inside slot
/// values, such as raw HTML from data, are not known here.
fn heading_alias_reserved_ids(
  template : @template.Template?,
) -> Map[String, Bool]? {
  let reserved : Map[String, Bool] = Map([])
  let mut current = template
  while current is Some(tpl) {
    let buf = StringBuilder()
    if !template_literal_text(tpl.parts, buf) {
      return None
    }
    let lower = buf.to_string().to_lower()
    let at = fn(index : Int32) { @strutil.char_at(lower, index) }
    let mut i = 0
    while lower[i:].find("=") is Some(offset) {
      let equals = i + offset
      i = equals + 1
      // The attribute name before `=`, allowing spaces around it.
      let mut end = equals
      while end > 0 && at(end - 1).is_whitespace() {
        end = end - 1
      }
      let mut start = end
      while start > 0 &&
            (
              at(start - 1).is_ascii_alphabetic() ||
              at(start - 1) == '-' ||
              at(start - 1) == ':'
            ) {
        start = start - 1
      }
      let name = lower[start:end].to_owned()
      if start == 0 ||
        !(at(start - 1).is_whitespace() || at(start - 1) == TEMPLATE_VALUE_MARK) ||
        (name != "id" && name != "name") {
        continue
      }
      let mut pos = equals + 1
      while pos < lower.length() && at(pos).is_whitespace() {
        pos = pos + 1
      }
      let quote = if pos < lower.length() && (at(pos) == '"' || at(pos) == '\'') {
        pos = pos + 1
        Some(at(pos - 1))
      } else {
        None
      }
      let value_start = pos
      while pos < lower.length() {
        let c = at(pos)
        if quote is Some(q) && c == q {
          break
        }
        if quote is None && (c.is_whitespace() || c == '>') {
          break
        }
        pos = pos + 1
      }
      let value = lower[value_start:pos].to_owned()
      if value.contains_char(TEMPLATE_VALUE_MARK) {
        return None
      }
      reserved.set(value, true)
    }
    current = tpl.layout
  }
  Some(reserved)
}
