///|
test "one-line reference definitions resolve across blocks and link consumers" {
  let body = [
    "Read [the **spec**][sPeC], [spec][] and [spec].", "", "Use ![Map][photo]. See note[^n].",
    "", "[^n]: See [details][spec].", "", "~~~", "[spec]: /example-only", "~~~",
    "", "> [SPEC]: /guide.md", "[spec]: /ignored", "[photo]: </map.png>",
  ].join("\n")
  let html = @markdown.render(
    body,
    Map([(@markdown.markdown_link_key("/guide.md"), "/guide/")]),
  )
  assert_true(
    html.contains("<a href=\"/guide/\">the <strong>spec</strong></a>"),
  )
  assert_true(html.contains("<img src=\"/map.png\" alt=\"Map\""))
  assert_true(html.contains("<a href=\"/guide/\">details</a>"))
  assert_true(html.contains("<pre><code>[spec]: /example-only</code></pre>"))
  assert_false(html.contains("/ignored"))
  assert_eq(@markdown.extract_link_destinations(body, include_images=true), [
    "/guide.md", "/guide.md", "/guide.md", "/map.png", "/guide.md",
  ])
  assert_eq(
    @markdown.render("[unknown][label]", Map([])),
    "<p>[unknown][label]</p>\n",
  )
}

///|
test "setext headings share heading IDs TOC and paragraph boundaries" {
  let body = "Page\r\n====\r\n\r\nA **minor** heading\n---\n\n---\n"
  let rendered = @markdown.render_with_diagnostics(body, Map([]))
  assert_eq(
    rendered.html,
    "<h1 id=\"page\">Page</h1>\n<h2 id=\"a-minor-heading\">A <strong>minor</strong> heading</h2>\n<hr />\n",
  )
  assert_eq(rendered.toc.map(e => (e.level, e.anchor)), [(2, "a-minor-heading")])
}

///|
test "ordered lists retain their start continuation paragraphs and fenced code" {
  let body = "3. three\n\n   second paragraph\n\n   ```text\n   sample <line>\n   ```\n\n4. four"
  assert_eq(
    @markdown.render(body, Map([])),
    "<ol start=\"3\">\n" +
    "<li><p>three</p>\n<p>second paragraph</p>\n<pre><code class=\"language-text\">sample &lt;line&gt;</code></pre>\n</li>\n" +
    "<li><p>four</p>\n</li>\n</ol>\n",
  )
  assert_eq(
    @markdown.render("1. one\n\n    ~~~\n    code\n    ~~~\n2. two", Map([])),
    "<ol>\n<li><p>one</p>\n<pre><code>code</code></pre>\n</li>\n<li><p>two</p>\n</li>\n</ol>\n",
  )
  assert_eq(
    @markdown.render("0. ~~~\n   code\n   ~~~", Map([])),
    "<ol start=\"0\">\n<li><pre><code>code</code></pre>\n</li>\n</ol>\n",
  )
}

///|
test "lazy quote continuations belong to prose and respect block boundaries" {
  assert_eq(
    @markdown.render("> first\nsecond\n> third\nlast\n\noutside", Map([])),
    "<blockquote>\n<p>first second third last</p>\n</blockquote>\n<p>outside</p>\n",
  )
  assert_eq(
    @markdown.render("> ~~~\n> code\n> ~~~\noutside", Map([])),
    "<blockquote>\n<pre><code>code</code></pre>\n</blockquote>\n<p>outside</p>\n",
  )
}

///|
test "indented code retains blank lines and excludes Markdown references" {
  let body = "Example.\n\n    [draft]: /note\n\n      [[example]]\n\n[read][draft]"
  assert_eq(
    @markdown.render(body, Map([])),
    "<p>Example.</p>\n<pre><code>[draft]: /note\n\n  [[example]]</code></pre>\n<p>[read][draft]</p>\n",
  )
  assert_eq(@markdown.extract_link_destinations(body), [])
  assert_eq(@markdown.extract_wikilink_targets(body), [])
  let example = "    {{< callout >}}\n    example"
  assert_eq(
    @markdown.render(example, Map([])),
    "<pre><code>{{&lt; callout &gt;}}\nexample</code></pre>\n",
  )
}

///|
test "nested star emphasis and decoded entities keep literal code and escapes" {
  assert_eq(
    @markdown.render("*a **b** c* and **a *b* c**.", Map([])),
    "<p><em>a <strong>b</strong> c</em> and <strong>a <em>b</em> c</strong>.</p>\n",
  )
  assert_eq(
    @markdown.render("AT&amp;T &copy; &#169; &#xA9; `&copy;` \\&copy;", Map([])),
    "<p>AT&amp;T © © © <code>&amp;copy;</code> &amp;copy;</p>\n",
  )
}

///|
test "Markdown URL attributes suppress active schemes on links and images" {
  for
    destination in [
      "data:,sample", "JavaScript:example", "vbscript:example", " javaScript:example",
      "java\tscript:example",
    ] {
    let body = "[label](" + destination + ") ![alt](" + destination + ")"
    assert_eq(
      @markdown.render(body, Map([])),
      "<p><a href=\"\">label</a> <img src=\"\" alt=\"alt\" /></p>\n",
    )
  }
  assert_eq(
    @markdown.render("[label][r]\n\n[r]: DATA:,sample", Map([])),
    "<p><a href=\"\">label</a></p>\n",
  )
  assert_eq(
    @markdown.render("[normal](/notes/data:example)", Map([])),
    "<p><a href=\"/notes/data:example\">normal</a></p>\n",
  )
}
