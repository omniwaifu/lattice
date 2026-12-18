# Markdown in Lattice

The same Markdown parser supplies page HTML, heading IDs, the table of contents,
and the ordinary links and images used by publication checks. A successful
`check` validates the publication rules. Unsupported Markdown can render as
literal text without a diagnostic.

## Blocks

Use `#` through `######` for headings, or underline a paragraph with a line of
`=` or `-` for a level-one or level-two Setext heading. Leave a blank line before
a hyphen rule to separate it from a preceding paragraph. The canonical IDs of
duplicate headings receive numbered suffixes.

Lists accept `-` and `*` bullets and one through nine decimal digits followed by
a period and space. The first number sets the start of an ordered list. Align
continuation paragraphs, nested lists and fences with the text following the
marker. Two-space nested blocks also work with ordered markers for compatibility
with existing vaults. Separate paragraphs in an item with a blank line. Task
markers `[ ]` and `[x]` render disabled checkboxes in bullet lists.

Quote lines with `>`. An unmarked prose line can continue a quoted paragraph.
Use marked lines for new blocks and nested quotes. A blank unquoted line ends
the quote. Start a top-level backtick or tilde fence in column one. List fences
can have up to three extra spaces beyond the item indentation. A fence accepts
an optional language name. Four spaces at the start of a new block introduce
indented code. Both code forms preserve literal
Markdown. The renderer also supports thematic rules, pipe tables with an
alignment row, definition lists, footnotes, display math, and trusted raw HTML.

## Inline text and links

Single and double asterisks mark emphasis and strong text. They can nest, as in
`*a **b** c*`. The renderer also supports underscore emphasis, strikethrough,
backtick code spans, `==highlights==`, hard breaks, backslash-escaped ASCII
punctuation and inline math. Decimal and hexadecimal character references and these common
semicolon-terminated named references decode in prose and ordinary link
destinations.

```text
amp  lt  gt  quot  apos  copy  reg  nbsp  mdash  ndash  hellip  trade  laquo  raquo
```

Use `[label](destination)`, angle-bracket HTTP, HTTPS or mailto autolinks, or a
reference definition on its own line. A definition can appear after its use.

```markdown
Read [the spec][guide] or [guide][]. See ![map][figure].

[guide]: notes/guide.md
[figure]: /static/map.png
```

The first definition for a label wins. Labels ignore case and runs of ASCII
whitespace. A matching definition also resolves a shortcut such as `[guide]`.
Destinations may be bare without whitespace, or enclosed in angle brackets.
Definitions in code examples, raw HTML blocks and display math stay literal.
Reference-style destinations participate in the same local-link checks,
source-path rewriting and public audience checks as inline destinations.

Markdown link and image attributes receive an empty URL for `javascript:`,
`vbscript:`, `data:`, or a destination containing ASCII control characters.
This also applies to resolved wikilink URLs. Authored raw HTML passes through
and shortcode-generated markup follows its own rendering rules.

## Dialect limits

Lattice implements a subset of CommonMark with vault extensions. Use spaces
for block indentation and ordinary `1.` markers for ordered lists. Reference
definitions support a single line without an optional title. Use distinct
opening and closing runs for nested emphasis. The complete CommonMark
delimiter-pairing rules, tab-stop indentation, and the full HTML named-entity
table are outside this dialect. Use a Unicode character or a numeric reference
for a named entity absent from the list above.

Vault extensions include wikilinks, local attachment embeds, Obsidian callouts,
`%%comments%%`, `^block` references, note embeds and Lattice shortcodes. See
[Obsidian syntax](obsidian-syntax.md), the [vault workflow](vault-workflows.md),
[ordinary local-link checks](local-links.md), and
[heading links](wikilink-headings.md) for their publication behavior.
