# Nested vault collections

Opt in per collection; existing collections remain flat:

```ini
[notes]
dir = ./content
recursive = true
schema = title:Optional[String],author:Optional[String],tags:Optional[Array[String]]
```

The same boolean works in inline `[[collections]]` declarations. Invalid values
are rejected. This does not change frontmatter requirements or schema constraints;
body-only Markdown still requires `allow_missing_frontmatter = true`.

## Excluding folders

Vaults keep files that are not notes beside notes. Obsidian's `Templates/`
folder holds placeholders such as `{{date}}` that fail any schema. Leave such
folders out with `exclude`:

```ini
[notes]
dir = ./vault
recursive = true
exclude = Templates, Archive/2019, Scratch.md
schema = title:Optional[String],tags:Optional[Array[String]]
```

Each entry is a folder or file relative to `dir`, matched by whole path segments
as spelled on disk: `Templates` excludes `Templates/Daily.md` but not
`Templates.md` or `Templates 2/`. A trailing slash is accepted. There are no
wildcards. Entries that start with `/`, contain `\`, or have an empty, `.` or
`..` segment are configuration errors. The same key works in inline
`[[collections]]` declarations and in flat collections, where it can name files.

The excluding collection never reads these files or uses them for validation,
links, tags, aliases or publication. The public audience retains their discovered
paths and routes to reject references even if a redirect occupies the route.
Inventory still lists each excluded Markdown file with status `excluded` and the
reason `excluded by the collection's exclude setting`, so nothing leaves the plan
without a trace. A configured exclusion is deliberate, so it does not produce a
source coverage warning.

For a collection rooted at the content directory, an excluded top-level file is
not picked up as a root page either. Exclusion applies to the collection only:
a folder that is also the configured `standalone_dir` still publishes its pages
as standalone pages, and excluding it there stops them from also appearing as
collection notes.

## Routes and links

A collection named `notes` preserves its top-level URL:
`top.md` still produces `/notes/top/index.html`. Nested sources keep normalized
directory segments: `a/index.md` and `b/index.md` produce
`/notes/a/index/index.html` and `/notes/b/index/index.html`. An authored
`index.md` remains a note, not an implicit folder landing page. With
`title_fallback = filename`, a nested `index.md` without a title displays its
folder's name; see [missing titles](collections.md#missing-titles).

Use `[[a/index]]` or `[[a/index.md#Heading]]` relative to the collection root.
Each path segment uses the existing filename normalization; folder extensions
are preserved. `[[notes/a/index]]` includes the collection name explicitly.
Bare `[[unique]]` works when exactly one selected note owns that basename.
Two different notes named `index.md` make `[[index]]` ambiguous, even when one
is at the collection root. Use `[[notes/index]]` for that root note.

Ambiguous wiki targets are errors in check, inventory **and ordinary build**
(`broken_wikilink` / `E004`), without selecting a traversal-order winner.
Ordinary missing targets retain build's existing warning policy. Use
`build --strict-wikilinks` to reject missing page and heading targets as well.
Aliases, tags, backlinks and output generation use the selected source catalog.
The internal link index retains canonical identities and separately marks
ambiguous shortcuts so those shortcuts cannot erase canonical source ownership.

This milestone supports one recursive collection end to end. Existing global
canonical slug conflict checks still apply across collections. Do not configure
overlapping roots to import the same notes twice. Normalization collisions such
as `a b.md` and `a_b.md` remain errors; recursion is not a schema exemption or a
way to disambiguate filenames that normalize identically.

## Coverage and public selection

Check JSON has an additive `warnings` array when source boundaries are
uninspected. Its `source_coverage` code, path and message match inventory
diagnostics. These warnings do not read unconfigured child directories or claim
to count their notes. Inventory readiness continues to mean the selected plan
can be prepared, not that every note in an arbitrary vault was included.
Configured static/data/template roots are not assumed to be note collections.

Explicit private exports retain `private_source_coverage` for compatibility,
also exposed in check's warnings. Recursive collection roots no longer report
their children as unscanned. Standalone and automatic root discovery remain flat.

With `--audience public`, selection precedes recursive basename and alias
registration. An excluded private note cannot make a public basename ambiguous,
veto its selected wiki target or enter typo suggestions. A reference without a
selected target still fails. Direct local URL audits continue to reject excluded
source routes even if a static asset or redirect occupies that destination.
Inventory and diagnostics are local audit artifacts and can contain excluded
source paths; they must not be deployed as site content.

## Filesystem and publication limits

Recursive discovery is sorted and bounded to 64 directory levels. Read failures or deeper
trees reject preparation. The portable filesystem API follows directory links
and does not provide lstat/realpath containment checks; use a trusted, stable
source tree without links outside its intended boundary. All Markdown filenames,
including dot-prefixed names within the configured collection, are candidates.

Check and inventory write no output. Validation errors block the entire build;
individually valid notes in that vault are not partially published. Existing
output and cache remain unchanged on preparation failure. See
[build safety](build-safety.md) for publication I/O and stale-output limits.

The synthetic CLI regression is `node scripts/check-recursive-collections.mjs`.
It covers folder omission parity, distinct index routes, qualified and ambiguous
links, top-level route preservation, public/private basename collisions, private
suggestion isolation and failed-build output preservation. The reliability
workflow runs it on JavaScript and native.
