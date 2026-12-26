// Obsidian syntax: block identifiers and image embed options.

///|
/// Block identifiers: a trailing ` ^id` on a paragraph or list item,
/// or `^id` alone on the line after any block, names that block so
/// `[[note#^id]]` can link to it. Identifiers are ASCII letters, digits and
/// dashes. The published element gets `id="^id"`; the `^` keeps block ids apart
/// from heading ids, which never contain it.
fn is_block_id(id : String) -> Bool {
  !id.is_empty() &&
  id
  .iter()
  .all(fn(c) {
    (c >= 'a' && c <= 'z') ||
    (c >= 'A' && c <= 'Z') ||
    (c >= '0' && c <= '9') ||
    c == '-'
  })
}

///|
/// Split a trailing block identifier from block text. The marker must follow
/// whitespace (or be the whole text) so `x^2` and footnote labels are untouched.
fn split_block_id(text : String) -> (String, String?) {
  guard text.rev_find("^") is Some(caret) else { return (text, None) }
  let id = text[caret + 1:].to_owned()
  if !is_block_id(id) {
    return (text, None)
  }
  if caret > 0 {
    let before = text[caret - 1]
    if before != ' ' && before != '\t' && before != '\n' {
      return (text, None)
    }
  }
  (text[:caret].trim_end(chars=" \t\r\n").to_owned(), Some(id))
}

///|
/// A paragraph holding only `^id` names the block before it.
fn standalone_block_id(block : Block) -> String? {
  match block {
    Paragraph([BlockId(id)]) => Some(id)
    _ => None
  }
}

///|
/// The first occurrence of an identifier in a note owns it, as in Obsidian;
/// a repeated one renders without an id rather than duplicating it.
fn claim_block_id(id : String, counts : HeadingIds) -> String? {
  let key = "^" + id
  if !counts.ids || counts.counts.contains(key) {
    None
  } else {
    counts.counts.set(key, 1)
    Some(key)
  }
}

///|
fn block_id_attr(id : String) -> String {
  " id=\"" + @strutil.escape_html_attr(id) + "\""
}

///|
/// Whether the block renders as one element whose start tag Lattice writes
/// itself and which has no id yet. Raw HTML, headings and block shortcodes
/// get a separate anchor instead.
fn block_takes_id_attr(block : Block) -> Bool {
  match block {
    Paragraph(inlines) =>
      !(inlines.length() == 1 &&
      inlines[0] is Shortcode(call) &&
      shortcode_is_block(call))
    FencedCode(_, _)
    | Callout(_, _, _, _)
    | BlockQuote(_)
    | UnorderedList(_)
    | OrderedList(_)
    | OrderedListFrom(_, _)
    | HRule
    | Table(_, _, _)
    | DefinitionList(_) => true
    Heading(_, _) | MathBlock(_) | HtmlBlock(_) => false
  }
}

///|
/// Put the identifier on the rendered block's first start tag, or before the
/// block as an empty anchor when the block cannot take the attribute.
fn attach_block_id(block : Block, html : String, id : String) -> String {
  if block_takes_id_attr(block) &&
    html.has_prefix("<") &&
    html.find(">") is Some(end) {
    let tag = html[:end]
    if !tag.contains(" id=") {
      let insert_at = if end > 0 && html[end - 1] == '/' {
        end - 1
      } else {
        end
      }
      return html[:insert_at].trim_end(chars=" ").to_owned() +
        block_id_attr(id) +
        (if insert_at < end { " " } else { "" }) +
        html[insert_at:].to_owned()
    }
  }
  "<span" + block_id_attr(id) + "></span>\n" + html
}

///|
/// The attachment path of an `![[path|options]]` embed, without its options.
pub fn image_embed_target(raw : String) -> String {
  match raw.split_once("|") {
    Some((path, _)) => path.trim().to_owned()
    None => raw.trim().to_owned()
  }
}

///|
/// Obsidian embed options after the path: a final `300` or `300x200` sets the
/// size, and any other text is the alt text, as in `![[chart.png|Sales|400]]`.
fn image_embed_options(raw : String) -> (String?, (Int32, Int32?)?) {
  guard raw.split_once("|") is Some((_, options)) else { return (None, None) }
  let parts = options.split("|").map(part => part.trim().to_owned()).collect()
  let size = match parts.last() {
    Some(last) => parse_embed_size(last)
    None => None
  }
  if size is Some(_) {
    ignore(parts.pop())
  }
  let alt = parts.filter(part => !part.is_empty()).join("|")
  (if alt.is_empty() { None } else { Some(alt) }, size)
}

