///|
/// Return the file's exact modification time in Unix milliseconds using BigInt
/// nanosecond stat, matching `watch_native.c` without IEEE-754 precision loss.
extern "js" fn watch_mtime_millis_js(path : String) -> String =
  #| (path) => {
  #|   try {
  #|     const fs = process.getBuiltinModule('node:fs');
  #|     const st = fs.statSync(path, { bigint: true });
  #|     return (st.mtimeNs / 1000000n).toString();
  #|   } catch {
  #|     return "-1";
  #|   }
  #| }

///|
fn parse_signed_int64_decimal(s : String) -> Int64 {
  if s.length() == 0 {
    return -1L
  }
  let mut i = 0
  let neg = s[0] == '-'
  if neg {
    i = 1
  }
  if i >= s.length() {
    return -1L
  }
  let mut acc = 0L
  while i < s.length() {
    let u = s[i].to_int()
    if u < 48 || u > 57 {
      return -1L
    }
    acc = acc * 10L + (u - 48).to_int64()
    i = i + 1
  }
  if neg {
    -acc
  } else {
    acc
  }
}

///|
fn mtime_millis_internal(path : String) -> Int64 {
  parse_signed_int64_decimal(watch_mtime_millis_js(path))
}

///|
pub fn install_sigint_handler() -> Unit {
  ()
}

///|
pub fn interrupted() -> Bool {
  false
}

///|
pub fn clear_interrupt() -> Unit {
  ()
}
