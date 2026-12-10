///|
#borrow(path)
extern "C" fn template_component_allowed_ffi(path : Bytes) -> Int32 = "lattice_template_component_allowed"

///|
fn template_component_allowed(path : String) -> Bool {
  template_component_allowed_ffi(@utf8.encode(path + "\u0000")) != 0
}
