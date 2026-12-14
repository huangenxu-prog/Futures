#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="${1:-ChartAssets/PineRuntime}"
mkdir -p "$dest"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
expected=0566f4af419ec9cbed3f7dbcd8957d051c85948ea388cd6c528fa9af6e517259
verify() {
  test -s "$1" && printf '%s  %s\n' "$expected" "$1" | shasum -a 256 -c -
}
# The official npm package contains the same named browser build. Accept
# it only if its bytes match the pinned GitHub release asset digest.
if tarball="$(npm pack pinets@0.14.0 --ignore-scripts --silent --pack-destination "$tmp")" &&
   tar -xzf "$tmp/$tarball" -C "$tmp" package/dist/pinets.min.browser.js package/LICENSE &&
   verify "$tmp/package/dist/pinets.min.browser.js"; then
  cp "$tmp/package/dist/pinets.min.browser.js" "$dest/pinets.js"
  cp "$tmp/package/LICENSE" "$dest/LICENSE"
  echo "PINETS_VERIFIED_NPM"
else
  curl -fL --retry 3 --retry-all-errors --max-time 120 https://github.com/LuxAlgo/PineTS/releases/download/v0.14.0/pinets.min.browser.js -o "$tmp/pinets.js"
  verify "$tmp/pinets.js"
  cp "$tmp/pinets.js" "$dest/pinets.js"
  curl -fL --retry 3 --retry-all-errors --max-time 120 https://raw.githubusercontent.com/LuxAlgo/PineTS/v0.14.0/LICENSE -o "$dest/LICENSE"
  echo "PINETS_VERIFIED_RELEASE"
fi
verify "$dest/pinets.js"
cp Experiments/PineTS/offline-runtime.js "$dest/offline-runtime.js"
printf '%s\n' 'PineTS v0.14.0 — https://github.com/LuxAlgo/PineTS/tree/v0.14.0' 'AGPL-3.0-only; review distribution obligations before shipping.' > "$dest/UPSTREAM.txt"

# Owner-authorized three-engine App: only the normal application asset destination.
if [[ "$dest" == "ChartAssets/PineRuntime" && -f ChartAssets/Candidates/bridge.js ]]; then
  bash scripts/prepare-candidate-assets.sh
fi
