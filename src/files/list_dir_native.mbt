///|
#cfg(not(platform="windows"))
#borrow(path, buffer)
extern "C" fn list_dir_ffi(
  path : Bytes,
  buffer : FixedArray[Byte],
  capacity : Int32,
) -> Int32 = "lattice_list_dir"

///|
#cfg(not(platform="windows"))
extern "C" fn error_message_ffi(error : Int32) -> Bytes = "lattice_error_message"

///|
/// Names in a directory, in host order and without `.` and `..`.
///
/// `@fs.read_dir` counts the entries and then reads them again into an array of
/// that size, which corrupts memory when another process changes the directory
/// in between. This reads them once. An entry added or removed during the call
/// may or may not be listed.
#cfg(not(platform="windows"))
pub fn list_dir(path : String) -> Array[String] raise @fs.IOError {
  let c_path = @utf8.encode(path + "\u0000")
  let mut buffer = FixedArray::make(16384, b'\x00')
  for _ in 0..<8 {
    let size = list_dir_ffi(c_path, buffer, buffer.length())
    if size < 0 {
      let message = @utf8.decode_lossy(error_message_ffi(-size))
      raise @fs.IOError("list \{path}: \{message}")
    }
    if size <= buffer.length() {
      return split_names(Bytes::from_array(buffer[:size]))
    }
    // Leave room for entries added before the next attempt.
    buffer = FixedArray::make(size * 2, b'\x00')
  }
  raise @fs.IOError("list \{path}: directory kept growing while it was read")
}

///|
/// Each name is followed by a NUL byte, which no file name can contain.
#cfg(not(platform="windows"))
fn split_names(bytes : Bytes) -> Array[String] {
  let names : Array[String] = []
  let mut start = 0
  for i, byte in bytes {
    if byte == b'\x00' {
      names.push(@utf8.decode_lossy(bytes[start:i]))
      start = i + 1
    }
  }
  names
}

///|
/// Windows is served by the Node CLI, so its native listing stays with `@fs`.
#cfg(platform="windows")
pub fn list_dir(path : String) -> Array[String] raise @fs.IOError {
  @fs.read_dir(path).to_owned()
}
