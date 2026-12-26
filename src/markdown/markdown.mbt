///|
/// Markdown renderer for lattice.
///
/// Converts a markdown body string to HTML. The renderer is pure — it takes
/// a resolved wikilink index (target slug → url) rather than resolving links
/// itself. Structural guarantee: broken wikilinks are surfaced as build errors
/// before this function runs; the renderer only sees resolved targets.
///
/// See docs/markdown.md for the supported syntax and URL policy.

///|
/// An inline element in the markdown AST.
pub enum Inline {
  Text(String)
  Bold(Array[Inline])
  Italic(Array[Inline])
  BoldItalic(Array[Inline])
  Strikethrough(Array[Inline])
  Highlight(Array[Inline]) // Obsidian ==highlight==
  InlineCode(String)
  Link(Array[Inline], String) // display inlines, url
  Image(String, String) // alt text, url
  ImageEmbed(String) // local attachment target; resolved by the publisher
  WikiRef(String, String?) // target slug, optional display text
  FootnoteRef(String) // footnote label
  Shortcode(@shortcode.ShortcodeCall)
  Math(String) // inline math: $...$, content is LaTeX source
  InlineHtml(String) // raw inline HTML tag — emitted verbatim, not escaped
  HardBreak
  BlockId(String) // Obsidian `^id` block identifier; marks its block, renders no text
}

///|
/// A footnote definition collected during parsing.
pub struct FootnoteDef {
  label : String
  text : String
}

///|
/// Column alignment for a GFM table column.
pub enum ColAlign {
  AlignLeft
  AlignCenter
  AlignRight
  AlignDefault
}

///|
/// A block element in the markdown AST.

///|
/// A list item that can contain inline content and nested blocks.
pub(all) struct ListItem {
  inlines : Array[Inline]
  children : Array[Block]
}

///|
/// A block element in the markdown AST.
pub enum Block {
  Heading(Int32, Array[Inline])
  Paragraph(Array[Inline])
  FencedCode(String?, String) // optional language tag, code text
  BlockQuote(Array[Block])
  Callout(String, Array[Inline], Bool?, Array[Block]) // type, title, folded open state, body
  UnorderedList(Array[ListItem]) // each item can have nested blocks
  OrderedList(Array[ListItem]) // starts at 1
  OrderedListFrom(Int32, Array[ListItem])
  HRule
  // GFM table: column alignments, header cells, data rows.
  // Each cell is an Array[Inline] so inline formatting works inside cells.
  Table(Array[ColAlign], Array[Array[Inline]], Array[Array[Array[Inline]]])
  // Definition list: each entry is (term inlines, list of definition inlines).
  // Using Array[Inline] for both term and definitions ensures inline formatting
  // (**bold**, `code`, links) is fully supported — consistent with Heading,
  // Paragraph, ListItem, and Table, all of which already use Array[Inline].
  DefinitionList(Array[(Array[Inline], Array[Array[Inline]])])
  MathBlock(String) // display math: $$...$$, content is LaTeX source
  HtmlBlock(String) // raw HTML block — emitted verbatim, not escaped
}

///|
pub struct TocEntry {
  level : Int32
  anchor : String
  text : String
}

///|
pub fn parse_blocks(ls : Array[String]) -> Array[Block] {
  let (blocks, _footnotes) = parse_blocks_with_footnotes(ls)
  blocks
}

///|
pub struct ShortcodeIssue {
  call : @shortcode.ShortcodeCall?
  error : @shortcode.ShortcodeError
}

///|
pub struct RenderResult {
  html : String
  shortcode_errors : Array[ShortcodeIssue]
  toc : Array[TocEntry]
  footnotes : Array[FootnoteDef]
}

// ── character helpers ─────────────────────────────────────────────────────────

// MoonBit: s[i] returns UInt16 (UTF-16 code unit), not Char.
// Use this helper for all character access so comparisons against char
// literals type-check correctly.

///|
pub fn is_blank(s : String) -> Bool {
  @strutil.trim(s).length() == 0
}
// ── line splitting ────────────────────────────────────────────────────────────

///|
fn lines_of(s : String) -> Array[String] {
  let result : Array[String] = []
  let n = s.length()
  let mut i = 0
  while i <= n {
    let mut end = i
    while end < n && @strutil.char_at(s, end) != '\n' {
      end = end + 1
    }
    result.push(@strutil.substr(s, i, end))
    if end >= n {
      break
    }
    i = end + 1
  }
  result
}
// ── HTML escaping ─────────────────────────────────────────────────────────────

///|
fn is_ascii_alnum(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')
}

///|
fn slugify_heading_text(text : String) -> String {
  let trimmed = @strutil.trim(text)
  if trimmed.length() == 0 {
    return "section"
  }
  let buf = StringBuilder()
  let mut wrote_dash = false
  let mut wrote_any = false
  let mut i = 0
  while i < trimmed.length() {
    let lower = @strutil.ascii_lower_char(@strutil.char_at(trimmed, i))
    if is_ascii_alnum(lower) {
      buf.write_char(lower)
      wrote_any = true
      wrote_dash = false
    } else if wrote_any && !wrote_dash {
      buf.write_char('-')
      wrote_dash = true
    }
    i = i + 1
  }
  let slug = buf.to_string()
  if slug.length() == 0 {
    return "section"
  }
  if @strutil.char_at(slug, slug.length() - 1) == '-' {
    @strutil.substr(slug, 0, slug.length() - 1)
  } else {
    slug
  }
}

///|
pub fn plain_text_inline(inline : Inline) -> String {
  match inline {
    Text(t) => t
    Bold(inner) => plain_text_inlines(inner)
    Italic(inner) => plain_text_inlines(inner)
    BoldItalic(inner) => plain_text_inlines(inner)
    Strikethrough(inner) => plain_text_inlines(inner)
    Highlight(inner) => plain_text_inlines(inner)
    InlineCode(code) => code
    Link(inlines, _) => plain_text_inlines(inlines)
    Image(alt, _) => alt
    ImageEmbed(raw) =>
      image_embed_options(raw).0.unwrap_or(image_embed_target(raw))
    WikiRef(target, display) =>
      match display {
        Some(text) => text
        None => target
      }
    FootnoteRef(_) => ""
    Shortcode(_) => ""
    Math(_) => "" // math is opaque, not meaningful as plain text
    InlineHtml(_) => "" // raw HTML tags are opaque to plain-text consumers
    HardBreak => " "
    BlockId(_) => ""
  }
}

///|
pub fn plain_text_inlines(inlines : Array[Inline]) -> String {
  let buf = StringBuilder()
  let mut i = 0
  while i < inlines.length() {
    buf.write_string(plain_text_inline(inlines[i]))
    i = i + 1
  }
  @strutil.trim(buf.to_string())
}

///|
/// Base ID for a heading's plain text. Duplicate headings use numbered suffixes.
/// Shared by heading emission and cross-note heading wikilinks.
pub fn heading_anchor(text : String) -> String {
  slugify_heading_text(text)
}

///|
fn next_heading_anchor(text : String, counts : Map[String, Int32]) -> String {
  let base = heading_anchor(text)
  let mut next = match counts.get(base) {
    Some(n) => n + 1
    None => 1
  }
  let mut anchor = if next == 1 { base } else { base + "-" + next.to_string() }
  // A numbered heading may already own a duplicate's generated suffix.
  // Reserve complete emitted anchors as well as each base's suffix counter.
  while counts.contains(anchor) {
    next = next + 1
    anchor = base + "-" + next.to_string()
  }
  counts.set(base, next)
  if anchor != base {
    counts.set(anchor, 1)
  }
  anchor
}

// ── inline parsing helpers ────────────────────────────────────────────────────

///|
/// Match only the bounded scheme prefix; preserve the original URL for output.
fn has_autolink_scheme(s : String, start : Int32, limit : Int32) -> Bool {
  if start >= limit {
    return false
  }
  let end = if limit - start > 8 { start + 8 } else { limit }
  let prefix = @strutil.to_ascii_lower(@strutil.substr(s, start, end))
  prefix.has_prefix("https://") ||
  prefix.has_prefix("http://") ||
  prefix.has_prefix("mailto:")
}

///|
fn backtick_run_end(s : String, pos : Int32, limit : Int32) -> Int32 {
  pos + s[pos:limit].iter().take_while(c => c == '`').count()
}

///|
fn find_code_span_close(
  s : String,
  from : Int32,
  limit : Int32,
  width : Int32,
) -> Int32 {
  let mut pos = from
  while pos < limit {
    let candidate = @strutil.find_char(s, pos, '`', limit)
    if candidate < 0 {
      return -1
    }
    let end = backtick_run_end(s, candidate, limit)
    if end - candidate == width {
      return candidate
    }
    pos = end
  }
  -1
}

///|
/// The closing `==` of a highlight: exactly two `=`, after a non-space, within
/// the same inline range. Code spans inside are left to the inner parse.
fn highlight_close(s : String, from : Int32, to : Int32) -> Int32? {
  let mut pos = from
  while pos + 1 < to {
    let found = @strutil.find_str(s, pos, "==", to)
    if found < 0 {
      return None
    }
    let run_end = found + s[found:to].iter().take_while(c => c == '=').count()
    if run_end - found == 2 &&
      found > from &&
      !@strutil.char_at(s, found - 1).is_whitespace() {
      return Some(found)
    }
    pos = run_end
  }
  None
}

///|
/// Pair destination delimiters once per inline slice, including unmatched opens.
/// A failed candidate then needs only a lookup, not another suffix scan.
fn link_destination_closes(
  s : String,
  from : Int32,
  to : Int32,
) -> Map[Int32, Int32] {
  let closes : Map[Int32, Int32] = Map([])
  let opens : Array[Int32] = []
  let mut i = from
  while i < to {
    let c = @strutil.char_at(s, i)
    if c == '\\' &&
      i + 1 < to &&
      @strutil.char_at(s, i + 1).is_ascii_punctuation() {
      i = i + 2
    } else {
      if c == '(' {
        opens.push(i)
      }
      if c == ')' {
        match opens.pop() {
          Some(open) => closes.set(open, i)
          None => ()
        }
      }
      i = i + 1
    }
  }
  closes
}

///|
/// Cache each opener's first unescaped label closer within this inline slice.
/// Escaped punctuation consumes pairs, so an even backslash run leaves ] active.
fn link_label_closes(s : String, from : Int32, to : Int32) -> Map[Int32, Int32] {
  let closes : Map[Int32, Int32] = Map([])
  let pending : Array[Int32] = []
  let mut i = from
  while i < to {
    let c = @strutil.char_at(s, i)
    if c == '\\' &&
      i + 1 < to &&
      @strutil.char_at(s, i + 1).is_ascii_punctuation() {
      i = i + 2
    } else {
      if c == '[' {
        pending.push(i)
      }
      if c == ']' {
        for open in pending {
          closes.set(open, i)
        }
        pending.clear()
      }
      i = i + 1
    }
  }
  closes
}

///|
/// Decode escaped punctuation only after matching a complete destination or label.
fn decode_link_punctuation(s : String, start : Int32, end : Int32) -> String {
  let buf = StringBuilder()
  let mut i = start
  let mut text_start = start
  while i < end {
    if @strutil.char_at(s, i) == '\\' &&
      i + 1 < end &&
      @strutil.char_at(s, i + 1).is_ascii_punctuation() {
      buf.write_string(s[text_start:i].to_owned())
      buf.write_char(@strutil.char_at(s, i + 1))
      i = i + 2
      text_start = i
    } else if s[i] == '&' &&
      @strutil.html_character_reference(s, i) is Some((c, width)) &&
      i + width <= end {
      buf.write_string(s[text_start:i].to_owned())
      buf.write_char(c)
      i = i + width
      text_start = i
    } else {
      i = i + 1
    }
  }
  buf.write_string(s[text_start:end].to_owned())
  buf.to_string()
}

///|
/// Compute quote-aware tag ends once per inline slice. Reverse scanning keeps
/// the next end for unquoted, single-quoted and double-quoted suffixes, so even
/// malformed candidates need only a lookup rather than another suffix scan.
fn inline_html_tag_ends(
  s : String,
  from : Int32,
  to : Int32,
) -> Map[Int32, Int32] {
  let ends : Map[Int32, Int32] = Map([])
  let mut unquoted = -1
  let mut single_quoted = -1
  let mut double_quoted = -1
  let mut i = to
  while i > from {
    i = i - 1
    let c = @strutil.char_at(s, i)
    let next_unquoted = unquoted
    unquoted = if c == '>' {
      i
    } else if c == '\'' {
      single_quoted
    } else if c == '"' {
      double_quoted
    } else {
      unquoted
    }
    if c == '\'' {
      single_quoted = next_unquoted
    }
    if c == '"' {
      double_quoted = next_unquoted
    }
    if c == '<' {
      ends.set(i, unquoted)
    }
  }
  ends
}

///|
/// Count consecutive occurrences of `c` starting at `pos`.
fn count_char(s : String, pos : Int32, c : Char) -> Int32 {
  let n = s.length()
  let mut count = 0
  while pos + count < n && @strutil.char_at(s, pos + count) == c {
    count = count + 1
  }
  count
}

///|
/// Match a run of the opener's width: a double-star nested inside single
/// stars, for example, belongs to the nested strong span.
fn star_closer(s : String, start : Int32, end : Int32, width : Int32) -> Int32 {
  let mut i = start
  while i < end {
    let c = @strutil.char_at(s, i)
    if c == '\\' &&
      i + 1 < end &&
      @strutil.char_at(s, i + 1).is_ascii_punctuation() {
      i = i + 2
    } else if c == '*' {
      let run = count_char(s, i, '*').min(end - i)
      if run == width &&
        i > start &&
        !@strutil.char_at(s, i - 1).is_whitespace() {
        return i
      }
      i = i + run
    } else {
      i = i + 1
    }
  }
  -1
}

///|
/// Find the first occurrence of `needle` in s[from..limit]. Returns -1 if absent.

///|
/// Find the first occurrence of `c` in s[from..limit]. Returns -1 if absent.

///|
/// Find the first occurrence of `c` in string `s` starting at position 0.
fn find_char_in_str(s : String, c : Char) -> Int32 {
  @strutil.find_char(s, 0, c, s.length())
}

///|
fn split_shortcode_params_raw(raw : String) -> String {
  @strutil.trim(raw)
}

///|
fn is_full_shortcode_line(line : String) -> Bool {
  let t = @strutil.trim(line)
  t.length() >= 7 &&
  @strutil.starts_with_at(t, 0, "{{<") &&
  @strutil.starts_with_at(t, t.length() - 3, ">}}")
}

///|
fn shortcode_inner_text_from_line(line : String) -> String {
  let t = @strutil.trim(line)
  @strutil.trim(@strutil.substr(t, 3, t.length() - 3))
}

