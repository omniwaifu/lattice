///|
/// Content collection schema definitions.
///
/// A Schema declares the required and optional fields for a content collection.
/// Validation runs at build time: missing required fields, type mismatches, and
/// unrecognized fields are all errors surfaced before any HTML is rendered.
///
/// This is the load-bearing structural guarantee: every other SSG discovers
/// these violations at render time or at runtime. Here they are caught at the
/// schema validation step, which runs before the render pipeline begins.

///|
/// Field type constraint.
pub(all) enum FieldType {
  TString(Int32?, Int32?) // (minlen, maxlen) — both optional; TString(None, None) accepts any string
  TDate(String?, String?) // (after, before) — both optional; TDate(None, None) accepts any date
  TInt(Int64?, Int64?) // (min, max) — both optional; TInt(None, None) accepts any integer
  TFloat(Double?, Double?) // (min, max) — both optional; TFloat(None, None) accepts any float
  TBool
  TArray(FieldType)
  TOptional(FieldType)
  TEnum(Array[String])
  TUrl
  TSlug
  TDateTime(String?, String?) // (after, before) — both optional; TDateTime(None, None) accepts any ISO 8601 datetime
  TRef(String?) // optional collection name constraint; None = any collection
}

///|
/// A single field definition in a schema.
pub(all) struct FieldDef {
  name : String
  field_type : FieldType
  required : Bool
}

///|
/// A content collection schema.
pub(all) struct Schema {
  name : String
  fields : Array[FieldDef]
}

///|
/// A validation error: the field name and what went wrong.
pub(all) struct ValidationError {
  missing : Bool
  field : String
  message : String
}

// ── helpers ───────────────────────────────────────────────────────────────────

///|
pub fn field_type_name(ft : FieldType) -> String {
  match ft {
    TString(None, None) => "String"
    TString(Some(minlen), None) => "String(minlen=" + minlen.to_string() + ")"
    TString(None, Some(maxlen)) => "String(maxlen=" + maxlen.to_string() + ")"
    TString(Some(minlen), Some(maxlen)) =>
      "String(minlen=" +
      minlen.to_string() +
      ", maxlen=" +
      maxlen.to_string() +
      ")"
    TDate(None, None) => "Date"
    TDate(Some(after), None) => "Date(after=" + after + ")"
    TDate(None, Some(before)) => "Date(before=" + before + ")"
    TDate(Some(after), Some(before)) =>
      "Date(after=" + after + ", before=" + before + ")"
    TInt(None, None) => "Int"
    TInt(Some(min), None) => "Int(min=" + min.to_string() + ")"
    TInt(None, Some(max)) => "Int(max=" + max.to_string() + ")"
    TInt(Some(min), Some(max)) =>
      "Int(min=" + min.to_string() + ", max=" + max.to_string() + ")"
    TFloat(None, None) => "Float"
    TFloat(Some(min), None) => "Float(min=" + min.to_string() + ")"
    TFloat(None, Some(max)) => "Float(max=" + max.to_string() + ")"
    TFloat(Some(min), Some(max)) =>
      "Float(min=" + min.to_string() + ", max=" + max.to_string() + ")"
    TBool => "Bool"
    TArray(inner) => "Array[" + field_type_name(inner) + "]"
    TOptional(inner) => "Optional[" + field_type_name(inner) + "]"
    TEnum(allowed) => {
      let mut result = "Enum["
      let mut i = 0
      while i < allowed.length() {
        if i > 0 {
          result = result + ","
        }
        result = result + "\"" + allowed[i] + "\""
        i = i + 1
      }
      result + "]"
    }
    TUrl => "Url"
    TSlug => "Slug"
    TDateTime(None, None) => "DateTime"
    TDateTime(Some(after), None) => "DateTime(after=" + after + ")"
    TDateTime(None, Some(before)) => "DateTime(before=" + before + ")"
    TDateTime(Some(after), Some(before)) =>
      "DateTime(after=" + after + ", before=" + before + ")"
    TRef(None) => "Ref"
    TRef(Some(coll)) => "Ref[" + coll + "]"
  }
}

