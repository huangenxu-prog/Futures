#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
for spec in lightweight-charts@5.3.0 klinecharts@10.1.1; do
  pkg=${spec%@*}
  npm view "$spec" version dist.integrity --json
  archive=$(cd "$TMP" && npm pack "$spec" --ignore-scripts --silent)
  mkdir -p "$TMP/$pkg"
  tar -xzf "$TMP/$archive" -C "$TMP/$pkg"
done
cp "$TMP/lightweight-charts/package/dist/lightweight-charts.standalone.production.js" Web/lightweight-charts.js
cp "$TMP/klinecharts/package/dist/umd/klinecharts.min.js" Web/klinecharts.js
mkdir -p Web/licenses
for pkg in lightweight-charts klinecharts; do
  test -f "$TMP/$pkg/package/LICENSE"
  cp "$TMP/$pkg/package/LICENSE" "Web/licenses/$pkg-LICENSE"
  if [[ -f "$TMP/$pkg/package/NOTICE" ]]; then cp "$TMP/$pkg/package/NOTICE" "Web/licenses/$pkg-NOTICE"; fi
done
shasum -a 256 Web/lightweight-charts.js Web/klinecharts.js | tee Web/licenses/asset-sha256.txt