///|
fn mark_code_callout_restores(
  planned : Array[String],
  origins : Array[Int32],
  expanded : Array[Bool],
  source : Array[String],
  restore : Map[Int32, Bool],
) -> Unit {
  ignore(
    parse_blocks_with_code_lines(
      planned,
      Some(fn(start, end, prefix) {
        let mut row = start + 1
        while row <= end && row < planned.length() {
          if expanded[row] {
            let next = source[origins[row] + 1]
            if next.length() >= prefix &&
              next[0:prefix].iter().all(c => c == ' ') &&
              !is_block_starter(next[prefix:next.length()].to_owned()) {
              restore.set(origins[row], true)
            }
          }
          row = row + 1
        }
      }),
    ),
  )
}

///|
fn preprocess_callout_next_line(body : String) -> String {
  if !body.contains("{{<") {
    return body
  }
  let ls = lines_of(body)
  // Block code remains verbatim even if its contents look like a two-line
  // shortcode. Determine this before expansion removes or merges source rows.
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
    ),
  )
  let planned : Array[String] = []
  let indented : Array[String] = []
  let origins : Array[Int32] = []
  let expanded : Array[Bool] = []
  let mut has_expansions = false
  let mut has_indented_expansions = false
  let mut i = 0
  while i < ls.length() {
    let line = ls[i]
    if !literal_rows.contains(i) && is_full_shortcode_line(line) {
      let raw = shortcode_inner_text_from_line(line)
      match @shortcode.parse(raw) {
        Ok(call) =>
          if call.name == "callout" &&
            i + 1 < ls.length() &&
            !is_blank(ls[i + 1]) {
            let merged = @strutil.trim(line) +
              " " +
              @strutil.trim(ls[i + 1]) +
              " {{< /callout >}}"
            let indent = line.iter().take_while(c => c.is_whitespace()).count()
            planned.push(merged)
            indented.push(@strutil.substr(line, 0, indent) + merged)
            if indent > 0 {
              has_indented_expansions = true
            }
            origins.push(i)
            expanded.push(true)
            has_expansions = true
            i = i + 2
            continue
          }
        Err(_) => ()
      }
    }
    planned.push(line)
    indented.push(line)
    origins.push(i)
    expanded.push(false)
    i = i + 1
  }
  if !has_expansions || !body.contains("`") {
    return @strutil.join_lines(planned)
  }
  // Preserve nesting while identifying literal spans. Active expansions still
  // retain their legacy output; a second bounded pass accounts for that context.
  let mut restore : Map[Int32, Bool] = Map([])
  mark_code_callout_restores(indented, origins, expanded, ls, restore)
  if has_indented_expansions {
    let adjusted : Array[String] = []
    let adjusted_origins : Array[Int32] = []
    let adjusted_expanded : Array[Bool] = []
    i = 0
    while i < planned.length() {
      let origin = origins[i]
      if restore.contains(origin) {
        adjusted.push(ls[origin])
        adjusted_origins.push(origin)
        adjusted_expanded.push(true)
        adjusted.push(ls[origin + 1])
        adjusted_origins.push(origin + 1)
        adjusted_expanded.push(false)
      } else {
        adjusted.push(planned[i])
        adjusted_origins.push(origin)
        adjusted_expanded.push(expanded[i])
      }
      i = i + 1
    }
    // Reassess restored openings too: a retained legacy expansion can dedent
    // the paragraph and invalidate a code span from the indentation-only plan.
    let reassessed : Map[Int32, Bool] = Map([])
    mark_code_callout_restores(
      adjusted, adjusted_origins, adjusted_expanded, ls, reassessed,
    )
    restore = reassessed
  }
  let out : Array[String] = []
  i = 0
  while i < planned.length() {
    if restore.contains(origins[i]) {
      out.push(ls[origins[i]])
      out.push(ls[origins[i] + 1])
    } else {
      out.push(planned[i])
    }
    i = i + 1
  }
  @strutil.join_lines(out)
}

// ── inline parsing ────────────────────────────────────────────────────────────

///|
/// Parse inline elements from s[from..to]. Handles bold, italic, inline code,
/// links, wikilinks, escape sequences, and hard line breaks.
pub fn parse_inlines(s : String, from : Int32, to : Int32) -> Array[Inline] {
  parse_inlines_with_code_ranges(s, from, to, None)
}

///|
fn parse_inlines_with_code_ranges(
  s : String,
  from : Int32,
  to : Int32,
  on_code : ((Int32, Int32) -> Unit)?,
  references~ : Map[String, String] = Map([]),
) -> Array[Inline] {
  let result : Array[Inline] = []
  let exhausted_underscore_closers : Map[Int32, Bool] = Map([])
  let exhausted_star_closers : Map[Int32, Bool] = Map([])
  let mut callout_closers_exhausted = false
  let mut html_tag_ends : Map[Int32, Int32]? = None
  fn html_tag_end_at(start : Int32) -> Int32 {
    let ends = match html_tag_ends {
      Some(ends) => ends
      None => {
        let ends = inline_html_tag_ends(s, from, to)
        html_tag_ends = Some(ends)
        ends
      }
    }
    ends.get(start).unwrap_or(-1)
  }
  let mut label_closes : Map[Int32, Int32]? = None
  fn label_close_at(open : Int32) -> Int32 {
    let closes = match label_closes {
      Some(closes) => closes
      None => {
        let closes = link_label_closes(s, from, to)
        label_closes = Some(closes)
        closes
      }
    }
    closes.get(open).unwrap_or(-1)
  }
  let mut destination_closes : Map[Int32, Int32]? = None
  fn destination_at(open : Int32) -> (String, Int32)? {
    let closes = match destination_closes {
      Some(closes) => closes
      None => {
        let closes = link_destination_closes(s, from, to)
        destination_closes = Some(closes)
        closes
      }
    }
    match closes.get(open) {
      Some(end) => Some((decode_link_punctuation(s, open + 1, end), end))
      None => None
    }
  }
  // Resolve full, collapsed, and shortcut references against active definitions.
  fn reference_at(open : Int32, close : Int32) -> (String, Int32)? {
    if references.is_empty() || close < 0 {
      return None
    }
    let mut label_open = open
    let mut label_close = close
    let mut end = close
    if close + 1 < to && s[close + 1] == '[' {
      end = label_close_at(close + 1)
      if end < 0 {
        return None
      }
      if end > close + 2 {
        label_open = close + 1
        label_close = end
      }
    }
    if label_close - label_open > 1000 {
      return None
    }
    let label = reference_label(s[label_open + 1:label_close].to_owned())
    references.get(label).map(url => (url, end))
  }
  let mut i = from
  let mut text_start = from
  while i < to {
    let c = @strutil.char_at(s, i)
    if c == '\\' &&
      i + 1 < to &&
      (
        @strutil.char_at(s, i + 1).is_ascii_punctuation() ||
        @strutil.char_at(s, i + 1) == '\n' ||
        @strutil.char_at(s, i + 1) == '\r'
      ) {
      // Only ASCII punctuation can be escaped; other backslashes stay literal.
      if text_start < i {
        result.push(Text(@strutil.substr(s, text_start, i)))
      }
      let next = @strutil.char_at(s, i + 1)
      if next == '\n' || next == '\r' {
        result.push(HardBreak)
      } else {
        result.push(Text(next.to_string()))
      }
      i = i + 2
      // CRLF is one line ending; do not consume LF outside the current slice.
      if next == '\r' && i < to && @strutil.char_at(s, i) == '\n' {
        i = i + 1
      }
      text_start = i
    } else if c == '&' &&
      @strutil.html_character_reference(s, i) is Some((decoded, width)) &&
      i + width <= to {
      if text_start < i {
        result.push(Text(s[text_start:i].to_owned()))
      }
      result.push(Text(decoded.to_string()))
      i = i + width
      text_start = i
    } else if c == '`' {
      // Match the complete delimiter run; shorter/longer runs stay code text.
      if text_start < i {
        result.push(Text(@strutil.substr(s, text_start, i)))
      }
      let content_start = backtick_run_end(s, i, to)
      let width = content_start - i
      let close = find_code_span_close(s, content_start, to, width)
      if close >= 0 {
        match on_code {
          Some(report) => report(i, close + width)
          None => ()
        }
        result.push(InlineCode(@strutil.substr(s, content_start, close)))
        i = close + width
      } else {
        // An unmatched run is literal; following Markdown still gets parsed.
        result.push(Text(@strutil.substr(s, i, content_start)))
        i = content_start
      }
      text_start = i
    } else if c == '$' {
      // inline math: $...$
      // Dollar followed by space or at end of string is not a math opener
      // (prevents false positives with currency like "$5" or "$ amount").
      // Content cannot span lines (no newlines) and cannot be empty.
      let opener_end = i + 1
      let is_dollar_dollar = opener_end < to &&
        @strutil.char_at(s, opener_end) == '$'
      // $$ is handled by the block parser (MathBlock), skip here
      if is_dollar_dollar {
        i = i + 1
      } else if opener_end < to && @strutil.char_at(s, opener_end) != ' ' {
        // Look for closing $ that is not preceded by \
        let mut close = opener_end
        let mut found = false
        while close < to {
          let ch = @strutil.char_at(s, close)
          if ch == '$' {
            // Check it's not preceded by a backslash
            if close > opener_end && @strutil.char_at(s, close - 1) == '\\' {
              close = close + 1
              continue
            }
            // Closing $ must not be followed immediately by alphanumeric
            // (prevents matching mid-word dollars) and content must be non-empty
            let content = @strutil.substr(s, opener_end, close)
            if content.length() > 0 && !content.contains("\n") {
              found = true
              break
            }
          }
          close = close + 1
        }
        if found {
          let content = @strutil.substr(s, opener_end, close)
          if text_start < i {
            result.push(Text(@strutil.substr(s, text_start, i)))
          }
          result.push(Math(content))
          i = close + 1
          text_start = i
        } else {
          // No closing $ found — treat as literal
          i = i + 1
        }
      } else {
        // $ followed by space or at end — literal dollar
        i = i + 1
      }
    } else if c == '*' {
      let width = count_char(s, i, '*').min(to - i)
      let inner = i + width
      let close = if width <= 3 &&
        inner < to &&
        !@strutil.char_at(s, inner).is_whitespace() &&
        !exhausted_star_closers.contains(width) {
        let found = star_closer(s, inner, to, width)
        if found < 0 {
          exhausted_star_closers.set(width, true)
        }
        found
      } else {
        -1
      }
      if close > inner {
        if text_start < i {
          result.push(Text(s[text_start:i].to_owned()))
        }
        let children = parse_inlines_with_code_ranges(
          s,
          inner,
          close,
          on_code,
          references~,
        )
        result.push(
          match width {
            1 => Italic(children)
            2 => Bold(children)
            _ => BoldItalic(children)
          },
        )
        i = close + width
        text_start = i
      } else {
        i = inner
      }
    } else if c == '=' &&
      i + 2 < to &&
      @strutil.char_at(s, i + 1) == '=' &&
      @strutil.char_at(s, i + 2) != '=' &&
      !@strutil.char_at(s, i + 2).is_whitespace() &&
      (i == 0 || @strutil.char_at(s, i - 1) != '=') &&
      highlight_close(s, i + 2, to) is Some(close) {
      // highlight: ==text==, flanked by non-space so `a == b` stays text
      if text_start < i {
        result.push(Text(@strutil.substr(s, text_start, i)))
      }
      let inner = parse_inlines_with_code_ranges(
        s,
        i + 2,
        close,
        on_code,
        references~,
      )
      result.push(Highlight(inner))
      i = close + 2
      text_start = i
    } else if c == '~' && i + 1 < to && @strutil.char_at(s, i + 1) == '~' {
      // strikethrough: ~~text~~
      let inner_start = i + 2
      let close = @strutil.find_str(s, inner_start, "~~", to)
      if close > inner_start {
        if text_start < i {
          result.push(Text(@strutil.substr(s, text_start, i)))
        }
        let inner = parse_inlines_with_code_ranges(
          s,
          inner_start,
          close,
          on_code,
          references~,
        )
        result.push(Strikethrough(inner))
        i = close + 2
        text_start = i
      } else {
        // no matching close — treat tildes as literal text
        i = i + 1
      }
    } else if c == '_' {
      let under_count = count_char(s, i, '_')
      // underscore emphasis: _italic_, __bold__, ___bold italic___
      // Word-boundary rule: only treat _ as opener if the char before it is
      // NOT alphanumeric. This prevents snake_case identifiers from being
      // parsed as emphasis — a pragmatic compromise for SSG content.
      let prev_is_alnum = i > 0 &&
        ({
          let prev = @strutil.char_at(s, i - 1)
          @strutil.is_alpha(prev) || @strutil.is_digit(prev)
        })
      if prev_is_alnum {
        // Keep the whole intraword delimiter run literal.
        i = i + under_count
      } else {
        let inner_start = i + under_count
        let close_needle = if under_count >= 3 {
          "___"
        } else if under_count == 2 {
          "__"
        } else {
          "_"
        }
        let mut close = if exhausted_underscore_closers
          .get(under_count)
          .unwrap_or(false) {
          -1
        } else {
          @strutil.find_str(s, inner_start, close_needle, to)
        }
        while close > inner_start {
          // Skip every intraword candidate, not just the first two.
          let close_end = close + under_count
          let next_is_alnum = close_end < to &&
            ({
              let next = @strutil.char_at(s, close_end)
              @strutil.is_alpha(next) || @strutil.is_digit(next)
            })
          if !next_is_alnum {
            break
          }
          close = @strutil.find_str(s, close + 1, close_needle, to)
        }
        if close < 0 {
          // No later opener of this width can find a closer in this slice.
          exhausted_underscore_closers.set(under_count, true)
        }
        if close > inner_start {
          if text_start < i {
            result.push(Text(@strutil.substr(s, text_start, i)))
          }
          let inner = parse_inlines_with_code_ranges(
            s,
            inner_start,
            close,
            on_code,
            references~,
          )
          if under_count >= 3 {
            result.push(BoldItalic(inner))
          } else if under_count == 2 {
            result.push(Bold(inner))
          } else {
            result.push(Italic(inner))
          }
          i = close + under_count
          text_start = i
        } else {
          // no matching close — treat underscores as literal text
          i = i + 1
        }
      }
    } else if c == '<' {
      // angle-bracket autolink or inline HTML passthrough
      let mut matched = false
      if i + 1 < to {
        let rest_start = i + 1
        let next_c = @strutil.char_at(s, rest_start)
        if has_autolink_scheme(s, rest_start, to) {
          // autolink: <https://...>, <http://...>, <mailto:...>
          // Stop at invalid URI characters rather than scanning past nested <.
          let close_bracket = s[rest_start:to]
            .find_by(c => {
              c == '>' || c == '<' || c == ' ' || c.is_ascii_control()
            })
            .map(offset => rest_start + offset)
            .unwrap_or(-1)
          if close_bracket > rest_start &&
            @strutil.char_at(s, close_bracket) == '>' {
            let url = @strutil.substr(s, rest_start, close_bracket)
            if text_start < i {
              result.push(Text(@strutil.substr(s, text_start, i)))
            }
            result.push(Link([Text(url)], url))
            i = close_bracket + 1
            text_start = i
            matched = true
          }
        } else if (next_c >= 'a' && next_c <= 'z') ||
          (next_c >= 'A' && next_c <= 'Z') {
          // inline open tag: <tagname ...> or <br/> etc.
          let close_gt = html_tag_end_at(i)
          if close_gt > i {
            if text_start < i {
              result.push(Text(@strutil.substr(s, text_start, i)))
            }
            result.push(InlineHtml(@strutil.substr(s, i, close_gt + 1)))
            i = close_gt + 1
            text_start = i
            matched = true
          }
        } else if next_c == '/' && rest_start + 1 < to {
          let next2 = @strutil.char_at(s, rest_start + 1)
          if (next2 >= 'a' && next2 <= 'z') || (next2 >= 'A' && next2 <= 'Z') {
            // inline close tag: </tagname>
            let close_gt = html_tag_end_at(i)
            if close_gt > i {
              if text_start < i {
                result.push(Text(@strutil.substr(s, text_start, i)))
              }
              result.push(InlineHtml(@strutil.substr(s, i, close_gt + 1)))
              i = close_gt + 1
              text_start = i
              matched = true
            }
          }
        } else if @strutil.starts_with_at(s, i, "<!--") {
          // inline HTML comment: <!-- ... -->
          let close_comment = @strutil.find_str(s, i + 4, "-->", to)
          if close_comment >= 0 {
            if text_start < i {
              result.push(Text(@strutil.substr(s, text_start, i)))
            }
            result.push(InlineHtml(@strutil.substr(s, i, close_comment + 3)))
            i = close_comment + 3
            text_start = i
            matched = true
          }
        }
      }
      if !matched {
        i = i + 1
      }
    } else if c == '{' &&
      i + 2 < to &&
      @strutil.char_at(s, i + 1) == '{' &&
      @strutil.char_at(s, i + 2) == '<' {
      if text_start < i {
        result.push(Text(@strutil.substr(s, text_start, i)))
      }
      let close = @strutil.find_str(s, i + 3, ">}}", to)
      if close >= 0 {
        let raw = split_shortcode_params_raw(@strutil.substr(s, i + 3, close))
        match @shortcode.parse(raw) {
          Ok(call) =>
            if call.name == "callout" {
              let closing_tag = "{{< /callout >}}"
              let body_start = close + 3
              let end_callout = if callout_closers_exhausted {
                -1
              } else {
                let end = @strutil.find_str(s, body_start, closing_tag, to)
                if end < 0 {
                  callout_closers_exhausted = true
                }
                end
              }
              if end_callout >= 0 {
                let copied : Map[String, @shortcode.ShortcodeParam] = Map([])
                let param_keys = [
                  "type", "title", "src", "alt", "caption", "width", "poster", "link",
                  "body",
                ]
                let mut j = 0
                while j < param_keys.length() {
                  let key = param_keys[j]
                  match call.params.get(key) {
                    Some(value) => copied.set(key, value)
                    None => ()
                  }
                  j = j + 1
                }
                let body_text = @strutil.trim(
                  @strutil.substr(s, body_start, end_callout),
                )
                if body_text.length() > 0 {
                  copied.set("body", @shortcode.StringParam(body_text))
                }
                result.push(Shortcode({ name: call.name, params: copied, }))
                i = end_callout + closing_tag.length()
              } else {
                result.push(Shortcode(call))
                i = close + 3
              }
            } else {
              result.push(Shortcode(call))
              i = close + 3
            }
          Err(_) => {
            result.push(Text(@strutil.substr(s, i, close + 3)))
            i = close + 3
          }
        }
      } else {
        result.push(Text("{{<"))
        i = i + 3
      }
      text_start = i
    } else if c == '!' &&
      i + 2 < to &&
      @strutil.char_at(s, i + 1) == '[' &&
      @strutil.char_at(s, i + 2) == '[' {
      let close = @strutil.find_str(s, i + 3, "]]", to)
      if close >= 0 {
        if text_start < i {
          result.push(Text(@strutil.substr(s, text_start, i)))
        }
        result.push(ImageEmbed(@strutil.trim(@strutil.substr(s, i + 3, close))))
        i = close + 2
        text_start = i
      } else {
        i = i + 1
      }
    } else if c == '!' && i + 1 < to && @strutil.char_at(s, i + 1) == '[' {
      let close = label_close_at(i + 1)
      let destination = if close >= 0 && close + 1 < to && s[close + 1] == '(' {
        destination_at(close + 1)
      } else {
        reference_at(i + 1, close)
      }
      if destination is Some((url, end)) {
        if text_start < i {
          result.push(Text(s[text_start:i].to_owned()))
        }
        result.push(Image(decode_link_punctuation(s, i + 2, close), url))
        i = end + 1
        text_start = i
      } else {
        i = i + 1
      }
    } else if c == '[' && i + 1 < to && @strutil.char_at(s, i + 1) == '[' {
      // wikilink: [[target]] or [[target|display]]
      if text_start < i {
        result.push(Text(@strutil.substr(s, text_start, i)))
      }
      let close_j = @strutil.find_str(s, i + 2, "]]", to)
      if close_j >= 0 {
        let inner = @strutil.substr(s, i + 2, close_j)
        let pipe = find_char_in_str(inner, '|')
        if pipe >= 0 {
          let target = @strutil.trim(@strutil.substr(inner, 0, pipe))
          let display = @strutil.trim(
            @strutil.substr(inner, pipe + 1, inner.length()),
          )
          result.push(WikiRef(target, Some(display)))
        } else {
          result.push(WikiRef(@strutil.trim(inner), None))
        }
        i = close_j + 2
      } else {
        // unterminated wikilink — emit as text
        result.push(Text("[["))
        i = i + 2
      }
      text_start = i
    } else if c == '[' {
      // A clickable thumbnail has one image as the complete link label.
      // Recognize it only in active inline text, using the existing literal
      // alt and balanced destination matchers. Other labels keep their grammar.
      if i + 2 < to &&
        @strutil.char_at(s, i + 1) == '!' &&
        @strutil.char_at(s, i + 2) == '[' {
        let alt_close = label_close_at(i + 2)
        if alt_close >= 0 &&
          alt_close + 1 < to &&
          @strutil.char_at(s, alt_close + 1) == '(' &&
          destination_at(alt_close + 1) is Some((image_url, image_end)) &&
          image_end + 2 < to &&
          @strutil.char_at(s, image_end + 1) == ']' &&
          @strutil.char_at(s, image_end + 2) == '(' &&
          destination_at(image_end + 2) is Some((link_url, link_end)) {
          if text_start < i {
            result.push(Text(@strutil.substr(s, text_start, i)))
          }
          let alt = decode_link_punctuation(s, i + 3, alt_close)
          result.push(Link([Image(alt, image_url)], link_url))
          i = link_end + 1
          text_start = i
          continue
        }
      }
      // Check for footnote reference: [^label]
      if i + 2 < to && @strutil.char_at(s, i + 1) == '^' {
        let bracket_close = @strutil.find_char(s, i + 2, ']', to)
        if bracket_close >= 0 {
          if text_start < i {
            result.push(Text(@strutil.substr(s, text_start, i)))
          }
          let label = @strutil.substr(s, i + 2, bracket_close)
          result.push(FootnoteRef(label))
          i = bracket_close + 1
          text_start = i
        } else {
          // Unterminated footnote ref - treat as literal
          i = i + 1
        }
      } else if i + 1 < to && @strutil.char_at(s, i + 1) == '[' {
        // wikilink: [[target]] or [[target|display]]
        if text_start < i {
          result.push(Text(@strutil.substr(s, text_start, i)))
        }
        let close_j = @strutil.find_str(s, i + 2, "]]", to)
        if close_j >= 0 {
          let inner = @strutil.substr(s, i + 2, close_j)
          let pipe = find_char_in_str(inner, '|')
          if pipe >= 0 {
            let target = @strutil.trim(@strutil.substr(inner, 0, pipe))
            let display = @strutil.trim(
              @strutil.substr(inner, pipe + 1, inner.length()),
            )
            result.push(WikiRef(target, Some(display)))
          } else {
            result.push(WikiRef(@strutil.trim(inner), None))
          }
          i = close_j + 2
        } else {
          // unterminated wikilink — emit as text
          result.push(Text("[["))
          i = i + 2
        }
        text_start = i
      } else {
        let close = label_close_at(i)
        let destination = if close >= 0 && close + 1 < to && s[close + 1] == '(' {
          destination_at(close + 1)
        } else {
          reference_at(i, close)
        }
        if destination is Some((url, end)) {
          if text_start < i {
            result.push(Text(s[text_start:i].to_owned()))
          }
          result.push(
            Link(
              parse_inlines_with_code_ranges(
                s,
                i + 1,
                close,
                on_code,
                references~,
              ),
              url,
            ),
          )
          i = end + 1
          text_start = i
        } else {
          i = i + 1
        }
      }
    } else if c == '\n' || c == '\r' {
      // Treat CRLF as one ending. Two or more trailing spaces are the hard
      // break delimiter; keep lookbehind inside the current inline slice.
      let is_hard = i - from >= 2 &&
        @strutil.char_at(s, i - 1) == ' ' &&
        @strutil.char_at(s, i - 2) == ' '
      let mut text_end = i
      if is_hard {
        while text_end > text_start && @strutil.char_at(s, text_end - 1) == ' ' {
          text_end = text_end - 1
        }
      }
      if text_start < text_end {
        result.push(Text(@strutil.substr(s, text_start, text_end)))
      }
      if is_hard {
        result.push(HardBreak)
      } else {
        result.push(Text(" "))
      }
      i = i + 1
      if c == '\r' && i < to && @strutil.char_at(s, i) == '\n' {
        i = i + 1
      }
      text_start = i
    } else {
      i = i + 1
    }
  }
  // flush any trailing text
  if text_start < to {
    result.push(Text(@strutil.substr(s, text_start, to)))
  }
  result
}

