///|
/// Read a UTF-8 file. Invalid bytes are an error naming the file and line, so
/// damaged text is reported instead of published. A leading BOM is kept.
pub fn read_text(path : String) -> String raise @fs.IOError {
  let bytes = @fs.read_file_to_bytes(path)
  @utf8.decode(bytes) catch {
    _ =>
      raise @fs.IOError(
        "read \{path}: not valid UTF-8 (line \{first_invalid_line(bytes)})",
      )
  }
}

///|
/// A newline byte is never part of a longer UTF-8 sequence, so lines can be
/// checked separately.
fn first_invalid_line(bytes : Bytes) -> Int32 {
  let mut line = 1
  let mut start = 0
  for i, byte in bytes {
    if byte == b'\n' {
      ignore(@utf8.decode(bytes[start:i])) catch {
        _ => break
      }
      line += 1
      start = i + 1
    }
  }
  line
}
