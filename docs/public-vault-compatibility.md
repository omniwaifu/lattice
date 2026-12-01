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
| Scalar tags and unlisted frontmatter keys | Rejected. The schema diagnostics include both scalar tags and keys such as `creation date` and `modification date`. These counts are diagnostics, not numbers of affected notes. |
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

Build the pinned CLI, make disposable checkouts at the revisions above, and run:

```sh
node scripts/evaluate-nested-vault.mjs /absolute/public-copy/docs /tmp/jimbrig-report
node scripts/evaluate-nested-vault.mjs /absolute/kepano-copy /tmp/kepano-report
```

The evaluator writes configuration and JSON/text reports outside the source tree.
It invokes only check and inventory, compares note hashes and verifies that no
output directory was created. Each report includes both flat and recursive
controls. It does not modify, publish or upload the notes. For successful emitted
nested pages and privacy/link isolation, run the synthetic
`scripts/check-recursive-collections.mjs` fixture.

The [recursive collection contract](recursive-collections.md) documents route
spelling, explicit opt-in, ambiguous links and remaining filesystem limitations.

### Verification

The final source passes `moon check --deny-warn` on JS, native, Wasm and
Wasm GC. Unit suites pass 1,738 tests on JS and 1,737 on each other target.
The pinned compiler is MoonBit `v1.0.0-rc1+3c0520448`, Moon `ccd306a`;
verification used Node `26.12.1`.

The CLI baseline workflows, native CLI workflows, supplied-text Wasm/JS parity
checks and browser workflows were exercised. The recursive fixture passes on
both JS and native. Chromium `153.0.8010.12` ran the browser checks with its
sandbox enabled, including worker rendering/search, wiki authoring/navigation,
no-JS pages and preview servers.

Broad verification exposed an unintended change to flat enumeration tie order;
sorting now applies only to recursive discovery. The failing tag-membership and
wiki-navigation fixtures pass after that correction. Older public-alias and
private-coverage expectations were updated to the new explicit contracts and
rerun successfully; local diagnostics may show unscanned paths, but emitted
artifacts still exclude them. These targeted reruns complete the interrupted
baseline/browser runs rather than concealing their initial failures.