///|
/// Check whether a parsed value conforms to a field type.
/// TOptional matches the inner type — absence is handled in validate().
fn type_matches(val : @frontmatter.FrontmatterValue, ft : FieldType) -> Bool {
  match ft {
    TString(minlen, maxlen) =>
      match val {
        @frontmatter.FStr(s) => {
          let len = s.iter().count()
          let min_ok = match minlen {
            Some(lo) => len >= lo
            None => true
          }
          let max_ok = match maxlen {
            Some(hi) => len <= hi
            None => true
          }
          min_ok && max_ok
        }
        _ => false
      }
    TDate(after, before) =>
      match val {
        @frontmatter.FDate(s) => {
          let after_ok = match after {
            Some(lo) => s > lo
            None => true
          }
          let before_ok = match before {
            Some(hi) => s < hi
            None => true
          }
          after_ok && before_ok
        }
        _ => false
      }
    TInt(min, max) =>
      match val {
        @frontmatter.FInt(n) => {
          let min_ok = match min {
            Some(lo) => n >= lo
            None => true
          }
          let max_ok = match max {
            Some(hi) => n <= hi
            None => true
          }
          min_ok && max_ok
        }
        _ => false
      }
    TFloat(min, max) =>
      match val {
        @frontmatter.FFloat(n) => {
          let min_ok = match min {
            Some(lo) => n >= lo
            None => true
          }
          let max_ok = match max {
            Some(hi) => n <= hi
            None => true
          }
          min_ok && max_ok
        }
        _ => false
      }
    TBool =>
      match val {
        @frontmatter.FBool(_) => true
        _ => false
      }
    TArray(elem) =>
      match val {
        @frontmatter.FArray(items) => {
          let mut ok = true
          let mut i = 0
          while i < items.length() {
            if !type_matches(items[i], elem) {
              ok = false
              break
            }
            i = i + 1
          }
          ok
        }
        _ => false
      }
    TOptional(inner) => type_matches(val, inner)
    TEnum(allowed) =>
      match val {
        @frontmatter.FStr(s) => {
          let mut found = false
          let mut i = 0
          while i < allowed.length() {
            if s == allowed[i] {
              found = true
              break
            }
            i = i + 1
          }
          found
        }
        _ => false
      }
    TUrl =>
      match val {
        @frontmatter.FStr(s) => is_valid_url(s)
        _ => false
      }
    TSlug =>
      match val {
        @frontmatter.FStr(s) => is_valid_slug(s)
        _ => false
      }
    TDateTime(after, before) =>
      match val {
        @frontmatter.FStr(s) =>
          if !is_valid_iso8601_datetime(s) {
            false
          } else {
            let date_part = datetime_date_part(s)
            let after_ok = match after {
              Some(lo) => date_part > datetime_date_part(lo)
              None => true
            }
            let before_ok = match before {
              Some(hi) => date_part < datetime_date_part(hi)
              None => true
            }
            after_ok && before_ok
          }
        _ => false
      }
    TRef(_) =>
      // TRef structural check: value must be a valid slug or hierarchical
      // recursive-collection slug (slash-separated valid slug segments).
      // Existence against the page index is validated in validate_refs()
      // during pass 2, after the complete slug index is built.
      match val {
        @frontmatter.FStr(s) => is_valid_ref_slug(s)
        _ => false
      }
  }
}

///|
/// Validate ISO 8601 datetime format: YYYY-MM-DDTHH:MM:SS with optional timezone.
///
/// Accepts:
/// - `2026-03-15T10:30:00Z`
/// - `2026-03-15T10:30:00+05:30`
/// - `2026-03-15T10:30:00-08:00`
/// - `2026-03-15T10:30:00` (no timezone, treated as local)
///
/// Rejects:
/// - `2026-03-15` (date-only, use TDate for this)
/// - `2026-03-15T10:30` (missing seconds)
/// - `not-a-datetime`
fn is_valid_iso8601_datetime(s : String) -> Bool {
  if s.length() < 19 {
    return false
  }
  let separator = @strutil.char_at(s, 10)
  if separator != 'T' && separator != ' ' {
    return false
  }
  // Adapt the schema's existing space separator and local-time syntax only for
  // format validation. Keep the authored value and local-date bounds unchanged.
  let normalized = s[:10].to_owned() + "T" + s[11:].to_owned()
  let with_timezone = if s.length() == 19 {
    normalized + "Z"
  } else {
    normalized
  }
  @strutil.is_rfc3339_datetime(with_timezone)
}

