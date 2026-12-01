#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="${1:-ChartAssets/PineRuntime}"
mkdir -p "$dest"
curl -fL --retry 3 --max-time 120 https://github.com/LuxAlgo/PineTS/releases/download/v0.14.0/pinets.min.browser.js -o "$dest/pinets.js.tmp"
echo "0566f4af419ec9cbed3f7dbcd8957d051c85948ea388cd6c528fa9af6e517259  $dest/pinets.js.tmp" | shasum -a 256 -c -
mv "$dest/pinets.js.tmp" "$dest/pinets.js"
cp Experiments/PineTS/offline-runtime.js "$dest/offline-runtime.js"
curl -fL --retry 3 --max-time 120 https://raw.githubusercontent.com/LuxAlgo/PineTS/v0.14.0/LICENSE -o "$dest/LICENSE"
printf '%s\n' 'PineTS v0.14.0 — https://github.com/LuxAlgo/PineTS/tree/v0.14.0' 'AGPL-3.0-only; review distribution obligations before shipping.' > "$dest/UPSTREAM.txt"
