///|
/// Frontmatter parsing and typed schema enforcement.
///
/// Design intent: every content file has a frontmatter block delimited by `---`.
/// The parsed result is a typed `FrontmatterValue` tree. Schema validation
/// converts that tree into a user-defined struct, and mismatches are type
/// errors caught at build time, not render time.

///|
/// A raw frontmatter value parsed from TOML-style key-value pairs.
pub(all) enum FrontmatterValue {
  FStr(String)
  FDate(String)
  FInt(Int64)
  FFloat(Double)
  FBool(Bool)
  FArray(Array[FrontmatterValue])
  FMap(Map[String, FrontmatterValue])
}

///|
/// A parsed frontmatter block: the raw map plus the remaining document body.
pub struct Frontmatter {
  fields : Map[String, FrontmatterValue]
  body : String
  priv field_lines : Map[String, Int32]
}

///|
/// Read a scalar string in `name` as a one-item list, as Obsidian does for
/// `tags: foo`. The string is never split on commas or spaces. An empty
/// property and other values, including other scalars, are left for the schema
/// to report.
pub fn Frontmatter::scalar_as_list(
  self : Frontmatter,
  name : String,
) -> Frontmatter {
  match self.fields.get(name) {
    Some(FStr(value)) if value != "" => {
      let fields = self.fields.copy()
      fields.set(name, FArray([FStr(value)]))
      { ..self, fields, }
    }
    _ => self
  }
}

///|
/// One-based source line including the opening fence.
pub fn Frontmatter::field_line(self : Frontmatter, name : String) -> Int32? {
  self.field_lines.get(name)
}

// ── helpers ───────────────────────────────────────────────────────────────────

// MoonBit: s[i] returns UInt16 (UTF-16 code unit), not Char. Use this for all
// character access so comparisons against char literals type-check correctly.

///|
fn next_newline(s : String, from : Int32) -> Int32 {
  let n = s.length()
  let mut i = from
  while i < n && @strutil.char_at(s, i) != '\n' {
    i = i + 1
  }
  i
}

///|
/// Parse a string as a double, supporting signed values and decimal points.
/// A float requires a decimal point and at least one digit.
fn parse_float_str(s : String) -> Result[Double, String] {
  let n = s.length()
  if n == 0 {
    return Err("empty float")
  }
  let mut i = 0
  let neg = @strutil.char_at(s, 0) == '-'
  if neg || @strutil.char_at(s, 0) == '+' {
    i = 1
  }
  if i >= n {
    return Err("expected digits after sign")
  }
  let mut has_digit = false
  let mut has_dot = false
  let mut value = 0.0
  // Parse integer part
  while i < n {
    let c = @strutil.char_at(s, i)
    if c == '.' {
      has_dot = true
      i = i + 1
      break
    }
    if !@strutil.is_digit(c) {
      return Err("invalid character in float")
    }
    has_digit = true
    value = value * 10.0 + (c.to_int() - '0'.to_int()).to_double()
    i = i + 1
  }
  if !has_dot {
    return Err("no decimal point in float")
  }
  // Parse fractional part
  let mut divisor = 10.0
  while i < n {
    let c = @strutil.char_at(s, i)
    if !@strutil.is_digit(c) {
      return Err("invalid character in float fractional part")
    }
    has_digit = true
    value = value + (c.to_int() - '0'.to_int()).to_double() / divisor
    divisor = divisor * 10.0
    i = i + 1
  }
  if !has_digit {
    return Err("expected digits in float")
  }
  if neg {
    Ok(0.0 - value)
  } else {
    Ok(value)
  }
}

///|
fn parse_int_str(s : String) -> Result[Int64, String] {
  let n = s.length()
  if n == 0 {
    return Err("empty integer")
  }
  let mut i = 0
  let neg = @strutil.char_at(s, 0) == '-'
  if neg || @strutil.char_at(s, 0) == '+' {
    i = 1
  }
  if i >= n {
    return Err("expected digits after sign")
  }
  while i < n {
    let c = @strutil.char_at(s, i)
    if !@strutil.is_digit(c) {
      return Err("invalid digit in integer")
    }
    i = i + 1
  }
  let decimal = if s.has_prefix("+") { @strutil.substr(s, 1, n) } else { s }
  match @strutil.parse_int64(decimal) {
    Some(value) => Ok(value)
    None => Err("integer out of range")
  }
}

