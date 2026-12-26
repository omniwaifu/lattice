///|
#borrow(path)
extern "C" fn watch_mtime_millis_ffi(path : Bytes) -> Int64 = "lattice_watch_mtime_millis"

///|
extern "C" fn watch_sleep_ms_ffi(ms : Int32) -> Unit = "lattice_watch_sleep_ms"

///|
extern "C" fn watch_install_sigint_handler_ffi() -> Unit = "lattice_watch_install_sigint_handler"

///|
extern "C" fn watch_interrupted_ffi() -> Int32 = "lattice_watch_interrupted"

///|
extern "C" fn watch_clear_interrupt_ffi() -> Unit = "lattice_watch_clear_interrupt"

///|
fn string_to_utf8_cstr_watch(str : String) -> Bytes {
  let res : Array[Byte] = []
  for ch in str {
    let c = ch.to_int()
    if c == 0 {
      return Bytes::from_array([(0).to_byte()])
    }
    if c < 0x80 {
      res.push(c.to_byte())
    } else if c < 0x800 {
      res.push((0xC0 | (c >> 6)).to_byte())
      res.push((0x80 | (c & 0x3F)).to_byte())
    } else if c < 0x10000 {
      res.push((0xE0 | (c >> 12)).to_byte())
      res.push((0x80 | ((c >> 6) & 0x3F)).to_byte())
      res.push((0x80 | (c & 0x3F)).to_byte())
    } else {
      res.push((0xF0 | (c >> 18)).to_byte())
      res.push((0x80 | ((c >> 12) & 0x3F)).to_byte())
      res.push((0x80 | ((c >> 6) & 0x3F)).to_byte())
      res.push((0x80 | (c & 0x3F)).to_byte())
    }
  }
  res.push((0).to_byte())
  Bytes::from_array(res)
}

///|
fn mtime_millis_internal(path : String) -> Int64 {
  watch_mtime_millis_ffi(string_to_utf8_cstr_watch(path))
}

///|
pub fn sleep_ms(ms : Int32) -> Unit {
  watch_sleep_ms_ffi(ms)
}

///|
pub fn install_sigint_handler() -> Unit {
  watch_install_sigint_handler_ffi()
}

///|
pub fn interrupted() -> Bool {
  watch_interrupted_ffi() != 0
}

///|
pub fn clear_interrupt() -> Unit {
  watch_clear_interrupt_ffi()
}
