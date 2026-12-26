///|
#derive(Eq, Hash, Debug)
pub(all) enum ViolationType {
  SchemaError
  MissingRequiredFrontmatter
  BrokenWikilink
  BrokenLocalLink
  DanglingTagReference
  TemplateSlotError
  DataError
  ShortcodeError
  FrontmatterError
  CollectionsError
  DuplicateSlug
  OutputConflict
  IOError
  MissingImageAlt
  ConfigError
  PublicationVisibilityError
  UnclosedComment
  MissingPreviousUrl
}

///|
pub impl Show for ViolationType with fn output(self, logger) {
  match self {
    SchemaError => logger.write_string("SchemaError")
    MissingRequiredFrontmatter =>
      logger.write_string("MissingRequiredFrontmatter")
    BrokenWikilink => logger.write_string("BrokenWikilink")
    BrokenLocalLink => logger.write_string("BrokenLocalLink")
    DanglingTagReference => logger.write_string("DanglingTagReference")
    TemplateSlotError => logger.write_string("TemplateSlotError")
    DataError => logger.write_string("DataError")
    ShortcodeError => logger.write_string("ShortcodeError")
    FrontmatterError => logger.write_string("FrontmatterError")
    CollectionsError => logger.write_string("CollectionsError")
    DuplicateSlug => logger.write_string("DuplicateSlug")
    OutputConflict => logger.write_string("OutputConflict")
    IOError => logger.write_string("IOError")
    MissingImageAlt => logger.write_string("MissingImageAlt")
    ConfigError => logger.write_string("ConfigError")
    PublicationVisibilityError =>
      logger.write_string("PublicationVisibilityError")
    UnclosedComment => logger.write_string("UnclosedComment")
    MissingPreviousUrl => logger.write_string("MissingPreviousUrl")
  }
}

///|
pub(all) struct LintViolation {
  path : String
  line : Int32?
  column : Int32?
  kind : ViolationType
  message : String
}

///|
pub(all) struct LintWarning {
  code : String
  path : String
  line : Int32?
  column : Int32?
  message : String
}

///|
pub type CoverageWarning = LintWarning

///|
/// Stable diagnostic code for a violation kind, as `lattice explain` accepts.
pub fn violation_code(kind : ViolationType) -> String {
  match kind {
    MissingRequiredFrontmatter => "E001"
    SchemaError => "E002"
    FrontmatterError => "E003"
    BrokenWikilink => "E004"
    BrokenLocalLink => "E014"
    DanglingTagReference => "E005"
    TemplateSlotError => "E006"
    DataError => "E007"
    ShortcodeError => "E008"
    CollectionsError => "E009"
    DuplicateSlug => "E010"
    OutputConflict => "E016"
    IOError => "E011"
    MissingImageAlt => "E012"
    ConfigError => "E013"
    PublicationVisibilityError => "E015"
    UnclosedComment => "E017"
    MissingPreviousUrl => "E018"
  }
}

///|
pub(all) struct LintResult {
  warnings : Array[LintWarning]
  violations : Array[LintViolation]
  messages : Array[String]
}

///|
pub fn empty_result() -> LintResult {
  { violations: [], messages: [], warnings: [], }
}

///|
pub fn has_violations(result : LintResult) -> Bool {
  result.violations.length() > 0
}

///|
pub fn violation_type_name(kind : ViolationType) -> String {
  match kind {
    SchemaError => "schema"
    MissingRequiredFrontmatter => "missing_required_field"
    BrokenWikilink => "broken_wikilink"
    BrokenLocalLink => "broken_local_link"
    DanglingTagReference => "dangling_tag"
    TemplateSlotError => "template_slot"
    DataError => "data"
    ShortcodeError => "shortcode"
    FrontmatterError => "frontmatter"
    CollectionsError => "collections"
    DuplicateSlug => "duplicate_slug"
    OutputConflict => "output_conflict"
    IOError => "io"
    MissingImageAlt => "missing_image_alt"
    ConfigError => "config"
    PublicationVisibilityError => "publication_visibility"
    UnclosedComment => "unclosed_comment"
    MissingPreviousUrl => "missing_previous_url"
  }
}

