<h1 align="center">lattice</h1>

<p align="center">
  <strong>A MoonBit static site generator with typed content models and runtime validation.</strong>
</p>

<p align="center">
  <a href="https://www.moonbitlang.com/2026-scc">2026 MoonBit Software Synthesis Challenge</a> ·
  <a href="https://github.com/omniwaifu/lattice">GitHub</a> ·
  <a href="docs/retrospective.md">Retrospective</a> ·
  <a href="docs/getting-started.md">Getting Started</a>
</p>

---

For exact index/HTML artifact comparison, see [publication pairing](docs/publication-pairing.md).

For editorial reading paths, see [author-selected related notes](docs/related-notes.md).

## How It Works

Lattice checks the structure of Markdown vaults before publication. It models
frontmatter and diagnostics with MoonBit types and validates authored content
at runtime during `check` and `build`.

1. Collect Markdown sources, apply audience selection and index page identities.
2. Validate frontmatter and references against the selected pages.
3. Render pages and generated indexes, snapshot static assets, and preflight
   the destination. A successful build then publishes the prepared files.

When a note fails validation, `check` sets it aside and audits links in the
remaining notes. Warning `W003` marks an incomplete audit.

Save notes, templates, data and configuration as UTF-8. If a text input has
invalid bytes, `check`, `inventory` and `build` report the file and line and
fail. An unreadable note stops discovery in that directory. Fix it and rerun
`check` to audit the remaining notes.

