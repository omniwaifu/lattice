#!/usr/bin/env bash
# Validate the native-hosted compiler profile, including cached installations.
set -euo pipefail
: "${MOON_HOME:?Set MOON_HOME to the installed toolchain directory}"
MOON_HOME=$(realpath -m "$MOON_HOME")
export MOON_HOME
[[ "$(uname -ms)" == 'Linux x86_64' ]] || { echo 'Expected Linux x86_64' >&2; exit 1; }
[[ "$(node --version)" == 'v26.12.1' ]] || { echo 'Expected Node 26.12.1' >&2; exit 1; }
cd "$MOON_HOME"
sha256sum --check --strict <<'HASHES'
a6c5692bd2f3103b82d9c17acb0476eff77e446920839eff66f0a6b6151d939b  bin/moon
b54c62d068a90741fbe88a433fe8f0fd00ceee80616b144bc06f83e5ba878fcf  bin/moonrun
a3da6291c0485b5cfca9fb531e7d1a40beb3c046f633b991e462c25072fd1201  bin/moonc
aab42fb5159c32e3c00ed523ee3f93b2ed0706d33eb46170cbd4edaca3e10256  bin/moonfmt
521cba5e5527520f0212e9452ce541bcafecf525630a4df4f196925bd20e57c7  bin/mooninfo
54e0bd3ed7e0dc98f9388b5e728ebc851eff7d2952e5a1b06b5608c4668f0309  bin/internal/tcc
36196f493a6457c381ea4d391f289216ffb8aa44032271c62e19e238b7e0ccea  include/moonbit.h
dfa569d35aee2c54d9c708869d497b456673cb119cafea2243d9932616b63124  lib/core/moon.mod
HASHES
[[ -f lib/core/_build/js/release/bundle/builtin/builtin.core ]] || { echo 'Missing bundled JS core' >&2; exit 1; }
version=$(bin/moon version --all)
grep -Eq '^moon 0\.1\.20261218 \(6ec65ea ' <<< "$version" &&
  grep -Eq '^moonc v1\.0\.0-rc3\+59b6157b9 ' <<< "$version" &&
  grep -Eq '^moonrun 0\.1\.20261218 \(6ec65ea ' <<< "$version" \
  || { echo 'Unexpected toolchain version' >&2; exit 1; }
printf '%s\n' "$version"