// ── block parsing helpers ─────────────────────────────────────────────────────

///|
pub fn count_leading_hashes(line : String) -> Int32 {
  let n = line.length()
  let mut count = 0
  while count < n && @strutil.char_at(line, count) == '#' {
    count = count + 1
  }
  count
}

///|
pub fn is_heading_line(line : String) -> Bool {
  let hashes = count_leading_hashes(line)
  if hashes == 0 || hashes > 6 {
    return false
  }
  let n = line.length()
  hashes == n ||
  (hashes + 1 == n && @strutil.char_at(line, hashes) == '\r') ||
  @strutil.char_at(line, hashes) == ' ' ||
  @strutil.char_at(line, hashes) == '\t'
}

///|
fn heading_level_and_text(line : String) -> (Int32, String) {
  let level = count_leading_hashes(line)
  let raw = line[level:].trim_end(chars=" \t\r").to_owned()
  let mut end = raw.length()
  while end > 0 && raw[end - 1] == '#' {
    end = end - 1
  }
  // Closing hashes are syntax only when preceded by horizontal whitespace.
  // Keep that whitespace until this check so escaped/attached hashes stay text.
  let text = if end < raw.length() &&
    end > 0 &&
    (raw[end - 1] == ' ' || raw[end - 1] == '\t') {
    raw[:end].to_owned()
  } else {
    raw
  }
  (level, @strutil.trim(text))
}

///|
fn setext_level(line : String) -> Int32? {
  if line.has_prefix("    ") {
    return None
  }
  let marker = line.trim(chars=" \t\r")
  if marker.is_empty() {
    return None
  }
  if marker.iter().all(c => c == '=') {
    return Some(1)
  }
  if marker.iter().all(c => c == '-') {
    return Some(2)
  }
  None
}

///|
pub fn is_hrule(line : String) -> Bool {
  let t = @strutil.trim(line)
  if t.is_empty() {
    return false
  }
  let marker = @strutil.char_at(t, 0)
  if marker != '-' && marker != '*' && marker != '_' {
    return false
  }
  let mut count = 0
  for c in t.iter() {
    if c == marker {
      count = count + 1
    } else if c != ' ' && c != '\t' {
      return false
    }
  }
  count >= 3
}

///|
pub fn is_fence_start(line : String) -> Bool {
  if line.has_prefix("~~~") {
    return true
  }
  if !line.has_prefix("```") {
    return false
  }
  let width = line.iter().take_while(c => c == '`').count()
  line[width:].find("`") is None
}

///|
fn fence_lang_tag(line : String, width : Int32) -> String? {
  let n = line.length()
  if n < 3 {
    return None
  }
  let lang = @strutil.trim(@strutil.substr(line, width, n))
  if lang.length() == 0 {
    None
  } else {
    let end = lang.find_by(c => c == ' ' || c == '\t').unwrap_or(lang.length())
    Some(lang[:end].to_owned())
  }
}

///|
pub fn fence_char_of(line : String) -> Char {
  if line.is_empty() {
    '`'
  } else {
    @strutil.char_at(line, 0)
  }
}

///|
pub fn is_fence_end(line : String, fence_char : Char) -> Bool {
  is_fence_end_with_width(line, fence_char, 3)
}

///|
/// Check a candidate using the character and width cached from its opener.
pub fn is_fence_end_with_width(
  line : String,
  fence_char : Char,
  minimum_width : Int32,
) -> Bool {
  let width = line.iter().take_while(c => c == fence_char).count()
  width >= 3 &&
  width >= minimum_width &&
  line[width:].trim(chars=" \t\r").is_empty()
}

///|

///|
pub fn is_unordered_item(line : String) -> Bool {
  let n = line.length()
  n >= 2 &&
  (@strutil.char_at(line, 0) == '-' || @strutil.char_at(line, 0) == '*') &&
  @strutil.char_at(line, 1) == ' '
}

///|
pub fn is_ordered_item(line : String) -> Bool {
  let n = line.length()
  if n < 3 {
    return false
  }
  let mut i = 0
  while i < n && @strutil.is_digit(@strutil.char_at(line, i)) {
    i = i + 1
  }
  i > 0 &&
  i <= 9 &&
  i + 1 < n &&
  @strutil.char_at(line, i) == '.' &&
  @strutil.char_at(line, i + 1) == ' '
}

///|
/// Count leading spaces (2 or 4 spaces indicate nested list)
fn count_leading_spaces(line : String) -> Int32 {
  let n = line.length()
  let mut count = 0
  while count < n && @strutil.char_at(line, count) == ' ' {
    count = count + 1
  }
  count
}

///|