`check` reports a local image that would not load, saying whether the file is
missing, outside `static_dir` or `static_allowlist`, or published at another
URL. A custom `404.md` participates in link and image checks. Generated wikilinks
and Markdown source links include the path prefix from `base_url`; templates
add it to their own root links with `{{base_path}}`. See
[local links](docs/local-links.md) and [redirect routes](docs/build-safety.md#redirect-routes).

The page index supports forward references. Unresolved wikilinks are errors in `check`, but warnings in `build`, which still emits the page. Validation or generation errors leave existing output, cache, and manifest unchanged; a failed first build creates no output. Predictable destination conflicts are checked before writing. Publication itself is not atomic: disk-write failures or interruption can leave partial output, and stale files can remain. See [build safety](docs/build-safety.md) for the exact boundary.

### Structural Guarantees

These are content-validation diagnostics in lattice:

| Violation | What happens |
|-----------|-------------|
| Missing required frontmatter field | `ValidationError` — no prepared output is published |
| Frontmatter type mismatch (e.g., string where int expected) | `SchemaError` — no prepared output is published |
| Broken wikilink `[[target]]` to non-existent page | `BrokenWikilink` violation in `check`; warning in `build` |
| Collection schema constraint violated (bounds, enum, URL format) | Precise diagnostic with constraint and rejected value |
| Duplicate slug between collections/standalone/root | `DuplicateSlug` (E010) blocks publication, including conflicts with hidden drafts |
| Invalid template slot name | `TemplateSlotError` diagnostic |
| Data file missing required field | `DataError` — template never receives incomplete data |

The schema language supports domain constraints as type parameters:

```
schema = title:String(minlen=5,maxlen=80),
         date:Date(after=2020-01-01),
         status:Enum["active","archived","planned"],
         priority:Int(min=1,max=5),
         homepage:Url,
         tags:Optional[Array[String]]
```

A project with `priority: 0` or `status: completed` fails at validation — not at render time, not at reader time.

## Editorial conventions

Opt in to `require_image_alt = true` to make `check` and `build` reject Markdown
images without descriptive alt text and whitespace-only alt values in built-in
image/figure shortcodes. Intentional decorative images can use the
existing image shortcode with explicit `alt=""`. See [editorial checks](docs/editorial-checks.md)
for the supported scope; raw HTML and templates are not audited.

## Quick Start

For a connected note library with shared navigation and local section search, use
the [wiki starter](docs/wiki-search-page.md#start-a-new-wiki). It creates a new
project from the existing reader, templates and a small typed sample collection.

To build without the MoonBit toolchain, [download a release](#download-a-release).
To build from source, first follow the [pinned installation instructions](docs/reliability-baseline.md#reproduce)
from the repository root. The supported source workflow uses the JavaScript target and Node; no globally installed `lattice` executable is needed.

### Download a release

Each tagged [GitHub release](https://github.com/omniwaifu/lattice/releases) has a
`lattice-<version>.tar.gz` archive and its checksum. The archive holds the CLI as
one Node module (`lattice.mjs`), the same CLI as a native Linux x86-64 executable
(`lattice-linux-x64`), the wiki reader and search runtime (`search/`), the
reader's templates, the source commit in `REVISION`, and `SHA256SUMS`. Neither
CLI needs the MoonBit toolchain. The native executable is built on Ubuntu 24.04
and needs a glibc at least that recent; on older Linux, macOS or Windows, run
`lattice.mjs` with Node.

```bash
sha256sum --check lattice-<version>.tar.gz.sha256
tar xzf lattice-<version>.tar.gz
export LATTICE_CLI="$PWD/lattice-<version>/lattice.mjs"
```

Then [scaffold a new site](#scaffold-a-new-site) and use the commands from there on;
the example site itself lives in the repository. An existing wiki site copies
`search/` to `content/static/search` in place of
[the asset packager](docs/wiki-search-page.md#add-the-reader-to-an-existing-site).
The archive does not include the wiki starter; create one from a checkout with
`scripts/create-wiki.mjs`.

Archives built after `v0.1.0-rc.4` include license files. Keep `LICENSE`,
`LICENSE-clap.txt` and `NOTICE` with the CLI when redistributing it. The reader
carries its own `search/LICENSE.txt` and `search/NOTICE.txt`. If your site uses a
[static allowlist](docs/static-allowlist.md), include both files alongside the
rest of the reader.

### Build from source

```bash
moon build cmd/main --target js --deny-warn
export LATTICE_CLI="$PWD/_build/js/debug/build/kurisu/lattice/cmd/main/main.js"
```

Keep this terminal open: the absolute `LATTICE_CLI` path continues to work after changing into your site directory.

### Check and build the example site

From the repository root:

```bash
node "$LATTICE_CLI" check ./example/content -o ./dist --config ./example/site.cfg &&
node "$LATTICE_CLI" build ./example/content -o ./dist --config ./example/site.cfg
```

`check` prepares and validates pages without writing output. Run it before `build` for strict wikilink validation; ordinary `build` treats broken wikilinks as warnings. For a single publication command that rejects unresolved wiki page and fragment targets, use `node "$LATTICE_CLI" build --strict-wikilinks`. This opt-in rebuilds all pages and validates links against the final prepared HTML before writing output; ordinary `build` keeps its warning policy. `check` remains the read-only lint workflow. Enable `wikilink_aliases = true` to declare [alternate names in frontmatter](docs/vault-workflows.md#alternate-note-names) for wikilinks without changing their published URLs. Links written as paths to Markdown sources, such as `[Setup](setup.md)`, publish as that page's URL and count as links between notes in backlinks and the graph. `check` also [audits ordinary local Markdown URLs](docs/local-links.md) against the publication plan; skip that with `check --no-local-links`, or reject the same errors at publication with `build --strict-local-links`. Nearby one-character page typos can include [valid wikilink suggestions](docs/link-suggestions.md), with labels and verified fragments preserved; choose a target and edit the source yourself.

### Scaffold a new site

Choose a destination that does not exist. From the repository root:

```bash
node "$LATTICE_CLI" init ../my-site
cd ../my-site
```

### Create and publish a new post

```bash
node "$LATTICE_CLI" new posts --name my-first-post
```

Edit `content/posts/my-first-post.md`, replacing its placeholders with your own writing. The [frontmatter example below](#frontmatter) is a complete replacement you can copy. Then validate and build from `my-site/`:

```bash
node "$LATTICE_CLI" check && node "$LATTICE_CLI" build
```

Preview the result over local HTTP:

```bash
python3 -m http.server 8000 --directory dist
```

Open `http://localhost:8000/posts/my-first-post/`. Stop the server with Ctrl+C. Repeat check and build after edits; this server does not rebuild. These commands only prepare local output and start a local preview, without deploying it.

The CLI reference below uses `lattice` as shorthand for an installed executable; from this source checkout, substitute `node "$LATTICE_CLI"`. For an editing preview with automatic rebuild and browser reload, run `node "$LATTICE_CLI" serve` and open `http://127.0.0.1:4321/`. The Node preview binds loopback only; stop it with Ctrl+C. The native preview also binds to loopback and serves the generated homepage at `/`.

String and enum stubs are quoted, including array members, so choices such as
`"true"`, `"42"`, or `"draft # review"` retain their text in YAML. Review placeholders
and run `lattice check` before publishing. Numeric placeholders use the declared
minimum, or zero capped by the maximum when no minimum is given; float values
retain a decimal point. References and date constraints can still require author
input.

## CLI Reference

```
lattice build   [content-dir] [-o <dir>] [options]   — build the site
lattice check   [content-dir] [-o <dir>] [options]   — validate/lint only (no output)
lattice serve   [content-dir] [-o <dir>] [options]   — dev server with live reload
lattice init    <name>                                — scaffold a new site
lattice new     <collection> --name <slug> [options]  — create content from schema
lattice stats   [content-dir] [options]               — print site statistics
lattice inventory [content-dir] [options]           — preview final files and exclusions (no writes)
lattice inventory-diff --before <json> --after <json> — compare planned HTML paths (no writes)
lattice explain <code>                                — describe an error code (e.g. E001)
```

| Flag | Description |
|------|-------------|
| `-c, --config <path>` | Override site config file |
| `--audience public\|private` | Select a public projection or local private export for build, check and inventory |
| `--fresh-output` | Build or inventory a fresh destination without generated cache and manifest |
| `--format text\|json` | Select the output format for check, inventory and inventory-diff |
| `--local-links` | Enable the ordinary local Markdown link audit in check (default) |
| `--collections <path>` | Override collections config file |
| `--drafts` | Include draft pages and their derived entries |
| `--watch` | Rebuild on file changes (polling) |
| `--watch-interval <ms>` | Positive integer polling interval in milliseconds (default 500) |
| `--force` | Ignore incremental cache, rebuild everything |
| `--strict-wikilinks` | Build only: reject broken wiki page/fragment targets before publishing; rebuild all pages |
| `--no-local-links` | Check only: skip the audit of ordinary local Markdown URLs against final publication output, which runs by default |
| `--previous-sitemap <file>` | Check only: report URLs in an old local sitemap or URL list that the site would [no longer serve](docs/build-safety.md#moving-an-existing-site) |
| `--strict-local-links` | Build only: reject broken ordinary local Markdown URLs before writing; rebuild all pages |
| `-p, --port <N>` | Dev server port from 1 to 65535 (default 4321) |
| `-o <dir>` | Output directory |

Defaults: `content-dir` → `./content`, config → `<content-dir>/lattice.conf`, output → config `output_dir` or `./dist`.
Each command takes at most one content directory. An extra argument, an unknown
option or `--option=value` is an error before anything is read or written; set
the output directory with `-o <dir>` (`--output-dir <dir>`), not a second path.

Filename-derived page slugs preserve Unicode and dots within names. Characters
like `#`, `%`, and `?` become hyphens, so they do not become URL delimiters. If
you published notes with those characters before, compare old and new inventories
and add redirects as needed. This does not change tag spelling or make literal
`#` usable in a wikilink page name; use the normalized slug or a configured alias.

Preview the final files of a forced build without publishing:

```bash
node "$LATTICE_CLI" inventory --format json
```

The [publication inventory](docs/publication-inventory.md) lists authored pages,
generated files, static assets and build metadata, with draft/overwrite exclusions.
It uses the build's preparation plan. It is not a privacy guarantee: vault metadata
such as `type: private` does not exclude a note, and static assets are
copied wholesale unless an explicit [`static_allowlist`](docs/static-allowlist.md)
selects exact files. Exclusions do not remove old output. Use `check` for strict wikilink validation before publishing. Compare two saved previews with [`inventory-diff`](docs/inventory-comparison.md) to review added and removed HTML paths without inferring renames.

For a release that cannot inherit stale files, use
[`build --fresh-output`](docs/fresh-output.md) with a new output directory.
It refuses existing or overlapping destinations and omits generated cache and
manifest files. Existing releases and deployed files remain untouched.

Opt in to [`--audience public`](docs/public-audience.md) to select only Markdown
sources explicitly marked `visibility: public`, before deriving pages or indexes.
It requires fresh output and an explicit static allowlist. Read the trusted-input
and reference-audit limits before using it with a mixed source tree.

By default, the reserved [`visibility` field](docs/publication-visibility.md) is a public-only
safety guard: absent/public keeps existing behavior, while private, invalid or
duplicate declarations block ordinary build, check and inventory. Draft flags
do not override this guard, and rejection
does not remove old published files or classify static attachments.

For a local plaintext memory export, [`--audience private`](docs/private-audience.md)
includes public/private/unlabelled sources, with drafts still separate. It requires
a fresh explicitly chosen destination, static allowlist and content index. It does
not provide access control, start a server or authorize deployment.

The bundled reader includes a [bounded local authored-link graph](docs/local-graph.md), with a static linked-list fallback,
and a [whole-publication physics map](docs/physics-map.md) with MoonBit simulation,
dragging, pinning, zoom/pan and note search at `/static/search/map.html`.

## Architecture

```
                    ┌─────────────────────────────────────────────┐
                    │             lattice build pipeline           │
                    └─────────────────────────────────────────────┘
                                        │
                   ┌────────────────────┼────────────────────┐
                   ▼                    ▼                    ▼
            ┌─────────────┐    ┌──────────────┐    ┌──────────────┐
            │   Sources    │    │   Checks     │    │   Output     │
            │  Collect &   │───▶│  Validate &  │───▶│  Render &    │
            │   Index      │    │  Resolve     │    │  Emit        │
            └─────────────┘    └──────────────┘    └──────────────┘
            • Walk sources       • Schema check       • Markdown → HTML
            • Parse frontmatter  • Wikilink resolve    • Template apply
            • Compute slugs      • Shortcode validate  • Write output
            • Build page index   • Backlink index      • Sitemap/RSS/robots
```

### Module overview (`src/` — 31 packages)

| Module | Responsibility |
|--------|---------------|
| `builder` | Publication planning, validation, file I/O and index generation |
| `files` | Strict UTF-8 input and directory listings |
| `frontmatter` | Frontmatter parser → typed `FrontmatterValue` ADT tree |
| `schema` | Schema ADTs and frontmatter validation with domain constraints |
| `wikilink` | `[[target]]` extraction and resolution against page index |
| `markdown` | Markdown parser/renderer with diagnostics |
| `note` | Render a supplied Markdown note and return its diagnostics |
| `template` | Template slot parser/renderer with typed slot and data-path checks |
| `html` | HTML document emitters from typed metadata |
| `collections` | Parser for typed collection and data-schema definitions |
| `config` | Site config parser with typed parse/validation errors |
| `data` | Typed data-file loader and schema validation |
| `shortcode` | Shortcode parsing/rendering with typed params/errors |
| `lint` | Typed violation model (`ViolationType` enum) and formatting |
| `tags` | Tag extraction, automatic tag index and per-tag page generation |
| `rss` | Atom feed rendering from typed page graph |
| `sitemap` | Sitemap XML rendering |
| `robots` | robots.txt generation |
| `search` | JSON search index rendering |
| `highlight` | Syntax tokenization for fenced code blocks |
| `scaffold` | `lattice init` / `lattice new` — onboarding from schema |
| `slug` | Deterministic slug/path normalization |
| `pagination` | Typed pagination model for index pages |
| `diagnostic` | Shared diagnostic types (error, warning, info) |
| `cache` | Incremental build cache (hash-based change detection) |
| `manifest` | Source paths, modification times, output paths and link targets |
| `graph` | Shared typed page graph structures for emitters |
| `assets` | Static file validation/copy |
| `serve` | Dev server with live reload (Node and native backends) |
| `watch` | File-system polling watcher |
| `strutil` | Shared string/char utilities (eliminates 15+ duplicate implementations) |

## Verification

The reliability workflow checks, tests and builds each workspace target with
warnings denied. It runs the vendored CLI parser suite separately. Portable CLI
fixtures exercise the JavaScript and native executables. The browser suite
exercises the reader and supplied-text Wasm modules. See the
[reliability baseline](docs/reliability-baseline.md) for the pinned toolchain
and commands.

## Example Site

The [example site](example/README.md) demonstrates these features.

- **Three collections** in [the site config](example/site.cfg) cover posts, pages and projects.
- **Standalone pages** include the About page at `/about/`.
- **Root page** uses `content/pages/home.md` at `/`.
- **Custom 404**: `404.md` → `dist/404.html`
- **Template composition**: `base.html` → `head.html` + `header.html` + `footer.html` → `page.html`
- **Wikilinks**: cross-page references validated against the full index
- **Syntax highlighting**: fenced code blocks with token classification
- **Data files** supply the navigation links through `{{#each data.nav.links}}`.
- **Pagination**: collection index pages with configurable page size
- **Tags**: automatic tag index at `/tags/` and per-tag pages at `/tags/<tag>/`
- **Feeds**: Atom feed at `feed.xml`
- **Search index**: `search-index.json` for client-side search
- **Sitemap**: `sitemap.xml` with all page URLs
- **Robots**: `robots.txt` with sitemap reference

From the repository root, build into `example/dist/`.

```bash
moon run cmd/main --target js -- build ./example/content --config ./example/site.cfg
```

## Content Format

### Frontmatter

Frontmatter is required by default. Explicit `allow_missing_frontmatter = true` accepts body-only Markdown without weakening schemas. **Ordinary builds may then publish unlabelled notes with optional schemas.** Read [optional frontmatter ingestion](docs/optional-frontmatter.md) and use the separate public-audience export for mixed private/public trees.

A collection page without a `title` displays as `Untitled`. Set `title_fallback = filename` to display its filename instead, as Obsidian does; a nested `index.md` or `README.md` takes its folder's name. Schemas still validate only what is written. See [missing titles](docs/collections.md#missing-titles).

The [frontmatter reference](docs/frontmatter.md) describes the supported grammar, duplicate-key checks and reserved field types. YAML-style frontmatter uses `---` fences and `key: value` assignments. The example below is ready to copy into the scaffolded post. To use TOML instead, switch to `+++` fences and `key = value` assignments.

```markdown
---
title: My First Post
date: 2024-01-15
tags: [intro, lattice, demo]
draft: false
---

# Hello World

Content goes here. Return to [[welcome|the welcome post]].
```

### Schema Declaration

Schemas define the structural contract for a collection:

```
[posts]
schema = title:String, date:Date, tags:Optional[Array[String]], draft:Optional[Bool]
dir = content/posts
```

Available field types:
- `String(minlen=N, maxlen=N)` — bounded string
- `Int(min=N, max=N)` — bounded integer
- `Float(min=N, max=N)` — bounded float
- `Date(after=YYYY-MM-DD, before=YYYY-MM-DD)` — bounded date
- `DateTime` — ISO 8601 datetime
- `Bool` — boolean
- `Enum["a", "b", "c"]` — categorical constraint
- `Url` — URL format validation
- `Array[T]` — homogeneous array
- `Optional[T]` — optional field
- `TRef` — cross-reference to another collection entry

### Templates

HTML templates use `{{slot_name}}` syntax with conditional blocks:

```html
<article>
  <h2>{{title}}</h2>
  <time>{{date}}</time>
  {{content}}
  {{?tags}}
  <div class="tags">
    {{tags}}
  </div>
  {{/?tags}}
</article>
```

Built-in slots: `title`, `content`, `date`, `description`, `url`, `site_name`, `nav_links`, `custom_css`, `tag_name`, `tag_count`, and `data.*` paths for TOML data files.

## Why MoonBit

The schema checker matches typed `FrontmatterValue` values against field
definitions. The value types include `FStr`, `FDate`, `FInt`, `FFloat`, `FBool`,
`FArray` and `FMap`. Diagnostics carry a category, source location when
available, and a human-readable message. The CLI exposes diagnostic codes in
structured output and through `lattice explain`.

## Documentation

| Document | Content |
|----------|---------|
| [Getting Started](docs/getting-started.md) | Walkthrough of a minimal lattice site |
| [Collections](docs/collections.md) | Collection and schema configuration |
| [Schema Syntax](docs/schema-syntax.md) | Field types, constraints, and validation |
| [Redirect routes](docs/build-safety.md#redirect-routes) | Redirect ownership, collisions and build counts |
| [Markdown dialect](docs/markdown.md) | Supported block and inline syntax, extensions and limitations |
| [Templates](docs/templates.md) | Template slots, conditionals, and composition |
| [Tags](docs/tags.md) | Tag extraction and tag index generation |
| [Feeds](docs/feeds.md) | Atom/RSS feed configuration |
| [Vault Workflows](docs/vault-workflows.md) | Obsidian vault import support |
| [Obsidian syntax](docs/obsidian-syntax.md) | Comments, block references, highlights, embed options and note embeds |
| [Retrospective](docs/retrospective.md) | Challenge history, architectural decisions and AI tool usage |

## License

[Apache-2.0](LICENSE). See also the [clap license](vendor/clap/LICENSE) and
[MoonBit core notices](vendor/moonbit-core/NOTICE).

For nested Markdown vaults, opt in to [recursive collections](docs/recursive-collections.md)
with `recursive = true`. Folder-qualified wikilinks retain directory identity;
ambiguous bare links are errors. Check and inventory report unscanned source
folders with stable coverage warning codes. Leave out folders that hold no notes,
such as Obsidian's `Templates/`, with `exclude = Templates`; inventory still lists
each excluded note.

Obsidian `%%comments%%` are removed before parsing and never published. Block
references (`[[note#^id]]`), nested heading links, `==highlights==`, sized image
embeds and note embeds (`![[note#Heading]]`) follow
[Obsidian syntax](docs/obsidian-syntax.md); an embed is checked like a link.
