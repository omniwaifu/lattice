///|
pub const MANIFEST_VERSION : Int32 = 2

///|
pub(all) struct ManifestEntry {
  src : String
  mtime : Int64
  out : String
  targets : Array[String]
}

///|
pub(all) struct ManifestFile {
  version : Int32
  entries : Array[ManifestEntry]
}

///|
pub(all) suberror ManifestError {
  ParseError(String)
}

///|
fn json_exact_int(value : Json) -> Int32 raise ManifestError {
  guard value is Number(n, ..) else {
    raise ParseError("expected integer version")
  }
  if !n.is_finite() || n.floor() != n || n < -2147483648.0 || n > 2147483647.0 {
    raise ParseError("version out of range")
  }
  n.to_int()
}

///|
/// Parse an exact signed 64-bit timestamp from a decimal JSON string.
/// Stored as a string on disk because JSON numbers pass through IEEE-754
/// Double and cannot round-trip arbitrary 64-bit Int64 values.
fn parse_mtime_string(value : Json) -> Int64 raise ManifestError {
  guard value is String(raw) else {
    raise ParseError("expected decimal string for 'mtime'")
  }
  @string.parse_int64(raw[:], radix=10) catch {
    _ => raise ParseError("invalid 64-bit integer for 'mtime': " + raw)
  }
}

///|
fn parse_entry_manifest(value : Json) -> ManifestEntry raise ManifestError {
  guard value is Object(fields) else {
    raise ParseError("expected entry object")
  }
  let mut src : String? = None
  let mut out : String? = None
  let mut mtime : Int64? = None
  let mut targets : Array[String] = []
  for key, field in fields {
    match key {
      "src" =>
        match field {
          String(s) => src = Some(s)
          _ => raise ParseError("expected string for 'src'")
        }
      "out" =>
        match field {
          String(s) => out = Some(s)
          _ => raise ParseError("expected string for 'out'")
        }
      "mtime" => mtime = Some(parse_mtime_string(field))
      "targets" => {
        guard field is Array(items) else {
          raise ParseError("expected array for 'targets'")
        }
        let parsed_targets : Array[String] = []
        for item in items {
          match item {
            String(t) => parsed_targets.push(t)
            _ => raise ParseError("expected string in 'targets'")
          }
        }
        targets = parsed_targets
      }
      _ => raise ParseError("unknown entry field '" + key + "'")
    }
  }
  guard src is Some(src) && out is Some(out) && mtime is Some(mtime) else {
    raise ParseError("entry missing required field")
  }
  { src, mtime, out, targets, }
}

///|
pub fn parse(source : String) -> ManifestFile raise ManifestError {
  let root = @json.parse(source[:]) catch {
    err => raise ParseError(err.to_string())
  }
  guard root is Object(fields) else { raise ParseError("expected root object") }
  let mut version : Int32? = None
  let mut entries : Array[ManifestEntry]? = None
  for key, field in fields {
    match key {
      "version" => version = Some(json_exact_int(field))
      "entries" => {
        guard field is Array(items) else {
          raise ParseError("expected array for 'entries'")
        }
        let parsed : Array[ManifestEntry] = []
        for item in items {
          parsed.push(parse_entry_manifest(item))
        }
        entries = Some(parsed)
      }
      _ => raise ParseError("unknown root field '" + key + "'")
    }
  }
  guard version is Some(version) else {
    raise ParseError("expected 'version' field")
  }
  guard entries is Some(entries) else {
    raise ParseError("expected 'entries' field")
  }
  { version, entries, }
}

///|
pub fn render(file : ManifestFile) -> String {
  let items = file.entries.map(entry => {
    let fields : Map[String, Json] = Map([
      ("src", Json::string(entry.src)),
      ("mtime", Json::string(entry.mtime.to_string())),
      ("out", Json::string(entry.out)),
    ])
    if entry.targets.length() > 0 {
      fields.set("targets", Json::array(entry.targets.map(Json::string)))
    }
    Json::object(fields)
  })
  Json::object(
    Map([
      ("version", Json::number(file.version.to_double())),
      ("entries", Json::array(items)),
    ]),
  ).stringify()
}
