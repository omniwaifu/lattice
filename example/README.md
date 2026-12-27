# Lattice example site

The [site config](site.cfg) defines the posts, pages and projects collections.

From the repository root, check the example and build it into `example/dist/`.

```bash
moon run cmd/main --target js -- check ./example/content --config ./example/site.cfg &&
moon run cmd/main --target js -- build ./example/content --config ./example/site.cfg --strict-wikilinks --strict-local-links
```

Add `--drafts` to both commands to preview [Future Work](content/posts/future-work.md).
Use a separate output directory for previews, for example `-o ./example/preview`.

## What to explore

| Source | What to look for |
| --- | --- |
| [Home](content/pages/home.md) | The same page appears at `/` and `/pages/home/`. |
| [About](content/standalone/about.md) and [404](content/404.md) | A standalone page and a custom error page outside the collections. |
| [Typed content tour](content/posts/typed-content-tour.md) | YAML frontmatter, table of contents, footnotes, syntax highlighting and tags. |
| [Rich content demo](content/posts/rich-content-demo.md) | Image and figure shortcodes use [two diagrams](content/static/img/). |
| [Template composition](content/posts/template-composition.md) | [Page](templates/page.html) and [index](templates/index.html) templates share the [base layout](templates/base.html) and [stylesheet](content/static/style.css). |
| [Release checkpoint](content/posts/release-checkpoint.md) | Shared tags, pagination and feeds. |
| [Lattice](content/projects/lattice.md) | A [project template](templates/project.html) and a schema that checks a reference to a post. |