///|
pub fn is_blockquote_line(line : String) -> Bool {
  line.length() > 0 && @strutil.char_at(line, 0) == '>'
}

///|
fn strip_blockquote_marker(line : String) -> String {
  let n = line.length()
  if n == 0 {
    return ""
  }
  // strip '>' and optional single space after it
  let start = if n > 1 && @strutil.char_at(line, 1) == ' ' { 2 } else { 1 }
  @strutil.substr(line, start, n)
}

///|
fn reference_label(text : String) -> String {
  let key = StringBuilder()
  let mut space = false
  for c in text.trim().to_lower().iter() {
    if c.is_ascii_whitespace() {
      space = true
    } else {
      if space {
        key.write_char(' ')
        space = false
      }
      key.write_char(c)
    }
  }
  key.to_string()
}

///|
/// One-line reference definitions. Parse them as blocks so code, HTML and
/// math cannot contribute destinations to the document's reference table.
fn reference_definition(line : String) -> (String, String)? {
  let indent = count_leading_spaces(line)
  if indent > 3 ||
    indent + 1 >= line.length() ||
    line[indent] != '[' ||
    line[indent + 1] == '^' {
    return None
  }
  guard line[indent + 1:].find("]:") is Some(offset) &&
    offset > 0 &&
    offset <= 999 else {
    return None
  }
  let end = indent + 1 + offset
  let label = reference_label(line[indent + 1:end].to_owned())
  let dest = line[end + 2:].trim()
  if label == "" ||
    label.contains("[") ||
    label.contains("]") ||
    dest.is_empty() {
    return None
  }
  if dest.has_prefix("<") && dest.has_suffix(">") && dest.length() >= 2 {
    let url = dest[1:dest.length() - 1].to_owned()
    if url.contains("<") || url.contains(">") {
      return None
    }
    return Some((label, decode_link_punctuation(url, 0, url.length())))
  }
  if dest.iter().any(c => c.is_whitespace()) {
    return None
  }
  let url = dest.to_owned()
  Some((label, decode_link_punctuation(url, 0, url.length())))
}

///|
fn is_footnote_def_line(line : String) -> Bool {
  let n = line.length()
  if n < 3 {
    return false
  }
  // Footnote def starts with "[^" followed by label and ":"
  if @strutil.char_at(line, 0) == '[' && @strutil.char_at(line, 1) == '^' {
    let close_bracket = @strutil.find_char(line, 2, ']', n)
    if close_bracket >= 2 &&
      close_bracket + 1 < n &&
      @strutil.char_at(line, close_bracket + 1) == ':' {
      return true
    }
  }
  false
}

///|
fn footnote_label_from_def(line : String) -> String {
  // Extract label between "[^" and "]"
  let n = line.length()
  if n < 3 {
    return ""
  }
  let close_bracket = @strutil.find_char(line, 2, ']', n)
  if close_bracket >= 2 {
    @strutil.substr(line, 2, close_bracket)
  } else {
    ""
  }
}

///|
fn footnote_text_from_def(line : String) -> String {
  // Extract text after ": " from definition line
  let n = line.length()
  if n < 3 {
    return ""
  }
  let close_bracket = @strutil.find_char(line, 2, ']', n)
  if close_bracket >= 2 &&
    close_bracket + 1 < n &&
    @strutil.char_at(line, close_bracket + 1) == ':' {
    // Skip ": " (colon and space)
    if close_bracket + 2 <= n {
      @strutil.trim(@strutil.substr(line, close_bracket + 2, n))
    } else {
      ""
    }
  } else {
    ""
  }
}

// ── GFM table helpers ─────────────────────────────────────────────────────────

///|
/// A line qualifies as a potential table row if it contains a pipe character.
fn is_table_row_line(line : String) -> Bool {
  line.contains("|")
}

///|
/// Split a GFM table row into trimmed cell strings.
/// Handles both `| a | b |` (outer pipes) and `a | b` formats.
fn split_table_row(line : String) -> Array[String] {
  let t = @strutil.trim(line)
  let n = t.length()
  // strip leading pipe
  let start = if n > 0 && @strutil.char_at(t, 0) == '|' { 1 } else { 0 }
  // Split only unescaped pipes. Decode \| at the table layer so code spans
  // and wikilink aliases receive the literal pipe before inline parsing.
  let cells : Array[String] = []
  let mut cell = StringBuilder()
  let mut i = start
  let mut trailing_separator = false
  while i < n {
    let c = @strutil.char_at(t, i)
    if c == '\\' {
      let run_start = i
      while i < n && @strutil.char_at(t, i) == '\\' {
        i = i + 1
      }
      // GFM treats any backslash run before a pipe as cell content. Remove
      // exactly one backslash; preserve the rest for subsequent inline parsing.
      let escaped_pipe = i < n && @strutil.char_at(t, i) == '|'
      let run_end = if escaped_pipe { i - 1 } else { i }
      for _ in run_start..<run_end {
        cell.write_char('\\')
      }
      if escaped_pipe {
        cell.write_char('|')
        i = i + 1
      }
      trailing_separator = false
    } else if c == '|' {
      cells.push(@strutil.trim(cell.to_string()))
      cell = StringBuilder()
      trailing_separator = true
      i = i + 1
    } else {
      cell.write_char(c)
      trailing_separator = false
      i = i + 1
    }
  }
  if !trailing_separator || cells.is_empty() {
    cells.push(@strutil.trim(cell.to_string()))
  }
  cells
}

///|
/// A separator cell contains only `-` and `:` characters with at least one `-`.
/// Examples: `---`, `:---`, `---:`, `:---:`.
fn is_separator_cell(cell : String) -> Bool {
  let t = @strutil.trim(cell)
  let n = t.length()
  if n == 0 {
    return false
  }
  let mut has_dash = false
  let mut i = 0
  while i < n {
    let c = @strutil.char_at(t, i)
    if c == '-' {
      has_dash = true
    } else if c != ':' {
      return false
    }
    i = i + 1
  }
  has_dash
}

///|
/// A separator row has at least one cell and every cell is a separator cell.
fn is_separator_row(line : String) -> Bool {
  if !line.contains("|") && !line.contains("-") {
    return false
  }
  let cells = split_table_row(line)
  if cells.length() == 0 {
    return false
  }
  let mut i = 0
  while i < cells.length() {
    if !is_separator_cell(cells[i]) {
      return false
    }
    i = i + 1
  }
  true
}

///|
/// Derive column alignment from a separator cell string.
fn parse_col_align(cell : String) -> ColAlign {
  let t = @strutil.trim(cell)
  let n = t.length()
  if n == 0 {
    return AlignDefault
  }
  let starts_colon = @strutil.char_at(t, 0) == ':'
  let ends_colon = @strutil.char_at(t, n - 1) == ':'
  if starts_colon && ends_colon {
    AlignCenter
  } else if starts_colon {
    AlignLeft
  } else if ends_colon {
    AlignRight
  } else {
    AlignDefault
  }
}

///|

///|
/// Check if a line starts with ": " (definition prefix)
fn is_definition_line(line : String) -> Bool {
  let n = line.length()
  n >= 2 && @strutil.char_at(line, 0) == ':' && @strutil.char_at(line, 1) == ' '
}

///|
/// Check if this position starts a definition list term
/// (a non-blank line followed by a definition line)
fn is_definition_term_start(ls : Array[String], i : Int32) -> Bool {
  i < ls.length() &&
  !is_blank(ls[i]) &&
  i + 1 < ls.length() &&
  is_definition_line(ls[i + 1])
}

///|

///|
/// Detect the start of a raw HTML block.
/// A block HTML line starts with `<` followed by a letter (opening tag),
/// `/` (closing tag), `!` (comment/DOCTYPE), or `?` (processing instruction).
/// This covers the common authoring cases: <div>, </div>, <!-- ... -->, <!DOCTYPE>.
///
/// Exception: angle-bracket autolinks like <https://...> are NOT HTML blocks —
/// they are inline elements that should be parsed within a paragraph.
fn is_html_block_start(line : String) -> Bool {
  let n = line.length()
  if n < 2 {
    return false
  }
  if line[0] != '<' {
    return false
  }
  // Exclude autolinks: <http://...>, <https://...>, <mailto:...>
  if has_autolink_scheme(line, 1, n) {
    return false
  }
  let c = line[1]
  // letter → opening tag; / → closing tag; ! → comment/DOCTYPE; ? → PI
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  c == '/' ||
  c == '!' ||
  c == '?'
}

///|
fn is_math_block_start(line : String) -> Bool {
  // A line that starts with $$ (possibly after whitespace) opens a math block.
  // The trimmed line must start with exactly $$ and have content after it (or
  // be exactly $$ for a closing delimiter).
  let t = @strutil.trim(line)
  t.length() >= 2 &&
  @strutil.char_at(t, 0) == '$' &&
  @strutil.char_at(t, 1) == '$'
}

///|
/// Check a marked run without recursively parsing its block tree. An unmarked
/// line may continue prose, but cannot supply content to a quoted code fence,
/// raw HTML block, display formula, table, or indented code block.
fn quote_ends_in_prose(lines : Array[String], start : Int32) -> Bool {
  let mut prose = false
  let mut i = start
  while i < lines.length() {
    let line = lines[i]
    i = i + 1
    if is_fence_start(line) {
      let marker = fence_char_of(line)
      let width = line.iter().take_while(c => c == marker).count()
      while i < lines.length() &&
            !is_fence_end_with_width(lines[i], marker, width) {
        i = i + 1
      }
      if i < lines.length() {
        i = i + 1
      }
      prose = false
    } else if is_html_block_start(line) {
      while i < lines.length() && !is_blank(lines[i]) {
        i = i + 1
      }
      prose = false
    } else if is_math_block_start(line) {
      while i < lines.length() && lines[i].trim() != "$$" {
        i = i + 1
      }
      if i < lines.length() {
        i = i + 1
      }
      prose = false
    } else if is_table_row_line(line) &&
      i < lines.length() &&
      is_separator_row(lines[i]) {
      i = i + 1
      while i < lines.length() && is_table_row_line(lines[i]) {
        i = i + 1
      }
      prose = false
    } else {
      prose = can_continue_quote(line) &&
        !is_definition_line(line) &&
        (prose || !line.has_prefix("    "))
    }
  }
  prose
}

///|
fn can_continue_quote(line : String) -> Bool {
  !is_blank(line) &&
  !is_block_starter(line) &&
  !is_footnote_def_line(line) &&
  reference_definition(line) is None &&
  setext_level(line) is None
}

///|
fn is_block_starter(line : String) -> Bool {
  is_heading_line(line) ||
  is_hrule(line) ||
  is_fence_start(line) ||
  is_unordered_item(line) ||
  is_ordered_item(line) ||
  is_blockquote_line(line) ||
  is_html_block_start(line) ||
  is_math_block_start(line)
}

// ── block parsing ─────────────────────────────────────────────────────────────

///|
/// Parse blocks and return both the block structure and collected footnote
/// definitions.
pub fn parse_blocks_with_footnotes(
  ls : Array[String],
) -> (Array[Block], Array[FootnoteDef]) {
  let (blocks, footnotes, _) = parse_document_blocks(ls)
  (blocks, footnotes)
}

///|
fn parse_document_blocks(
  ls : Array[String],
) -> (Array[Block], Array[FootnoteDef], Map[String, String]) {
  let references : Map[String, String] = Map([])
  // Only documents containing a possible forward definition need the scan.
  if ls.iter().any(line => line.contains("]:")) {
    ignore(
      parse_blocks_with_code_lines(ls, None, references~, structure_only=true),
    )
  }
  let (blocks, footnotes) = parse_blocks_with_code_lines(ls, None, references~)
  let labels : @hashset.HashSet[String] = @hashset.HashSet([])
  (
    blocks,
    footnotes.filter(fn(note) { labels.insert_and_check(note.label) }),
    references,
  )
}

