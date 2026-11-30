#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
archive=$(cd "$TMP" && npm pack klinecharts@10.1.1 --ignore-scripts --silent)
tar -xzf "$TMP/$archive" -C "$TMP"
test -s "$TMP/package/dist/umd/klinecharts.min.js"
cp "$TMP/package/dist/umd/klinecharts.min.js" ChartAssets/klinecharts.js
mkdir -p ChartAssets/licenses
cp "$TMP/package/LICENSE" ChartAssets/licenses/LICENSE
if [[ -f "$TMP/package/NOTICE" ]]; then cp "$TMP/package/NOTICE" ChartAssets/licenses/NOTICE; fi
shasum -a 256 ChartAssets/klinecharts.js > ChartAssets/licenses/asset-sha256.txt
node --check ChartAssets/chart.js
