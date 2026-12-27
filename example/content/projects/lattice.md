---
title: Lattice SSG
date: 2026-02-01
status: active
priority: 5
homepage: https://github.com/omniwaifu/lattice
description: A MoonBit static site generator that checks Markdown notes before publication.
tags:
  - moonbit
  - tooling
related_post: typed-content-tour
---

# Lattice SSG

Lattice started as an entry in the 2026 MoonBit Software Synthesis Challenge.

`lattice check` reports broken links, schema mismatches and missing required fields without writing any output. An ordinary build warns about unresolved wikilinks. Use `--strict-wikilinks` to make them block publication.

## Key features

- Typed frontmatter schemas with domain-constraint type parameters (`Int(min=1,max=5)`, `Date(after=2020-01-01)`, `Enum["draft","published"]`)
- Wikilink resolution with a complete two-pass page index
- Cross-reference validation with `Ref[posts]`, which checks that this page’s `related_post` names a post
- Syntax highlighting for languages including MoonBit, TypeScript and Python
- Atom and JSON feeds, sitemap, `search-index.json`, robots.txt, JSON-LD structured data
- Incremental builds via FNV-1a content fingerprinting
- Live-reload dev server via SSE

For example, the projects collection requires a priority between 1 and 5. Setting this page’s priority to 6 would stop the build before it wrote any files.