///|
pub fn format_violation(v : LintViolation) -> String {
  let pos = match v.line {
    Some(line) =>
      match v.column {
        Some(col) => ":" + line.to_string() + ":" + col.to_string()
        None => ":" + line.to_string()
      }
    None => ""
  }
  v.path + pos + ": " + violation_type_name(v.kind) + ": " + v.message
}

// ── build summary ────────────────────────────────────────────────────────────

///|
/// Count of violations for a single violation type.
pub(all) struct TypeCount {
  kind : ViolationType
  count : Int32
}

///|
/// Count of violations in a single file path.
pub(all) struct FileCount {
  path : String
  count : Int32
}

///|
/// Structured summary of lint violations, grouped by type and by file.
///
/// The summary provides two useful breakdowns:
/// - **by_type**: how many violations of each kind (schema, wikilink, etc.)
/// - **by_file**: how many violations per source file
///
/// This is the structured representation behind the `--check` summary line
/// and the build error summary. Callers can format it for CLI output, JSON
/// export, or structured logging.
pub(all) struct ViolationSummary {
  total : Int32
  by_type : Array[TypeCount]
  by_file : Array[FileCount]
}

///|
/// Compute a structured summary from a `LintResult`.
///
/// Groups violations by type and by file path, sorted by count descending.
/// The type grouping uses `violation_type_name` for display; the file grouping
/// uses the raw `path` field from each violation.
pub fn summarize(result : LintResult) -> ViolationSummary {
  let violations = result.violations
  let total = violations.length()

  // Group by type
  let type_counts : Map[ViolationType, Int32] = Map([])
  for v in violations {
    type_counts.update(v.kind, fn(prev) {
      match prev {
        Some(n) => Some(n + 1)
        None => Some(1)
      }
    })
  }
  let by_type : Array[TypeCount] = []
  for kind, count in type_counts {
    by_type.push({ kind, count, })
  }
  by_type.sort_by((a, b) => b.count.compare(a.count))

  // Group by file
  let file_counts : Map[String, Int32] = Map([])
  for v in violations {
    file_counts.update(v.path, fn(prev) {
      match prev {
        Some(n) => Some(n + 1)
        None => Some(1)
      }
    })
  }
  let by_file : Array[FileCount] = []
  for path, count in file_counts {
    by_file.push({ path, count, })
  }
  by_file.sort_by((a, b) => b.count.compare(a.count))

  { total, by_type, by_file, }
}

