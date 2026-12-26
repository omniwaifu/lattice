///|
test "stray closing tags return ParseError without panicking" {
  for src in ["{{/}}", "{{/each}}", "{{/?title}}", "{{/unknown}}"] {
    match @template.parse_template(src) {
      Err(@template.ParseError(_)) => ()
      _ => fail("expected ParseError for " + src)
    }
  }
}

///|
test "multi-level layout chain renders all ancestors, offsets, ranges, and frontmatter refs" {
  let files : Map[String, String] = Map([
    (
      "base.html", "{{layout: shell.html}}<main data-mid=\"{{page.mid}}\">{{body}}</main>",
    ),
    (
      "shell.html", "<!doctype html><html data-outer=\"{{page.outer}}\"><body>{{body}}</body></html>",
    ),
  ])
  let resolver = fn(name : String) -> Result[String, String] {
    match files.get(name) {
      Some(src) => Ok(src)
      None => Err("not found: " + name)
    }
  }
  let child_src = "{{layout: base.html}}<article data-inner=\"{{page.inner}}\">{{content}}</article>"
  let tpl = @template.parse_template_with_includes(child_src, resolver).unwrap()

  // Frontmatter refs must include child, parent, and grandparent layouts.
  let refs = @template.collect_frontmatter_refs(tpl)
  assert_true(refs.contains("inner"))
  assert_true(refs.contains("mid"))
  assert_true(refs.contains("outer"))

  let content = "<p>Hello world</p>"
  let slots : Map[@template.TemplateSlot, String] = Map([
    (@template.Content, content),
  ])
  let fields : Map[String, String] = Map([
    ("inner", "i"),
    ("mid", "m"),
    ("outer", "o"),
  ])
  let slot_offsets : Map[@template.TemplateSlot, Array[(Int32, Int32)]] = Map([
    (@template.Content, [(1, 3)]),
  ])
  let slot_ranges : Map[@template.TemplateSlot, Array[(Int32, Int32, Int32)]] = Map([
      (@template.Content, [(7, 3, 8)]),
    ],
  )
  let rendered_offsets : Array[(Int32, Int32)] = []
  let rendered_ranges : Array[(Int32, Int32, Int32)] = []

  let html = @template.render_template_with_data(
    tpl,
    slots,
    @data.empty_store(),
    fields,
    Map([]),
    slot_offsets~,
    rendered_offsets~,
    slot_ranges~,
    rendered_ranges~,
  ).unwrap()

  let expected = "<!doctype html><html data-outer=\"o\"><body><main data-mid=\"m\"><article data-inner=\"i\"><p>Hello world</p></article></main></body></html>"
  assert_eq(html, expected)

  assert_eq(rendered_offsets.length(), 1)
  let (off_key, off_pos) = rendered_offsets[0]
  assert_eq(off_key, 1)
  assert_eq(html[off_pos:off_pos + 5].to_owned(), "Hello")

  assert_eq(rendered_ranges.length(), 1)
  let (rng_key, rng_start, rng_end) = rendered_ranges[0]
  assert_eq(rng_key, 7)
  assert_eq(html[rng_start:rng_end].to_owned(), "Hello")
}
