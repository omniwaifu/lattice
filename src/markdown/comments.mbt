///|
/// Obsidian comments (`%%note to self%%`, inline or spanning lines) are hidden
/// in Obsidian's reading view. Remove them before any parsing so no page,
/// excerpt, link, embed, heading or index derives from their text. `%%` inside
/// a code span or code block stays literal. An unterminated `%%` hides the rest
/// of the note, as Obsidian does; `has_unterminated_comment` reports it.
pub fn strip_comments(body : String) -> String {
  if !body.contains("%%") {
    return body
  }
  // A fence opened inside a comment can make later rows look like code to the
  // first pass. Each pass only removes text, so repeat until nothing changes.
  let mut current = body
  while true {
    let (next, _) = strip_comments_once(current)
    if next == current {
      break
    }
    current = next
  }
  current
}

///|
/// True when an opening `%%` outside code has no closing `%%`.
pub fn has_unterminated_comment(body : String) -> Bool {
  if !body.contains("%%") {
    return false
  }
  let mut current = body
  while true {
    let (next, unterminated) = strip_comments_once(current)
    if unterminated {
      return true
    }
    if next == current {
      break
    }
    current = next
  }
  false
}

///|
fn strip_comments_once(body : String) -> (String, Bool) {
  let ls = lines_of(body)
  let literal_rows : @hashset.HashSet[Int32] = @hashset.HashSet([])
  ignore(
    parse_blocks_with_code_lines(
      ls,
      None,
      structure_only=true,
      on_literal=Some(fn(start, end) {
        for row in start..<end {
          literal_rows.insert(row)
        }
      }),
      // Display math (LaTeX uses % for comments) and raw HTML are opaque too.
      on_opaque=Some(fn(start, end) {
        for row in start..<end {
          literal_rows.insert(row)
        }
      }),
    ),
  )
  // Row start offsets, so a code span can be closed only within its paragraph.
  let row_starts : Array[Int32] = []
  let mut offset = 0
  for line in ls {
    row_starts.push(offset)
    offset = offset + line.length() + 1
  }
  fn row_is_text(row : Int32) -> Bool {
    row < ls.length() && !literal_rows.contains(row) && !is_blank(ls[row])
  }

  fn paragraph_limit(row : Int32) -> Int32 {
    let mut r = row
    while row_is_text(r + 1) {
      r = r + 1
    }
    (row_starts[r] + ls[r].length()).min(body.length())
  }

  // Output is a list of [start, end) ranges of `body`, so surrogate pairs are
  // never split; trimming trailing spaces shortens the last range.
  let ranges : Array[(Int32, Int32)] = []
  fn emit(a : Int32, b : Int32) -> Unit {
    if a >= b {
      return
    }
    match ranges.last() {
      Some((x, y)) if y == a => ranges[ranges.length() - 1] = (x, b)
      _ => ranges.push((a, b))
    }
  }

  fn is_space(ch : Char) -> Bool {
    ch == ' ' || ch == '\t'
  }

  fn trim_trailing_spaces() -> Unit {
    while ranges.last() is Some((x, y)) {
      let mut end = y
      while end > x && is_space(@strutil.char_at(body, end - 1)) {
        end = end - 1
      }
      if end > x {
        ranges[ranges.length() - 1] = (x, end)
        break
      }
      ignore(ranges.pop())
    }
  }

  let n = body.length()
  let mut row = 0
  let mut i = 0
  let mut in_comment = false
  // Whether the current output line holds only spaces so far.
  let mut line_blank = true
  while i < n {
    let c = @strutil.char_at(body, i)
    if in_comment {
      if c == '%' && i + 1 < n && @strutil.char_at(body, i + 1) == '%' {
        in_comment = false
        i = i + 2
        // A comment that began a line must not leave new indentation behind;
        // one that ended a line must not leave trailing spaces (a hard break).
        if line_blank {
          while i < n && is_space(@strutil.char_at(body, i)) {
            i = i + 1
          }
        }
        if i >= n || @strutil.char_at(body, i) == '\n' {
          trim_trailing_spaces()
        }
        continue
      }
      if c == '\n' {
        row = row + 1
      }
      i = i + 1
      continue
    }
    if c == '\n' {
      emit(i, i + 1)
      row = row + 1
      line_blank = true
      i = i + 1
      continue
    }
    if literal_rows.contains(row) {
      emit(i, i + 1)
      i = i + 1
      continue
    }
    if c == '\\' && i + 1 < n && @strutil.char_at(body, i + 1) != '\n' {
      emit(i, i + 2)
      line_blank = false
      i = i + 2
      continue
    }
    if c == '`' {
      let run_end = backtick_run_end(body, i, n)
      let close = find_code_span_close(
        body,
        run_end,
        paragraph_limit(row),
        run_end - i,
      )
      let end = if close >= 0 { close + (run_end - i) } else { run_end }
      emit(i, end)
      for j in i..<end {
        if @strutil.char_at(body, j) == '\n' {
          row = row + 1
        }
      }
      line_blank = false
      i = end
      continue
    }
    if c == '%' && i + 1 < n && @strutil.char_at(body, i + 1) == '%' {
      in_comment = true
      i = i + 2
      continue
    }
    emit(i, i + 1)
    if !is_space(c) {
      line_blank = false
    }
    i = i + 1
  }
  if in_comment {
    trim_trailing_spaces()
  }
  let out = StringBuilder()
  for range in ranges {
    let (a, b) = range
    out.write_view(body[a:b])
  }
  (out.to_string(), in_comment)
}
