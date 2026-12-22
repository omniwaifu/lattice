# Audit ordinary local Markdown links

```sh
lattice check
lattice check --format json
lattice build --strict-local-links
```

`check` validates link destinations parsed by Lattice’s Markdown renderer against
the complete publication plan, and writes nothing. `check --no-local-links` skips
this audit and keeps every other check, except with an explicit `--audience`,
where the audit always runs so an export cannot link into an excluded note.
`--local-links` is still accepted and changes nothing. Ordinary `build` publishes such links without auditing them,
as it does broken wikilinks. A strict build rejects errors before writing
output, cache or manifest. Strict builds prepare every page even with a warm
cache; the option also applies to watch rebuilds. It can be combined with
`--strict-wikilinks`.

Earlier versions ran this audit only with `check --local-links`. A vault whose
`check` passed then can now fail with `E014` for a link that never reached a
page. Fix the link, or pass `--no-local-links` until you can.

Ordinary URLs resolve from the published page, not its Markdown file. From
`/notes/source/`, `../target/#details` means `/notes/target/#details`. Directory
destinations map to `index.html`; explicit file
URLs must name a planned file or the explicitly retained default stylesheet.
Other pre-existing output files are not accepted as current publication. Query strings do not change the file checked.

If `base_url` is `https://example.test/wiki` or `/wiki`, relative URLs resolve from
`/wiki/notes/source/`, and a root-relative link must include `/wiki/`.
`/notes/target/` is outside that publication and produces an error. Percent-encoded
UTF-8 path segments and fragments are decoded once; dot segments are normalized.
Repeated path separators, encoded separators, backslashes, control characters and malformed escapes are
rejected rather than guessing hosting-specific behavior. Fragment-only URLs
refer to the source's canonical published page. Lattice adds the configured
mount to generated wikilinks, Markdown source links and attachment embeds,
and to generated navigation: `{{nav_links}}`, collection indexes, archives,
tag pages, pagination, backlinks, related notes, local graphs and the
`{{prev_page}}`, `{{next_page}}`, `{{prev_post_url}}` and `{{next_post_url}}`
slots. Templates add it to their own root links with `{{base_path}}`. JSON
indexes and graph data keep publication-relative URLs; the wiki reader resolves
them below the site root named by its search form's `data-site-root`.
For example, `[End](end.md)` can publish as `/wiki/notes/end/`. Same-page
fragments such as `#here` remain local. A published custom `404.md` participates
in the audit at `/404.html`.

For `.html` and `.htm` destinations, a nonempty fragment must exist in the final HTML,
including template IDs. Draft destinations are absent unless `--drafts` includes
them. If generated output or a static asset replaces a page, the replacement
owns the destination: a heading in the hidden Markdown body is insufficient.
Replaced source pages and hidden drafts are not audited. Other published sources
are audited even when a custom template omits a referring block.

Local asset links check file existence, but fragments inside PDF, SVG or other
non-HTML assets are not interpreted. Explicit schemes (including same-origin
`https:` links), protocol-relative URLs, raw HTML links and shortcode bodies
are outside this audit. Image destinations are Markdown images and the `src` of
the built-in `image`, `figure` and `video` shortcodes. They keep their literal
URL, even if a link to the same `.md` path resolves to an authored page, so below
a base path a root-relative `src` must include it. Images are audited like
links in every mode: an image the published page cannot load is an error, as is
one outside the configured base path, such as `/static/plot.png` on a site at
`/wiki`. The diagnostic says why. The file may be missing from the vault. It may
exist but lie outside `static_dir`, or be left out by `static_allowlist`, so it
never ships. Or it may ship under a different URL. A relative image is looked up
from the note's folder, as Obsidian does, and a root-relative one in the content
directory. If nothing is there, the same path is tried in `static_dir`, so
`/map.png` is answered with `/static/map.png`. Only file existence is read; nothing is copied or fetched, and
ordinary `build` still publishes without the audit. The audit does not crawl the network,
follow redirects, validate external availability, infer source renames, or check
extra aliases of a page's canonical route. Custom HTML `<base>` elements are
reported as unsupported when a page has local links.

One scheme spelling is reported: an `http:` or `https:` URL without `//` after
the colon, such as `https:/github.com/owner/repo`. Obsidian opens it, but a
browser treats it as a path on a site served over the same scheme, so the
published link goes nowhere. The diagnostic suggests `https://github.com/owner/repo`;
the link is published as written and never fetched. Other schemes, such as
`mailto:` or `file:/`, are not audited.

