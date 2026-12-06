# lattice

Lattice is a MoonBit static site generator and structural checker for Markdown
vaults. It validates typed frontmatter and wikilinks, then builds a site from
the selected content. Validation happens at runtime, not at MoonBit compile time.

```text
lattice check     [content-dir] [-o <dir>] [options]
lattice inventory [content-dir] [options]
lattice build     [content-dir] [-o <dir>] [options]
lattice serve     [content-dir] [-o <dir>] [options]
```

Use `check` to validate without writing output and `inventory` to preview
planned files. Each command takes one content directory; set the output with
`-o <dir>`. Extra arguments and unknown options are errors, not ignored. Use `build --audience public` to project explicitly public
content from a mixed vault. A separate `build --audience private -o <fresh-dir>`
is a local plaintext memory export, not a privacy or encryption layer.

See the [main README](https://github.com/0x4m4d3u5/lattice#readme) for setup,
the full CLI reference and publication guarantees.

For nested Markdown vaults, opt in to [recursive collections](docs/recursive-collections.md)
with `recursive = true`. Folder-qualified wikilinks retain directory identity;
ambiguous bare links are errors. Check and inventory report unscanned source
folders with stable coverage warning codes. Leave out folders that hold no notes,
such as Obsidian's `Templates/`, with `exclude = Templates`; inventory still lists
each excluded note.

The wiki reader bundles a [physics map](docs/physics-map.md) of published notes,
with MoonBit simulation, dragging, pinning, zoom/pan and title/path search. It uses
the existing public graph export and preserves nested note routes.
