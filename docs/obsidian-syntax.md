# Obsidian syntax

Lattice reads these Obsidian conventions the way Obsidian's reading view shows
them. Each one goes through the same parser as the rest of the page, so
headings, excerpts, the search index, links, the graph and the publication
checks all see the same result.

## Comments

Text between `%%` markers is a comment. It can sit inside a line or span
several lines:

```markdown
Visible text %%a note to myself%% continues.

%%
Draft paragraph, [[a link]] and ![[an image.png]] that are not published.
%%
```

Lattice removes comments before parsing, so their text, links, embeds and
headings never reach a page, excerpt, feed, content index, graph or backlink,
and the public audience does not audit links inside them. `%%` stays literal
inside code spans, code blocks, display math (`$$`, where LaTeX uses `%` for
comments) and raw HTML blocks; their text is published as page source. Inline
`$…$` math is not exempt. A comment that has no closing `%%` hides the rest of
the note, as in Obsidian; like a broken wikilink, that fails `check` with
`E017` and its line, and `build` warns but still hides the text. Write a
literal `%%` in prose as code.

HTML comments (`<!-- … -->`) are raw HTML. They are published in the page
source like any other raw HTML; use `%%` for text that must not be published.

## Block references

End a paragraph or list item with ` ^id` to name it, or put `^id` on its own
line after a quote, table, callout, list or other block:

```markdown
The measured value was 42. ^result

> A quoted claim.

^claim
```

Link to a block with `[[note#^result]]`, or within the same note with
`[[#^result]]`. The marker is not shown or indexed. The block's element gets
the id `^result`, so the link's fragment is `#^result`; the `^` keeps block
ids apart from heading ids. Identifiers are ASCII letters, digits and dashes.
When a note repeats an identifier, its first block owns it, as in Obsidian. A
heading, raw HTML or display math gets an empty anchor before it instead of the
attribute. `check` reports a link to a block that does not exist, as it does
for a missing heading.

## Nested heading links

Obsidian writes a link to a subheading as `[[note#Heading#Subheading]]`. Lattice
links to the last heading in the path, `#subheading`. It does not verify that
the subheading sits under the heading; `check` only verifies that the target
exists. A `#` with a space on either side is part of the heading text, so
`[[note#C# basics]]` and `[[note#Issue #5]]` still link to those headings.

## Highlights

`==text==` renders as `<mark>text</mark>`. The markers must touch the text:
`a == b` stays as written.

## Image embed options

An image embed takes Obsidian's options after `|`: a size of `300` (width) or
`300x200` (width and height), alt text, or both:

```markdown
![[chart.png|300]]
![[chart.png|Sales by month]]
![[chart.png|Sales by month|640x480]]
```

The size becomes `width` and `height` attributes and the alt text replaces the
default (the target spelling). Lookup and checks use the path before `|`. See
[local image attachments](vault-workflows.md#local-image-attachments).

## Note embeds

`![[note]]` shows another note inside the page. `![[note#Heading]]` shows that
heading and everything under it until the next heading of the same or a higher
level. `![[note#^id]]` shows one block. A target whose last path segment ends in
a file extension other than `.md` is an attachment instead, such as
`chart.png`, `paper.pdf` or `Books.base`.

The embed renders as:

```html
<div class="note-embed">
<p class="note-embed-source"><a href="/notes/note/#heading">Note title</a></p>
…the embedded content…
</div>
```

An embed is a reference to its note like a link:

- It resolves through the same page index, so missing, ambiguous and
  misspelled targets, and missing headings or blocks, fail `check` as links do.
- It adds a graph edge and a backlink.
- The public audience rejects an embed of a withheld note, as it rejects a
  link to one. A draft or other unpublished note is never shown: an ordinary
  `build` that tolerates the dead reference publishes the literal `![[…]]`
  text instead.

The embedded content keeps the embedded note's meaning. Its wikilinks and
Markdown source links resolve as on that note's own page, and its same-note
links point at that note. Its headings, blocks and footnotes have no ids on the
embedding page, so they never duplicate the page's ids or act as targets for
the page's fragment links. Raw HTML in the embedded note is copied as written,
including any ids it declares. Footnotes appear as `[n]` markers with a list at the
end of the embed.

`check` and `build` reject:

- an embed that shares a line with other text, or sits in a footnote (an embed
  is a block; a list item that holds only an embed is fine);
- a note that embeds itself, or embeds that repeat in a cycle;
- embeds nested more than eight deep;
- a note embed on the custom 404 page, which renders without other notes;
- embedded text with a relative or fragment-only Markdown link or image, such as
  `[paper](paper.pdf)` or `[above](#intro)`, which would resolve against the
  embedding page. Use a root-relative URL or a wikilink.

Errors inside a nested embed are reported at the page's own embed.

The embedding page's search index and content index include the embedded text,
because the page shows it. A search for that text can therefore return both
notes; [agent evidence](agent-evidence.md) treats several matching passages as
ambiguous rather than choosing one.
