///|
/// moonrun preopens the working directory as WASI fd 3. EINVAL identifies a
/// non-link, ENOENT allows the normal missing-template fallback. Permission
/// errors and paths beyond the host's preopen fail closed.
fn template_component_allowed(path : String) -> Bool {
  let bytes = @utf8.encode(path)
  match template_readlink(bytes) {
    28 | 44 => true
    _ => false
  }
}

///|
#cfg(target="wasm")
#unsafe_skip_stub_check
#borrow(path, buffer, used)
fn wasi_readlink(
  fd : Int32,
  path : Bytes,
  size : Int32,
  buffer : FixedArray[Byte],
  buffer_size : Int32,
  used : FixedArray[Byte],
) -> Int32 = "wasi_snapshot_preview1" "path_readlink"

///|
#cfg(target="wasm")
fn template_readlink(path : Bytes) -> Int32 {
  wasi_readlink(
    3,
    path,
    path.length(),
    FixedArray::make(1, b'\x00'),
    1,
    FixedArray::make(4, b'\x00'),
  )
}

///|
/// WASI accepts linear-memory addresses, while Wasm GC stores MoonBit Bytes in
/// managed arrays. Reserve one page for a path and the two short out parameters.
#cfg(target="wasm-gc")
let wasi_template_scratch : Int32 = reserve_template_scratch()

///|
#cfg(target="wasm-gc")
extern "wasm" fn reserve_template_scratch() -> Int32 = "(func (result i32) (i32.shl (memory.grow (i32.const 1)) (i32.const 16)))"

///|
#cfg(target="wasm-gc")
extern "wasm" fn write_template_byte(addr : Int32, value : Int32) -> Unit = "(func (param i32 i32) (i32.store8 (local.get 0) (local.get 1)))"

///|
#cfg(target="wasm-gc")
fn wasi_readlink(
  fd : Int32,
  path : Int32,
  size : Int32,
  buffer : Int32,
  buffer_size : Int32,
  used : Int32,
) -> Int32 = "wasi_snapshot_preview1" "path_readlink"

///|
#cfg(target="wasm-gc")
fn template_readlink(path : Bytes) -> Int32 {
  let ptr = wasi_template_scratch
  if ptr < 0 || path.length() > 65528 {
    return -1
  }
  for i in 0..<path.length() {
    write_template_byte(ptr + i, path[i].to_int())
  }
  wasi_readlink(3, ptr, path.length(), ptr + 65528, 1, ptr + 65532)
}
