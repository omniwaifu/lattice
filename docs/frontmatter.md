# Frontmatter

Lattice reads a flat header at the start of a Markdown file. Use matching
`---` lines for YAML-style fields and `+++` lines for TOML-style fields. A
leading UTF-8 BOM and CRLF line endings are supported. Each field name can
occur once. Quoted and unquoted forms of the same name identify the same
field.

## Values

YAML-style fields use `key: value`. Write mapping keys at column one.
Use a single line for a scalar or flow array, or put a list of `- value`
items after an empty field. Align the list markers at the same indentation.
Examples include `tags: [lattice, "reading list"]` and the following form.

```yaml
tags:
  - lattice
  - "reading list"
```

Scalar types include text, dates in `YYYY-MM-DD` form, signed integers,
decimal numbers and booleans. Nested flow arrays are supported. YAML booleans
accept `true`, `True`, `TRUE`, `false`, `False` and `FALSE`. Quoting a
boolean keeps it as text. Date-shaped strings retain Lattice's date conversion
in YAML and in double-quoted TOML values. A YAML single-quoted string doubles
an apostrophe to represent one. Double quotes support JSON string escapes,
including `\u00e9`. YAML also accepts two-digit `\xNN` escapes. Comments can
follow YAML values after whitespace. Quote strings that should retain a
separated `#`.

Mapping values, indented subfields, mapping-valued list items, YAML type tags,
anchors, aliases and multiline block scalars such as `|-` and `>-` produce a parse error.
Unclosed strings, malformed flow arrays and text after a closing quote also
produce errors.

TOML-style fields use `key = value`. They support lowercase booleans, quoted
strings, the same numbers and dates, and single-line arrays. Single quotes
denote literal text, including date-shaped text and backslashes. Lattice
also accepts unquoted text values in this syntax. Use whole-line `#` comments.
These frontmatter formats are subsets of YAML and TOML.

## Builder fields

These optional fields have the following types in collection, standalone and
root notes, including the custom 404. A collection schema can add constraints
to a builder field. The custom 404 rejects `redirect_from` with E016.

| Field | Value |
| --- | --- |
| `draft`, `toc` | Boolean |
| `weight`, `toc_depth` | Integer |
| `template`, `og_image` | String |
| `visibility` | Exactly `public` or `private` |
| `redirect_from` | Array of [publication paths](build-safety.md#redirect-routes) such as `[/old-note/]` |

Write `draft: true` to hide an unfinished page from ordinary publication.
Values such as `yes`, `on`, `1` and `"true"` produce validation errors.
Site configuration has a separate boolean grammar. Unknown settings in the
site config, including its inline collection and data sections, produce a
diagnostic with the setting name and line number.

Per-page template selection and the dedicated 404 template are described in
[template overrides](templates.md#template-overrides). See
[public audience](public-audience.md) for visibility selection and
[optional frontmatter](optional-frontmatter.md) for headerless notes.
