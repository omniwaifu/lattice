///|
test "manifest v2 render and parse roundtrip preserves exact 64-bit timestamps" {
  let manifest : @manifest.ManifestFile = {
    version: @manifest.MANIFEST_VERSION,
    entries: [
      {
        src: "content/posts/hello.md",
        mtime: 9223372036854775807L,
        out: "_site/posts/hello/index.html",
        targets: ["about", "contact"],
      },
      {
        src: "content/lattice.conf",
        mtime: -9223372036854775808L,
        out: "",
        targets: [],
      },
      {
        src: "content/😀/note.md",
        mtime: 1733616000123L,
        out: "_site/note\u001b/index.html",
        targets: ["a\b\u000c\n\r\t/\"\\"],
      },
    ],
  }

  let rendered = @manifest.render(manifest)
  // Exact 64-bit mtimes are serialized as JSON strings so Double-based JSON
  // decoders never lose precision across JS/native/Wasm.
  assert_true(rendered.contains("\"9223372036854775807\""))
  assert_true(rendered.contains("\"-9223372036854775808\""))

  let parsed = @manifest.parse(rendered)
  assert_eq(parsed.version, @manifest.MANIFEST_VERSION)
  assert_eq(parsed.entries.length(), 3)
  assert_eq(parsed.entries[0].src, "content/posts/hello.md")
  assert_eq(parsed.entries[0].mtime, 9223372036854775807L)
  assert_eq(parsed.entries[0].out, "_site/posts/hello/index.html")
  assert_eq(parsed.entries[0].targets, ["about", "contact"])
  assert_eq(parsed.entries[1].mtime, -9223372036854775808L)
  assert_eq(parsed.entries[1].targets.length(), 0)
  assert_eq(parsed.entries[2].src, "content/😀/note.md")
  assert_eq(parsed.entries[2].mtime, 1733616000123L)
  assert_eq(parsed.entries[2].out, "_site/note\u001b/index.html")
  assert_eq(parsed.entries[2].targets, ["a\b\u000c\n\r\t/\"\\"])
}

///|
test "manifest v2 accepts standard JSON key order, unicode escapes, and omitted targets" {
  let source = "{\"entries\":[{\"out\":\"out/index.html\",\"mtime\":\"-1000\",\"src\":\"a\\u002fb.md\"}],\"version\":2}"
  let parsed = @manifest.parse(source)
  assert_eq(parsed.version, 2)
  assert_eq(parsed.entries.length(), 1)
  assert_eq(parsed.entries[0].src, "a/b.md")
  assert_eq(parsed.entries[0].mtime, -1000L)
  assert_eq(parsed.entries[0].out, "out/index.html")
  assert_eq(parsed.entries[0].targets, [])
}

///|
test "manifest render omits targets key when targets array is empty" {
  let rendered = @manifest.render({
    version: @manifest.MANIFEST_VERSION,
    entries: [{ src: "a.md", mtime: 1L, out: "out/a/index.html", targets: [], }],
  })
  assert_false(rendered.contains("\"targets\""))
}

///|
test "manifest v2 rejects numeric mtime, overflow, unknown fields, and malformed JSON" {
  for
    bad in [
      "{\"version\":2,\"entries\":[{\"src\":\"a.md\",\"mtime\":1,\"out\":\"o\"}]}",
      "{\"version\":2,\"entries\":[{\"src\":\"a.md\",\"mtime\":\"9223372036854775808\",\"out\":\"o\"}]}",
      "{\"version\":2,\"entries\":[{\"src\":\"a.md\",\"mtime\":\"-9223372036854775809\",\"out\":\"o\"}]}",
      "{\"version\":2,\"entries\":[{\"src\":\"a.md\",\"mtime\":\"not-a-num\",\"out\":\"o\"}]}",
      "{\"version\":4294967297,\"entries\":[]}", "{\"version\":2.5,\"entries\":[]}",
      "{\"version\":\"2\",\"entries\":[]}", "{\"version\":2,\"entries\":[],\"extra\":1}",
      "{\"version\":2,\"entries\":[{\"mtime\":\"1\",\"out\":\"o\"}]}", "{\"version\":2,\"entries\":[{\"src\":\"a.md\",\"out\":\"o\"}]}",
      "{\"version\":2,\"entries\":[{\"src\":\"a.md\",\"mtime\":\"1\"}]}", "{\"version\":2,\"entries\":[{\"src\":123,\"mtime\":\"1\",\"out\":\"o\"}]}",
      "{\"version\":2,\"entries\":[{\"src\":\"a.md\",\"mtime\":\"1\",\"out\":\"o\",\"targets\":[1]}]}",
      "{\"version\":2,\"entries\":[{\"src\":\"a.md\",\"mtime\":\"1\",\"out\":\"o\",\"extra\":1}]}",
      "not json", "{\"version\":2,\"entries\":[]} trailing",
    ] {
    let rejected = try {
      ignore(@manifest.parse(bad))
      false
    } catch {
      @manifest.ParseError(_) => true
    }
    assert_true(rejected, msg=bad)
  }
}
