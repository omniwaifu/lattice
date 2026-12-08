///|
fn hash_bytes_watch(bytes : Bytes) -> Int64 {
  let mut hash = 0xcbf29ce484222325UL
  let mut i = 0
  while i < bytes.length() {
    hash = hash ^ bytes[i].to_uint64()
    hash = hash * 0x100000001b3UL
    i = i + 1
  }
  hash.reinterpret_as_int64()
}

///|
fn mtime_millis_internal(path : String) -> Int64 {
  if !@fs.path_exists(path) {
    return -1L
  }
  let is_dir = @fs.is_dir(path) catch { @fs.IOError(_) => return -1L }
  if is_dir {
    return 0L
  }
  let bytes = @fs.read_file_to_bytes(path) catch {
    @fs.IOError(_) => return -1L
  }
  hash_bytes_watch(bytes)
}

///|
pub fn install_sigint_handler() -> Unit {
  ()
}

///|
pub fn interrupted() -> Bool {
  false
}

///|
pub fn clear_interrupt() -> Unit {
  ()
}
