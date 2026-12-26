# lattice

Lattice is a MoonBit static site generator and structural checker for Markdown
vaults. It validates typed frontmatter and wikilinks during `check` and `build`,
then publishes the selected content on a successful build.

```text
lattice check     [content-dir] [-o <dir>] [options]
lattice inventory [content-dir] [options]
lattice build     [content-dir] [-o <dir>] [options]
lattice serve     [content-dir] [-o <dir>] [options]
```

Use `check` to validate sources and preflight the destination without writing
output. It reports preparation warnings as well as validation errors. Use
`inventory` to preview planned files and exclusions. Each command accepts up to
one content directory. Set the output directory with `-o <dir>`.

Errors in one note do not hide broken links elsewhere: `check` sets that note
aside and audits the rest. Warning `W003` appears when something could not be
checked yet; fix the reported errors and run it again. Notes, templates, data and
configuration must be UTF-8; an invalid file fails `check` and `build` alike with
its name and line, and the rest of an invalid note's directory is not checked until
it is fixed.

`check` reports a local image that would not load, saying whether the file is
missing, outside `static_dir` or `static_allowlist`, or published at another
URL. A custom `404.md` participates in link and image checks. Generated wikilinks
and Markdown source links include the path prefix from `base_url`; templates
add it to their own root links with `{{base_path}}`. See
[local links](docs/local-links.md) and [redirect routes](docs/build-safety.md#redirect-routes).

Moving an existing site? `check --previous-sitemap old-sitemap.xml` lists the old
URLs that would stop working and the `redirect_from` value that keeps each one.

Use `build --audience public --fresh-output -o <new-dir>` to publish explicitly
public notes from a mixed vault. The `private` audience prepares a local
plaintext export. Both modes require an explicit static allowlist, and the
private export also requires a configured content index.

Tagged [releases](https://github.com/omniwaifu/lattice/releases) include the CLI
as a Node module and a native Linux x86-64 executable, with the wiki reader
runtime, so building a site does not need the MoonBit toolchain.

See the [main README](https://github.com/omniwaifu/lattice#readme) for setup,
the full CLI reference and publication guarantees.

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

The wiki reader bundles a [physics map](docs/physics-map.md) of published notes,
with MoonBit simulation, dragging, pinning, zoom/pan and title/path search. It uses
the existing public graph export and preserves nested note routes.
