///|
let run_id : String = match @env.rand(16) {
  Some(bytes) => @hex.encode(bytes[:])
  None => @env.now().to_string()
}

///|
/// Allocate a fresh test root under the build directory. Suffixes keep nested
/// fixtures with the same label independent.
pub fn new_root(label : String) -> String raise @fs.IOError {
  if !@fs.path_exists("_build") {
    @fs.create_dir("_build")
  }
  let prefix = "_build/_tmp_" + run_id + "_" + label + "_"
  let mut suffix = 0
  while @fs.path_exists(prefix + suffix.to_string()) {
    suffix += 1
  }
  let path = prefix + suffix.to_string()
  @fs.create_dir(path)
  path
}

///|
/// On unlink failure, descend only into directories. A symlink to a directory
/// is removed by the file operation before its target could be traversed.
pub fn remove_tree(path : String) -> Unit raise @fs.IOError {
  @fs.remove_file(path) catch {
    err => {
      if !@fs.is_dir(path) {
        raise err
      }
      for child in @fs.read_dir(path) {
        remove_tree(path + "/" + child)
      }
      @fs.remove_dir(path)
    }
  }
}
