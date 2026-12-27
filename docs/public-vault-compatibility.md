# Public Obsidian vault compatibility pass

## Baseline before recursive collections

Read-only `lattice check` and `lattice inventory` were run against a disposable
checkout of [Jim Briggs's public vault](https://github.com/jimbrig/obsidian_published/tree/0865fce060307cb6aadd041d88e29c864a62e8ef).
All 110 Markdown files under `docs/` were left unchanged. The fixture used
optional string title/author and an optional string-array tags field, accepted
body-only notes, and pointed data and output outside the vault. Nothing was
published.

| Case | Result |
| --- | --- |
| One collection rooted at `docs/` | Inventory planned four authored pages and reported itself ready, with warnings for unresolved links. Strict check rejected seven broken links, but neither diagnosed omission of the other 106 notes. |
| Explicit collection per directory (26) | Check reported 28 duplicate-slug diagnostics, 144 schema diagnostics, 81 dangling-tag diagnostics, and 20 broken-wikilink diagnostics. Inventory was not ready. There were 26 files named `index.md`; other duplicate basenames also occurred. |
| Scalar tags and unlisted frontmatter keys | Rejected. The schema diagnostics include both scalar tags and keys such as `creation date` and `modification date`. These counts are diagnostics, not numbers of affected notes. Since this report, scalar tags read as one-item lists. |
| Folder-qualified wikilinks | Rejected when the target is absent from the flat index. The fixture also checks that `[[folder/note]]` does not accidentally resolve to `folder-note.md`. |
| Unicode and reserved filename punctuation | A separate synthetic regression verifies check, planned output and emitted links for an emoji filename with `%` and a filename with `#`. `#` still introduces a heading fragment in wikilink syntax. |

This is not a successful full build or a retrieval benchmark. It does not
establish support for block references, transclusions, sized embeds, or
case-insensitive Unicode lookup. The largest observed admission issue is
non-recursive discovery combined with a flat slug namespace. Report the
omission explicitly before enabling recursive collection discovery by default.

## Recursive follow-up — 2026-11-30

The same Jim Briggs revision and all 110 original Markdown files were rerun
unchanged, using one collection with `recursive = true`. The schema remains
`title:Optional[String],author:Optional[String],tags:Optional[Array[String]]`,
with `allow_missing_frontmatter = true`. No schema was loosened and no corpus
output was built. Source hashes before and after the commands match.

| Discovery mode | Discovered | Final planned pages | Notes rejected by strict check | Unscanned notes | Coverage warnings |
| --- | ---: | ---: | ---: | ---: | ---: |
| Flat (control) | 4 | 4 | 1 | 106 | 24 |
| Recursive | 110 | 0 | 64 | 0 | 0 |

The flat control still has seven broken-link diagnostics on one planned page:
ordinary inventory follows build's warning policy, while check rejects those
links. Planned and check-rejected counts therefore overlap in that row.

The recursive vault has **64 notes with check errors and 46 without reported
check errors**, accounting for all 110. Its 144 schema, 81 dangling-tag and 22
broken-wikilink diagnostics are diagnostics, not distinct notes. There are no
duplicate-slug diagnostics; all 26 `index.md` files have distinct source routes.
Inventory rejects the whole plan, so zero pages are finally planned or published.
The other 46 notes are blocked by the vault-level validation gate, not certified
as independently buildable: final-output audits need a complete successful plan.

The [per-note accounting](evaluations/nested-public-vaults.json) records every
relative Markdown path, status and diagnostic kinds, plus the source-set hash.
It contains only metadata from these public repositories, never private notes.

### Second public vault and a diagnostic mismatch

A disposable copy of [Kepano's public Obsidian vault at
473697347a0eaac790a6596229c741b3915f3b77](https://github.com/kepano/kepano-obsidian/tree/473697347a0eaac790a6596229c741b3915f3b77)
contains 103 Markdown files. The same schema and read-only commands discovered
all 103 recursively. After the fix below, strict check explicitly rejects 102;
one has no reported check errors but is blocked by the vault gate. Zero final
pages are planned and zero notes are unaccounted for. The flat control discovers
and plans only its one root note, with nine coverage warnings for its boundaries.

The first recursive run reported 69 rejected notes and left 34 without reported
errors. Its category pages contain `![[Books.base]]` and similar unsupported
Obsidian database embeds. Existing validation rejected those embeds in otherwise
valid vaults, but unrelated schema errors suppressed the entire final asset audit.
Consequently many category notes looked clean in check's per-file report.

The builder now reports intrinsically unsupported embed syntax even when
preparation fails elsewhere. It still waits for a complete plan to test supported
image assets' existence and final ownership. The second vault now reports 61
additional unsupported-embed diagnostics (393 schema, 21 dangling-tag and 72 total
broken-wikilink diagnostics). No database rendering, transclusion support or
schema relaxation was added. The original 110-note corpus gains one unsupported
embed diagnostic without changing its 64 rejected-note count.

A synthetic CLI regression combines an unrelated invalid title, a real
`![[Books.base#Favorites]]` and a code-span lookalike. Before the fix it fails
because check returns zero embed diagnostics; afterward check and inventory each
report exactly the real unsupported embed at its source line. Failed build
preserves existing output.

### Reproduce without publication

Make disposable checkouts at the revisions above. From the Lattice repository
root, build the JS CLI and run the evaluator against the copies.

```sh
moon build cmd/main --target js --deny-warn
node scripts/evaluate-nested-vault.mjs /absolute/public-copy/docs /tmp/jimbrig-report
node scripts/evaluate-nested-vault.mjs /absolute/kepano-copy /tmp/kepano-report
```

The evaluator runs only `check` and `inventory`. Give it a dedicated report
directory outside the corpus. It writes its own `site.cfg` and `collections.cfg`
there, so it refuses the corpus's parent directory and linked report files.
It compares Markdown paths and hashes before and after and checks that no site
output directory was created. Set
`LATTICE_NATIVE_CLI` to the native executable to run the same evaluation with it.

Each mode in `accounting.json` records how the evaluator counted `discovered` notes.

- With `discoveryBasis: "inventory"`, the distinct page sources in the ready
  inventory must exactly match the scanned Markdown paths for that mode.
  `excluded` counts sources with no planned page, such as drafts. A planned page
  can still have `checkRejected: true` because check applies stricter link rules.
- With `discoveryBasis: "filesystem"`, a blocked inventory has no entries.
  The count covers the files in scope on disk, without claiming that the CLI
  read every file. Notes without their own check errors are blocked by the
  vault's errors. No pages are counted as planned or excluded.

The text reports are for reading. The evaluator uses the JSON diagnostics for
accounting. The [historical report](evaluations/nested-public-vaults.json)
retains its original counts and format. The synthetic
`scripts/check-nested-vault-evaluator.mjs` fixture covers both modes. For
publication and link isolation, run `scripts/check-recursive-collections.mjs`.

The [recursive collection contract](recursive-collections.md) documents route
spelling, explicit opt-in, ambiguous links and remaining filesystem limitations.

### Verification

The final source passes `moon check --deny-warn` on JS, native, Wasm and
Wasm GC. Unit suites pass 1,738 tests on JS and 1,737 on each other target.
The compiler pinned at the time was MoonBit `v1.0.0-rc1+3c0520448`, Moon `ccd306a`;
verification used Node `26.12.1`.

The CLI baseline workflows, native CLI workflows, supplied-text Wasm/JS parity
checks and browser workflows were exercised. The recursive fixture passes on
both JS and native. Chromium `153.0.8010.12` ran the browser checks with its
sandbox enabled, including worker rendering/search, wiki authoring/navigation,
no-JS pages and preview servers.

Broad verification exposed an unintended change to flat enumeration tie order;
that release limited sorting to recursive discovery. Current flat discovery uses
explicit lexical filename order across targets, as described in [tags](tags.md). The failing tag-membership and
wiki-navigation fixtures pass after that correction. Older public-alias and
private-coverage expectations were updated to the new explicit contracts and
rerun successfully; local diagnostics may show unscanned paths, but emitted
artifacts still exclude them. These targeted reruns complete the interrupted
baseline/browser runs rather than concealing their initial failures.

## Declared schemas and a first full build — 2026-12-05

The same two revisions were rerun. The per-note
[accounting](evaluations/nested-public-vaults.json) remains the 2026-11-30
baseline; the counts below come from local reports outside the repository.

### Two defects and one schema gap

- **Echoed diagnostics.** The tag catalog admits only notes that pass their own
  schema, so every schema-rejected note also reported its own valid tags as
  dangling. A scalar `tags` value was reported twice. With the unchanged minimal
  schema, dangling-tag diagnostics fall from 81 to 0 (Jim Briggs) and 21 to 0
  (Kepano); Jim Briggs's schema diagnostics fall from 144 to 141. Rejected-note
  counts are unchanged (64 and 102) because every echoed note had a real error.
- **Silently wrong tag routes.** Tag slugs kept `#`, `?` and `%`. Fifty-one Jim
  Briggs notes write tags such as `"#note"`, which link to `/tags/#note/`: the
  browser requests `/tags/` and treats the rest as a fragment. In a synthetic
  reproduction, `check` passed and `build` succeeded. A leading `#` is now
  dropped, as in Obsidian, and URL delimiters become hyphens per segment
  ([tag URLs](tags.md#tag-urls)).
- **Undeclarable keys.** Schema field names could not contain spaces, so 102
  `creation date`/`modification date` diagnostics could not be resolved in
  configuration. Field names may now contain spaces ([schema syntax](schema-syntax.md)).

### Jim Briggs with a declared schema

The schema an author of this vault would write declares its own keys:
`title`, `author`, `tags`, `creation date`, `modification date`, `Date`, `Tags`
and `Author`, all optional. Check-rejected notes fall from 64 to 17: three
scalar `tags: "#note"` values and fourteen notes with only wikilink diagnostics.
Ordinary build reports missing targets as warnings, but ambiguous links and
unsupported embeds remain errors. Five notes therefore block inventory: the three
scalar tags, `Changelog.md` (`[[index]]` and a basename present in two folders)
and one PDF embed.

On a second disposable copy, the minimal author edits for those five notes
change seven lines: bracket three tag values, qualify three links and turn the PDF
embed into a link. That completes the plan and exposes a second wave: final asset
validation reports nine image embeds in five more notes as missing,
because attachments resolve only inside `static_dir`. An absolute `static_dir`
was accepted without complaint and still reported every attachment missing; the
setting is relative to the content directory, and an absolute value is now a
configuration error. With `static_dir = _assets`,
inventory is ready and build plans
and emits all **110 notes**, 6 attachments and 35 generated pages, with 19
broken-wikilink warnings. The 107 rendered tag links all resolve. The output was
built and audited locally and is not published or kept in the repository.

### What a clean build still gets wrong

An audit of the 1,542 internal `href`/`src` references in that output found 125
that do not resolve. Ordinary `check` and `build` report none of them.

| Cause | References | Diagnosed by |
| --- | ---: | --- |
| Links to Markdown source paths, such as `[note](note.md)` | 110 | `check --local-links` (since fixed: published as page URLs) |
| GitHub-style heading fragments, such as `#vuejs` for `Vue.js` (Lattice: `vue-js`) | 5 | `check --local-links` (since resolved by heading aliases) |
| A fragment naming a heading that was since renamed | 1 | `check --local-links` |
| A URL with an ambiguous colon in its first segment | 1 | `check --local-links` |
| Relative Markdown images present in the vault but outside `static_dir` | 2 | `check` (since this report) |
| Relative Markdown images whose files are missing from the vault | 5 | `check` (since this report) |
| A malformed `https:/host/path`, which browsers resolve on the site's own origin | 1 | `check` (since this report) |

Since this report, `check` runs the link audit by default, and it audits image
destinations in every mode. It says whether an image is missing from the vault,
outside `static_dir` or `static_allowlist`, or published under another URL
([local links](local-links.md)).

Builds now publish a link to a Markdown source as that page's URL
([local links](local-links.md#links-to-markdown-sources)). Rebuilt with
`title_fallback = filename`, the same copy plans the same 153 files, and
`check --local-links` falls from 117 diagnostics to 8: the six fragments, the
ambiguous colon, and one link to `010-PROGRAMMING.md`, a note that is not in
the vault. The audit of emitted output finds 3 unresolved `href` values instead
of 112, each an authoring mistake, plus the 7 image references above:
`[R-Universe]([https://github.com/r-universe)` has a stray `[` in its
destination, `[pointblank](https:/github.com/rich-iannone/pointblank)` lacks a
slash, and the `010-PROGRAMMING.md` link names a note outside the vault. `check`
reported the first and last. The second opens GitHub from Obsidian, whose pages
are not served over `https:`, but on the published site it resolves to
`/github.com/rich-iannone/pointblank` on the site's own origin. `check` now
reports it at `R/Data Validation Packages in R.md:12` and suggests
`https://github.com/rich-iannone/pointblank`, so the audit lists 9 links and
`check` 28 diagnostics in all, with the 19 broken wikilinks. Inventory and build
output are unchanged.

Headings now also carry [GitHub-style aliases](local-links.md#github-style-heading-fragments),
so the five GitHub-style fragments in `R/R Shiny Packages.md` resolve and the
audit reports five fewer links; the renamed `#r-core-manuals` heading is still
reported. The same build adds 25 aliases on 16 pages. Pages and the rendered
HTML in the feeds differ only by those empty elements, inventory lists the 25
new fragments, and the search index, content index and `graph.json` are
unchanged.

Those Markdown links also count in backlinks and `graph.json`, like the
equivalent wikilinks. Most come from generated folder `index.md` notes that list
their folder's notes. The same build has 171 graph edges instead of 62 and no
isolated notes instead of 67; 71 pages gain a backlinks section. Inventory plans
the same files with the same status, and `check` output is unchanged.

Every one of the 110 pages is titled `Untitled`: in `<title>`, page lists, tag
pages, feeds, the search index and `graph.json`, so the published map labels
every node the same way. None of these notes declares `title`; Obsidian displays
the filename instead.

With the opt-in `title_fallback = filename` ([missing titles](collections.md#missing-titles)),
the same build has no `Untitled` text in any output file and 96 distinct titles
for 110 pages. `check`, `check --local-links` and `inventory` print byte-identical
JSON with and without the option, and the link audit above is unchanged. Twelve
titles repeat. In 11 folders, a generated `index.md` whose own heading is the
folder name sits beside a note named after the folder: `Docker/index.md` and
`Docker/Docker.md` both display `Docker`, where Obsidian shows `index` and
`Docker`. The rest are copies: `Web Browsers/` exists under both `Tools/` and
`Developer Tools/`, and `Google Cloud Setup Notes.md` under both `GCP/` and
`Cloud/`. The built-in layout shows each note's own heading on the page, so the
filename appears only in `<title>`, lists, feeds, search and the map. Lists that
name another note, and the map, now add the folder to these twelve titles
([duplicate titles](collections.md#duplicate-titles)) without renaming them or
moving their URLs.

### Kepano with a declared schema

A generated schema declares the 53 observed properties plus `title`, all
optional. Most of the vault fits one type per property: `author` is a list in
every note, and most apparent mixtures are an empty property beside one real
type. Of the 123 remaining schema diagnostics, 113 come from `Templates/`, which
holds Obsidian template files with `{{date}}` placeholders rather than notes. The
61 unsupported `![[*.base]]` embeds (Obsidian Bases) block the vault
independently. Two parser edges also appear: an unquoted `2023-09-12` must be
declared `Date` (a `String` field rejects it), and a 13-digit ISBN fails `Int`
and `Float` but passes as `String`. Since this report, `Int` covers the signed
64-bit range: an unquoted ISBN is a number, so it passes as `Int`, and a
`String` field needs it quoted.

Rerun with `exclude = Templates` on the same copy, check discovers 51 of the 103
notes and reports 61 diagnostics instead of 195. The 134 that disappear are
exactly the `Templates/` ones (113 schema errors and 21 broken links), and none
is new. The corpus is unchanged. Inventory is still not ready, because the
remaining errors block the vault, so neither run lists inventory rows; the
synthetic `scripts/check-collection-exclude.mjs` covers the excluded rows.

### Support table

| Behavior | Status |
| --- | --- |
| Recursive folders, duplicate `index.md`, qualified links | Supported |
| Obsidian property names with spaces | Supported in schema declarations |
| `#`-prefixed frontmatter tags; `?`, `%`, `#` in tags | Supported; normalized routes |
| Scalar `tags: foo` | Read as `[foo]` in the configured tags field; never split on commas |
| Scalar values in other list properties | Rejected with a clear error |
| Inline `#tags` in the body | Kept as text; only frontmatter tags make tag pages |
| Ambiguous bare links, `.base`/PDF embeds | Rejected with a clear error |
| `%%comments%%` | Removed before parsing; never published |
| Block references `[[note#^id]]`, nested `[[note#A#B]]` | Supported; checked like heading fragments |
| `==highlights==`, `![[image.png\|300]]` sizing and alt text | Supported |
| Note embeds `![[note]]`, `#Heading`, `#^id` | Supported; boundary, drafts and cycles checked |
| Template folders inside a collection root | Supported with `exclude = Templates`; listed as excluded by inventory |
| Links to `.md` source paths | Published as page URLs; missing sources stay as written |
| Mismatched fragments, links to missing notes | Reported by `check`; ordinary `build` publishes them |
| Markdown images that will not ship: missing, outside `static_dir`, left out of `static_allowlist` | Reported by `check`; ordinary `build` publishes them |
| Notes without a `title` property | `Untitled`, or the filename with `title_fallback = filename` |

Reproduce a declared-schema run with the evaluator's optional schema argument:

```sh
node scripts/evaluate-nested-vault.mjs /absolute/public-copy/docs /tmp/report \
  --schema 'title:Optional[String],creation date:Optional[String],Date:Optional[Date]'
```
