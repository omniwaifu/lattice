#!/usr/bin/env bash
# Run every gate even if an earlier one fails; preserve each command's exit code.
set -u
cd "$(dirname "$0")/.."
status=0
bash scripts/verify-ci-toolchain.sh || exit $?
export PATH="$MOON_HOME/bin:$PATH"
for gate in check test build; do
  echo "Running moon $gate --target js --deny-warn"
  moon "$gate" --target js --deny-warn || status=1
done
echo "Running vendored clap tests --target js --deny-warn"
moon -C vendor/clap test --target js --deny-warn -p TheWaWaR/clap || status=1
# The shared vault fixture also inspects supplied-text Wasm artifacts.
moon -C "$MOON_HOME/lib/core" bundle --target wasm-gc --deny-warn &&
  moon build examples/wasm_note --target wasm-gc --deny-warn &&
  moon build examples/prepared_search --target wasm-gc --deny-warn || status=1
bash scripts/check-cli-workflows.sh || status=1
# The README runs literal Node commands. These watcher fixtures instrument Node.
node scripts/check-readme.mjs || status=1
node scripts/check-js-serve.mjs || status=1
node scripts/check-js-watch.mjs || status=1
node scripts/check-watch-retention.mjs || status=1
node --test examples/agent_evidence/evidence.test.mjs || status=1
exit "$status"