///|
/// Extract the date prefix (YYYY-MM-DD) from an ISO 8601 datetime string.
/// Used for bounds comparison — compares the date portion only, consistent
/// with how TDate bounds work. This is intentionally imprecise for timezone
/// edge cases (a datetime at 23:00+05:30 is a different UTC date than its
/// local date), but for content management (event dates, publish dates),
/// local date comparison is the expected behavior.
fn datetime_date_part(s : String) -> String {
  if s.length() >= 10 {
    @strutil.substr(s, 0, 10)
  } else {
    s
  }
}

///|
/// Check whether a string is a valid HTTP(S) or root-relative URL.
/// Rejects bare schemes (`http://`), protocol-relative URLs (`//...`),
/// and ASCII whitespace or control characters.
fn is_valid_url(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  for c in s {
    let cp = c.to_int()
    if cp <= 0x20 ||
      (cp >= 0x7F && cp <= 0x9F) ||
      c == '"' ||
      c == '<' ||
      c == '>' ||
      c == '\\' ||
      c == '`' {
      return false
    }
  }
  if s.has_prefix("http://") {
    s.length() > 7 &&
    @strutil.char_at(s, 7) != '/' &&
    @strutil.char_at(s, 7) != '?' &&
    @strutil.char_at(s, 7) != '#'
  } else if s.has_prefix("https://") {
    s.length() > 8 &&
    @strutil.char_at(s, 8) != '/' &&
    @strutil.char_at(s, 8) != '?' &&
    @strutil.char_at(s, 8) != '#'
  } else if s.has_prefix("/") {
    !s.has_prefix("//")
  } else {
    false
  }
}

///|
/// Check whether a string is a valid URL slug.
/// Valid slugs are non-empty and contain only ASCII lowercase letters,
/// digits, and hyphens.
fn is_valid_slug(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  let mut i = 0
  let mut ok = true
  while i < s.length() {
    let c = s[i]
    let is_lower = c >= 97 && c <= 122
    let is_digit = c >= 48 && c <= 57
    let is_hyphen = c == 45
    if !(is_lower || is_digit || is_hyphen) {
      ok = false
      break
    }
    i = i + 1
  }
  ok
}

///|
/// Check whether a string is a valid slug reference (either a single slug or
/// slash-separated slug segments for recursive collections).
fn is_valid_ref_slug(s : String) -> Bool {
  if s.length() == 0 {
    return false
  }
  for segment in s.split("/") {
    if !is_valid_slug(segment.to_owned()) {
      return false
    }
  }
  true
}

///|
// Optional wrappers do not change a present array item's constraint. Keep this
// unwrapping local to item diagnostics so existing scalar messages stay stable.
fn array_item_type(field_type : FieldType) -> FieldType {
  match field_type {
    TOptional(inner) => array_item_type(inner)
    other => other
  }
}

