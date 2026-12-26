///|
/// A deliberately narrow local/origin-free spelling, not a network policy.
/// Core/x have no portable public URL parser; do not approximate arbitrary URLs.
fn private_base_url_allowed(base : String) -> Bool {
  if base == "/" {
    return true
  }
  let base = base.strip_suffix("/").unwrap_or(base[:])
  let authority = match base.split_once("://") {
    Some(("http" | "https", authority)) => authority
    _ => return false
  }
  for host in ["127.0.0.1", "[::1]"] {
    if authority == host {
      return true
    }
    if authority.strip_prefix(host + ":") is Some(port) {
      if port.is_empty() || !port.iter().all(c => c >= '0' && c <= '9') {
        return false
      }
      return match @strutil.parse_int(port.to_owned()) {
        Some(port) => port > 0 && port <= 65535
        None => false
      }
    }
  }
  false
}

///|
/// Reject overlap with the known publication root in either direction, not every
/// server/sync root on the machine.
fn validate_private_destination(config : BuildConfig) -> Unit raise @fs.IOError {
  let public_root = config.site.output_dir.unwrap_or("./dist")
  let resolved_public = absolute_path(public_root)
  let resolved_output = absolute_path(config.output_dir)
  if fresh_path_contains(resolved_public, resolved_output) ||
    fresh_path_contains(resolved_output, resolved_public) {
    raise @fs.IOError(
      "private output must not overlap the configured publication output_dir (default ./dist): " +
      public_root,
    )
  }
  if !private_base_url_allowed(config.site.base_url) {
    raise @fs.IOError(
      "private audience requires base_url = / or an http(s) loopback origin using 127.0.0.1 or [::1], with an optional port 1-65535 and no path",
    )
  }
}