///|
fn parse_blocks_with_code_lines(
  ls : Array[String],
  on_code : ((Int32, Int32, Int32) -> Unit)?,
  references~ : Map[String, String] = Map([]),
  on_literal~ : ((Int32, Int32) -> Unit)? = None,
  on_opaque~ : ((Int32, Int32) -> Unit)? = None,
  structure_only~ : Bool = false,
  list_context~ : Bool = false,
) -> (Array[Block], Array[FootnoteDef]) {
  fn inline_text(text : String) -> Array[Inline] {
    if structure_only {
      return []
    }
    parse_inlines_with_code_ranges(text, 0, text.length(), None, references~)
  }
  fn fence_indent(line : String) -> Int32 {
    let indent = if list_context { count_leading_spaces(line) } else { 0 }
    if indent <= 3 {
      indent
    } else {
      0
    }
  }
  fn fence_candidate(line : String) -> String {
    let indent = fence_indent(line)
    if indent == 0 {
      line
    } else {
      line[indent:].to_owned()
    }
  }
  let result : Array[Block] = []
  let footnotes : Array[FootnoteDef] = []
  let mut i = 0
  let n = ls.length()
  // A failed scan proves no math closer remains in this block context.
  let mut math_closers_exhausted = false
  while i < n {
    let line = ls[i]
    if is_blank(line) {
      // skip blank lines between blocks
      i = i + 1
    } else if line.has_prefix("    ") {
      let code : Array[String] = []
      let start = i
      while i < n && (ls[i].has_prefix("    ") || is_blank(ls[i])) {
        code.push(
          if ls[i].has_prefix("    ") {
            ls[i][4:].to_owned()
          } else {
            ""
          },
        )
        i = i + 1
      }
      if on_literal is Some(mark) {
        mark(start, i)
      }
      while code.last() is Some(last) && is_blank(last) {
        ignore(code.pop())
      }
      result.push(FencedCode(None, @strutil.join_lines(code)))
    } else if is_footnote_def_line(line) {
      // Collect footnote definition - exclude from flow
      let label = footnote_label_from_def(line)
      let text = footnote_text_from_def(line)
      footnotes.push({ label, text, })
      i = i + 1
    } else if reference_definition(line) is Some((label, url)) {
      if !references.contains(label) {
        references.set(label, url)
      }
      i = i + 1
    } else if is_heading_line(line) {
      let (level, text) = heading_level_and_text(line)
      result.push(Heading(level, inline_text(text)))
      i = i + 1
    } else if is_hrule(line) {
      result.push(HRule)
      i = i + 1
    } else if is_fence_start(fence_candidate(line)) {
      let fence_char = fence_char_of(fence_candidate(line))
      let indent = fence_indent(line)
      let width = line[indent:].iter().take_while(c => c == fence_char).count()
      let lang = fence_lang_tag(line, indent + width)
      let code_lines : Array[String] = []
      let start = i
      i = i + 1
      while i < n &&
            !is_fence_end_with_width(fence_candidate(ls[i]), fence_char, width) {
        let padding = count_leading_spaces(ls[i]).min(indent)
        code_lines.push(ls[i][padding:].to_owned())
        i = i + 1
      }
      if i < n {
        i = i + 1 // skip closing fence
      }
      if on_literal is Some(mark) {
        mark(start, i)
      }
      result.push(FencedCode(lang, @strutil.join_lines(code_lines)))
    } else if is_blockquote_line(line) {
      let bq_lines : Array[String] = []
      let bq_start = i
      while i < n && is_blockquote_line(ls[i]) {
        let marked_start = bq_lines.length()
        while i < n && is_blockquote_line(ls[i]) {
          bq_lines.push(strip_blockquote_marker(ls[i]))
          i = i + 1
        }
        if i >= n || !can_continue_quote(ls[i]) {
          break
        }
        if !quote_ends_in_prose(bq_lines, marked_start) {
          break
        }
        while i < n && can_continue_quote(ls[i]) {
          bq_lines.push(ls[i])
          i = i + 1
        }
      }
      let callout = parse_callout_header(
        bq_lines[0],
        references,
        structure_only,
      )
      // Keep a blank header line so code diagnostics retain source offsets.
      if callout is Some(_) {
        bq_lines[0] = ""
      }
      // blockquotes recurse: the stripped lines form their own block structure
      let (bq_blocks, nested_footnotes) = parse_blocks_with_code_lines(
        bq_lines,
        on_code.map(fn(report) {
          fn(start, end, prefix) {
            report(start + bq_start, end + bq_start, prefix + 2)
          }
        }),
        references~,
        structure_only~,
        list_context~,
        on_literal=on_literal.map(fn(mark) {
          fn(start, end) { mark(start + bq_start, end + bq_start) }
        }),
        on_opaque=on_opaque.map(fn(mark) {
          fn(start, end) { mark(start + bq_start, end + bq_start) }
        }),
      )
      for note in nested_footnotes {
        footnotes.push(note)
      }
      match callout {
        Some((kind, title, expanded)) =>
          result.push(Callout(kind, title, expanded, bq_blocks))
        None => result.push(BlockQuote(bq_blocks))
      }
    } else if is_unordered_item(line) || is_ordered_item(line) {
      let ordered = is_ordered_item(line)
      let is_item = if ordered { is_ordered_item } else { is_unordered_item }
      let start = if ordered {
        @strutil.parse_positive_int(line[:line.find(".").unwrap()].to_owned()).unwrap_or(
          0,
        )
      } else {
        1
      }
      let items : Array[ListItem] = []
      let mut loose = false
      while i < n && is_item(ls[i]) && !is_hrule(ls[i]) {
        let width = if ordered { ls[i].find(".").unwrap() + 2 } else { 2 }
        let text = @strutil.trim_end(ls[i][width:].to_owned())
        i = i + 1
        let nested_lines : Array[String] = []
        let nested_start = i
        // Keep the legacy two-space nesting convention for ordered lists,
        // while accepting continuation blocks aligned with the marker width.
        let mut indent = width
        let mut next = i
        while next < n && is_blank(ls[next]) {
          next = next + 1
        }
        if next < n && count_leading_spaces(ls[next]) == 2 {
          indent = 2
        }
        while next < n && count_leading_spaces(ls[next]) >= indent {
          if i < next {
            loose = true
          }
          while i < next {
            nested_lines.push("")
            i = i + 1
          }
          nested_lines.push(ls[i][indent:].to_owned())
          i = i + 1
          next = i
          while next < n && is_blank(ls[next]) {
            next = next + 1
          }
        }
        // Blank lines may separate successive items in the same list.
        if i < next && next < n && is_item(ls[next]) && !is_hrule(ls[next]) {
          loose = true
          i = next
        }
        let first_block = is_fence_start(text) ||
          reference_definition(text) is Some(_)
        let child_lines = if first_block {
          [text] + nested_lines
        } else {
          nested_lines
        }
        let first_row = if first_block {
          nested_start - 1
        } else {
          nested_start
        }
        let (children, nested_footnotes) = parse_blocks_with_code_lines(
          child_lines,
          on_code.map(fn(report) {
            fn(start, end, prefix) {
              report(start + first_row, end + first_row, prefix + indent)
            }
          }),
          references~,
          structure_only~,
          list_context=true,
          on_literal=on_literal.map(fn(mark) {
            fn(start, end) { mark(start + first_row, end + first_row) }
          }),
          on_opaque=on_opaque.map(fn(mark) {
            fn(start, end) { mark(start + first_row, end + first_row) }
          }),
        )
        for note in nested_footnotes {
          footnotes.push(note)
        }
        let inlines = if first_block {
          []
        } else {
          match split_block_id(text) {
            (text, Some(id)) => inline_text(text) + [BlockId(id)]
            (text, None) => inline_text(text)
          }
        }
        items.push({ inlines, children, })
      }
      if loose {
        for index, item in items {
          if !item.inlines.is_empty() {
            item.children.insert(0, Paragraph(item.inlines))
            items[index] = { inlines: [], children: item.children, }
          }
        }
      }
      if !ordered {
        result.push(UnorderedList(items))
      } else if start == 1 {
        result.push(OrderedList(items))
      } else {
        result.push(OrderedListFrom(start, items))
      }
    } else if is_definition_term_start(ls, i) {
      // Definition list: term followed by one or more : definition lines.
      // Both terms and definition values are parsed as inline content so
      // **bold**, `code`, [links](url), etc. work as expected.
      let items : Array[(Array[Inline], Array[Array[Inline]])] = []
      // Continuations must honor the same earlier block branches as the outer
      // parser. Keep the shared paragraph-boundary predicate unchanged.
      while i < n &&
            is_definition_term_start(ls, i) &&
            !is_footnote_def_line(ls[i]) &&
            reference_definition(ls[i]) is None &&
            !ls[i].has_prefix("    ") &&
            !is_heading_line(ls[i]) &&
            !is_hrule(ls[i]) &&
            !is_fence_start(fence_candidate(ls[i])) &&
            !is_blockquote_line(ls[i]) &&
            !is_unordered_item(ls[i]) &&
            !is_ordered_item(ls[i]) {
        let term_str = @strutil.trim_end(ls[i])
        let term_inlines = inline_text(term_str)
        i = i + 1
        // Collect all : definition lines for this term
        let defs : Array[Array[Inline]] = []
        while i < n && is_definition_line(ls[i]) {
          // Strip ": " prefix and any extra leading whitespace (e.g. ":   ")
          let def_text = @strutil.trim(
            @strutil.substr(ls[i], 2, ls[i].length()),
          )
          defs.push(inline_text(def_text))
          i = i + 1
        }
        items.push((term_inlines, defs))
      }
      result.push(DefinitionList(items))
    } else if is_table_row_line(line) &&
      i + 1 < n &&
      is_separator_row(ls[i + 1]) &&
      split_table_row(line).length() == split_table_row(ls[i + 1]).length() {
      // GFM tables require matching header and separator column counts.
      let header_cells = split_table_row(line)
      let sep_cells = split_table_row(ls[i + 1])
      let num_cols = header_cells.length()
      // build alignment array from the separator row
      let aligns : Array[ColAlign] = []
      let mut k = 0
      while k < num_cols {
        let al = if k < sep_cells.length() {
          parse_col_align(sep_cells[k])
        } else {
          AlignDefault
        }
        aligns.push(al)
        k = k + 1
      }
      // parse header cells as inline content
      let header_inlines : Array[Array[Inline]] = []
      k = 0
      while k < num_cols {
        let ct = header_cells[k]
        header_inlines.push(inline_text(ct))
        k = k + 1
      }
      i = i + 2 // consume header + separator
      // parse data rows until a non-table line or blank line
      let rows : Array[Array[Array[Inline]]] = []
      while i < n && is_table_row_line(ls[i]) && !is_blank(ls[i]) {
        let row_cells = split_table_row(ls[i])
        let row_inlines : Array[Array[Inline]] = []
        k = 0
        while k < num_cols {
          let ct = if k < row_cells.length() { row_cells[k] } else { "" }
          row_inlines.push(inline_text(ct))
          k = k + 1
        }
        rows.push(row_inlines)
        i = i + 1
      }
      result.push(Table(aligns, header_inlines, rows))
    } else if is_math_block_start(line) {
      let math_start = i
      // Display math block: $$...$$
      let t = @strutil.trim(line)
      let math_lines : Array[String] = []
      // If the opening line has content after $$, include it
      if t.length() > 2 {
        math_lines.push(@strutil.trim(@strutil.substr(t, 2, t.length())))
      }
      i = i + 1
      let mut found_close = false
      while !math_closers_exhausted && i < n {
        let cur = @strutil.trim(ls[i])
        if cur == "$$" {
          found_close = true
          i = i + 1
          break
        }
        math_lines.push(ls[i])
        i = i + 1
      }
      if found_close {
        if on_opaque is Some(mark) {
          mark(math_start, i)
        }
        result.push(MathBlock(@strutil.join_lines(math_lines)))
      } else {
        // Resume after the literal opener; failed lookahead must not eat prose.
        math_closers_exhausted = true
        i = math_start + 1
        let text = @strutil.trim_end(line)
        result.push(Paragraph(inline_text(text)))
      }
    } else if is_html_block_start(line) {
      // Raw HTML block — accumulate until first blank line and emit verbatim.
      // The author controls content in an SSG context, so passthrough is safe.
      let html_lines : Array[String] = []
      let html_start = i
      while i < n && !is_blank(ls[i]) {
        html_lines.push(ls[i])
        i = i + 1
      }
      if on_opaque is Some(mark) {
        mark(html_start, i)
      }
      result.push(HtmlBlock(@strutil.join_lines(html_lines)))
    } else {
      // paragraph: accumulate non-blank, non-block-starter lines
      let para_lines : Array[String] = []
      let para_start = i
      // A definition marker alone is prose; only a term/definition pair starts
      // a block. Stop before its term so the outer parser can consume the pair.
      let mut heading = None
      while i < n && !is_blank(ls[i]) {
        if !para_lines.is_empty() && setext_level(ls[i]) is Some(level) {
          heading = Some(level)
          i = i + 1
          break
        }
        if is_block_starter(ls[i]) ||
          is_fence_start(fence_candidate(ls[i])) ||
          is_definition_term_start(ls, i) ||
          reference_definition(ls[i]) is Some(_) {
          break
        }
        para_lines.push(ls[i])
        i = i + 1
      }
      // Discard paragraph-final whitespace, including the CR retained when
      // lines_of consumes a CRLF boundary. Internal code-span text stays intact.
      let (para_text, block_id) = split_block_id(
        @strutil.join_lines(para_lines).trim_end(chars=" \t\r").to_owned(),
      )
      // Code ranges arrive in source order. Count newlines only in the newly
      // visited slices rather than rescanning each range's paragraph prefix.
      let code_ranges = on_code.map(fn(report) {
        let mut scanned = 0
        let mut row = para_start
        fn(start, end) {
          row = row +
            @strutil.substr(para_text, scanned, start).split("\n").count() -
            1
          let first = row
          row = row +
            @strutil.substr(para_text, start, end).split("\n").count() -
            1
          scanned = end
          report(first, row, 0)
        }
      })
      let inlines = if structure_only {
        []
      } else {
        parse_inlines_with_code_ranges(
          para_text,
          0,
          para_text.length(),
          code_ranges,
          references~,
        )
      }
      if block_id is Some(id) {
        inlines.push(BlockId(id))
      }
      match heading {
        Some(level) => result.push(Heading(level, inlines))
        None => result.push(Paragraph(inlines))
      }
    }
  }
  (result, footnotes)
}

// ── rendering ─────────────────────────────────────────────────────────────────

///|
fn merge_shortcode_errors(
  target : Array[ShortcodeIssue],
  from : Array[ShortcodeIssue],
) -> Unit {
  let mut i = 0
  while i < from.length() {
    target.push(from[i])
    i = i + 1
  }
}

///|
/// Visit every heading in the order rendering assigns its ID, including headings
/// nested in quotes, callouts and list items, so a replay of
/// `next_heading_anchor` reproduces the rendered anchors.
fn each_heading(
  blocks : Array[Block],
  visit : (Int32, Array[Inline]) -> Unit,
) -> Unit {
  for block in blocks {
    match block {
      Heading(level, inlines) => visit(level, inlines)
      BlockQuote(inner) | Callout(_, _, _, inner) => each_heading(inner, visit)
      UnorderedList(items) | OrderedList(items) | OrderedListFrom(_, items) =>
        for item in items {
          each_heading(item.children, visit)
        }
      _ => ()
    }
  }
}

///|
fn collect_toc_entries_into(
  blocks : Array[Block],
  max_depth : Int32,
  counts : Map[String, Int32],
  entries : Array[TocEntry],
) -> Unit {
  // Count headings excluded by depth too, so later duplicate headings keep
  // their actual rendered anchors.
  each_heading(blocks, fn(level, inlines) {
    let text = plain_text_inlines(inlines)
    let anchor = next_heading_anchor(text, counts)
    if level >= 2 && level <= max_depth {
      entries.push({ level, anchor, text, })
    }
  })
}

///|
/// One piece of a heading's GitHub fragment: fragment text this projection
/// reproduces exactly, or a part GitHub may read differently.
priv enum FragmentPiece {
  Known(String)
  Unknown
}

///|
/// GitHub's fragment for ASCII text, as github-slugger derives it: lowercase,
/// keep letters, digits, `-` and `_`, drop other punctuation, and turn each space
/// into `-` without collapsing runs, so `Feedback / Alert` is `feedback--alert`
/// and `Vue.js` is `vuejs`. It maps each character on its own, so a heading's
/// fragment is the concatenation of its pieces' fragments. A non-ASCII character
/// is Unknown: GitHub keeps letters such as `é`, drops symbols such as `—`, and
/// lowercases a few, such as the Kelvin sign, to ASCII. In text, a character
/// reference such as `&amp;` is Unknown too, since it may decode to anything; a
/// bare `&` is ordinary punctuation.
fn github_text_pieces(
  text : String,
  pieces : Array[FragmentPiece],
  references~ : Bool,
) -> Unit {
  let buf = StringBuilder()
  let flush = fn() {
    if buf.to_string() != "" {
      pieces.push(Known(buf.to_string()))
      buf.reset()
    }
  }
  let chars = text.iter().collect()
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c.to_int() >= 128 {
      flush()
      pieces.push(Unknown)
    } else if references &&
      c == '&' &&
      character_reference_end(chars, i) is Some(end) {
      flush()
      pieces.push(Unknown)
      i = end
    } else if c >= 'A' && c <= 'Z' {
      buf.write_char(@strutil.ascii_lower_char(c))
    } else if (c >= 'a' && c <= 'z') ||
      (c >= '0' && c <= '9') ||
      c == '-' ||
      c == '_' {
      buf.write_char(c)
    } else if c == ' ' {
      buf.write_char('-')
    }
    i = i + 1
  }
  flush()
}