///|
/// Decode JSON-style double-quoted strings. YAML also accepts two-digit
/// hexadecimal escapes; convert those to JSON Unicode escapes before decoding.
fn parse_double_quoted(
  s : String,
  pos : Int32,
  yaml : Bool,
) -> Result[(String, Int32), String] {
  let json = StringBuilder()
  let mut start = pos
  let mut i = pos + 1
  while i < s.length() {
    match @strutil.char_at(s, i) {
      '"' => {
        json.write_string(@strutil.substr(s, start, i + 1))
        let parsed = @json.parse(json.to_string()) catch {
          _ =>
            return Err(
              "invalid escape or control character in double-quoted string",
            )
        }
        guard parsed is String(value) else {
          return Err("expected quoted string")
        }
        return Ok((value, i + 1))
      }
      '\t' => {
        json.write_string(@strutil.substr(s, start, i))
        json.write_string("\\t")
        i = i + 1
        start = i
      }
      '\\' => {
        if yaml && i + 1 < s.length() && @strutil.char_at(s, i + 1) == 'x' {
          json.write_string(@strutil.substr(s, start, i))
          json.write_string("\\u00")
          start = i + 2
        }
        i = i + 2
      }
      _ => i = i + 1
    }
  }
  Err("unterminated double-quoted string")
}

///|
/// Parse a single value at `pos` in `s`. Returns (value, next_pos).
fn parse_value_at(
  s : String,
  pos : Int32,
  yaml_plain : Bool,
) -> Result[(FrontmatterValue, Int32), String] {
  let n = s.length()
  let mut i = pos
  while i < n &&
        (@strutil.char_at(s, i) == ' ' || @strutil.char_at(s, i) == '\t') {
    i = i + 1
  }
  if i >= n {
    return Err("expected value, got end of input")
  }
  let c = @strutil.char_at(s, i)
  if c == '"' {
    match parse_double_quoted(s, i, yaml_plain) {
      Ok((v, next)) =>
        if @strutil.is_valid_iso8601_date(v) {
          Ok((FDate(v), next))
        } else {
          Ok((FStr(v), next))
        }
      Err(e) => Err(e)
    }
  } else if c == '\'' {
    if !yaml_plain && @strutil.starts_with_at(s, i, "'''") {
      return Err("multiline literal strings are not supported")
    }
    let mut j = i + 1
    while j < n {
      if @strutil.char_at(s, j) == '\'' {
        if yaml_plain && j + 1 < n && @strutil.char_at(s, j + 1) == '\'' {
          j = j + 2
        } else {
          // TOML literal strings close at the first apostrophe, with no escapes.
          let literal = @strutil.substr(s, i + 1, j)
          if !yaml_plain {
            return Ok((FStr(literal), j + 1))
          }
          // YAML doubles apostrophes and retains its existing date conversion.
          let value = literal.replace_all(old="''", new="'")
          let parsed = if @strutil.is_valid_iso8601_date(value) {
            FDate(value)
          } else {
            FStr(value)
          }
          return Ok((parsed, j + 1))
        }
      } else {
        let code = @strutil.char_at(s, j).to_int()
        if !yaml_plain && ((code < 32 && code != 9) || code == 127) {
          return Err("control character in literal string")
        }
        j = j + 1
      }
    }
    Err("unterminated single-quoted string")
  } else if c == '{' {
    Err("inline maps are not supported")
  } else if yaml_plain && (c == '!' || c == '&' || c == '*') {
    Err("YAML tags, anchors and aliases are not supported")
  } else if c == '[' {
    parse_array_at(s, i, yaml_plain)
  } else if @strutil.is_digit(c) || c == '-' || c == '+' {
    let mut j = i
    // YAML plain scalars include internal spaces. TOML numeric tokens end at
    // whitespace so missing array commas still produce a parse error.
    while j < n &&
          (
            yaml_plain ||
            (@strutil.char_at(s, j) != ' ' && @strutil.char_at(s, j) != '\t')
          ) &&
          @strutil.char_at(s, j) != ',' &&
          @strutil.char_at(s, j) != ']' {
      j = j + 1
    }
    let raw = @strutil.trim_h(@strutil.substr(s, i, j))
    if @strutil.is_valid_iso8601_date(raw) {
      Ok((FDate(raw), j))
    } else if raw.contains(".") {
      match parse_float_str(raw) {
        Ok(v) => Ok((FFloat(v), j))
        Err(_) => Ok((FStr(raw), j))
      }
    } else {
      match parse_int_str(raw) {
        Ok(v) => Ok((FInt(v), j))
        Err(_) => Ok((FStr(raw), j))
      }
    }
  } else {
    // bare string: read until comma, closing bracket, or end
    let mut j = i
    while j < n &&
          @strutil.char_at(s, j) != ',' &&
          @strutil.char_at(s, j) != ']' {
      j = j + 1
    }
    // Boolean names must match the whole scalar, not a tag-name prefix.
    let raw = @strutil.trim_h(@strutil.substr(s, i, j))
    let value = match raw {
      "true" => FBool(true)
      "false" => FBool(false)
      "True" | "TRUE" => if yaml_plain { FBool(true) } else { FStr(raw) }
      "False" | "FALSE" => if yaml_plain { FBool(false) } else { FStr(raw) }
      _ => FStr(raw)
    }
    Ok((value, j))
  }
}

