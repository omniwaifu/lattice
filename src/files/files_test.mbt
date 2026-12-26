///|
fn read_failure(path : String) -> String {
  @files.read_text(path) catch {
    @fs.IOError(message) => return message
  }
}

///|
fn list_failure(path : String) -> String {
  @files.list_dir(path).join(",") catch {
    @fs.IOError(message) => return message
  }
}

///|
test "text keeps its BOM and every valid character" {
  let root = @fixtures.new_root("files_text")
  let text = "\u{feff}caf\u{e9} \u{1f600}\r\nline two"
  @fs.write_string_to_file(root + "/note.md", text)
  assert_eq(@files.read_text(root + "/note.md"), text)
  @fixtures.remove_tree(root)
}

///|
test "invalid UTF-8 names the file and line instead of losing text" {
  let root = @fixtures.new_root("files_invalid")
  let path = root + "/note.md"
  let cases : Array[(Bytes, Int32)] = [
    (b"sm\xf8\nsecond line\nthird", 1),
    (b"caf\xe9 **bold**", 1),
    (b"one\ntwo\nthree\xe2\x82", 3),
    (b"\xef\xbb\xbf\xc3\xa9\r\n\xf0\x9f\x98\x80\r\n\xff\n\xf8", 3),
    (b"one\n\xe2\ntwo", 2),
    (b"one\n\xc0\xaf\n", 2),
    (b"\xff\xfeh\x00i\x00", 1),
  ]
  for (bytes, line) in cases {
    @fs.write_bytes_to_file(path, bytes)
    assert_eq(
      read_failure(path),
      "read \{path}: not valid UTF-8 (line \{line})",
    )
  }
  @fixtures.remove_tree(root)
}

///|
test "a long listing is complete" {
  let root = @fixtures.new_root("files_list")
  assert_eq(@files.list_dir(root), [])
  let expected : Array[String] = []
  for i in 0..<200 {
    let name = "\u{e9}" + "n".repeat(110) + (1000 + i).to_string()
    expected.push(name)
    @fs.write_string_to_file(root + "/" + name, "")
  }
  let names = @files.list_dir(root)
  names.sort()
  assert_eq(names, expected)
  @fixtures.remove_tree(root)
}

///|
test "a path that cannot be listed is an error" {
  let root = @fixtures.new_root("files_list_error")
  @fs.write_string_to_file(root + "/file", "")
  assert_true(list_failure(root + "/missing") != "")
  assert_true(list_failure(root + "/file") != "")
  @fixtures.remove_tree(root)
}