///|
/// The index of the `;` closing a character reference that starts at `start`:
/// `&name;`, `&#123;` or `&#x1F;`.
fn character_reference_end(chars : Array[Char], start : Int32) -> Int32? {
  let mut i = start + 1
  let numeric = i < chars.length() && chars[i] == '#'
  if numeric {
    i = i + 1
    if i < chars.length() && (chars[i] == 'x' || chars[i] == 'X') {
      i = i + 1
    }
  }
  let first = i
  while i < chars.length() &&
        (chars[i].is_ascii_alphabetic() || (chars[i] >= '0' && chars[i] <= '9')) {
    i = i + 1
  }
  if i > first && i < chars.length() && chars[i] == ';' {
    Some(i)
  } else {
    None
  }
}

///|
/// The pieces of a heading's GitHub fragment. Text, code, emphasis and link
/// text read the same on GitHub; images, embeds, wikilinks, HTML, math,
/// footnote references, shortcodes and line breaks do not, so each is Unknown.
fn github_heading_pieces(
  inlines : Array[Inline],
  pieces : Array[FragmentPiece],
) -> Unit {
  for inline in inlines {
    match inline {
      Text(text) => github_text_pieces(text, pieces, references=true)
      InlineCode(code) => github_text_pieces(code, pieces, references=false)
      Bold(inner)
      | Italic(inner)
      | BoldItalic(inner)
      | Strikethrough(inner)
      | Highlight(inner)
      | Link(inner, _) => github_heading_pieces(inner, pieces)
      _ => pieces.push(Unknown)
    }
  }
}

///|
/// Whether GitHub could give a heading with these pieces this fragment, taking
/// each Unknown piece as any text.
fn github_fragment_could_be(
  pieces : Array[FragmentPiece],
  fragment : String,
) -> Bool {
  let literals : Array[String] = [""]
  for piece in pieces {
    match piece {
      Known(text) =>
        literals[literals.length() - 1] = literals[literals.length() - 1] + text
      Unknown => literals.push("")
    }
  }
  if literals.length() == 1 {
    return literals[0] == fragment
  }
  let first = literals[0]
  let last = literals[literals.length() - 1]
  if first.length() + last.length() > fragment.length() ||
    !fragment.has_prefix(first) ||
    !fragment.has_suffix(last) {
    return false
  }
  let mut pos = first.length()
  let end = fragment.length() - last.length()
  for i = 1; i < literals.length() - 1; i = i + 1 {
    match fragment[pos:end].find(literals[i]) {
      Some(at) => pos = pos + at + literals[i].length()
      None => return false
    }
  }
  true
}

///|
/// GitHub-style alias IDs for this document's headings, by canonical anchor.
/// A heading gets one only when its GitHub fragment is known exactly, differs
/// from its anchor, could be no other heading's GitHub fragment, and is not
/// already an ID or name on the page: a heading anchor, a footnote ID, `top`,
/// anything `reserved` (such as the page template's IDs), or a value quoted or
/// assigned anywhere in the source, which covers authored HTML. Canonical
/// anchors never change.
fn heading_aliases(
  blocks : Array[Block],
  footnotes : Array[FootnoteDef],
  source : String,
  reserved : Map[String, Bool],
) -> Map[String, String] {
  let counts : Map[String, Int32] = Map([])
  let taken : Map[String, Bool] = Map([("top", true)])
  // Exactly known fragments are counted; the rest are matched as patterns.
  let exact : Map[String, Int32] = Map([])
  let uncertain : Array[Array[FragmentPiece]] = []
  let candidates : Array[(String, String)] = []
  each_heading(blocks, fn(_, inlines) {
    let anchor = next_heading_anchor(plain_text_inlines(inlines), counts)
    taken.set(anchor, true)
    let pieces : Array[FragmentPiece] = []
    github_heading_pieces(inlines, pieces)
    if pieces.iter().any(piece => piece is Unknown) {
      uncertain.push(pieces)
    } else {
      let fragment = pieces
        .iter()
        .map(piece => {
          match piece {
            Known(text) => text
            Unknown => ""
          }
        })
        .collect()
        .join("")
      exact.set(fragment, exact.get(fragment).unwrap_or(0) + 1)
      candidates.push((anchor, fragment))
    }
  })
  for footnote in footnotes {
    taken.set("fn-" + footnote.label, true)
    taken.set("fnref-" + footnote.label, true)
  }
  let lowered = source.to_lower()
  let aliases : Map[String, String] = Map([])
  for candidate in candidates {
    let (anchor, fragment) = candidate
    if fragment == "" ||
      fragment == anchor ||
      exact.get(fragment) != Some(1) ||
      uncertain.iter().any(pieces => github_fragment_could_be(pieces, fragment)) ||
      taken.contains(fragment) ||
      reserved.contains(fragment) ||
      lowered.contains("\"" + fragment + "\"") ||
      lowered.contains("'" + fragment + "'") ||
      lowered.contains("=" + fragment) {
      continue
    }
    aliases.set(anchor, fragment)
  }
  aliases
}

///|
/// Heading anchor counters for one rendering, with the aliases chosen for the
/// whole document before rendering starts.
priv struct HeadingIds {
  counts : Map[String, Int32]
  aliases : Map[String, String]
  // False inside an embedded note: its headings, blocks and footnotes must not
  // add ids to the embedding page, where they would duplicate or fake targets.
  ids : Bool
}

///|
fn collect_toc_entries(
  blocks : Array[Block],
  max_depth : Int32,
) -> Array[TocEntry] {
  let counts : Map[String, Int32] = Map([])
  let entries : Array[TocEntry] = []
  collect_toc_entries_into(blocks, max_depth, counts, entries)
  entries
}

///|
fn render_inlines_with_issues(
  inlines : Array[Inline],
  wl : Map[String, String],
  fn_map : Map[String, Int32],
) -> RenderResult {
  let buf = StringBuilder()
  let issues : Array[ShortcodeIssue] = []
  let mut i = 0
  while i < inlines.length() {
    let rendered = render_inline_with_issues(inlines[i], wl, fn_map)
    buf.write_string(rendered.html)
    merge_shortcode_errors(issues, rendered.shortcode_errors)
    i = i + 1
  }
  { html: buf.to_string(), shortcode_errors: issues, toc: [], footnotes: [], }
}

///|
fn shortcode_is_block(call : @shortcode.ShortcodeCall) -> Bool {
  call.name == "image" ||
  call.name == "figure" ||
  call.name == "callout" ||
  call.name == "video"
}

///|
fn render_blocks_with_issues(
  blocks : Array[Block],
  wl : Map[String, String],
  heading_counts : HeadingIds,
  fn_map : Map[String, Int32],
  on_leading_h1 : ((Int32) -> Unit)?,
  on_block : ((Block, String) -> Unit)?,
) -> RenderResult {
  let buf = StringBuilder()
  let issues : Array[ShortcodeIssue] = []
  let mut i = 0
  while i < blocks.length() {
    let rendered = render_block_with_issues(
      blocks[i],
      wl,
      heading_counts,
      fn_map,
    )
    // `^id` alone after a block names that block; it renders nothing itself.
    let next_id = if standalone_block_id(blocks[i]) is None {
      blocks.get(i + 1).bind(standalone_block_id)
    } else {
      None
    }
    let html = match next_id.bind(id => claim_block_id(id, heading_counts)) {
      Some(id) => attach_block_id(blocks[i], rendered.html, id)
      None => rendered.html
    }
    if on_block is Some(record) {
      record(blocks[i], html)
    }
    buf.write_string(html)
    merge_shortcode_errors(issues, rendered.shortcode_errors)
    if i == 0 && blocks[i] is Heading(1, _) && on_leading_h1 is Some(record) {
      record(html.length())
    }
    if next_id is Some(_) {
      if on_block is Some(record) {
        record(blocks[i + 1], "")
      }
      i = i + 1
    }
    i = i + 1
  }
  { html: buf.to_string(), shortcode_errors: issues, toc: [], footnotes: [], }
}

///|
fn render_fenced_code(lang : String?, code : String) -> String {
  match lang {
    Some(l) =>
      if @highlight.language_supported(l) {
        let tokens = @highlight.highlight(l, code)
        let highlighted = @highlight.render_highlighted(tokens)
        "<pre class=\"highlight language-" +
        @strutil.escape_html_attr(l) +
        "\"><code>" +
        highlighted +
        "</code></pre>\n"
      } else {
        "<pre><code class=\"language-" +
        @strutil.escape_html_attr(l) +
        "\">" +
        @strutil.escape_html_body(code) +
        "</code></pre>\n"
      }
    None => "<pre><code>" + @strutil.escape_html_body(code) + "</code></pre>\n"
  }
}

///|
/// Build the footnotes section HTML for the end of the page.
fn render_footnotes_section(
  footnotes : Array[FootnoteDef],
  references : Map[String, String],
  wl : Map[String, String],
  fn_map : Map[String, Int32],
) -> RenderResult {
  let buf = StringBuilder()
  let issues : Array[ShortcodeIssue] = []
  buf.write_string("\n<section class=\"footnotes\">\n<ol>\n")
  let mut i = 0
  while i < footnotes.length() {
    let footnote = footnotes[i]
    let embedded = fn_map.contains(embedded_footnotes)
    if embedded {
      buf.write_string("<li>")
    } else {
      buf.write_string("<li id=\"fn-")
      buf.write_string(@strutil.escape_html_attr(footnote.label))
      buf.write_string("\">")
    }
    // Render inline markdown in footnote text (e.g. **bold**, `code`)
    let inlines = parse_inlines_with_code_ranges(
      footnote.text,
      0,
      footnote.text.length(),
      None,
      references~,
    )
    let rendered_text = render_inlines_with_issues(inlines, wl, fn_map)
    merge_shortcode_errors(issues, rendered_text.shortcode_errors)
    buf.write_string(rendered_text.html)
    if !embedded {
      buf.write_string(" <a href=\"#fnref-")
      buf.write_string(@strutil.escape_html_attr(footnote.label))
      buf.write_string("\" class=\"footnote-backref\">↩</a>")
    }
    buf.write_string("</li>\n")
    i = i + 1
  }
  buf.write_string("</ol>\n</section>\n")
  { html: buf.to_string(), shortcode_errors: issues, toc: [], footnotes: [], }
}

///|
/// Render a single inline element to an HTML string.
///
/// Wikilinks are resolved against `wl` (target slug → url). A wikilink whose
/// target is absent from `wl` renders as a broken-link anchor. Ordinary
/// builds report a warning. Strict wikilink validation rejects the target.
pub fn render_inline(inline : Inline, wl : Map[String, String]) -> String {
  let fn_map : Map[String, Int32] = Map([])
  render_inline_with_issues(inline, wl, fn_map).html
}

///|
/// Normalize literal URI quotes before HTML attribute escaping. Preserve existing
/// percent escapes, URI delimiters and the renderer's Unicode URL spelling.
fn escape_destination_attr(url : String) -> String {
  // Browsers strip ASCII controls at the edges and ignore tabs/newlines when
  // reading schemes. Never emit an active destination for these schemes.
  if url.iter().any(c => c.is_ascii_control()) {
    return ""
  }
  if url.find(":") is Some(end) {
    match url[:end].trim_start().to_lower() {
      "javascript" | "vbscript" | "data" => return ""
      _ => ()
    }
  }
  @strutil.escape_html_attr(url.replace_all(old="\"", new="%22"))
}

///|
fn render_inline_with_issues(
  inline : Inline,
  wl : Map[String, String],
  fn_map : Map[String, Int32],
) -> RenderResult {
  match inline {
    Text(t) =>
      {
        html: @strutil.escape_html_body(t),
        shortcode_errors: [],
        toc: [],
        footnotes: [],
      }
    Bold(inner) => {
      let rendered = render_inlines_with_issues(inner, wl, fn_map)
      {
        html: "<strong>" + rendered.html + "</strong>",
        shortcode_errors: rendered.shortcode_errors,
        toc: [],
        footnotes: [],
      }
    }
    Italic(inner) => {
      let rendered = render_inlines_with_issues(inner, wl, fn_map)
      {
        html: "<em>" + rendered.html + "</em>",
        shortcode_errors: rendered.shortcode_errors,
        toc: [],
        footnotes: [],
      }
    }
    BoldItalic(inner) => {
      let rendered = render_inlines_with_issues(inner, wl, fn_map)
      {
        html: "<strong><em>" + rendered.html + "</em></strong>",
        shortcode_errors: rendered.shortcode_errors,
        toc: [],
        footnotes: [],
      }
    }
    Strikethrough(inner) => {
      let rendered = render_inlines_with_issues(inner, wl, fn_map)
      {
        html: "<del>" + rendered.html + "</del>",
        shortcode_errors: rendered.shortcode_errors,
        toc: [],
        footnotes: [],
      }
    }
    Highlight(inner) => {
      let rendered = render_inlines_with_issues(inner, wl, fn_map)
      {
        html: "<mark>" + rendered.html + "</mark>",
        shortcode_errors: rendered.shortcode_errors,
        toc: [],
        footnotes: [],
      }
    }
    InlineCode(code) =>
      {
        html: "<code>" + @strutil.escape_html_body(code) + "</code>",
        shortcode_errors: [],
        toc: [],
        footnotes: [],
      }
    Link(inlines, url) => {
      let rendered = render_inlines_with_issues(inlines, wl, fn_map)
      let href = match wl.get(markdown_link_key(url)) {
        Some(page_url) => page_url
        None => url
      }
      {
        html: "<a href=\"" +
        escape_destination_attr(href) +
        "\">" +
        rendered.html +
        "</a>",
        shortcode_errors: rendered.shortcode_errors,
        toc: [],
        footnotes: [],
      }
    }
    Image(alt, url) =>
      {
        html: "<img src=\"" +
        escape_destination_attr(url) +
        "\" alt=\"" +
        @strutil.escape_html_attr(alt) +
        "\" />",
        shortcode_errors: [],
        toc: [],
        footnotes: [],
      }
    ImageEmbed(raw) => {
      let target = image_embed_target(raw)
      match wl.get(image_embed_key(target)) {
        Some(url) => {
          let (alt, size) = image_embed_options(raw)
          let dimensions = match size {
            Some((width, Some(height))) =>
              " width=\"" +
              width.to_string() +
              "\" height=\"" +
              height.to_string() +
              "\""
            Some((width, None)) => " width=\"" + width.to_string() + "\""
            None => ""
          }
          let html = "<img src=\"" +
            escape_destination_attr(url) +
            "\" alt=\"" +
            @strutil.escape_html_attr(alt.unwrap_or(target)) +
            "\"" +
            dimensions +
            " />"
          { html, shortcode_errors: [], toc: [], footnotes: [], }
        }
        None =>
          render_inline_with_issues(Text(image_embed_key(raw)), wl, fn_map)
      }
    }
    WikiRef(target, display) => {
      let text = match display {
        Some(d) => d
        None => target
      }
      match wl.get(target) {
        Some(url) =>
          {
            html: "<a href=\"" +
            escape_destination_attr(url) +
            "\">" +
            @strutil.escape_html_body(text) +
            "</a>",
            shortcode_errors: [],
            toc: [],
            footnotes: [],
          }
        None =>
          {
            html: "<a class=\"wl-broken\" href=\"#\">" +
            @strutil.escape_html_body(text) +
            "</a>",
            shortcode_errors: [],
            toc: [],
            footnotes: [],
          }
      }
    }
    FootnoteRef(label) =>
      match fn_map.get(label) {
        Some(ordinal) if fn_map.contains(embedded_footnotes) =>
          {
            html: "<sup>[" + ordinal.to_string() + "]</sup>",
            shortcode_errors: [],
            toc: [],
            footnotes: [],
          }
        Some(ordinal) =>
          {
            html: "<sup><a href=\"#fn-" +
            @strutil.escape_html_attr(label) +
            "\" id=\"fnref-" +
            @strutil.escape_html_attr(label) +
            "\">[" +
            ordinal.to_string() +
            "]</a></sup>",
            shortcode_errors: [],
            toc: [],
            footnotes: [],
          }
        None =>
          {
            // Unresolved footnote reference - render as plain text
            html: "[^" + @strutil.escape_html_body(label) + "]",
            shortcode_errors: [],
            toc: [],
            footnotes: [],
          }
      }
    BlockId(_) => { html: "", shortcode_errors: [], toc: [], footnotes: [], }
    Shortcode(call) =>
      match @shortcode.render(call) {
        Ok(html) => { html, shortcode_errors: [], toc: [], footnotes: [], }
        Err(err) =>
          {
            html: "",
            shortcode_errors: [{ call: Some(call), error: err, }],
            toc: [],
            footnotes: [],
          }
      }
    HardBreak =>
      { html: "<br />\n", shortcode_errors: [], toc: [], footnotes: [], }
    InlineHtml(raw) =>
      { html: raw, shortcode_errors: [], toc: [], footnotes: [], }
    Math(src) =>
      {
        html: "<span class=\"math-inline\">\\(" +
        @strutil.escape_html_body(src) +
        "\\)</span>",
        shortcode_errors: [],
        toc: [],
        footnotes: [],
      }
  }
}