///|
fn parse_embed_size(text : String) -> (Int32, Int32?)? {
  fn dimension(part : StringView) -> Int32? {
    if part.length() == 0 ||
      part.length() > 5 ||
      !part.iter().all(c => c >= '0' && c <= '9') {
      return None
    }
    let value = @strutil.parse_positive_int(part.to_owned()).unwrap_or(0)
    if value > 0 {
      Some(value)
    } else {
      None
    }
  }

  match text.split_once("x") {
    Some((width, height)) =>
      match (dimension(width), dimension(height)) {
        (Some(w), Some(h)) => Some((w, Some(h)))
        _ => None
      }
    None => dimension(text).map(w => (w, None))
  }
}

///|
/// Whether `![[target]]` embeds a note rather than an attachment. A target
/// whose last path segment ends in a file extension other than `.md` is an
/// attachment (`chart.png`, `paper.pdf`, `Books.base`); anything else, such as
/// `Note`, `Note.md` or `Note#Heading`, names a note.
pub fn is_note_embed(raw : String) -> Bool {
  let target = image_embed_target(raw)
  // An empty target names nothing; it stays an unsupported attachment.
  if target.is_empty() {
    return false
  }
  let path = match target.split_once("#") {
    Some((path, _)) => path.to_owned()
    None => target
  }
  let name = match path.rev_find("/") {
    Some(slash) => path[slash + 1:].to_owned()
    None => path
  }
  guard name.rev_find(".") is Some(dot) else { return true }
  let extension = name[dot + 1:]
  extension.to_lower() == "md" ||
  extension.length() == 0 ||
  extension.length() > 8 ||
  !extension
  .iter()
  .all(c => {
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
  })
}

///|
/// Reserved map key for a note embed's pre-rendered HTML.
pub fn note_embed_key(raw : String) -> String {
  "\u{0}embed:" + raw
}

///|
let embedded_footnotes = "\u{0}embedded"

///|
/// Note embeds that share their paragraph with other content. An embed is a
/// block, so it must be on a line of its own.
pub fn inline_note_embeds(body : String) -> Array[String] {
  let found : Array[String] = []
  let (blocks, footnotes, references) = parse_document_blocks(
    lines_of(preprocess_callout_next_line(strip_comments(body))),
  )
  fn record(inline : Inline) -> Unit {
    if inline is ImageEmbed(raw) && is_note_embed(raw) {
      found.push(raw)
    }
  }

  fn check(blocks : Array[Block]) -> Unit {
    for block in blocks {
      match block {
        Paragraph([ImageEmbed(_)]) => ()
        Paragraph([ImageEmbed(_), BlockId(_)]) => ()
        BlockQuote(inner) | Callout(_, _, _, inner) => check(inner)
        UnorderedList(items) | OrderedList(items) | OrderedListFrom(_, items) =>
          for item in items {
            // A list item holding only the embed shows it, as in Obsidian.
            match item.inlines {
              [ImageEmbed(_)] | [ImageEmbed(_), BlockId(_)] => ()
              inlines => visit_inlines(inlines, record)
            }
            check(item.children)
          }
        _ => visit_blocks([block], record)
      }
    }
  }

  check(blocks)
  // Footnote text is inline, so an embed there is never on a line of its own.
  for footnote in footnotes {
    visit_inlines(
      parse_inlines_with_code_ranges(
        footnote.text,
        0,
        footnote.text.length(),
        None,
        references~,
      ),
      record,
    )
  }
  found
}

///|
/// The blocks an embed shows: the whole note, a heading and the blocks under it
/// up to the next heading of the same or a higher level, or one `^id` block.
fn select_embed_blocks(
  blocks : Array[Block],
  fragment : String?,
) -> Array[Block]? {
  guard fragment is Some(fragment) else { return Some(blocks) }
  if fragment.has_prefix("^") {
    return find_block_by_id(blocks, fragment[1:].to_owned()).map(block => {
      [block]
    })
  }
  // Number duplicate headings in rendering order, including headings inside
  // quotes and callouts, so `intro-2` selects the same heading its id names.
  let counts : Map[String, Int32] = Map([])
  fn search(blocks : Array[Block]) -> Array[Block]? {
    for i, block in blocks {
      match block {
        Heading(level, inlines) => {
          if next_heading_anchor(plain_text_inlines(inlines), counts) !=
            fragment {
            continue
          }
          let selected = [block]
          for next in blocks[i + 1:] {
            if next is Heading(other, _) && other <= level {
              break
            }
            selected.push(next)
          }
          return Some(selected)
        }
        BlockQuote(inner) | Callout(_, _, _, inner) =>
          if search(inner) is Some(found) {
            return Some(found)
          }
        UnorderedList(items) | OrderedList(items) | OrderedListFrom(_, items) =>
          for item in items {
            if search(item.children) is Some(found) {
              return Some(found)
            }
          }
        _ => ()
      }
    }
    None
  }

  search(blocks)
}

