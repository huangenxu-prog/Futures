#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fetch_package() {
  local package="$1" dest="$2" tarball
  mkdir -p "$dest"
  tarball="$(npm pack "$package" --ignore-scripts --silent --pack-destination "$tmp")"
  tar -xzf "$tmp/$tarball" --strip-components=1 -C "$dest"
}
fetch_package '@luxalgo/vela@0.10.20' "$tmp/vela"
fetch_package '@luxalgo/vela-pinets@0.3.5' "$tmp/addon"
dest=ChartAssets/Vela
mkdir -p "$dest/licenses"
cp "$tmp/vela/dist/vela.global.min.js" "$dest/"
cp "$tmp/addon/dist/vela-pinets.global.min.js" "$dest/"
cp "$tmp/vela/LICENSE" "$dest/licenses/Vela.txt"
cp "$tmp/vela/NOTICE" "$dest/licenses/Vela-NOTICE.txt"
cp "$tmp/addon/LICENSE" "$dest/licenses/Vela-PineTS-AGPL.txt"
cp "$tmp/vela/package.json" "$dest/licenses/Vela-package.json"
cp "$tmp/addon/package.json" "$dest/licenses/Vela-PineTS-package.json"
printf '%s\n' 'PineTS is embedded in the Vela-PineTS browser bundle; AGPL-3.0.' 'https://github.com/LuxAlgo/Vela-pinets' 'https://github.com/LuxAlgo/PineTS' > "$dest/licenses/PineTS-source.txt"
node --check "$dest/bridge.js"
node --check "$dest/vela.global.min.js"
node --check "$dest/vela-pinets.global.min.js"
shasum -a 256 "$dest/"*.js > "$dest/licenses/asset-sha256.txt"