///|
fn parse_array_at(
  s : String,
  pos : Int32,
  yaml_plain : Bool,
) -> Result[(FrontmatterValue, Int32), String] {
  let n = s.length()
  if pos >= n || @strutil.char_at(s, pos) != '[' {
    return Err("expected '['")
  }
  let items : Array[FrontmatterValue] = []
  let mut i = pos + 1
  while i < n &&
        (@strutil.char_at(s, i) == ' ' || @strutil.char_at(s, i) == '\t') {
    i = i + 1
  }
  if i < n && @strutil.char_at(s, i) == ']' {
    return Ok((FArray(items), i + 1))
  }
  while i < n {
    // A comma separates values; it cannot stand in for an empty string.
    // Empty arrays and a single trailing comma are handled above/below.
    if @strutil.char_at(s, i) == ',' {
      return Err("expected value before ',' inside array")
    }
    match parse_value_at(s, i, yaml_plain) {
      Err(e) => return Err(e)
      Ok((val, next)) => {
        if yaml_plain &&
          val is FStr(value) &&
          !(@strutil.char_at(s, i) == '\'' || @strutil.char_at(s, i) == '"') &&
          (
            value.contains(": ") ||
            value.contains(":\t") ||
            value.has_suffix(":")
          ) {
          return Err("flow maps are not supported")
        }
        items.push(val)
        i = next
      }
    }
    while i < n &&
          (@strutil.char_at(s, i) == ' ' || @strutil.char_at(s, i) == '\t') {
      i = i + 1
    }
    if i >= n {
      return Err("unterminated array literal")
    }
    if @strutil.char_at(s, i) == ']' {
      return Ok((FArray(items), i + 1))
    } else if @strutil.char_at(s, i) == ',' {
      i = i + 1
      // YAML and TOML allow a trailing comma; it does not introduce a value.
      while i < n &&
            (@strutil.char_at(s, i) == ' ' || @strutil.char_at(s, i) == '\t') {
        i = i + 1
      }
      if i < n && @strutil.char_at(s, i) == ']' {
        return Ok((FArray(items), i + 1))
      }
    } else {
      return Err("expected ',' or ']' inside array")
    }
  }
  Err("unterminated array literal")
}

///|
fn parse_value_strict(
  s : String,
  yaml_plain : Bool,
) -> Result[FrontmatterValue, String] {
  match parse_value_at(s, 0, yaml_plain) {
    Err(e) => Err(e)
    Ok((value, next)) => {
      let mut i = next
      while i < s.length() &&
            (@strutil.char_at(s, i) == ' ' || @strutil.char_at(s, i) == '\t') {
        i = i + 1
      }
      if i != s.length() {
        Err("unexpected trailing input")
      } else {
        Ok(value)
      }
    }
  }
}