///|
fn find_block_by_id(blocks : Array[Block], id : String) -> Block? {
  for i, block in blocks {
    if blocks.get(i + 1).bind(standalone_block_id) == Some(id) &&
      standalone_block_id(block) is None {
      return Some(block)
    }
    match block {
      Paragraph(inlines) if inlines.last() is Some(BlockId(own)) &&
        own == id &&
        inlines.length() > 1 => return Some(block)
      BlockQuote(inner) | Callout(_, _, _, inner) =>
        if find_block_by_id(inner, id) is Some(found) {
          return Some(found)
        }
      UnorderedList(items) | OrderedList(items) | OrderedListFrom(_, items) =>
        for item in items {
          if item.inlines.last() is Some(BlockId(own)) && own == id {
            return Some(
              if block is UnorderedList(_) {
                UnorderedList([item])
              } else {
                OrderedList([item])
              },
            )
          }
          if find_block_by_id(item.children, id) is Some(found) {
            return Some(found)
          }
        }
      _ => ()
    }
  }
  None
}

///|
/// Render the part of a note that an embed shows, without ids: the embedding
/// page owns its fragment targets. `None` when the heading or block is absent.
/// `wl` resolves the embedded note's own links.
pub fn render_note_embed(
  body : String,
  fragment : String?,
  wl : Map[String, String],
) -> String? {
  let (blocks, footnotes, references) = parse_document_blocks(
    lines_of(preprocess_callout_next_line(strip_comments(body))),
  )
  guard select_embed_blocks(blocks, fragment) is Some(selected) else {
    return None
  }
  let counts : HeadingIds = { counts: Map([]), aliases: Map([]), ids: false, }
  let fn_map : Map[String, Int32] = Map([(embedded_footnotes, 0)])
  for i, footnote in footnotes {
    fn_map.set(footnote.label, i + 1)
  }
  let rendered = render_blocks_with_issues(
    selected,
    wl,
    counts,
    fn_map,
    None,
    None,
  )
  let cited : Map[String, Bool] = Map([])
  visit_blocks(selected, fn(inline) {
    if inline is FootnoteRef(label) {
      cited.set(label, true)
    }
  })
  let notes = footnotes.filter(note => cited.contains(note.label))
  if notes.is_empty() {
    return Some(rendered.html)
  }
  Some(
    rendered.html + render_footnotes_section(notes, references, wl, fn_map).html,
  )
}

///|
/// Every note embed in the body, in order, including ones inside quotes and
/// lists. Attachments and code are excluded.
pub fn note_embeds(body : String) -> Array[String] {
  let found : Array[String] = []
  visit_body_inlines(body, fn(inline) {
    if inline is ImageEmbed(raw) && is_note_embed(raw) {
      found.push(raw)
    }
  })
  found
}

///|
/// Note embeds in the part of a note that an embed shows.
pub fn note_embeds_in(body : String, fragment : String?) -> Array[String] {
  guard fragment is Some(_) else { return note_embeds(body) }
  let (blocks, _, _) = parse_document_blocks(
    lines_of(preprocess_callout_next_line(strip_comments(body))),
  )
  guard select_embed_blocks(blocks, fragment) is Some(selected) else {
    return []
  }
  let found : Array[String] = []
  visit_blocks(selected, fn(inline) {
    if inline is ImageEmbed(raw) && is_note_embed(raw) {
      found.push(raw)
    }
  })
  found
}

///|
/// Markdown link and image destinations in the part of a note an embed shows.
/// The embedding page resolves them against its own URL.
pub fn note_embed_destinations(
  body : String,
  fragment : String?,
) -> Array[String] {
  let (blocks, footnotes, references) = parse_document_blocks(
    lines_of(preprocess_callout_next_line(strip_comments(body))),
  )
  guard select_embed_blocks(blocks, fragment) is Some(selected) else {
    return []
  }
  let found : Array[String] = []
  fn record(inline : Inline) -> Unit {
    match inline {
      Link(_, url) | Image(_, url) => found.push(url)
      Shortcode(call) =>
        if shortcode_media_src(call) is Some(src) {
          found.push(src)
        }
      _ => ()
    }
  }

  visit_blocks(selected, record)
  let cited : Map[String, Bool] = Map([])
  visit_blocks(selected, fn(inline) {
    if inline is FootnoteRef(label) {
      cited.set(label, true)
    }
  })
  for footnote in footnotes {
    if cited.contains(footnote.label) {
      visit_inlines(
        parse_inlines_with_code_ranges(
          footnote.text,
          0,
          footnote.text.length(),
          None,
          references~,
        ),
        record,
      )
    }
  }
  found
}
