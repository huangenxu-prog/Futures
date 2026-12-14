#!/usr/bin/env bash
# Assemble the exact existing offline Worker resources for actual-app tests.
set -euo pipefail
cd "$(dirname "$0")/.."
repo_root="$PWD"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
export RUNNER_TEMP="$scratch"
cp -R Experiments/LightweightWebWorker "$RUNNER_TEMP/lw-web"
cp Experiments/PineTS/fixtures/uptrick-brt.pine "$RUNNER_TEMP/lw-web/"
bash scripts/prepare-pinets.sh "$RUNNER_TEMP/lw-web/PineRuntime"
curl -fsSL --retry 3 https://raw.githubusercontent.com/tradingview/LightweightChartsIOS/v5.2.0/Sources/LightweightCharts/Assets/lightweight-charts.js -o "$RUNNER_TEMP/lw-web/lightweight-charts.js"
test "$(git hash-object "$RUNNER_TEMP/lw-web/lightweight-charts.js")" = 83eb624abd19a1dd38584714f4bbd280d80abd67
cd "$RUNNER_TEMP/lw-web"
npm init -y
npm install --save-exact esbuild@0.25.12
git init -q "$RUNNER_TEMP/vela-input-src"
git -C "$RUNNER_TEMP/vela-input-src" fetch --depth=1 https://github.com/LuxAlgo/Vela.git 3f2e31d42d96a87a064eacecf33cca4c881669ad
git -C "$RUNNER_TEMP/vela-input-src" checkout --detach -q FETCH_HEAD
test "$(git -C "$RUNNER_TEMP/vela-input-src" rev-parse HEAD)" = 3f2e31d42d96a87a064eacecf33cca4c881669ad
cp vela-entry.ts "$RUNNER_TEMP/vela-input-src/qihui-entry.ts"
npx esbuild "$RUNNER_TEMP/vela-input-src/qihui-entry.ts" --bundle --format=iife --global-name=QihuiVelaInteraction --outfile=vela-interaction.js
cp "$RUNNER_TEMP/vela-input-src/LICENSE" Vela-interaction-LICENSE.txt
cp "$RUNNER_TEMP/vela-input-src/NOTICE" Vela-interaction-NOTICE.txt
python3 "$RUNNER_TEMP/lw-web/prepare-offline-probe.py" "$repo_root/ChartAssets/PineRuntime/LightweightWorker"