///|
/// Render a single block element to an HTML string.
pub fn render_block(block : Block, wl : Map[String, String]) -> String {
  let counts : HeadingIds = { counts: Map([]), aliases: Map([]), ids: true, }
  let fn_map : Map[String, Int32] = Map([])
  render_block_with_issues(block, wl, counts, fn_map).html
}

///|
fn render_block_with_issues(
  block : Block,
  wl : Map[String, String],
  heading_counts : HeadingIds,
  fn_map : Map[String, Int32],
) -> RenderResult {
  match block {
    Heading(level, inlines) => {
      let rendered = render_inlines_with_issues(inlines, wl, fn_map)
      let tag = "h" + level.to_string()
      let anchor = next_heading_anchor(
        plain_text_inlines(inlines),
        heading_counts.counts,
      )
      // An empty element carries the alias, so `#vuejs` reaches this heading
      // while its own ID, TOC entry and permalink stay canonical.
      let alias_html = match heading_counts.aliases.get(anchor) {
        Some(id) if heading_counts.ids =>
          "<span id=\"" + @strutil.escape_html_body(id) + "\"></span>"
        _ => ""
      }
      let id_attr = if heading_counts.ids {
        " id=\"" + @strutil.escape_html_body(anchor) + "\""
      } else {
        ""
      }
      {
        html: "<" +
        tag +
        id_attr +
        ">" +
        alias_html +
        rendered.html +
        "</" +
        tag +
        ">\n",
        shortcode_errors: rendered.shortcode_errors,
        toc: [],
        footnotes: [],
      }
    }
    Paragraph(inlines) => {
      // `![[note]] ^id` names the embed itself.
      if inlines is [ImageEmbed(raw), BlockId(id)] &&
        is_note_embed(raw) &&
        wl.get(note_embed_key(raw)) is Some(html) {
        let attr = claim_block_id(id, heading_counts)
          .map(block_id_attr)
          .unwrap_or("")
        let html = if html.has_prefix("<div") {
          "<div" + attr + html[4:].to_owned()
        } else {
          html
        }
        return { html, shortcode_errors: [], toc: [], footnotes: [], }
      }
      if inlines.length() == 1 {
        match inlines[0] {
          ImageEmbed(raw) if is_note_embed(raw) =>
            if wl.get(note_embed_key(raw)) is Some(html) {
              return { html, shortcode_errors: [], toc: [], footnotes: [], }
            }
          Shortcode(call) =>
            if shortcode_is_block(call) {
              let rendered_inline = render_inline_with_issues(
                inlines[0],
                wl,
                fn_map,
              )
              return {
                html: rendered_inline.html + "\n",
                shortcode_errors: rendered_inline.shortcode_errors,
                toc: [],
                footnotes: [],
              }
            }
          _ => ()
        }
      }
      let rendered = render_inlines_with_issues(inlines, wl, fn_map)
      let id = match inlines.last() {
        Some(BlockId(id)) =>
          claim_block_id(id, heading_counts).map(block_id_attr).unwrap_or("")
        _ => ""
      }
      {
        html: "<p" + id + ">" + rendered.html + "</p>\n",
        shortcode_errors: rendered.shortcode_errors,
        toc: [],
        footnotes: [],
      }
    }
    FencedCode(lang, code) =>
      {
        html: render_fenced_code(lang, code),
        shortcode_errors: [],
        toc: [],
        footnotes: [],
      }
    Callout(kind, title, expanded, inner_blocks) => {
      let heading = render_inlines_with_issues(title, wl, fn_map)
      let body = render_blocks_with_issues(
        inner_blocks,
        wl,
        heading_counts,
        fn_map,
        None,
        None,
      )
      let issues = heading.shortcode_errors
      merge_shortcode_errors(issues, body.shortcode_errors)
      let classes = " class=\"callout callout-" +
        @strutil.escape_html_attr(kind) +
        "\""
      let (opening, closing, title_tag) = match expanded {
        Some(open) =>
          (
            "<details" + classes + (if open { " open" } else { "" }) + ">\n",
            "</details>\n",
            "summary",
          )
        None => ("<div" + classes + ">\n", "</div>\n", "p")
      }
      {
        html: opening +
        "<" +
        title_tag +
        " class=\"callout-title\">" +
        heading.html +
        "</" +
        title_tag +
        ">\n" +
        body.html +
        closing,
        shortcode_errors: issues,
        toc: [],
        footnotes: [],
      }
    }
    BlockQuote(inner_blocks) => {
      let rendered = render_blocks_with_issues(
        inner_blocks,
        wl,
        heading_counts,
        fn_map,
        None,
        None,
      )
      {
        html: "<blockquote>\n" + rendered.html + "</blockquote>\n",
        shortcode_errors: rendered.shortcode_errors,
        toc: [],
        footnotes: [],
      }
    }
    UnorderedList(items) | OrderedList(items) | OrderedListFrom(_, items) => {
      let buf = StringBuilder()
      let issues : Array[ShortcodeIssue] = []
      let unordered = block is UnorderedList(_)
      let tag = if unordered { "ul" } else { "ol" }
      let start_attr = match block {
        OrderedListFrom(start, _) if start != 1 =>
          " start=\"" + start.to_string() + "\""
        _ => ""
      }
      buf.write_string("<" + tag + start_attr + ">\n")
      for item in items {
        let id = match item.inlines.last() {
          Some(BlockId(id)) =>
            claim_block_id(id, heading_counts).map(block_id_attr).unwrap_or("")
          _ => ""
        }
        buf.write_string("<li" + id + ">")
        let first_paragraph = item.inlines.is_empty() &&
          item.children.get(0) is Some(Paragraph(_))
        let mut text = item.inlines
        if first_paragraph && item.children[0] is Paragraph(inlines) {
          buf.write_string("<p>")
          text = inlines
        }
        if unordered &&
          text.get(0) is Some(Text(first)) &&
          (
            first.has_prefix("[ ] ") ||
            first.has_prefix("[x] ") ||
            first.has_prefix("[X] ")
          ) {
          let checked = if first[1] == ' ' { "" } else { " checked" }
          buf.write_string("<input type=\"checkbox\"" + checked + " disabled> ")
          text = [Text(first[4:].to_owned())] + text[1:].to_owned()
        }
        let embed = match text {
          [ImageEmbed(raw)] | [ImageEmbed(raw), BlockId(_)] if is_note_embed(
              raw,
            ) => wl.get(note_embed_key(raw))
          _ => None
        }
        if embed is Some(html) {
          buf.write_string("\n" + html)
        } else {
          let rendered = render_inlines_with_issues(text, wl, fn_map)
          buf.write_string(rendered.html)
          merge_shortcode_errors(issues, rendered.shortcode_errors)
        }
        if first_paragraph {
          buf.write_string("</p>\n")
        }
        let children = if first_paragraph {
          item.children[1:].to_owned()
        } else {
          item.children
        }
        let nested = render_blocks_with_issues(
          children,
          wl,
          heading_counts,
          fn_map,
          None,
          None,
        )
        buf.write_string(nested.html)
        merge_shortcode_errors(issues, nested.shortcode_errors)
        buf.write_string("</li>\n")
      }
      buf.write_string("</" + tag + ">\n")
      {
        html: buf.to_string(),
        shortcode_errors: issues,
        toc: [],
        footnotes: [],
      }
    }
    HRule => { html: "<hr />\n", shortcode_errors: [], toc: [], footnotes: [], }
    Table(aligns, headers, rows) => {
      let buf = StringBuilder()
      let issues : Array[ShortcodeIssue] = []
      buf.write_string("<table>\n<thead>\n<tr>\n")
      let mut c = 0
      while c < headers.length() {
        let align_attr = if c < aligns.length() {
          match aligns[c] {
            AlignLeft => " style=\"text-align:left\""
            AlignCenter => " style=\"text-align:center\""
            AlignRight => " style=\"text-align:right\""
            AlignDefault => ""
          }
        } else {
          ""
        }
        buf.write_string("<th" + align_attr + ">")
        let rendered = render_inlines_with_issues(headers[c], wl, fn_map)
        buf.write_string(rendered.html)
        merge_shortcode_errors(issues, rendered.shortcode_errors)
        buf.write_string("</th>\n")
        c = c + 1
      }
      buf.write_string("</tr>\n</thead>\n<tbody>\n")
      let mut r = 0
      while r < rows.length() {
        buf.write_string("<tr>\n")
        c = 0
        while c < rows[r].length() {
          let align_attr = if c < aligns.length() {
            match aligns[c] {
              AlignLeft => " style=\"text-align:left\""
              AlignCenter => " style=\"text-align:center\""
              AlignRight => " style=\"text-align:right\""
              AlignDefault => ""
            }
          } else {
            ""
          }
          buf.write_string("<td" + align_attr + ">")
          let rendered = render_inlines_with_issues(rows[r][c], wl, fn_map)
          buf.write_string(rendered.html)
          merge_shortcode_errors(issues, rendered.shortcode_errors)
          buf.write_string("</td>\n")
          c = c + 1
        }
        buf.write_string("</tr>\n")
        r = r + 1
      }
      buf.write_string("</tbody>\n</table>\n")
      {
        html: buf.to_string(),
        shortcode_errors: issues,
        toc: [],
        footnotes: [],
      }
    }
    DefinitionList(items) => {
      let buf = StringBuilder()
      let issues : Array[ShortcodeIssue] = []
      buf.write_string("<dl>\n")
      let mut j = 0
      while j < items.length() {
        let (term_inlines, def_groups) = items[j]
        let rendered_term = render_inlines_with_issues(term_inlines, wl, fn_map)
        merge_shortcode_errors(issues, rendered_term.shortcode_errors)
        buf.write_string("<dt>" + rendered_term.html + "</dt>\n")
        let mut k = 0
        while k < def_groups.length() {
          let rendered_def = render_inlines_with_issues(
            def_groups[k],
            wl,
            fn_map,
          )
          merge_shortcode_errors(issues, rendered_def.shortcode_errors)
          buf.write_string("<dd>" + rendered_def.html + "</dd>\n")
          k = k + 1
        }
        j = j + 1
      }
      buf.write_string("</dl>\n")
      {
        html: buf.to_string(),
        shortcode_errors: issues,
        toc: [],
        footnotes: [],
      }
    }
    HtmlBlock(raw) =>
      // Emit raw HTML verbatim — no escaping.  The author controls content in
      // an SSG, so passthrough is the expected and correct behavior.
      { html: raw + "\n", shortcode_errors: [], toc: [], footnotes: [], }
    MathBlock(src) =>
      {
        html: "<div class=\"math-block\">\\[" +
        @strutil.escape_html_body(src) +
        "\\]</div>\n",
        shortcode_errors: [],
        toc: [],
        footnotes: [],
      }
  }
}

///|
pub fn render_table_of_contents(entries : Array[TocEntry]) -> String {
  if entries.length() == 0 {
    return ""
  }
  let buf = StringBuilder()
  buf.write_string("<nav class=\"table-of-contents\">\n<ul>\n")
  let mut i = 0
  while i < entries.length() {
    let entry = entries[i]
    buf.write_string("<li class=\"toc-level-")
    buf.write_string(entry.level.to_string())
    buf.write_string("\"><a href=\"#")
    buf.write_string(@strutil.escape_html_body(entry.anchor))
    buf.write_string("\">")
    buf.write_string(@strutil.escape_html_body(entry.text))
    buf.write_string("</a></li>\n")
    i = i + 1
  }
  buf.write_string("</ul>\n</nav>\n")
  buf.to_string()
}

///|
pub fn extract_table_of_contents(
  body : String,
  max_depth : Int32,
) -> Array[TocEntry] {
  let preprocessed = preprocess_callout_next_line(strip_comments(body))
  let ls = lines_of(preprocessed)
  let (blocks, _footnotes) = parse_blocks_with_footnotes(ls)
  collect_toc_entries(blocks, max_depth)
}

///|
fn visit_inlines(inlines : Array[Inline], visit : (Inline) -> Unit) -> Unit {
  for inline in inlines {
    visit(inline)
    match inline {
      Bold(inner)
      | Italic(inner)
      | BoldItalic(inner)
      | Strikethrough(inner)
      | Highlight(inner)
      | Link(inner, _) => visit_inlines(inner, visit)
      Text(_)
      | InlineCode(_)
      | Image(_, _)
      | ImageEmbed(_)
      | WikiRef(_, _)
      | FootnoteRef(_)
      | BlockId(_)
      | Shortcode(_)
      | Math(_)
      | InlineHtml(_)
      | HardBreak => ()
    }
  }
}