///|
// Describe a known mismatch. Arrays retain the existing field-level message and
// add the first invalid item's one-based position and scalar constraint detail.
fn type_mismatch_message(
  val : @frontmatter.FrontmatterValue,
  expected : FieldType,
) -> String {
  match (expected, val) {
    (TArray(inner), @frontmatter.FArray(items)) => {
      let prefix = "expected " +
        field_type_name(expected) +
        " but got incompatible value"
      for i, item in items {
        if !type_matches(item, inner) {
          return prefix +
            "; item " +
            (i + 1).to_string() +
            ": " +
            type_mismatch_message(item, array_item_type(inner))
        }
      }
      prefix // Called only after type_matches rejects the value.
    }
    (TString(minlen, maxlen), @frontmatter.FStr(s)) => {
      // Construct a length constraint description for the error message.
      // Truncate the actual value to 30 Unicode scalar values for actionability.
      let len = s.iter().count()
      let display = if len > 30 {
        let buf = StringBuilder()
        let mut count = 0
        for c in s {
          if count >= 30 {
            break
          }
          buf.write_char(c)
          count = count + 1
        }
        buf.write_string("...")
        buf.to_string()
      } else {
        s
      }
      let constraint = match (minlen, maxlen) {
        (Some(lo), Some(hi)) =>
          "minlen=" + lo.to_string() + ", maxlen=" + hi.to_string()
        (Some(lo), None) => "minlen=" + lo.to_string()
        (None, Some(hi)) => "maxlen=" + hi.to_string()
        (None, None) => "" // unreachable: TString(None,None) matches everything
      }
      "expected String with " +
      constraint +
      ", got length " +
      len.to_string() +
      ": \"" +
      display +
      "\""
    }
    (TEnum(_), @frontmatter.FStr(s)) =>
      "expected one of " + field_type_name(expected) + ", got \"" + s + "\""
    (TSlug, @frontmatter.FStr(s)) =>
      "expected a URL slug (lowercase alphanumeric and hyphens), got: \"" +
      s +
      "\""
    (TRef(_), @frontmatter.FStr(s)) =>
      "expected a valid slug reference, got: \"" + s + "\""
    (TDateTime(after, before), @frontmatter.FStr(s)) =>
      // If the value isn't even a valid datetime, say so.
      // Otherwise, construct a temporal range description.
      if !is_valid_iso8601_datetime(s) {
        "expected ISO 8601 datetime (YYYY-MM-DDTHH:MM:SS[Z|+HH:MM]), got: \"" +
        s +
        "\""
      } else {
        let range = match (after, before) {
          (Some(lo), Some(hi)) => "after " + lo + " and before " + hi
          (Some(lo), None) => "after " + lo
          (None, Some(hi)) => "before " + hi
          (None, None) => "" // unreachable
        }
        "expected DateTime " + range + ", got: " + s
      }
    (TDateTime(_), @frontmatter.FDate(s)) =>
      "expected ISO 8601 datetime (YYYY-MM-DDTHH:MM:SS[Z|+HH:MM]), got date-only value: " +
      s
    (TDate(after, before), @frontmatter.FDate(s)) => {
      // Construct a temporal range description for the error message.
      // "expected Date after 2020-01-01, got: 2019-12-31"
      let range = match (after, before) {
        (Some(lo), Some(hi)) => "after " + lo + " and before " + hi
        (Some(lo), None) => "after " + lo
        (None, Some(hi)) => "before " + hi
        (None, None) => "" // unreachable: TDate(None,None) matches everything
      }
      "expected Date " + range + ", got: " + s
    }
    (TInt(min, max), @frontmatter.FInt(n)) => {
      // Construct a range description for the error message.
      // "expected Int in range [1, 100], got: 0"
      let range = match (min, max) {
        (Some(lo), Some(hi)) =>
          "[" + lo.to_string() + ", " + hi.to_string() + "]"
        (Some(lo), None) => "[" + lo.to_string() + ", ∞)"
        (None, Some(hi)) => "(-∞, " + hi.to_string() + "]"
        (None, None) => "" // unreachable: TInt(None,None) matches everything
      }
      "expected Int in range " + range + ", got: " + n.to_string()
    }
    (TFloat(min, max), @frontmatter.FFloat(n)) => {
      // Construct a range description for the error message.
      // "expected Float in range [0.0, 5.0], got: -1.0"
      let range = match (min, max) {
        (Some(lo), Some(hi)) =>
          "[" + lo.to_string() + ", " + hi.to_string() + "]"
        (Some(lo), None) => "[" + lo.to_string() + ", ∞)"
        (None, Some(hi)) => "(-∞, " + hi.to_string() + "]"
        (None, None) => "" // unreachable: TFloat(None,None) matches everything
      }
      "expected Float in range " + range + ", got: " + n.to_string()
    }
    _ =>
      "expected " +
      field_type_name(expected) +
      " but got incompatible value" +
      found_detail(val, expected)
  }
}

