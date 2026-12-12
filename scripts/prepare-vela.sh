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
# Build the exact reviewed Vela version from its locked upstream source.
# Reviewed Qihui-only source patches: independent candle fill and adaptive
# compact price-axis gutter, read-only native input ownership, and the distinct
# same-series history pinch anchor correction; no alternate renderer.
# Upstream 0.11.2 includes lost-pointer recovery; retain the separate history
# anchor fix because upstream still shifts only zoomAnchorLogical.
VELA_COMMIT=3f2e31d42d96a87a064eacecf33cca4c881669ad
mkdir -p "$tmp/vela"
git -C "$tmp/vela" init -q
git -C "$tmp/vela" fetch --depth=1 https://github.com/LuxAlgo/Vela.git "$VELA_COMMIT"
git -C "$tmp/vela" checkout --detach -q FETCH_HEAD
test "$(git -C "$tmp/vela" rev-parse HEAD)" = "$VELA_COMMIT"
python3 scripts/patch-vela-directional-candles.py "$tmp/vela"
python3 scripts/patch-vela-adaptive-axis.py "$tmp/vela"
python3 scripts/patch-vela-input-ownership.py "$tmp/vela"
python3 scripts/patch-vela-pinch-history-anchor.py "$tmp/vela"
git -C "$tmp/vela" diff --check
(
  cd "$tmp/vela"
  npm ci --ignore-scripts --no-audit --no-fund
  npm run test -- test/native-barcolor-candles.test.ts test/input-touch.test.ts test/native-history-load.test.ts
  npm run build
)
fetch_package '@luxalgo/vela-pinets@0.3.5' "$tmp/addon"
dest=ChartAssets/Vela
mkdir -p "$dest/licenses"
cp "$tmp/vela/dist/vela.global.min.js" "$dest/"
cp "$tmp/addon/dist/vela-pinets.global.min.js" "$dest/"
cp "$tmp/vela/LICENSE" "$dest/licenses/Vela.txt"
cp "$tmp/vela/NOTICE" "$dest/licenses/Vela-NOTICE.txt"
printf '%s\n' "Vela source commit $VELA_COMMIT (v0.11.2)" 'Modified by Qihui: directional candle body visibility in Canvas2D/WebGL2 and measured compact price-axis gutter with right-aligned ticks and chips; read-only input-region notification for native UIKit gestures; same-series pinch anchor correction on history prepend/trim; unchanged market data.' 'Source and license: https://github.com/LuxAlgo/Vela' 'Patches: scripts/patch-vela-directional-candles.py, scripts/patch-vela-adaptive-axis.py, scripts/patch-vela-input-ownership.py, scripts/patch-vela-pinch-history-anchor.py' > "$dest/licenses/Vela-Qihui-modifications.txt"
cp "$tmp/addon/LICENSE" "$dest/licenses/Vela-PineTS-AGPL.txt"
cp "$tmp/vela/package.json" "$dest/licenses/Vela-package.json"
cp "$tmp/addon/package.json" "$dest/licenses/Vela-PineTS-package.json"
printf '%s\n' 'PineTS is embedded in the Vela-PineTS browser bundle; AGPL-3.0.' 'https://github.com/LuxAlgo/Vela-pinets' 'https://github.com/LuxAlgo/PineTS' > "$dest/licenses/PineTS-source.txt"
node --check "$dest/bridge.js"
node --check "$dest/vela.global.min.js"
node --check "$dest/vela-pinets.global.min.js"
shasum -a 256 "$dest/"*.js > "$dest/licenses/asset-sha256.txt"