///|
/// Render a `LintResult` as a JSON string for machine-readable output.
///
/// Output format:
/// ```json
/// {
///   "violations": [
///     {"path": "...", "line": 12, "column": null, "kind": "schema", "code": "E002", "message": "..."}
///   ],
///   "summary": {
///     "total": 1,
///     "by_type": [{"kind": "schema", "count": 1}],
///     "by_file": [{"path": "...", "count": 1}]
///   }
/// }
/// ```
///
/// The `kind` field uses the same stable string names as `violation_type_name`.
/// `line` and `column` are integers when present, `null` when absent.
/// `include_messages=true` adds advisory/progress messages without changing
/// violation counts. The default wire shape remains unchanged.
pub fn format_violations_json(
  result : LintResult,
  include_messages~ : Bool = false,
) -> String {
  let buf = StringBuilder()
  buf.write_string("{\n  \"violations\": [")
  let vs = result.violations
  let mut i = 0
  while i < vs.length() {
    let v = vs[i]
    if i > 0 {
      buf.write_string(",")
    }
    buf.write_string("\n    {")
    buf.write_string("\"path\": ")
    @strutil.write_json_string(buf, v.path)
    buf.write_string(", \"line\": ")
    match v.line {
      Some(n) => buf.write_string(n.to_string())
      None => buf.write_string("null")
    }
    buf.write_string(", \"column\": ")
    match v.column {
      Some(n) => buf.write_string(n.to_string())
      None => buf.write_string("null")
    }
    buf.write_string(", \"kind\": ")
    @strutil.write_json_string(buf, violation_type_name(v.kind))
    buf.write_string(", \"code\": ")
    @strutil.write_json_string(buf, violation_code(v.kind))
    buf.write_string(", \"message\": ")
    @strutil.write_json_string(buf, v.message)
    buf.write_string("}")
    i = i + 1
  }
  if vs.length() > 0 {
    buf.write_string("\n  ")
  }
  buf.write_string("],\n  \"summary\": ")
  let summary = summarize(result)
  buf.write_string("{")
  buf.write_string("\"total\": ")
  buf.write_string(summary.total.to_string())
  buf.write_string(", \"by_type\": [")
  let mut j = 0
  while j < summary.by_type.length() {
    if j > 0 {
      buf.write_string(", ")
    }
    buf.write_string("{\"kind\": ")
    @strutil.write_json_string(
      buf,
      violation_type_name(summary.by_type[j].kind),
    )
    buf.write_string(", \"count\": ")
    buf.write_string(summary.by_type[j].count.to_string())
    buf.write_string("}")
    j = j + 1
  }
  buf.write_string("], \"by_file\": [")
  let mut k = 0
  while k < summary.by_file.length() {
    if k > 0 {
      buf.write_string(", ")
    }
    buf.write_string("{\"path\": ")
    @strutil.write_json_string(buf, summary.by_file[k].path)
    buf.write_string(", \"count\": ")
    buf.write_string(summary.by_file[k].count.to_string())
    buf.write_string("}")
    k = k + 1
  }
  buf.write_string("]}")
  if include_messages {
    buf.write_string(",\n  \"messages\": [")
    for index, message in result.messages {
      if index > 0 {
        buf.write_string(", ")
      }
      @strutil.write_json_string(buf, message)
    }
    buf.write_string("]")
  }
  if !result.warnings.is_empty() {
    buf.write_string(",\n  \"warnings\": [")
    for index, warning in result.warnings {
      if index > 0 {
        buf.write_string(", ")
      }
      let json : Json = {
        "code": warning.code,
        "path": warning.path,
        "line": warning.line
        .map(n => Json::number(n.to_double()))
        .unwrap_or(Json::null()),
        "column": warning.column
        .map(n => Json::number(n.to_double()))
        .unwrap_or(Json::null()),
        "message": warning.message,
        "severity": "warning",
      }
      buf.write_string(json.stringify())
    }
    buf.write_string("]")
  }
  buf.write_string("\n}")
  buf.to_string()
}

///|
/// Format a `ViolationSummary` as a human-readable multi-line summary.
///
/// Output format:
/// ```
/// Summary: 5 violation(s)
///   By type:
///     schema: 3
///     broken_wikilink: 2
///   By file:
///     content/posts/draft.md: 3
///     content/posts/hello.md: 2
/// ```
pub fn format_summary(summary : ViolationSummary) -> String {
  let buf = StringBuilder()
  buf.write_string("Summary: ")
  buf.write_string(summary.total.to_string())
  buf.write_string(" violation(s)")

  if summary.by_type.length() > 0 {
    buf.write_string("\n  By type:")
    for tc in summary.by_type {
      buf.write_string("\n    ")
      buf.write_string(violation_type_name(tc.kind))
      buf.write_string(": ")
      buf.write_string(tc.count.to_string())
    }
  }

  if summary.by_file.length() > 0 {
    buf.write_string("\n  By file:")
    for fc in summary.by_file {
      buf.write_string("\n    ")
      buf.write_string(fc.path)
      buf.write_string(": ")
      buf.write_string(fc.count.to_string())
    }
  }

  if summary.total > 0 {
    buf.write_string(
      "\n  hint: run `lattice explain <code>` for details on any error code",
    )
  }

  buf.to_string()
}

///|
pub extend ViolationType with @debug.Debug::{to_repr}

///|
pub extend ViolationType with Eq::{not_equal, equal}

///|
pub extend ViolationType with Hash::{hash, hash_combine}

///|
pub extend ViolationType with Show::{to_string, output}
