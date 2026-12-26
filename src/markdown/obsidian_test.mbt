///|
test "trailing block ids mark paragraphs and list items" {
  let html = @markdown.render(
    "para one ^blk1\n\n- item ^item-a\n- plain\n\nx^2 and y ^ z\n\nline\n^next-line",
    Map([]),
  )
  assert_true(html.contains("<p id=\"^blk1\">para one</p>"))
  assert_true(html.contains("<li id=\"^item-a\">item</li>"))
  assert_true(html.contains("<li>plain</li>"))
  assert_true(html.contains("<p>x^2 and y ^ z</p>"))
  assert_true(html.contains("<p id=\"^next-line\">line</p>"))
}

///|
test "a standalone block id names the previous block" {
  let html = @markdown.render(
    "> quoted\n\n^quote\n\n| a |\n|---|\n| 1 |\n^table\n\n---\n\n^rule\n\n## Heading\n\n^heading\n\n<div>raw</div>\n\n^raw",
    Map([]),
  )
  assert_true(html.contains("<blockquote id=\"^quote\">"))
  assert_true(html.contains("<table id=\"^table\">"))
  assert_true(html.contains("<hr id=\"^rule\" />"))
  // Elements that already have an id, or are raw HTML, get a separate anchor.
  assert_true(
    html.contains("<span id=\"^heading\"></span>\n<h2 id=\"heading\">"),
  )
  assert_true(html.contains("<span id=\"^raw\"></span>\n<div>raw</div>"))
  assert_false(html.contains("^quote</p>"))
}

///|
test "block ids are not text and the first occurrence owns a repeated id" {
  let body = "one ^same\n\ntwo ^same\n\n`code ^kept`\n\n```\nfenced ^kept\n```"
  let html = @markdown.render(body, Map([]))
  assert_true(html.contains("<p id=\"^same\">one</p>"))
  assert_true(html.contains("<p>two</p>"))
  assert_true(html.contains("<code>code ^kept</code>"))
  assert_true(html.contains("fenced ^kept"))
  let (_, _, sections) = @markdown.render_with_text_sections(body, Map([]))
  assert_false(sections.iter().any(section => section.body.contains("^same")))
}

///|
test "obsidian highlights render as mark" {
  let html = @markdown.render(
    "==marked **bold**== and a == b == c, x === y, `==code==`, ==open",
    Map([]),
  )
  assert_true(html.contains("<mark>marked <strong>bold</strong></mark>"))
  assert_true(html.contains("a == b == c"))
  assert_true(html.contains("x === y"))
  assert_true(html.contains("<code>==code==</code>"))
  assert_true(html.contains("==open"))
  assert_eq(
    @markdown.plain_text_inlines(@markdown.parse_inlines("==a==", 0, 5)),
    "a",
  )
}

///|
test "image embeds take Obsidian size and alt options" {
  let wl = Map([(@markdown.image_embed_key("chart.png"), "/static/chart.png")])
  let html = @markdown.render(
    "![[chart.png|300]] ![[chart.png|300x200]] ![[chart.png|Sales by month]] ![[chart.png|Sales|400]] ![[chart.png|300x]]",
    wl,
  )
  assert_true(
    html.contains(
      "<img src=\"/static/chart.png\" alt=\"chart.png\" width=\"300\" />",
    ),
  )
  assert_true(
    html.contains("alt=\"chart.png\" width=\"300\" height=\"200\" />"),
  )
  assert_true(html.contains("alt=\"Sales by month\" />"))
  assert_true(html.contains("alt=\"Sales\" width=\"400\" />"))
  assert_true(html.contains("alt=\"300x\" />"))
  assert_eq(
    @markdown.extract_image_embeds("![[chart.png|300]] ![[ a b.png | x ]]"),
    ["chart.png", "a b.png"],
  )
}

///|
test "note embeds are told apart from attachments" {
  for
    target in [
      "Note", "Note.md", "Note#Heading", "folder/Note#^id", "v1.2 notes", "Note|alias",
    ] {
    assert_true(@markdown.is_note_embed(target), msg=target)
  }
  for
    target in [
      "chart.png", "paper.pdf", "Books.base#Favorites", "a/b.mp4|300", "", "|200",
    ] {
    assert_false(@markdown.is_note_embed(target), msg=target)
  }
  let body = "![[Note]]\n\n![[chart.png]]\n\n`![[Code]]`"
  assert_eq(@markdown.note_embeds(body), ["Note"])
  assert_eq(@markdown.extract_image_embeds(body), ["chart.png"])
  assert_eq(@markdown.extract_wikilink_targets(body), [("Note", None)])
}

///|
test "embeds must stand alone, except as a whole list item" {
  let body = "Text ![[A]] here.\n\n![[B]]\n\n- ![[C]]\n- see ![[D]]\n\n> ![[E]]\n\nNote.[^1]\n\n[^1]: ![[F]]"
  assert_eq(@markdown.inline_note_embeds(body), ["A", "D", "F"])
  let html = @markdown.render(
    "- ![[C]]\n- plain",
    Map([(@markdown.note_embed_key("C"), "<div class=\"note-embed\">C</div>\n")]),
  )
  assert_true(html.contains("<li>\n<div class=\"note-embed\">C</div>\n</li>"))
}

///|
test "embedded sections render without ids" {
  let body = "Intro.[^n]\n\n## Part\n\nPart text ^blk\n\n### Sub\n\nSub text.\n\n## Next\n\nNext text.\n\n> [!note] Box\n> ## Boxed\n> Boxed text.\n\n[^n]: The note."
  let whole = @markdown.render_note_embed(body, None, Map([])).unwrap()
  assert_false(whole.contains("id="))
  assert_true(whole.contains("<h2>Part</h2>"))
  assert_true(whole.contains("Intro.<sup>[1]</sup>"))
  assert_true(whole.contains("<li>The note.</li>"))
  let part = @markdown.render_note_embed(body, Some("part"), Map([])).unwrap()
  assert_true(part.contains("Sub text."))
  assert_false(part.contains("Next text."))
  assert_false(part.contains("The note."))
  assert_eq(
    @markdown.render_note_embed(body, Some("^blk"), Map([])),
    Some("<p>Part text</p>\n"),
  )
  assert_true(
    @markdown.render_note_embed(body, Some("boxed"), Map([]))
    .unwrap()
    .contains("Boxed text."),
  )
  assert_eq(@markdown.render_note_embed(body, Some("missing"), Map([])), None)
  assert_eq(@markdown.render_note_embed(body, Some("^missing"), Map([])), None)
}

///|
test "an embed with a block id carries the id on its wrapper" {
  let html = @markdown.render(
    "![[C]] ^embedded",
    Map([(@markdown.note_embed_key("C"), "<div class=\"note-embed\">C</div>\n")]),
  )
  assert_eq(html, "<div id=\"^embedded\" class=\"note-embed\">C</div>\n")
}
