///|
pub(all) struct CacheEntry {
  slug : String
  fingerprint : String
}

///|
pub(all) struct CacheFile {
  version : Int
  entries : Array[CacheEntry]
}

///|
pub(all) struct CacheStore {
  output_dir : String
  entries : Array[CacheEntry]
  index_by_slug : Map[String, Int]
}

///|
pub(all) suberror CacheParseError {
  ParseFailure(String)
}

///|
pub(all) suberror CacheError {
  ReadError(String)
  ParseError(String)
  WriteError(String)
}

///|
pub const CACHE_VERSION : Int = 3

///|
fn json_exact_uint(value : Json) -> Int raise CacheParseError {
  guard value is Number(n, ..) else {
    raise ParseFailure("expected integer version")
  }
  if !n.is_finite() || n.floor() != n || n < 0.0 || n > 2147483647.0 {
    raise ParseFailure("version out of range")
  }
  n.to_int()
}

///|
fn parse_entry_cache(value : Json) -> CacheEntry raise CacheParseError {
  guard value is Object(fields) else {
    raise ParseFailure("expected entry object")
  }
  let mut slug : String? = None
  let mut fingerprint : String? = None
  for key, field in fields {
    match key {
      "slug" =>
        match field {
          String(s) => slug = Some(s)
          _ => raise ParseFailure("expected string for 'slug'")
        }
      "fingerprint" =>
        match field {
          String(s) => fingerprint = Some(s)
          _ => raise ParseFailure("expected string for 'fingerprint'")
        }
      _ => raise ParseFailure("unknown entry field '" + key + "'")
    }
  }
  guard slug is Some(slug) && fingerprint is Some(fingerprint) else {
    raise ParseFailure("entry missing required field")
  }
  { slug, fingerprint }
}

///|
pub fn parse(source : String) -> CacheFile raise CacheParseError {
  let root = @json.parse(source[:]) catch {
    err => raise ParseFailure(err.to_string())
  }
  guard root is Object(fields) else {
    raise ParseFailure("expected root object")
  }
  let mut version : Int? = None
  let mut entries : Array[CacheEntry]? = None
  for key, field in fields {
    match key {
      "version" => version = Some(json_exact_uint(field))
      "entries" => {
        guard field is Array(items) else {
          raise ParseFailure("expected array for 'entries'")
        }
        let parsed : Array[CacheEntry] = []
        for item in items {
          parsed.push(parse_entry_cache(item))
        }
        entries = Some(parsed)
      }
      _ => raise ParseFailure("unknown root field '" + key + "'")
    }
  }
  guard version is Some(version) else {
    raise ParseFailure("expected 'version' field")
  }
  guard entries is Some(entries) else {
    raise ParseFailure("expected 'entries' field")
  }
  { version, entries }
}

///|
pub fn render(file : CacheFile) -> String {
  let items = file.entries.map(entry => {
    Json::object(
      Map([
        ("slug", Json::string(entry.slug)),
        ("fingerprint", Json::string(entry.fingerprint)),
      ]),
    )
  })
  Json::object(
    Map([
      ("version", Json::number(file.version.to_double())),
      ("entries", Json::array(items)),
    ]),
  ).stringify()
}

///|
pub fn cache_path(output_dir : String) -> String {
  output_dir + "/.lattice-cache"
}

///|
pub fn empty(output_dir : String) -> CacheStore {
  { output_dir, entries: [], index_by_slug: Map([]) }
}

///|
fn from_file(output_dir : String, file : CacheFile) -> CacheStore {
  let deduped : Array[CacheEntry] = []
  let index_by_slug : Map[String, Int] = Map([])
  for entry in file.entries {
    match index_by_slug.get(entry.slug) {
      Some(at) => deduped[at] = entry
      None => {
        index_by_slug.set(entry.slug, deduped.length())
        deduped.push(entry)
      }
    }
  }
  { output_dir, entries: deduped, index_by_slug }
}

///|
pub fn load(output_dir : String) -> CacheStore raise CacheError {
  let path = cache_path(output_dir)
  if !@fs.path_exists(path) {
    return empty(output_dir)
  }
  let source = @fs.read_file_to_string(path) catch {
    @fs.IOError(msg) => raise ReadError(msg)
  }
  let parsed = parse(source) catch {
    ParseFailure(msg) => raise ParseError(msg)
  }
  // Version 2 could record a page fingerprint even if a redirect overwrote
  // its HTML. No entry records the winning writer, so rebuild these pages.
  if parsed.version == 2 {
    return empty(output_dir)
  }
  if parsed.version != CACHE_VERSION {
    raise ParseError("unsupported cache version " + parsed.version.to_string())
  }
  from_file(output_dir, parsed)
}

///|
/// Render a store using the same versioned payload as `save`, without writing.
pub fn render_store(store : CacheStore) -> String {
  render({ version: CACHE_VERSION, entries: store.entries })
}

///|
pub fn save(store : CacheStore) -> Unit raise CacheError {
  let path = cache_path(store.output_dir)
  let payload = render_store(store)
  try {
    @fs.write_string_to_file(path, payload)
  } catch {
    @fs.IOError(msg) => raise WriteError(msg)
  }
}

///|
pub fn lookup(store : CacheStore, slug : String) -> String? {
  match store.index_by_slug.get(slug) {
    Some(at) => Some(store.entries[at].fingerprint)
    None => None
  }
}

///|
pub fn remember(
  store : CacheStore,
  slug : String,
  fingerprint : String,
) -> Unit {
  let entry : CacheEntry = { slug, fingerprint }
  match store.index_by_slug.get(slug) {
    Some(at) => store.entries[at] = entry
    None => {
      store.index_by_slug.set(slug, store.entries.length())
      store.entries.push(entry)
    }
  }
}

///|
pub fn should_skip(
  store : CacheStore,
  slug : String,
  fingerprint : String,
  output_path : String,
  force_rebuild : Bool,
) -> Bool {
  if force_rebuild {
    return false
  }
  // A directory at a retained HTML path must reach ordinary preflight.
  let regular = @fs.is_file(output_path) catch { _ => false }
  if !regular {
    return false
  }
  match lookup(store, slug) {
    Some(cached) => cached == fingerprint
    None => false
  }
}

///|
fn hash_string_cache(seed : UInt64, source : String) -> UInt64 {
  let mut hash = seed
  for i = 0; i < source.length(); i = i + 1 {
    hash = hash ^ source[i].to_uint64()
    hash = hash * 0x100000001b3UL
  }
  hash
}

///|
pub fn fingerprint_for_source(path : String, source : String) -> String {
  let mut hash = 0xcbf29ce484222325UL
  hash = hash_string_cache(hash, path)
  hash = hash_string_cache(hash, "\n---\n")
  hash = hash_string_cache(hash, source)
  hash.to_string()
}

///|
pub fn error_text(err : CacheError) -> String {
  match err {
    ReadError(msg) => "read failed: " + msg
    ParseError(msg) => "parse failed: " + msg
    WriteError(msg) => "write failed: " + msg
  }
}