///|
/// Text shown for an authored value: at most 30 Unicode scalar values.
fn shown_text(s : String) -> String {
  if s.iter().count() <= 30 {
    return s
  }
  let buf = StringBuilder()
  for c in s.iter().take(30) {
    buf.write_char(c)
  }
  buf.write_string("...")
  buf.to_string()
}

///|
fn quoted_text(s : String) -> String {
  let buf = StringBuilder()
  buf.write_char('"')
  @strutil.write_json_escaped(buf, shown_text(s))
  buf.write_char('"')
  buf.to_string()
}

///|
/// Name what was written and, for the common vault mistakes, how to write the
/// declared type instead: a single value where a list is declared (Obsidian
/// accepts `tags: "#note"`), or an unquoted date or number in a text field.
fn found_detail(
  val : @frontmatter.FrontmatterValue,
  expected : FieldType,
) -> String {
  let found = match val {
    @frontmatter.FStr("") => "an empty value"
    @frontmatter.FStr(s) => "the text " + quoted_text(s)
    @frontmatter.FDate(d) => "the date " + d
    @frontmatter.FInt(n) => "the number " + n.to_string()
    @frontmatter.FFloat(x) => "the number " + x.to_string()
    @frontmatter.FBool(b) => "the boolean " + b.to_string()
    @frontmatter.FArray(_) => "a list"
    @frontmatter.FMap(_) => "a map"
  }
  // Suggest a one-item list only when that list would validate.
  let as_list = type_matches(@frontmatter.FArray([val]), expected)
  let hint = match (expected, val) {
    (TArray(_), @frontmatter.FStr("")) => "; write [] or remove the field"
    (TArray(_), @frontmatter.FStr(s)) if as_list =>
      "; write a list: [" + quoted_text(s) + "]"
    (TArray(_), @frontmatter.FDate(d)) if as_list =>
      "; write a list: [" + d + "]"
    (TArray(_), @frontmatter.FInt(n)) if as_list =>
      "; write a list: [" + n.to_string() + "]"
    (TString(_, _), @frontmatter.FDate(_)) =>
      "; declare Date (YYYY-MM-DD values are parsed as dates even when double-quoted)"
    (
      TString(_, _),
      @frontmatter.FInt(_)
      | @frontmatter.FFloat(_)
      | @frontmatter.FBool(_),
    ) => "; quote it to keep it as text"
    // Whole numbers beyond the signed 64-bit range parse as text.
    (TInt(_, _) | TFloat(_, _), @frontmatter.FStr(s)) if s.length() > 18 &&
      @strutil.parse_int64(s) is None &&
      s.trim_start(chars="-").iter().all(c => c.is_ascii_digit()) =>
      "; whole numbers outside the signed 64-bit range are read as text, so declare String"
    _ => ""
  }
  ": found " + found + hint
}

// ── public API ────────────────────────────────────────────────────────────────

///|
/// Builder fields are available to every collection and its page templates.
pub fn reserved_field_type(key : String) -> FieldType? {
  match key {
    "draft" | "toc" => Some(TBool)
    "weight" | "toc_depth" => Some(TInt(None, None))
    "template" | "og_image" => Some(TString(None, None))
    "visibility" => Some(TEnum(["private", "public"]))
    "redirect_from" => Some(TArray(TString(None, None)))
    _ => None
  }
}

///|
/// The custom 404 has no collection schema but uses the same builder fields.
pub fn validate_reserved(
  fm : @frontmatter.Frontmatter,
) -> Array[ValidationError] {
  let errors = []
  for key, value in fm.fields {
    if reserved_field_type(key) is Some(expected) &&
      !type_matches(value, expected) {
      errors.push({
        missing: false,
        field: key,
        message: type_mismatch_message(value, expected),
      })
    }
  }
  errors
}

