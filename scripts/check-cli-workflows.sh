#!/usr/bin/env bash
# Run each portable CLI fixture with the JS or native executable selected by the caller.
set -u
cd "$(dirname "$0")/.."
status=0
for fixture in \
  check-getting-started \
  check-example-site \
  check-cli-json \
  check-scaffold-publication \
  check-cli-arguments \
  check-input-boundaries \
  check-file-reading \
  check-publication-regressions \
  check-piped-json \
  check-watch-pages \
  check-new-content \
  check-fresh-output \
  check-static-allowlist \
  check-optional-frontmatter \
  check-frontmatter-integers \
  check-private-audience \
  check-public-audience \
  check-publication-visibility \
  check-strict-build \
  check-obsidian-callouts \
  check-wikilink-headings \
  check-wikilink-fragments \
  check-navigation-overwrites \
  check-page-tags \
  check-tag-final-plan \
  check-graph-edge-identity \
  check-passage-fragments \
  check-section-search \
  check-publication-inventory \
  check-link-suggestions \
  check-image-embeds \
  check-obsidian-syntax \
  check-note-aliases \
  check-filename-slugs \
  check-tag-routes \
  check-title-fallback \
  check-collection-exclude \
  check-inventory-diff \
  check-reader-metadata \
  check-contextual-backlinks \
  check-local-links \
  check-local-images \
  check-fix-loop \
  check-partial-audit \
  check-previous-sitemap \
  check-markdown-source-links \
  check-link-graph-agreement \
  check-heading-aliases \
  check-related-notes \
  check-inventory-fragments \
  check-publication-pairing \
  check-passage-retention \
  check-private-coverage \
  check-recursive-collections \
  check-nested-vault-evaluator \
  check-retrieval-evaluation \
  check-similar-sections \
  check-qmd-evidence \
  check-vault-acceptance
do
  node "scripts/$fixture.mjs" || status=1
done
exit "$status"