///|
fn visit_blocks(blocks : Array[Block], visit : (Inline) -> Unit) -> Unit {
  for block in blocks {
    match block {
      Heading(_, inlines) | Paragraph(inlines) => visit_inlines(inlines, visit)
      BlockQuote(children) => visit_blocks(children, visit)
      Callout(_, title, _, children) => {
        visit_inlines(title, visit)
        visit_blocks(children, visit)
      }
      UnorderedList(items) | OrderedList(items) | OrderedListFrom(_, items) =>
        for item in items {
          visit_inlines(item.inlines, visit)
          visit_blocks(item.children, visit)
        }
      Table(_, headers, rows) => {
        for cell in headers {
          visit_inlines(cell, visit)
        }
        for row in rows {
          for cell in row {
            visit_inlines(cell, visit)
          }
        }
      }
      DefinitionList(items) =>
        for (term, definitions) in items {
          visit_inlines(term, visit)
          for definition in definitions {
            visit_inlines(definition, visit)
          }
        }
      FencedCode(_, _) | HRule | MathBlock(_) | HtmlBlock(_) => ()
    }
  }
}

///|
/// Visit the same parsed body and footnotes as rendering. This private AST walk
/// excludes code, math, raw HTML and shortcode bodies; it does not scan text.
fn visit_body_inlines(body : String, visit : (Inline) -> Unit) -> Unit {
  let (blocks, footnotes, references) = parse_document_blocks(
    lines_of(preprocess_callout_next_line(strip_comments(body))),
  )
  visit_blocks(blocks, visit)
  for footnote in footnotes {
    visit_inlines(
      parse_inlines_with_code_ranges(
        footnote.text,
        0,
        footnote.text.length(),
        None,
        references~,
      ),
      visit,
    )
  }
}

///|
/// Destinations parsed as ordinary Markdown links (including autolinks and footnotes).
/// Image destinations, including the `src` of renderable image, figure and video
/// shortcodes, are opt-in; code, raw HTML and shortcode bodies stay opaque.
pub fn extract_link_destinations(
  body : String,
  include_images~ : Bool = false,
) -> Array[String] {
  link_destinations(body, include_images~).map(d => d.target)
}

///|
/// A link may be rewritten to a note URL while an image with the same spelling
/// retains its authored src. Keep the two distinct during publication audits.
#derive(Eq, Hash)
pub(all) struct LinkDestination {
  target : String
  is_image : Bool // embedded media, which must be published to load
  is_video : Bool
}

///|
pub fn link_destinations(
  body : String,
  include_images~ : Bool,
) -> Array[LinkDestination] {
  let targets : Array[LinkDestination] = []
  visit_body_inlines(body, fn(inline) {
    match inline {
      Link(_, target) =>
        targets.push({ target, is_image: false, is_video: false, })
      Image(_, target) =>
        if include_images {
          targets.push({ target, is_image: true, is_video: false, })
        }
      Shortcode(call) =>
        if include_images && shortcode_media_src(call) is Some(target) {
          targets.push({
            target,
            is_image: true,
            is_video: call.name == "video",
          })
        }
      _ => ()
    }
  })
  targets
}

///|
/// The authored `src` of an image, figure or video shortcode that renders.
/// Malformed calls keep their E008 diagnostic instead of a link audit.
fn shortcode_media_src(call : @shortcode.ShortcodeCall) -> String? {
  if (call.name == "image" || call.name == "figure" || call.name == "video") &&
    call.params.get("src") is Some(@shortcode.StringParam(src)) &&
    @shortcode.render(call) is Ok(_) {
    Some(src)
  } else {
    None
  }
}

///|
/// Parsed ordinary links as (destination, plain link text), excluding images,
/// code, math and raw HTML.
pub fn extract_links(body : String) -> Array[(String, String)] {
  let links : Array[(String, String)] = []
  visit_body_inlines(body, fn(inline) {
    if inline is Link(inlines, target) {
      links.push((target, plain_text_inlines(inlines)))
    }
  })
  links
}

///|
/// Reserved map key for explicit asset destinations; cannot alias a page target.
pub fn image_embed_key(target : String) -> String {
  "![[" + target + "]]"
}

///|
/// Reserved map key for an ordinary link destination the builder rewrites, such
/// as a path to a Markdown source; cannot alias a wiki target or image embed.
pub fn markdown_link_key(target : String) -> String {
  "](" + target + ")"
}

///|
/// Parsed attachment references, excluding code, math and raw HTML.
pub fn extract_image_embeds(body : String) -> Array[String] {
  let targets : Array[String] = []
  visit_body_inlines(body, fn(inline) {
    if inline is ImageEmbed(raw) && !is_note_embed(raw) {
      targets.push(image_embed_target(raw))
    }
  })
  targets
}

///|
/// Collect only references parsed as rendered wikilinks.
pub fn extract_wikilink_targets(body : String) -> Array[(String, String?)] {
  let targets : Array[(String, String?)] = []
  visit_body_inlines(body, fn(inline) {
    match inline {
      WikiRef(target, display) =>
        if target != "" {
          targets.push((target, display))
        }
      // A note embed references its note like a link: graph, backlinks,
      // visibility and fragment checks treat `![[note#part]]` as `[[note#part]]`.
      ImageEmbed(raw) if is_note_embed(raw) && image_embed_target(raw) != "" =>
        targets.push((image_embed_target(raw), None))
      _ => ()
    }
  })
  targets
}

///|
/// One URL per parsed Markdown image with empty or whitespace-only alt text.
/// Image/figure shortcodes also reject nonempty whitespace-only alt values.
/// Their explicit alt="" remains decorative. Malformed shortcodes keep their
/// native errors; raw HTML and other shortcode bodies are outside this scope.
pub fn missing_image_alt_urls(body : String) -> Array[String] {
  let urls : Array[String] = []
  visit_body_inlines(body, fn(inline) {
    match inline {
      Image(alt, url) =>
        if alt.iter().all(c => c.is_whitespace()) {
          urls.push(url)
        }
      Shortcode(call) =>
        if call.name == "image" || call.name == "figure" {
          match (call.params.get("alt"), call.params.get("src")) {
            (
              Some(@shortcode.StringParam(alt)),
              Some(@shortcode.StringParam(url)),
            ) =>
              if alt.length() > 0 && alt.iter().all(c => c.is_whitespace()) {
                // Diagnose only images the shortcode renderer can emit. Invalid
                // params retain E008 instead of being masked by this policy.
                match @shortcode.render(call) {
                  Ok(_) => urls.push(url)
                  Err(_) => ()
                }
              }
            _ => ()
          }
        }
      _ => ()
    }
  })
  urls
}

///|
pub fn render_with_diagnostics(
  body : String,
  wikilinks : Map[String, String],
) -> RenderResult {
  let (result, _) = render_with_leading_h1_boundary(body, wikilinks)
  result
}

///|
/// Render once and report the exclusive end of the first block when it is H1.
/// The optional offset uses String's UTF-16 code units and indexes result.html.
/// IDs, diagnostics, TOC entries, and footnotes include the entire document.
///
/// A heading whose GitHub-style fragment differs from its ID, such as `vuejs`
/// for `## Vue.js` (ID `vue-js`), also carries that fragment as an alias when it
/// is unambiguous and unused. `alias_reserved_ids` lists IDs the page outside this
/// body already uses, such as its template's; `None` turns aliases off, for a page
/// whose IDs are not all known.
pub fn render_with_leading_h1_boundary(
  body : String,
  wikilinks : Map[String, String],
  alias_reserved_ids~ : Map[String, Bool]? = Some(Map([])),
) -> (RenderResult, Int32?) {
  render_document(body, wikilinks, None, alias_reserved_ids~)
}

///|
/// Plain text grouped by top-level Markdown headings. Nested headings stay in
/// their enclosing section; heading labels are separate from section bodies.
pub(all) struct TextSection {
  heading : String
  body : String
}

///|
/// Collect sections in the same rendering pass, preserving normal HTML and IDs.
/// Optional section_offsets receives one UTF-16 heading start per section;
/// preambles and generated footnotes have None. Offsets describe renderer origin,
/// not a guarantee that a template publishes that heading.
/// Optional section_ranges receives aligned complete half-open UTF-16 HTML
/// ranges, including preambles and generated footnotes, before template edits.
/// Optional wikilink_blocks collects (authored target, start, end) for referring
/// top-level rendered blocks. An ordinary link the map rewrites is recorded by
/// its `markdown_link_key`. Nested references share their enclosing block;
/// appended footnotes are not included. Offsets alone do not prove publication.
/// `alias_reserved_ids` is as for `render_with_leading_h1_boundary`.
pub fn render_with_text_sections(
  body : String,
  wikilinks : Map[String, String],
  section_offsets~ : Array[Int32?] = [],
  section_ranges~ : Array[(Int32, Int32)] = [],
  wikilink_blocks~ : Array[(String, Int32, Int32)] = [],
  alias_reserved_ids~ : Map[String, Bool]? = Some(Map([])),
) -> (RenderResult, Int32?, Array[TextSection]) {
  let sections : Array[TextSection] = []
  let (rendered, boundary) = render_document(
    body,
    wikilinks,
    Some(sections),
    section_offsets~,
    section_ranges~,
    wikilink_blocks~,
    alias_reserved_ids~,
  )
  (rendered, boundary, sections)
}

///|
fn render_document(
  body : String,
  wikilinks : Map[String, String],
  sections : Array[TextSection]?,
  section_offsets~ : Array[Int32?] = [],
  section_ranges~ : Array[(Int32, Int32)] = [],
  wikilink_blocks~ : Array[(String, Int32, Int32)] = [],
  alias_reserved_ids~ : Map[String, Bool]? = Some(Map([])),
) -> (RenderResult, Int32?) {
  let body = strip_comments(body)
  let preprocessed = preprocess_callout_next_line(body)
  let ls = lines_of(preprocessed)
  let (blocks, footnotes, references) = parse_document_blocks(ls)
  let heading_counts : HeadingIds = {
    counts: Map([]),
    aliases: match alias_reserved_ids {
      Some(reserved) => heading_aliases(blocks, footnotes, body, reserved)
      None => Map([])
    },
    ids: true,
  }

  // Build footnote label -> ordinal map
  let fn_map : Map[String, Int32] = Map([])
  let mut i = 0
  while i < footnotes.length() {
    fn_map.set(footnotes[i].label, i + 1)
    i = i + 1
  }

  let mut leading_h1_end : Int32? = None
  let heading_ranges : Array[(Int32, Int32)] = []
  let mut html_offset = 0
  let on_block = match sections {
    None => None
    Some(_) =>
      Some(fn(block : Block, html : String) {
        let end = html_offset + html.length()
        visit_blocks([block], fn(inline) {
          match inline {
            WikiRef(target, _) =>
              wikilink_blocks.push((target, html_offset, end))
            Link(_, url) if wikilinks.contains(markdown_link_key(url)) =>
              wikilink_blocks.push((markdown_link_key(url), html_offset, end))
            _ => ()
          }
        })
        if block is Heading(_, _) {
          heading_ranges.push((html_offset, end))
        }
        html_offset = end
      })
  }
  let rendered = render_blocks_with_issues(
    blocks,
    wikilinks,
    heading_counts,
    fn_map,
    Some(fn(end) { leading_h1_end = Some(end) }),
    on_block,
  )
  let html_with_footnotes = if footnotes.length() > 0 {
    let rendered_footnotes = render_footnotes_section(
      footnotes, references, wikilinks, fn_map,
    )
    merge_shortcode_errors(
      rendered.shortcode_errors,
      rendered_footnotes.shortcode_errors,
    )
    // A zero-width heading range labels the renderer's appended reference list.
    heading_ranges.push((rendered.html.length(), rendered.html.length()))
    rendered.html + rendered_footnotes.html
  } else {
    rendered.html
  }
  if sections is Some(items) {
    collect_text_sections(
      html_with_footnotes, heading_ranges, items, section_offsets, section_ranges,
    )
  }
  (
    {
      html: html_with_footnotes,
      shortcode_errors: rendered.shortcode_errors,
      toc: collect_toc_entries(blocks, 6),
      footnotes,
    },
    leading_h1_end,
  )
}

///|
// Split only at headings that the whole-document extractor sees as markup.
// Keeping hidden or raw-text headings inside their enclosing slice preserves
// comment, quoted-tag and text-element state across apparent Markdown sections.
fn collect_text_sections(
  html : String,
  ranges : Array[(Int32, Int32)],
  sections : Array[TextSection],
  section_offsets : Array[Int32?],
  section_ranges : Array[(Int32, Int32)],
) -> Unit {
  let offsets : Array[Int32] = []
  for (start, end) in ranges {
    offsets.push(start)
    offsets.push(end)
  }
  let (whole_text, boundaries) = @strutil.strip_html_tags_with_boundaries(
    html, offsets,
  )
  let visible : Array[(Int32, Int32)] = []
  for i = 0; i < ranges.length(); i = i + 1 {
    if boundaries[2 * i] && boundaries[2 * i + 1] {
      visible.push(ranges[i])
    }
  }
  if visible.is_empty() {
    if whole_text != "" {
      sections.push({ heading: "", body: whole_text, })
      section_offsets.push(None)
      section_ranges.push((0, html.length()))
    }
    return
  }
  let preamble = @strutil.strip_html_tags(html[:visible[0].0].to_owned())
  if preamble != "" {
    sections.push({ heading: "", body: preamble, })
    section_offsets.push(None)
    section_ranges.push((0, visible[0].0))
  }
  for i = 0; i < visible.length(); i = i + 1 {
    let (start, heading_end) = visible[i]
    let end = if i + 1 < visible.length() {
      visible[i + 1].0
    } else {
      html.length()
    }
    let text = @strutil.strip_html_tags(html[start:end].to_owned())
    let generated = start == heading_end
    let heading = if generated {
      "Footnotes"
    } else {
      @strutil.strip_html_tags(html[start:heading_end].to_owned())
    }
    let body = if !generated && text.has_prefix(heading) {
      text[heading.length():].trim().to_owned()
    } else {
      text
    }
    if heading != "" || body != "" {
      sections.push({ heading, body, })
      section_offsets.push(if generated { None } else { Some(start) })
      section_ranges.push((start, end))
    }
  }
}

///|
/// Parse and render a markdown body to an HTML fragment.
///
/// `wikilinks` maps wikilink target slugs to their resolved page URLs.
/// This map should be built from the resolved wikilinks returned by
/// `@wikilink.resolve` before calling this function.
pub fn render(body : String, wikilinks : Map[String, String]) -> String {
  render_with_diagnostics(body, wikilinks).html
}
