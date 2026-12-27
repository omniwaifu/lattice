# Tags in Lattice

Lattice provides first-class support for tagging content through typed frontmatter. Tags enable users to browse and discover content by topic.

## Frontmatter Configuration

In `collections.cfg`, declare tags as a string array.

```cfg
[posts]
schema = title:String, date:Date, tags:Optional[Array[String]]
dir = ./content/posts
```

```yaml
---
title: Understanding Lattice Architecture
date: 2024-03-15
tags: [lattice, architecture, ssg]
---
```

A single tag may be written as a scalar, as Obsidian allows: `tags: lattice`
reads as `tags: [lattice]` everywhere, from schema checks to tag pages and the
JSON indexes. The value is never split, so `tags: lattice, ssg` is the one tag
`lattice, ssg`; write a list for several tags. Only the configured tags field is
read this way. Every other `Array` field still needs a list, and a number or
boolean in the tags field is still a schema error.

Tags written inline in the body, such as `#lattice`, stay ordinary text. The
frontmatter says what a page is about; a hashtag in prose may only mention a
topic.

### Tag Field Name

The default field name is `tags`, but this can be configured in `site.cfg`:

```cfg
tags_field = tags
```

## Tag Pages

Lattice automatically generates tag pages for validated tags on collection members,
root pages and standalone pages. Root and standalone pages accept the configured
`tags_field` as an optional `Array[String]`; a tag used only by one of these pages
still gets its own tag page. Member links use each page's canonical URL, including
`/` for the root `index.md`. Authored pages whose output is replaced by a later
collection index, asset or configured index file are excluded from tag
members and counts. Pagination preserves the remaining authored-page order.
For flat source directories, Lattice visits filenames in lexical order on every
target. Within each page, tags retain their frontmatter order.
This rule also applies when the content JSON index is disabled. Tags with no
surviving members are omitted from the tags index. Their primary tag destination
remains as an empty page to preserve existing generated-output precedence.
Surplus planned pagination pages are omitted unless removing their last generated
write would expose an authored page at the same destination. Such destinations
remain empty generated pages, with their own canonical URL and no pagination
links or page numbering. Existing output files are not deleted.

Draft pages and tags used only by drafts are omitted from generated navigation
unless you build with `--drafts`. `check` still validates draft tags. Builds do not
remove old output files, so clean the output directory before publishing if a
previous build included drafts.

### Per-Tag Pages

For each tag, Lattice generates:
- `/tags/{tag-slug}/index.html` — lists all pages with that tag
- Pagination support when many pages share a tag

The tag `lattice` is served at `/tags/lattice/`. Slash and backslash separate
nested tag components. URL delimiters (`#`, `?`, `%`), ASCII controls, spaces,
underscores and the filename punctuation `"`, `<`, `>`, `:`, `|`, `*` become
hyphens. Empty and dot components are rejected. The display label retains its
authored punctuation. For example, `HTML <tags>` has the route
`/tags/html--tags-/`. Compare inventories when upgrading a site that used these
characters in tag names.

### Tags Index Page

A top-level index page listing all tags:
- `/tags/index.html` — shows all tags with page counts
- Pagination support when many tags exist

## Tag Page Templates

Lattice looks for templates in your templates directory:

### `tag.html`

Template for individual tag pages (e.g., `/tags/lattice/`):

```html
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <title>Tag: {{tag_name}} | {{site_name}}</title>
  <meta name="description" content="Pages tagged with '{{tag_name}}' in {{site_name}}." />
  <link rel="stylesheet" href="/static/style.css" />
</head>
<body>
  <header>
    <h1>{{data.nav.title}}</h1>
    <nav>{{nav_links}}</nav>
  </header>
  <main>
    <section>
      <h2>Tag: {{tag_name}}</h2>
      <p>{{tag_count}} page(s) tagged with '{{tag_name}}'</p>
      <ul>
        {{content}}
      </ul>
    </section>
  </main>
  <footer>
    <p>{{data.site.footer}}</p>
  </footer>
</body>
</html>
```

**Available slots:**
- `{{tag_name}}` — the tag display name
- `{{tag_count}}` — number of pages with this tag
- `{{content}}` — generated HTML listing pages (includes links and slugs)
- `{{page_num}}` — current page number (for pagination)
- `{{is_first_page}}` — true if page 1
- `{{is_last_page}}` — true if last page

### `tags.html`

Template for the tags index page (`/tags/`):

```html
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <title>Tags | {{site_name}}</title>
  <meta name="description" content="All tags in {{site_name}}." />
  <link rel="stylesheet" href="/static/style.css" />
</head>
<body>
  <header>
    <h1>{{data.nav.title}}</h1>
    <nav>{{nav_links}}</nav>
  </header>
  <main>
    <section>
      <h2>Tags</h2>
      <p>{{tag_count}} tags found</p>
      <ul>
        {{content}}
      </ul>
    </section>
  </main>
  <footer>
    <p>{{data.site.footer}}</p>
  </footer>
</body>
</html>
```

