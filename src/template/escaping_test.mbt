///|
test "frontmatter filters run before HTML escaping" {
  let cases : Array[(String, String, String)] = [
    ("{{page.title | truncate 9}}", "Rocks & Rolls", "Rocks &amp; R..."),
    ("{{page.title | upper}}", "Rocks & Rolls", "ROCKS &amp; ROLLS"),
    ("{{page.title | lower}}", "A <B> & C", "a &lt;b&gt; &amp; c"),
    ("{{page.title | truncate 4}}", "<tag>value</tag>", "&lt;tag..."),
  ]
  for item in cases {
    let (source, value, expected) = item
    let tpl = @template.parse_template(source).unwrap()
    let fields : Map[String, String] = Map([("title", value)])
    let html = @template.render_template(tpl, Map([]), fields).unwrap()
    assert_eq(html, expected)
  }
}

///|
test "frontmatter defaults escape by default and allow explicit raw" {
  let escaped = @template.parse_template(
    "{{page.missing | default \"A & B <script>\"}}",
  ).unwrap()
  assert_eq(
    @template.render_template(escaped, Map([]), Map([])).unwrap(),
    "A &amp; B &lt;script&gt;",
  )

  let raw = @template.parse_template(
    "{{page.missing | default \"<em>A & B</em>\" | raw}}",
  ).unwrap()
  assert_eq(
    @template.render_template(raw, Map([]), Map([])).unwrap(),
    "<em>A & B</em>",
  )

  let raw_present = @template.parse_template("{{page.badge | raw}}").unwrap()
  let fields : Map[String, String] = Map([("badge", "<strong>New</strong>")])
  assert_eq(
    @template.render_template(raw_present, Map([]), fields).unwrap(),
    "<strong>New</strong>",
  )
}

///|
test "data slots escape by default, filter before escaping, and support explicit raw" {
  let store = @data.new_store([
    @data.new_string_file("site", [
      ("footer", "<b>A & B</b>"),
      ("label", "Rocks & Rolls"),
    ]),
  ])
  let slots : Map[@template.TemplateSlot, String] = Map([
    (@template.Title, "Home"),
  ])

  let escaped = @template.parse_template("{{data.site.footer}}").unwrap()
  assert_eq(
    @template.render_template_with_data(escaped, slots, store, Map([]), Map([])).unwrap(),
    "&lt;b&gt;A &amp; B&lt;/b&gt;",
  )

  let conditional = @template.parse_template(
    "{{?title}}{{data.site.footer}}{{/?title}}",
  ).unwrap()
  assert_eq(
    @template.render_template_with_data(
      conditional,
      slots,
      store,
      Map([]),
      Map([]),
    ).unwrap(),
    "&lt;b&gt;A &amp; B&lt;/b&gt;",
  )

  let filtered = @template.parse_template("{{data.site.label | truncate 9}}").unwrap()
  assert_eq(
    @template.render_template_with_data(
      filtered,
      slots,
      store,
      Map([]),
      Map([]),
    ).unwrap(),
    "Rocks &amp; R...",
  )

  let raw = @template.parse_template("{{data.site.footer | raw}}").unwrap()
  assert_eq(
    @template.render_template_with_data(raw, slots, store, Map([]), Map([])).unwrap(),
    "<b>A & B</b>",
  )

  match @template.parse_template("{{data.site.footer | bogus}}") {
    Err(@template.UnknownFilter(msg)) => assert_true(msg.contains("bogus"))
    _ => fail("expected UnknownFilter on data slot")
  }
}

///|
test "loop item slots escape by default, filter before escaping, and support explicit raw" {
  let fields : Map[String, @frontmatter.FrontmatterValue] = Map([
    (
      "links",
      @frontmatter.FArray([
        @frontmatter.FMap(
          Map([
            ("title", @frontmatter.FStr("A & <B>")),
            ("badge", @frontmatter.FStr("<em>ok</em>")),
          ]),
        ),
      ]),
    ),
  ])
  let store = @data.new_store([@data.new_file("nav", fields)])
  let arrays : Map[String, Array[String]] = Map([
    ("tags", ["c++ <20>", "rock & roll"]),
  ])

  let page_each = @template.parse_template(
    "{{#each page.tags}}<span>{{item | upper}}</span>{{/each}}",
  ).unwrap()
  assert_eq(
    @template.render_template_with_data(
      page_each,
      Map([]),
      store,
      Map([]),
      arrays,
    ).unwrap(),
    "<span>C++ &lt;20&gt;</span><span>ROCK &amp; ROLL</span>",
  )

  let data_each = @template.parse_template(
    "{{#each data.nav.links}}{{item.title}}|{{item.badge | raw}}{{/each}}",
  ).unwrap()
  assert_eq(
    @template.render_template_with_data(
      data_each,
      Map([]),
      store,
      Map([]),
      arrays,
    ).unwrap(),
    "A &amp; &lt;B&gt;|<em>ok</em>",
  )

  let compact_raw = @template.parse_template(
    "{{#each page.tags}}{{item|raw}},{{/each}}",
  ).unwrap()
  assert_eq(
    @template.render_template_with_data(
      compact_raw,
      Map([]),
      store,
      Map([]),
      arrays,
    ).unwrap(),
    "c++ <20>,rock & roll,",
  )
}