Diagnostics use `E014` / JSON kind `broken_local_link`, with the source file and
exact destination. A line/column is supplied when that spelling has one source
location, or when link text repeats its destination (`[https:/x](https:/x)`) and
the destination itself has one; other repeated spellings conservatively omit the
position. Repeated links
to the same destination within a note produce one diagnostic. Run
`lattice explain E014` for a reminder of the URL contract.

## Links to Markdown sources

Every build, not only an audited one, publishes a link written as a path to
another Markdown source as that page's URL, the way Obsidian and GitHub resolve
it. From `Guides/setup.md` in a `notes` collection, `[Install](install.md#linux)`
and `[Install](./install.md#linux)` both become `/notes/guides/install/#linux`,
and `[Tips](Linux%20Tips.md)` names `Guides/Linux Tips.md`.

- The path is relative to the linking Markdown file, may be percent-encoded, and
  must name, with the exact filename spelling, a source that this build publishes.
- The fragment is kept as written, so the audit checks it against the target
  page's heading IDs, which Lattice derives from heading text (`## Linux setup`
  is `#linux-setup`), and their [GitHub-style aliases](#github-style-heading-fragments).
- Root-relative paths, URLs with a scheme or a query, and paths to missing,
  draft or excluded sources are left as written. The audit reports them as
  destinations outside the publication plan. Under `--audience public`, a link
  to a private note is therefore an error rather than a published link.
- Rewritten links use the same root-relative page URLs as wikilinks.
- A rewritten link is a link between notes, like the equivalent wikilink. It
  appears in the target's backlinks (quoting the block that holds it), in
  `graph.json`, the map and the local graph, and in the content index's `links`.
  A note that links another as both `[[Setup Guide]]` and `[Setup](Setup%20Guide.md)`
  has one edge and one backlink to it. Links that stay as written, such as links
  to drafts, excluded or private notes, add none of these.

Before this, such links were published unchanged and never reached a page,
because Markdown sources are not published files.

This is publication validation, not an atomic filesystem replacement guarantee.
The [build safety limits](build-safety.md) still apply to I/O failures.

## GitHub-style heading fragments

Notes written for GitHub often link a heading by GitHub's fragment, which keeps
punctuation runs as separate hyphens and drops the punctuation itself:
`#vuejs` for `### Vue.js` and `#feedback--alert--notification` for
`### Feedback / Alert / Notification`. Lattice's IDs for those headings are
`vue-js` and `feedback-alert-notification`, and they do not change. A heading
whose GitHub fragment differs also carries that fragment as an alias, an empty
element at the start of the heading:

```html
<h3 id="vue-js"><span id="vuejs"></span>Vue.js</h3>
```

Browsers, the bundled reader and the local link audit treat `#vuejs` like any
other ID on the page. The table of contents, section permalinks, wikilink
headings (`[[Note#Vue.js]]`), the content index's heading catalog and search
passages keep using the canonical ID; inventory lists both as fragments.

An alias is added only when it names one heading and nothing else on the page:

- no other heading has the same GitHub fragment, so `## Vue.js` twice gets none
  (GitHub's numbered `-1` suffixes are not reproduced);
- it is not a heading ID, a footnote ID, `top`, or an `id` or `name` that the
  page template or its layouts write;
- it does not appear quoted or after `=` anywhere in the note, which covers
  authored HTML IDs;
- Lattice knows the heading's whole GitHub fragment. Text, code, emphasis and
  link text read the same there, and a bare `&` is dropped like other
  punctuation (`## Tips & Tricks` is `#tips--tricks`). Non-ASCII characters,
  which GitHub keeps or drops case by case, character references such as
  `&amp;`, images, wikilinks, HTML, math and footnote references are unknown, so
  such a heading gets no alias;
- no heading with an unknown part could have the same GitHub fragment: with
  `## Vue.js` and `## Vue.js—`, the second may be `#vuejs` on GitHub, so
  neither gets one, while `## Café` does not stop `## Vue.js` from getting
  `#vuejs`.

A page template that builds an `id` or `name` from a slot, such as
`id="note-{{title}}"`, has IDs Lattice cannot know, so pages using it get no
aliases; the audit then reports their GitHub-style links. IDs inside raw HTML
that a slot value inserts are not checked. Pages without such headings render
exactly as before.