**Available slots:**
- `{{tag_count}}` — total number of tags
- `{{content}}` — generated HTML listing all tags with links and counts
- `{{page_num}}` — current page number (for pagination)
- `{{is_first_page}}` — true if page 1
- `{{is_last_page}}` — true if last page

### Fallback Behavior

If `tag.html` or `tags.html` templates are not found, Lattice falls back to:
1. Using `index.html` template with tag-specific slots filled
2. If no templates exist, generates plain HTML with minimal styling

## Displaying Tags on Pages

Pages automatically include a tags section when they have tags. The generated HTML includes:

```html
<section>
<h2>Tags</h2>
<ul>
  <li><a href="/tags/lattice/">lattice</a></li>
  <li><a href="/tags/architecture/">architecture</a></li>
  <li><a href="/tags/ssg/">ssg</a></li>
</ul>
</section>
```

This is automatically appended to the page content and rendered through your page template.

## Tag Validation

Lattice enforces structural guarantees for tags:

### Type Safety

- Tags must be an `Array[String]` in frontmatter
- Non-array values cause build errors
- Non-string array elements cause build errors

### Path Components

A slash nests a tag: `Guides/Setup` publishes at `/tags/guides/setup/`. A
backslash nests the same way, because browsers read it as a slash in URLs. After
normalization (including `.md` extension removal), every segment must be
non-empty and must not be `.` or `..`. `check` and `build` reject `/lead`,
`trail/`, `a//b` and traversal such as `Guides/../Other` before publication.

### Deduplication

- Duplicate tags are automatically removed within a single post
- Tags are trimmed of leading/trailing whitespace
- One leading `#` is dropped, as in Obsidian: `"#note"` and `note` are the same
  tag, displayed as `note`. Only the first `#` is removed; `"##x"` becomes `#x`.

### Empty Tag Handling

- Empty strings in tag arrays are automatically skipped
- Posts with no `tags` field have no tags section

### Dangling Tag Detection

When building, Lattice validates that all referenced tags exist in the tag catalog:

```
error: dangling tag reference 'unknown-tag' (unknown-tag) missing from tag index
```

This prevents orphaned tag references from generating 404s. The catalog admits
tags only from notes that pass their schema, so the check applies to schema-valid
notes. A note with schema errors gets those errors, not a second report about its
own tags. A tags field with the wrong type is likewise reported once, by the schema.

## Tag URLs

Each tag segment uses the same normalization as a filename slug:
- ASCII letters are lowercased and common Latin accents transliterated
- Spaces, underscores, ASCII controls and the URL delimiters `#`, `?` and `%`
  become hyphens, so a link always names the page that build writes
- Other punctuation, such as `+`, `&` and `.`, is kept

Example mappings:
- `WebAssembly` → `/tags/webassembly/`
- `C#` → `/tags/c-/`; `C++` → `/tags/c++/`
- `what?` → `/tags/what-/`; `100%` → `/tags/100-/`
- `test & demo` → `/tags/test-&-demo/`
- `Guides/Getting Started` → `/tags/guides/getting-started/`

Normalization is not injective. Tags that normalize to the same route share one
tag page under the first spelling seen, as `Dev` and `dev` always have; `C#` and
`C-` now share `/tags/c-/` the same way.

Earlier versions kept `#`, `?` and `%` in tag routes, so those links never reached
their tag pages. The first build after upgrading rewrites every page whose tag links
changed, incremental or not, but does not delete the old tag directories such as
`tags/c#/`. Clean the output directory before publishing if they matter.

## Navigation

The tags link is automatically added to the site navigation:

```html
<nav>
  <a href="/tags/">tags</a>
  <a href="/posts/">posts</a>
  <a href="/projects/">projects</a>
</nav>
```

This is rendered through the `{{nav_links}}` template slot.

## Pagination

Both tag pages and the tags index support pagination based on `page_size` in `site.cfg`:

```toml
page_size = 10
```

Pagination includes:
- Previous/next page links
- Page number display
- Clean URLs (`/tags/page/2/`, `/tags/my-tag/page/3/`)

When two generated tag pages need the same retained path, preparation fails
with E016. For example, a nested tag `alpha/page/2` conflicts with page two of
`alpha` if that page exists. Rename the tag to give each page its own URL.

## Examples

See the example site for a working tag implementation:
- `example/content/posts/` — posts with various tags
- `example/templates/tag.html` — individual tag page template
- `example/templates/tags.html` — tags index template
- [`example/site.cfg`](../example/site.cfg) — tag fields in the posts and projects schemas

Build the example site from the repository root.

```bash
moon run cmd/main --target js -- build ./example/content --config ./example/site.cfg
```

Open `example/dist/tags/index.html` for the tag index or
`example/dist/tags/moonbit/index.html` for the MoonBit tag.
