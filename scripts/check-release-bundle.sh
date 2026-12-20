#!/usr/bin/env bash
# A release bundle's CLI and reader runtime must build an existing wiki site,
# outside the checkout, byte-for-byte like the source checkout. Needs the JS CLI,
# local_graph JS and prepared_search wasm-gc builds; pass a native CLI path to
# check the native executable too.
set -euo pipefail
cd "$(dirname "$0")/.."
native=${1:-}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if [[ -n "$native" ]]; then
  node scripts/package-release.mjs "$work/bundle" --native "$native"
else
  node scripts/package-release.mjs "$work/bundle"
fi
(cd "$work/bundle" && sha256sum --check --strict --quiet SHA256SUMS)
# The CLI is one module: Node built-ins only, nothing loaded from the checkout.
if grep -hoE "^(import|export)\b[^;]*from *\"[^\"]*\"|(require|import)\(['\"][^'\"]*['\"]\)" \
  "$work/bundle/lattice.mjs" | grep -vE "[\"']node:[a-z_/]+[\"']\)?$"; then
  echo 'release CLI imports a module outside Node built-ins' >&2; exit 1
fi

node scripts/create-wiki.mjs "$work/source-site" >/dev/null
cp -r "$work/source-site" "$work/bundle-site"
# Rebuild the bundle site's reader from release files alone.
rm -r "$work/bundle-site/content/static/search" "$work/bundle-site/templates/page.html" \
  "$work/bundle-site/templates/wiki-navigation.html"
cp -r "$work/bundle/search" "$work/bundle-site/content/static/search"
cp "$work/bundle/templates/page.html" "$work/bundle/templates/wiki-navigation.html" "$work/bundle-site/templates/"

source_cli="$PWD/_build/js/debug/build/kurisu/lattice/cmd/main/main.js"
(cd "$work/source-site" && node "$source_cli" check >/dev/null && node "$source_cli" build --strict-wikilinks --fresh-output -o "$work/out-source" >/dev/null)
# Run the bundle from outside the checkout, as a downloaded release would be.
(cd "$work/bundle-site" && node "$work/bundle/lattice.mjs" check >/dev/null &&
  node "$work/bundle/lattice.mjs" build --strict-wikilinks --fresh-output -o "$work/out-bundle" >/dev/null)
diff -r "$work/out-source" "$work/out-bundle"
if [[ -n "$native" ]]; then
  (cd "$work/bundle-site" && "$work/bundle/lattice-linux-x64" check >/dev/null &&
    "$work/bundle/lattice-linux-x64" build --strict-wikilinks --fresh-output -o "$work/out-native" >/dev/null)
  diff -r "$work/out-source" "$work/out-native"
fi
echo "Release bundle builds the wiki starter identically${native:+ with the JS and native CLIs}"
