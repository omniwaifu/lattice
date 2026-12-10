///|
extern "js" fn template_component_allowed(path : String) -> Bool =
  #| path => {
  #|   try {
  #|     const stat = process.getBuiltinModule('node:fs').lstatSync(path, { throwIfNoEntry: false });
  #|     return !stat || stat.isFile() || stat.isDirectory();
  #|   } catch { return false; }
  #| }