///|
/// Find the separator after a plain or quoted field name, decoding quoted keys
/// before duplicate detection and schema lookup.
fn split_field(line : String, yaml : Bool) -> Result[(String, String), String] {
  if yaml &&
    (
      line.has_prefix("? ") ||
      line.has_prefix("!") ||
      line.has_prefix("&") ||
      line.has_prefix("*") ||
      line.has_prefix("[") ||
      line.has_prefix("{") ||
      line.has_prefix("- ") ||
      line.has_prefix("<<:")
    ) {
    return Err("expected a plain or quoted field name")
  }
  let separator = if yaml { ':' } else { '=' }
  let mut i = 0
  let key = if line.has_prefix("\"") || line.has_prefix("'") {
    match parse_value_at(line, 0, yaml) {
      Ok((FStr(key) | FDate(key), next)) => {
        i = next
        while i < line.length() &&
              (
                @strutil.char_at(line, i) == ' ' ||
                @strutil.char_at(line, i) == '\t'
              ) {
          i += 1
        }
        key
      }
      Err(message) => return Err(message)
      _ => return Err("invalid quoted key")
    }
  } else {
    while i < line.length() && @strutil.char_at(line, i) != separator {
      i += 1
    }
    @strutil.trim_h(@strutil.substr(line, 0, i))
  }
  if i == line.length() || @strutil.char_at(line, i) != separator {
    if yaml && line.contains("=") {
      return Err(
        "YAML frontmatter (--- delimiters) uses 'key: value' format; use +++ delimiters for TOML 'key = value' format",
      )
    }
    return Err(
      if yaml {
        "missing ':' separator in frontmatter line"
      } else {
        "no '=' found in line"
      },
    )
  }
  if key.is_empty() {
    return Err("empty key")
  }
  Ok((key, @strutil.trim_h(@strutil.substr(line, i + 1, line.length()))))
}

///|
fn parse_assignment(
  line : String,
) -> Result[(String, FrontmatterValue), String] {
  let (key, val_str) = match split_field(line, false) {
    Ok(pair) => pair
    Err(msg) => return Err(msg)
  }
  match parse_value_strict(val_str, false) {
    Ok(val) => Ok((key, val))
    Err(e) => Err("value error for '" + key + "': " + e)
  }
}

///|
/// Strip comments outside quoted nodes in supported one-line YAML values.
fn yaml_value_before_comment(raw : String) -> String {
  let mut i = 0
  let mut depth = 0
  let mut node_start = true
  let mut after_node = false
  while i < raw.length() {
    let c = @strutil.char_at(raw, i)
    let separated = i == 0 ||
      after_node ||
      (
        i > 0 &&
        (
          @strutil.char_at(raw, i - 1) == ' ' ||
          @strutil.char_at(raw, i - 1) == '\t'
        )
      )
    if c == '#' && separated {
      return @strutil.trim_h(@strutil.substr(raw, 0, i))
    }
    if node_start && (c == '\'' || c == '"') {
      // Reuse quote parsing so escapes and literal hashes stay inside the node.
      match parse_value_at(raw, i, true) {
        Ok((_, next)) => {
          i = next
          node_start = false
          after_node = true
          continue
        }
        Err(_) => return raw
      }
    }
    if node_start && c == '{' {
      // Leave unsupported flow maps intact for the value parser to diagnose.
      return raw
    }
    if node_start && c == '[' {
      depth = depth + 1
      after_node = false
    } else if depth > 0 && c == ']' {
      depth = depth - 1
      node_start = false
      after_node = true
    } else if depth > 0 && c == ',' {
      node_start = true
      after_node = false
    } else if c != ' ' && c != '\t' {
      node_start = false
      after_node = false
    }
    i = i + 1
  }
  raw
}

///|
fn parse_yaml_value(
  value : String,
  list_item~ : Bool = false,
) -> Result[FrontmatterValue, String] {
  if value.has_prefix("!") || value.has_prefix("&") || value.has_prefix("*") {
    return Err("YAML tags, anchors and aliases are not supported")
  }
  if value.has_prefix("{") || value.has_prefix("|") || value.has_prefix(">") {
    return Err("maps and block scalars are not supported")
  }
  if value.has_prefix("[") || value.has_prefix("\"") || value.has_prefix("'") {
    return parse_value_strict(value, true)
  }
  if list_item &&
    (
      value.contains(": ") ||
      value.contains(":\t") ||
      value.has_suffix(":") ||
      value.has_prefix("- ")
    ) {
    return Err("nested block lists and maps are not supported")
  }
  // Commas and closing brackets delimit flow-array members, but both are
  // ordinary characters in a block plain scalar.
  if value.contains(",") || value.contains("]") || value.is_empty() {
    return Ok(FStr(value))
  }
  parse_value_strict(value, true)
}

