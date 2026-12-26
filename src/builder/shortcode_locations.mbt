///|
/// Positions of failed shortcode calls, in the order of `issues`. A call is
/// located only when the source has exactly as many identical calls as failed;
/// otherwise one may be a code example or come from an embedded note, and no
/// position is better than a wrong one.
fn shortcode_issue_locations(
  source : String,
  issues : Array[@markdown.ShortcodeIssue],
) -> Array[(Int32?, Int32?)] {
  let calls : Array[(Int32, @shortcode.ShortcodeCall)] = []
  let mut cursor = 0
  while cursor < source.length() {
    let start = @strutil.find_str(source, cursor, "{{<", source.length())
    if start < 0 {
      break
    }
    let end = @strutil.find_str(source, start + 3, ">}}", source.length())
    if end < 0 {
      break
    }
    if @shortcode.parse(source[start + 3:end].to_owned()) is Ok(call) {
      calls.push((start, call))
      cursor = end + 3
    } else {
      cursor = start + 3
    }
  }
  issues.mapi((index, issue) => {
    guard issue.call is Some(call) else { return (None, None) }
    let same = calls.filter(found => same_shortcode_call(found.1, call))
    let failed = issues.filter(other => {
      other.call is Some(other) && same_shortcode_call(other, call)
    })
    if same.length() != failed.length() {
      return (None, None)
    }
    let mut nth = 0
    for i = 0; i < index; i = i + 1 {
      if issues[i].call is Some(other) && same_shortcode_call(other, call) {
        nth = nth + 1
      }
    }
    let before = source[:same[nth].0].to_owned()
    let line = before.split("\n").count()
    let column = match before.rev_find("\n") {
      Some(newline) => before.length() - newline
      None => before.length() + 1
    }
    (Some(line), Some(column))
  })
}

///|
/// `body` is ignored: the renderer adds it from the text between paired tags.
fn same_shortcode_call(
  a : @shortcode.ShortcodeCall,
  b : @shortcode.ShortcodeCall,
) -> Bool {
  fn authored(call : @shortcode.ShortcodeCall) -> Array[(String, String)] {
    let params : Array[(String, String)] = []
    for key, value in call.params {
      if key != "body" {
        params.push(
          (
            key,
            match value {
              StringParam(text) => "s" + text
              IntParam(number) => "i" + number.to_string()
              BoolParam(flag) => "b" + flag.to_string()
            },
          ),
        )
      }
    }
    params.sort()
    params
  }

  a.name == b.name && authored(a) == authored(b)
}