///|
/// Validate a parsed frontmatter map against a schema.
/// Returns all errors found — missing required fields, type mismatches,
/// and fields not declared in the schema.
pub fn validate(
  fm : @frontmatter.Frontmatter,
  schema : Schema,
) -> Array[ValidationError] {
  let errors : Array[ValidationError] = []
  // Phase 1: check declared fields
  let mut i = 0
  while i < schema.fields.length() {
    let fdef = schema.fields[i]
    match fm.fields.get(fdef.name) {
      None =>
        if fdef.required {
          errors.push({
            missing: true,
            field: fdef.name,
            message: "required field missing",
          })
        }
      // optional absent fields are fine
      Some(val) => {
        // unwrap Optional for matching — absence is already handled above
        let expected = match fdef.field_type {
          TOptional(inner) => inner
          t => t
        }
        if !type_matches(val, expected) {
          let error_msg = type_mismatch_message(val, expected)
          errors.push({ missing: false, field: fdef.name, message: error_msg, })
        }
      }
    }
    i = i + 1
  }
  // Builder fields retain their types even when a collection declares a
  // different type for the same name. Avoid duplicate errors on one field.
  let declared = Map([])
  for field in schema.fields {
    declared[field.name] = true
  }
  for key, value in fm.fields {
    match reserved_field_type(key) {
      Some(expected) =>
        if !type_matches(value, expected) && !errors.any(e => e.field == key) {
          errors.push({
            missing: false,
            field: key,
            message: type_mismatch_message(value, expected),
          })
        }
      None =>
        if !declared.contains(key) {
          errors.push({
            missing: false,
            field: key,
            message: "unrecognized field not declared in schema",
          })
        }
    }
  }
  errors
}

///|
/// Cross-reference validation for TRef fields.
///
/// This runs in pass 2, after the complete slug→collection page index is built.
/// Follow Array and Optional wrappers to each TRef(coll?) value. Each slug must
/// exist in the page index and, if specified, belong to the expected collection.
///
/// Returns an array of validation errors for broken references.
pub fn validate_refs(
  fm : @frontmatter.Frontmatter,
  schema : Schema,
  page_index : Map[String, String], // slug → collection name
) -> Array[ValidationError] {
  let errors : Array[ValidationError] = []
  for field in schema.fields {
    if fm.fields.get(field.name) is Some(value) {
      validate_ref_value(
        value,
        field.field_type,
        field.name,
        field.name,
        false,
        page_index,
        errors,
      )
    }
  }
  errors
}

///|
// Walk the same Array/Optional type tree accepted by structural validation.
// Keep field identity for source locations and the full element path in messages.
fn validate_ref_value(
  value : @frontmatter.FrontmatterValue,
  field_type : FieldType,
  field : String,
  path : String,
  indexed : Bool,
  page_index : Map[String, String],
  errors : Array[ValidationError],
) -> Unit {
  match (field_type, value) {
    (TOptional(inner), _) =>
      validate_ref_value(value, inner, field, path, indexed, page_index, errors)
    (TArray(inner), @frontmatter.FArray(items)) =>
      for i, item in items {
        validate_ref_value(
          item,
          inner,
          field,
          path + "[" + i.to_string() + "]",
          true,
          page_index,
          errors,
        )
      }
    (TRef(expected_coll), @frontmatter.FStr(slug)) => {
      let prefix = if indexed { "TRef: " + path + ": " } else { "TRef: " }
      match page_index.get(slug) {
        None =>
          errors.push({
            missing: false,
            field,
            message: prefix +
            (if indexed {
              "unknown slug '"
            } else {
              "references unknown slug '"
            }) +
            slug +
            "'",
          })
        Some(coll_name) =>
          if expected_coll is Some(expected) && coll_name != expected {
            errors.push({
              missing: false,
              field,
              message: prefix +
              "references slug '" +
              slug +
              "' from collection '" +
              coll_name +
              "' but expected '" +
              expected +
              "'",
            })
          }
      }
    }
    _ => () // Wrong-shaped values are diagnosed by structural validation.
  }
}