///|
fn parse_yaml_assignment(
  lines : Array[String],
  line_index : Int32,
) -> Result[(String, FrontmatterValue, Int32), String] {
  let line = lines[line_index]
  if line.has_prefix(" ") || line.has_prefix("\t") {
    return Err("unexpected indentation; nested mappings are not supported")
  }
  let (key, raw_value) = match split_field(line, true) {
    Ok(pair) => pair
    Err(msg) => return Err(msg)
  }
  let value = yaml_value_before_comment(raw_value)
  if !value.is_empty() {
    return parse_yaml_value(value).map(v => (key, v, line_index + 1))
  }

  let items : Array[FrontmatterValue] = []
  let mut item_indent : Int32? = None
  let mut j = line_index + 1
  while j < lines.length() {
    let raw = @strutil.trim_h(lines[j])
    if raw.length() == 0 || @strutil.char_at(raw, 0) == '#' {
      j = j + 1
      continue
    }
    if @strutil.char_at(raw, 0) == '-' &&
      (
        raw.length() == 1 ||
        @strutil.char_at(raw, 1) == ' ' ||
        @strutil.char_at(raw, 1) == '\t'
      ) {
      let item_raw = yaml_value_before_comment(
        @strutil.trim_h(@strutil.substr(raw, 1, raw.length())),
      )
      let indent = lines[j].length() - lines[j].trim_start(chars=" \t").length()
      if item_indent is Some(previous) && indent != previous {
        return Err("block-list items must have matching indentation")
      }
      item_indent = Some(indent)
      match parse_yaml_value(item_raw, list_item=true) {
        Ok(item) => items.push(item)
        Err(msg) => return Err("invalid list item for '" + key + "': " + msg)
      }
      j = j + 1
      continue
    }
    break
  }

  if items.length() > 0 {
    Ok((key, FArray(items), j))
  } else {
    Ok((key, FStr(""), line_index + 1))
  }
}

///|
/// A leading decoded BOM is an encoding marker, not frontmatter content.
fn without_leading_bom(content : String) -> String {
  match content.strip_prefix("\ufeff") {
    Some(rest) => rest.to_owned()
    None => content
  }
}

// ── public API ────────────────────────────────────────────────────────────────

///|
/// Header line numbers are one-based and exclude the opening delimiter.
pub(all) enum ParseError {
  Syntax(Int32?, String)
  DuplicateField(Int32, String)
}

///|
pub fn ParseError::location(
  self : ParseError,
  offset~ : Int32 = 0,
) -> (Int32?, String) {
  let (line, message) = match self {
    Syntax(line, detail) => (line, detail)
    DuplicateField(line, key) => (Some(line), "duplicate " + key + " field")
  }
  match line {
    Some(n) =>
      (Some(n + offset), "line " + (n + offset).to_string() + ": " + message)
    None => (None, message)
  }
}

///|
/// Parse YAML frontmatter (--- delimited).
pub fn parse_yaml(content : String) -> Result[Frontmatter, String] {
  parse_yaml_detailed(content).map_err(e => e.location().1)
}

///|
fn parse_yaml_detailed(content : String) -> Result[Frontmatter, ParseError] {
  let content = without_leading_bom(content)
  let n = content.length()
  if !@strutil.starts_with_at(content, 0, "---") {
    return Err(Syntax(None, "missing opening '---' delimiter"))
  }
  let first_nl = next_newline(content, 3)
  if first_nl >= n {
    return Err(Syntax(None, "no content after opening '---'"))
  }
  if @strutil.trim_h(@strutil.substr(content, 0, first_nl)) != "---" {
    return Err(Syntax(None, "invalid opening '---' delimiter"))
  }
  let fm_start = first_nl + 1
  let mut i = fm_start
  while i < n {
    let line_end = next_newline(content, i)
    let line = @strutil.substr(content, i, line_end).trim_end(chars=" \t\r")
    if line == "---" {
      let body_start = if line_end + 1 <= n { line_end + 1 } else { n }
      let fields : Map[String, FrontmatterValue] = Map([])
      let field_lines : Map[String, Int32] = Map([])
      let fm_text = @strutil.substr(content, fm_start, i)
      let lines = @strutil.split_lines(fm_text)
      let mut j = 0
      while j < lines.length() {
        let l = @strutil.trim_h(lines[j])
        if l.length() > 0 && @strutil.char_at(l, 0) != '#' {
          match parse_yaml_assignment(lines, j) {
            Ok((key, val, next_j)) => {
              if fields.contains(key) {
                return Err(DuplicateField(j + 1, key))
              }
              field_lines[key] = j + 2
              fields.set(key, val)
              j = next_j
            }
            Err(msg) => return Err(Syntax(Some(j + 1), msg))
          }
        } else {
          j = j + 1
        }
      }
      return Ok({
        fields,
        field_lines,
        body: @strutil.substr(content, body_start, n),
      })
    }
    if line_end >= n {
      break
    }
    i = line_end + 1
  }
  Err(Syntax(None, "missing closing '---' delimiter"))
}

