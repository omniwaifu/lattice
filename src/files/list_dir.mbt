///|
/// Names in a directory, in host order and without `.` and `..`.
pub fn list_dir(path : String) -> Array[String] raise @fs.IOError {
  @fs.read_dir(path).to_owned()
}
