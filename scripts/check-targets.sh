#!/usr/bin/env bash
# Test generated targets using the pinned native-hosted compiler.
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/verify-ci-toolchain.sh
export PATH="$MOON_HOME/bin:$PATH"
for target in wasm wasm-gc native; do
  moon -C "$MOON_HOME/lib/core" bundle --target "$target" --deny-warn
  for gate in check test build; do
    moon "$gate" --target "$target" --deny-warn
  done
  moon -C vendor/clap test --target "$target" --deny-warn -p TheWaWaR/clap
  if [[ "$target" == wasm* ]]; then
    node scripts/check-input-boundaries.mjs "$PWD/_build/$target/debug/build/kurisu/lattice/cmd/main/main.wasm"
  fi
done
export LATTICE_NATIVE_CLI="$PWD/_build/native/debug/build/kurisu/lattice/cmd/main/main.exe"
node scripts/check-native-cli.mjs
node scripts/check-native-serve.mjs
node scripts/check-native-watch.mjs
# The reader and wiki-starter fixtures load these JS modules alongside the native CLI.
moon build examples/wasm_note --target js --deny-warn
moon build examples/local_graph --target js --deny-warn
bash scripts/check-cli-workflows.sh