///|
/// Parse TOML frontmatter (+++ delimited).
pub fn parse_toml(content : String) -> Result[Frontmatter, String] {
  parse_toml_detailed(content).map_err(e => e.location().1)
}

///|
fn parse_toml_detailed(content : String) -> Result[Frontmatter, ParseError] {
  let content = without_leading_bom(content)
  let n = content.length()
  if !@strutil.starts_with_at(content, 0, "+++") {
    return Err(Syntax(None, "missing opening '+++' delimiter"))
  }
  let first_nl = next_newline(content, 3)
  if first_nl >= n {
    return Err(Syntax(None, "no content after opening '+++'"))
  }
  if @strutil.trim_h(@strutil.substr(content, 0, first_nl)) != "+++" {
    return Err(Syntax(None, "invalid opening '+++' delimiter"))
  }
  let fm_start = first_nl + 1
  let mut i = fm_start
  while i < n {
    let line_end = next_newline(content, i)
    let line = @strutil.trim_h(@strutil.substr(content, i, line_end))
    if line == "+++" {
      let body_start = if line_end + 1 <= n { line_end + 1 } else { n }
      let fields : Map[String, FrontmatterValue] = Map([])
      let field_lines : Map[String, Int32] = Map([])
      let fm_text = @strutil.substr(content, fm_start, i)
      let lines = @strutil.split_lines(fm_text)
      let mut j = 0
      while j < lines.length() {
        let l = @strutil.trim_h(lines[j])
        if l.length() > 0 && @strutil.char_at(l, 0) != '#' {
          match parse_assignment(l) {
            Ok((key, val)) => {
              if fields.contains(key) {
                return Err(DuplicateField(j + 1, key))
              }
              field_lines[key] = j + 2
              fields.set(key, val)
            }
            Err(msg) => return Err(Syntax(Some(j + 1), msg))
          }
        }
        j = j + 1
      }
      return Ok({
        fields,
        field_lines,
        body: @strutil.substr(content, body_start, n),
      })
    }
    if line_end >= n {
      break
    }
    i = line_end + 1
  }
  Err(Syntax(None, "missing closing '+++' delimiter"))
}

///|
/// Parse the leading frontmatter block from a file's content.
/// Auto-detects format by delimiter:
/// - `---` delimiters → YAML format (key: value, block arrays with -)
/// - `+++` delimiters → TOML format (key = value)
///
/// Returns an error string if the delimiter is missing or malformed.
///
/// YAML format:
/// ```
/// ---
/// title: "Hello"
/// date: 2026-03-11
/// tags:
///   - moonbit
///   - ssg
/// ---
/// body text here
/// ```
///
/// TOML format:
/// ```
/// +++
/// title = "Hello"
/// date = 2026-03-11
/// tags = ["moonbit", "ssg"]
/// +++
/// body text here
/// ```
pub fn parse(content : String) -> Result[Frontmatter, String] {
  parse_detailed(content).map_err(e => e.location().1)
}

///|
/// Explicit ingestion policy for filesystem callers. Recognized header prefixes
/// always use the strict parser, including malformed or unclosed headers.
/// Missing metadata never synthesizes fields or changes body whitespace.
pub fn parse_with_policy(
  content : String,
  allow_missing_frontmatter~ : Bool = false,
) -> Result[Frontmatter, String] {
  parse_detailed(content, allow_missing_frontmatter~).map_err(e => {
    e.location().1
  })
}

///|
pub fn parse_detailed(
  content : String,
  allow_missing_frontmatter~ : Bool = false,
) -> Result[Frontmatter, ParseError] {
  let normalized = without_leading_bom(content)
  if normalized.has_prefix("---") {
    parse_yaml_detailed(content)
  } else if normalized.has_prefix("+++") {
    parse_toml_detailed(content)
  } else if allow_missing_frontmatter {
    Ok({ fields: Map([]), field_lines: Map([]), body: normalized, })
  } else {
    Err(
      Syntax(
        None,
        "missing opening frontmatter delimiter (expected '---' for YAML or '+++' for TOML)",
      ),
    )
  }
}
