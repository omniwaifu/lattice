///|
test "obsidian comments are removed inline and across lines" {
  assert_eq(@markdown.strip_comments("a %%hidden%% b"), "a  b")
  assert_eq(@markdown.strip_comments("text %%hidden%%\nnext"), "text\nnext")
  assert_eq(@markdown.strip_comments("%%hidden%% text"), "text")
  assert_eq(@markdown.strip_comments("  %%hidden%%    text"), "  text")
  assert_eq(
    @markdown.strip_comments("a\n\n%%\nsecret\nlines\n%%\n\nb"),
    "a\n\n\n\nb",
  )
  assert_eq(@markdown.strip_comments("no comment"), "no comment")
  assert_eq(
    @markdown.strip_comments("emoji 😀 %%x%% 😀"),
    "emoji 😀  😀",
  )
}

///|
test "comment markers in code stay literal" {
  assert_eq(@markdown.strip_comments("use `%%x%%` here"), "use `%%x%%` here")
  assert_eq(@markdown.strip_comments("``a ` %% b`` %%c%%"), "``a ` %% b``")
  assert_eq(
    @markdown.strip_comments("```\n%%kept%%\n```\n%%gone%%"),
    "```\n%%kept%%\n```\n",
  )
  assert_eq(
    @markdown.strip_comments("    %%indented code%%"),
    "    %%indented code%%",
  )
  assert_eq(
    @markdown.strip_comments("> ```\n> %%kept%%\n> ```"),
    "> ```\n> %%kept%%\n> ```",
  )
  // An unmatched backtick is ordinary text, so the comment still applies.
  assert_eq(@markdown.strip_comments("a ` b %%c%%"), "a ` b")
  // A code span cannot reach past a blank line.
  assert_eq(@markdown.strip_comments("a `b\n\n%%c%%`"), "a `b\n\n`")
  assert_eq(@markdown.strip_comments("\\`%%c%%\\`"), "\\`\\`")
}

///|
test "a fence inside a comment does not hide later comments" {
  assert_eq(
    @markdown.strip_comments("%%\n```\nsecret\n%%\nvisible\n%%hidden%%\n"),
    "\nvisible\n\n",
  )
}

///|
test "an unterminated comment hides the rest of the note" {
  assert_eq(@markdown.strip_comments("keep %%drop\nall of this"), "keep")
  assert_true(@markdown.has_unterminated_comment("keep %%drop\nall of this"))
  assert_false(@markdown.has_unterminated_comment("keep %%drop%% this"))
  assert_false(@markdown.has_unterminated_comment("`%%` only in code"))
  assert_false(@markdown.has_unterminated_comment("no markers"))
}

///|
test "comments produce no links, embeds, headings or text" {
  let body = "Visible [[shown]].\n\n%%\n# Secret heading\n[[hidden]] ![[hidden.png]] [x](secret.md)\n%%\n\nEnd %%[[inline]]%%."
  assert_eq(@markdown.extract_wikilink_targets(body), [("shown", None)])
  assert_eq(@markdown.extract_image_embeds(body), [])
  assert_eq(@markdown.extract_link_destinations(body), [])
  assert_eq(@markdown.extract_table_of_contents(body, 6).length(), 0)
  let html = @markdown.render(body, Map([("shown", "/shown/")]))
  assert_false(html.contains("Secret"))
  assert_false(html.contains("hidden"))
  assert_false(html.contains("inline"))
  assert_false(html.contains("%%"))
  assert_true(html.contains("<a href=\"/shown/\">shown</a>"))
}

///|
test "display math and raw HTML blocks keep %% literally; inline math does not" {
  let math = "$$\nx = 1 %% LaTeX comment\n$$\n\nafter %%hidden%%"
  assert_eq(
    @markdown.strip_comments(math),
    "$$\nx = 1 %% LaTeX comment\n$$\n\nafter",
  )
  assert_false(@markdown.has_unterminated_comment(math))
  let html = "<div title=\"100%%\">\n</div>\n\ntext %%gone%%"
  assert_eq(
    @markdown.strip_comments(html),
    "<div title=\"100%%\">\n</div>\n\ntext",
  )
  // Inline math follows a loose rule, so a comment in it is still removed.
  assert_eq(
    @markdown.strip_comments("costs $5 %%secret%% and $6"),
    "costs $5  and $6",
  )
}
