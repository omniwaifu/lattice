# Collections

Collections are lattice's typed content groups. Each collection says two things:

1. where to find a set of Markdown files
2. which frontmatter fields every file in that set must satisfy

That is the main structural guarantee in the build: a page is not just "some Markdown in a folder." It belongs to a named collection with a declared schema.

## Config shape

Collections live in a separate config file. In this repo, the example is `example/collections.cfg`:

```cfg
[posts]
schema = title:String, date:String, tags:Optional[Array[String]], draft:Optional[Bool]
dir = example/content/posts

[projects]
schema = title:String, status:String, description:Optional[String]
dir = example/content/projects

[data.nav]
required = title,subtitle,cta

[data.site]
required = owner,footer
```

The current parser supports two section kinds:

- `[collection_name]` for content collections
- `[data.file_name]` for required keys in template data files

## Per-collection fields

Each collection currently supports these keys:

- `schema`: a comma-separated list of `name:Type` declarations
- `dir`: the directory containing that collection's Markdown files
- `template`: optional path to the `.html` page template for that collection
- `sort`: optional order for the collection index and previous/next links
  (feeds stay newest first): `date:desc` (the default), `date:asc`, `title:asc`, `title:desc` or
  `weight`. Title order is alphabetical and ignores case; titles that differ
  only in case list uppercase first.
- `recursive`: optional `true` to include Markdown in subfolders; see
  [nested vault collections](recursive-collections.md)
- `exclude`: optional comma-separated folders or files, relative to `dir`, to
  leave out of the collection, such as `Templates, Archive/2019`; see
  [excluding folders](recursive-collections.md#excluding-folders)

Example:

```cfg
[projects]
schema = title:String, status:String, description:Optional[String]
dir = example/content/projects
template = example/templates/project-page.html
```

If `template` is set, lattice uses that file for pages in the collection instead of the site-wide `page.html`. If `template` is omitted, the collection uses the site-wide page template as before. `output_dir` is still not configurable per collection; output paths are derived from the collection name.

## Multiple collections

The example site has both `posts` and `projects`:

- `posts` reads from `example/content/posts`
- `projects` reads from `example/content/projects`

They coexist cleanly because each collection has:

- its own schema
- its own source directory
- its own output root under `dist/<collection>/`

That gives you separate URLs like:

- `/posts/welcome-lattice/`
- `/projects/docs-portal/`

and separate collection index pages like:

- `/posts/`
- `/projects/`

## Schema differences across collections

The two example collections deliberately model different content:

```cfg
[posts]
schema = title:String, date:String, tags:Optional[Array[String]], draft:Optional[Bool]
dir = example/content/posts

[projects]
schema = title:String, status:String, description:Optional[String]
dir = example/content/projects
```

That means:

- posts must have `title` and `date`
- posts may have `tags` and `draft`
- projects must have `title` and `status`
- projects may have `description`

This is why lattice can treat content integrity as a build-time property. A project page cannot accidentally look like a blog post, because the collection schema rejects that mismatch before rendering.

## Data schemas in the same file

The `[data.*]` sections are related but separate from content collections:

```cfg
[data.nav]
required = title,subtitle,cta

[data.site]
required = owner,footer
```

These sections validate TOML-style files loaded from `data_dir`. They matter because templates can reference values like `{{data.nav.title}}` and `{{data.site.footer}}`. If a required data key is missing, the build fails instead of rendering a broken template.

## Output layout

Collection output is generated from the collection name, not from a custom `output_dir` setting.

For the example site:

- `posts` pages render under `dist/posts/<slug>/index.html`
- `projects` pages render under `dist/projects/<slug>/index.html`
- each collection also gets `dist/<collection>/index.html`
- each collection gets `dist/<collection>/feed.xml`

If `page_size` forces pagination, lattice adds:

- `dist/<collection>/page/2/index.html`
- `dist/<collection>/page/3/index.html`

## Defaults and fallbacks

If you do not pass a collections file, lattice falls back to a default `posts` collection rooted at the content directory. That is useful for experiments, but real sites should define collections explicitly so the schema is obvious and versioned.

### Missing titles

A collection page without a string `title` displays as `Untitled`: in its page,
collection lists, tag pages, feeds, backlinks, the search index and the graph.
Vault notes rarely declare a title, because Obsidian displays the filename. Opt
in to the same display in `site.cfg`:

```ini
title_fallback = filename
```

- `R-Books.md` displays as `R-Books` and `2021-05-04.md` as `2021-05-04`: the
  filename as written, without `.md`. Headings are not used; a daily note's
  `# Tuesday, May 2021` would repeat across notes.
- A nested `index.md` or `README.md`, in any letter case, takes its folder's
  name, so `Cloud/index.md` displays as `Cloud`. At the collection root it keeps
  its stem, `index`, because the directory holding the collection is a local
  checkout name rather than part of the vault.
- A non-blank string `title` always wins. A blank or non-string `title` uses the
  filename.
- The fallback is display only. Schemas validate what is written, so a schema
  that requires `title` still reports it missing. Routes, wikilinks, `check` and
  `inventory` output do not change. `sort = title:asc` orders by the displayed
  title.
- Standalone and root pages keep their required `title`. A custom `404.md` keeps
  its `Untitled` fallback.

`title_fallback = untitled` is the default. Any other value is a configuration
error. Changing the option rewrites the affected pages on the next build,
incremental or not.

### Duplicate titles

Two published notes may display the same title, such as `Docker/index.md` and
`Docker/Docker.md`, or `Firefox.md` in two folders. Titles and URLs stay as
authored. Lists that name other notes add the note's location after the link,
as `<small class="note-path">`: backlinks, related notes, archive pages, the
local graph and the map. Within a group sharing one title, each note shows its
folder when the folders alone tell them apart (`Tools/Web Browsers` and
`Developer Tools/Web Browsers`); otherwise its path without `.md`
(`Docker/index` and `Docker/Docker`). Notes with a unique title show nothing.
Collection indexes and tag pages already print each slug.

Context comes from the notes selected for publication. A draft, a note excluded
by `exclude`, or a private note left out of a public audience never adds context
to a public title, so the label cannot reveal that it exists. A note whose page
is replaced by a generated or static file still counts, so its twin keeps its
context. `graph.json` gives these notes an optional `path` field with the same
text.

## Example workflow

To build the checked-in example collections:

```bash
moon run cmd/main -- ./example/content ./dist --config ./example/site.cfg --collections ./example/collections.cfg
```

To add another collection, create a new section with a unique name and directory. As long as the source files satisfy the schema, it becomes another first-class content type in the build, navigation, feeds, and search index.
