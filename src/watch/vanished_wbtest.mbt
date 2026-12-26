///|
test "a child deleted during a scan is absent" {
  let root = @fixtures.new_root("watch_vanished")
  let file = root + "/note.md"
  @fs.write_string_to_file(file, "text")
  let stat = if_present(file, "cannot stat", path => {
    @fs.remove_file(path)
    @fs.is_dir(path)
  })
  assert_true(stat is None)
  let folder = root + "/folder"
  @fs.create_dir(folder)
  let listing = if_present(folder, "cannot read directory", path => {
    @fs.remove_dir(path)
    @files.list_dir(path)
  })
  assert_true(listing is None)
  @fixtures.remove_tree(root)
}

///|
test "a scan still reports a present path it cannot read" {
  let root = @fixtures.new_root("watch_unlistable")
  let file = root + "/note.md"
  @fs.write_string_to_file(file, "text")
  let message = try {
    ignore(if_present(file, "cannot read directory", @files.list_dir))
    "no error"
  } catch {
    IOError(message) => message
  }
  assert_true(message.has_prefix("cannot read directory " + file + ": "))
  @fixtures.remove_tree(root)
}

///|
test "a path replaced during a scan is inspected again" {
  let root = @fixtures.new_root("watch_replaced")
  let mut failures = 1
  let stat = if_present(root, "cannot stat", path => {
    if failures > 0 {
      failures -= 1
      raise @fs.IOError("no such file")
    }
    @fs.is_dir(path)
  })
  assert_eq(stat, Some(true))
  @fixtures.remove_tree(root)
}
