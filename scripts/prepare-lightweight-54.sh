#!/usr/bin/env bash
# Official 5.4.0 standalone JavaScript. The Swift 5.2 wrapper is not used by this route.
set -euo pipefail
dest="${1:?destination directory required}"
mkdir -p "$dest"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
tarball="$(npm pack lightweight-charts@5.4.0 --ignore-scripts --silent --pack-destination "$scratch")"
tar -xzf "$scratch/$tarball" -C "$scratch"
node -e 'if(require(process.argv[1]).version!=="5.4.0")process.exit(1)' "$scratch/package/package.json"
src="$scratch/package/dist/lightweight-charts.standalone.production.js"
test "$(shasum -a 256 "$src" | awk '{print $1}')" = c46c8cf0ece6dbb2c827220ac3c4f530b839766b3f87ec604c6e4a4587f48cbd
cp "$src" "$dest/lightweight-charts.js"
if test -s "$scratch/package/LICENSE"; then
  cp "$scratch/package/LICENSE" "$dest/LightweightCharts-LICENSE.txt"
else
  curl -fsSL --retry 3 https://raw.githubusercontent.com/tradingview/lightweight-charts/v5.4.0/LICENSE -o "$dest/LightweightCharts-LICENSE.txt"
fi
if test -s "$scratch/package/NOTICE"; then cp "$scratch/package/NOTICE" "$dest/LightweightCharts-NOTICE.txt"; else cp "$(dirname "$0")/../App/Resources/LightweightCharts-NOTICE.txt" "$dest/LightweightCharts-NOTICE.txt"; fi
echo LW_OFFICIAL_5_4_SHA256_OK c46c8cf0ece6dbb2c827220ac3c4f530b839766b3f87ec604c6e4a4587f48cbd
test -s "$dest/LightweightCharts-NOTICE.txt"
