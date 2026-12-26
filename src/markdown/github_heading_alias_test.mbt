///|
fn alias_html(
  body : String,
  reserved~ : Map[String, Bool]? = Some(Map([])),
) -> String {
  @markdown.render_with_leading_h1_boundary(
    body,
    Map([]),
    alias_reserved_ids=reserved,
  ).0.html
}

///|
test "GitHub-style fragments from a public vault become heading aliases" {
  // Headings and links from the public vault's R Shiny note, which link with
  // GitHub fragments such as #vuejs while Lattice writes vue-js.
  let body = "## Theming\n\n### Feedback / Alert / Notification\n\n### Walkthrough / Tooltip / Help\n\n" +
    "### Image / Audio / Video\n\n### i18n\n\n### Vue.js\n\n### Videos / Screencasts\n"
  let rendered = @markdown.render_with_diagnostics(body, Map([]))
  assert_eq(
    rendered.html,
    "<h2 id=\"theming\">Theming</h2>\n" +
    "<h3 id=\"feedback-alert-notification\"><span id=\"feedback--alert--notification\"></span>Feedback / Alert / Notification</h3>\n" +
    "<h3 id=\"walkthrough-tooltip-help\"><span id=\"walkthrough--tooltip--help\"></span>Walkthrough / Tooltip / Help</h3>\n" +
    "<h3 id=\"image-audio-video\"><span id=\"image--audio--video\"></span>Image / Audio / Video</h3>\n" +
    "<h3 id=\"i18n\">i18n</h3>\n" +
    "<h3 id=\"vue-js\"><span id=\"vuejs\"></span>Vue.js</h3>\n" +
    "<h3 id=\"videos-screencasts\"><span id=\"videos--screencasts\"></span>Videos / Screencasts</h3>\n",
  )
  // Canonical IDs, and so the table of contents, are unchanged.
  assert_eq(rendered.toc.map(entry => entry.anchor), [
    "theming", "feedback-alert-notification", "walkthrough-tooltip-help", "image-audio-video",
    "i18n", "vue-js", "videos-screencasts",
  ])
}

///|
test "GitHub-style aliases follow github-slugger for ASCII text" {
  for
    case in [
      ("## C++ & C#\n", Some("c--c")), // a bare `&` is dropped punctuation
      ("## Tips & Tricks\n", Some("tips--tricks")),
      ("## snake_case names\n", Some("snake_case-names")),
      ("## Q: what's `x.y`?\n", Some("q-whats-xy")),
      ("## **Node**.js and [Deno](/x/)\n", Some("nodejs-and-deno")),
      ("## **Bold**, *em* and [a link](/x/)\n", None), // GitHub also drops the comma
      ("## Q\\_A.x\n", Some("q_ax")), // the escape decodes to `_`, as on GitHub
      ("##  Spaced   out  \n", Some("spaced---out")),
      ("## 1.2.3 release\n", Some("123-release")),
      ("## -dash- start\n", Some("-dash--start")), // GitHub keeps edge and doubled hyphens
      ("## Setup\n", None),
    ] {
    let (body, expected) = case
    let html = alias_html(body)
    match expected {
      Some(id) =>
        assert_true(html.contains("<span id=\"" + id + "\"></span>"), msg=html)
      None => assert_false(html.contains("<span id="), msg=html)
    }
  }
}

///|
test "an alias must name one heading and no existing ID" {
  let no_alias = [
    // Two headings share the GitHub fragment; the second is vue-js-2 here.
    "## Vue.js\n\n## Vue.js\n", "## Vue.js\n\n## Vue-js!\n\n## vue.JS\n",
    // Another heading's ID is the fragment.
     "## Vue.js\n\n## VueJS\n",
    // A heading whose GitHub fragment is partly unknown could be the alias.
     "## Vue.js\n\n## Vue.js—\n", "## Vue.js\n\n## Vue.js™\n", "## Vue.js\n\n## Vüe.js\n",
    "## R&amp;D.x\n\n## RD.x\n",
    // A footnote ID, top, and authored HTML or source text that names it.
     "## fn-a.b\n\nText[^ab]\n\n[^ab]: Note\n", "## To.p\n", "## Vue.js\n\n<div id=\"vuejs\">Authored</div>\n",
    "## Vue.js\n\n<a name='VueJS'></a>\n", "## Vue.js\n\n<p id=vuejs>Authored</p>\n",
  ]
  for body in no_alias {
    assert_false(alias_html(body).contains("<span id="), msg=body)
  }
  // The other heading keeps its alias when only one of a pair is unsafe.
  let html = alias_html(
    "## Vue.js\n\n## Node.js\n\n<div id=\"nodejs\"></div>\n",
  )
  assert_true(
    html.contains("<h2 id=\"vue-js\"><span id=\"vuejs\"></span>Vue.js</h2>"),
  )
  assert_true(html.contains("<h2 id=\"node-js\">Node.js</h2>"))
  // An unknown heading that cannot produce the fragment does not block it.
  assert_true(
    alias_html("## Vue.js\n\n## Café\n").contains("<span id=\"vuejs\"></span>"),
  )
  // A link to the fragment is not an ID and does not block it.
  assert_true(
    alias_html("## Vue.js\n\n[Vue](#vuejs)\n").contains(
      "<span id=\"vuejs\"></span>",
    ),
  )
}

///|
test "headings whose GitHub text differs get no alias" {
  for
    body in [
      "## Café notes\n", "## Logo ![alt.png](/a.png)\n", "## See [[Other.Note]]\n",
      "## Line<br>break.x\n", "## Price $x.y$\n", "## Cite[^n].x\n\n[^n]: n\n",
    ] {
    assert_false(alias_html(body).contains("<span id="), msg=body)
  }
}

///|
test "reserved IDs and disabled aliases" {
  let body = "## Vue.js\n\n## Node.js\n"
  let reserved = alias_html(
    body,
    reserved=Some(Map([("vuejs", true), ("lattice-search", true)])),
  )
  assert_false(reserved.contains("<span id=\"vuejs\">"))
  assert_true(reserved.contains("<span id=\"nodejs\"></span>"))
  assert_eq(
    alias_html(body, reserved=None),
    "<h2 id=\"vue-js\">Vue.js</h2>\n<h2 id=\"node-js\">Node.js</h2>\n",
  )
  // A page without such headings renders the same either way.
  let plain = "# Title\n\n## Setup\n\nText[^1]\n\n[^1]: Note\n"
  assert_eq(alias_html(plain), alias_html(plain, reserved=None))
}

///|
test "nested headings get aliases in rendering order" {
  let body = "> [!note] Callout\n> ### Vue.js\n\n- Item\n  ### Node.js\n\n## Vue.js\n"
  let html = alias_html(body)
  // The duplicate Vue.js blocks both aliases for it; Node.js keeps its own.
  assert_false(html.contains("<span id=\"vuejs\">"), msg=html)
  assert_true(
    html.contains("<h3 id=\"node-js\"><span id=\"nodejs\"></span>Node.js</h3>"),
    msg=html,
  )
  assert_true(html.contains("<h2 id=\"vue-js-2\">Vue.js</h2>"), msg=html)
}
