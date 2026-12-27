---
title: Rich Content Demo
date: 2026-04-01
description: Demonstrates shortcodes (callout, image, figure), data file rendering, and frontmatter array iteration in the example site.
tags:
  - demo
  - moonbit
author: Lattice Team
redirect_from:
  - /posts/rich-content/
  - /posts/shortcodes-demo/
---

# Rich Content Demo

This post exercises lattice features that go beyond basic Markdown rendering: typed shortcodes with validated parameters, data file integration, and frontmatter-driven template rendering.

For the foundational feature tour, see [[typed-content-tour]]. For the template system itself, see [[template-composition]].

## Callout Shortcodes

Shortcodes are validated at parse time — unknown names and missing required parameters produce build errors, not runtime surprises.

### Note

{{< callout type="note" title="Structural validation" >}}Every shortcode parameter is typed. Passing a string where an integer is expected, or omitting a required key, fails the build with a diagnostic.{{< /callout >}}

### Warning

{{< callout type="warning" title="Breaking change" >}}The shortcode DSL is part of the template contract. Adding a new required parameter to an existing shortcode is a breaking change for any content file that uses it.{{< /callout >}}

### Tip

{{< callout type="tip" title="Authoring tip" >}}Use callouts sparingly. They work best for information that is genuinely exceptional relative to the surrounding prose.{{< /callout >}}

## Image and Figure Shortcodes

The `image` shortcode produces an `<img>` with typed parameters. The `figure` shortcode wraps the image with an optional caption and link.

### Plain Image

{{< image src="/static/img/lattice-architecture.png" alt="Lattice indexes notes, checks schemas and renders pages, then writes files after validation passes." width=800 >}}

### Figure with Caption

{{< figure src="/static/img/schema-validation.png" alt="The project schema accepts priority 3 and rejects 6 because priorities range from 1 to 5." caption="The projects collection checks priority against both bounds before publication." >}}

## Data File Integration

The navigation header uses a data file (`data/nav.toml`) rendered via `{{#each data.nav.links}}`. Data files are TOML documents in `content/data/` exposed to all templates as `{{data.filename.key}}`.

This means site-wide configuration — navigation items, author metadata, feature flags — lives in typed data files rather than being hardcoded in templates. Changing the nav requires editing a TOML file, not a template.

## Raw HTML Blocks

When author-controlled content requires layout elements that markdown alone cannot express, lattice passes HTML blocks through verbatim. Any line starting with a block-level tag (`<div>`, `<details>`, `<section>`, `<!--`) is treated as an HTML block until the next blank line.

<details>
<summary>Why structural validation and raw HTML coexist</summary>
Lattice escapes HTML in <em>data</em> — schema fields, frontmatter values, user-supplied text rendered into templates. That escaping prevents content from breaking the surrounding HTML. Raw HTML <em>blocks</em> are different: the author intentionally writes markup, and escaping it would produce garbage output. The author controls the content directory, so there is no untrusted input path. Passthrough is the correct behavior.
</details>

<div class="callout callout-tip">
<p class="callout-title">Combining HTML and markdown</p>
<p>HTML blocks end at the first blank line. Normal markdown resumes after that blank line — paragraphs, headings, shortcodes, and wikilinks all work again immediately after an HTML block closes.</p>
</div>

## Cross-Collection Linking

The projects collection includes [[lattice]] and [[ametrine]]. Both pages use the project template and the same `Enum`, `Int(min,max)`, `Url` and `Date(after)` constraints. This post can link to both projects because Lattice indexes pages across collections before rendering them.
