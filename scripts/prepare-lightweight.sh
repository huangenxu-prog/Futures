#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest=ChartAssets/Lightweight
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
tarball="$(npm pack lightweight-charts@5.4.0 --ignore-scripts --silent --pack-destination "$tmp")"
tar -xzf "$tmp/$tarball" -C "$tmp"
node -e 'if(require(process.argv[1]).version!=="5.4.0")process.exit(1)' "$tmp/package/package.json"
test -s "$tmp/package/dist/lightweight-charts.standalone.production.js"
cp "$tmp/package/dist/lightweight-charts.standalone.production.js" "$dest/lightweight-charts.js"
if test -s "$tmp/package/LICENSE"; then cp "$tmp/package/LICENSE" "$dest/LICENSE"; else curl -fL --retry 3 https://raw.githubusercontent.com/tradingview/lightweight-charts/v5.4.0/LICENSE -o "$dest/LICENSE"; fi
if test -s "$tmp/package/NOTICE"; then cp "$tmp/package/NOTICE" "$dest/NOTICE"; fi
shasum -a 256 "$dest/lightweight-charts.js" > "$dest/UPSTREAM.sha256"
printf '%s\n' 'TradingView Lightweight Charts 5.4.0 — Apache-2.0' 'https://www.tradingview.com/lightweight-charts/' > "$dest/UPSTREAM.txt"
node --check "$dest/bridge.js"
