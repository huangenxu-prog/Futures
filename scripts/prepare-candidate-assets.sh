#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
web="$PWD/ChartAssets/Candidates"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
archive="$(npm pack klinecharts@10.1.1 --ignore-scripts --silent --pack-destination "$tmp")"
tar -xzf "$tmp/$archive" -C "$tmp"
mkdir -p "$web/licenses"
node -e 'const fs=require("fs"),p=require("path"),base=process.argv[1],dest=process.argv[2],m=require(p.resolve(base,"package.json"));if(m.version!=="10.1.1")throw Error("KLineChart version mismatch");fs.copyFileSync(p.join(base,m.unpkg),p.join(dest,"klc.umd.js"));for(const n of ["LICENSE","NOTICE","package.json"]){if(fs.existsSync(p.join(base,n)))fs.copyFileSync(p.join(base,n),p.join(dest,"licenses","KLC-"+n));}' "$tmp/package" "$web"
upstream="$tmp/renderer"
git init -q "$upstream"
git -C "$upstream" fetch --depth 1 https://github.com/deepentropy/lightweight-charts-indicators.git b986fb1655e066daab69bc0b3184f4f192defeb4
git -C "$upstream" checkout --detach FETCH_HEAD
test "$(git -C "$upstream" rev-parse HEAD)" = b986fb1655e066daab69bc0b3184f4f192defeb4
(
 cd "$upstream"
 node -e "const p=require('./package-lock.json').packages; if(p[''].version!=='0.29.1'||p['node_modules/lightweight-charts'].version!=='5.2.1'||p['node_modules/oakscriptjs'].version!=='0.28.0') process.exit(1)"
 npm ci --ignore-scripts --no-audit --no-fund
 cat > pilot-entry.ts <<'EOF'
export {createChart,CandlestickSeries,HistogramSeries} from 'lightweight-charts';
export {IndicatorRenderer} from './src/render/index';
import * as sma from './src/standard/sma';
import * as ema from './src/standard/ema';
import * as hma from './src/standard/hma';
import * as dema from './src/standard/dema';
import * as tema from './src/standard/tema';
import * as smma from './src/standard/smma';
import * as macd from './src/standard/macd';
import * as bb from './src/standard/bb';
import * as rsi from './src/standard/rsi';
import * as atr from './src/standard/atr';
import * as roc from './src/standard/roc';
import * as sar from './src/standard/parabolic-sar';
import * as adx from './src/standard/adx';
export const studies={SMA:sma,EMA:ema,HMA:hma,DEMA:dema,TEMA:tema,'RMA (SMMA)':smma,macd,bb,rsi,atr,roc,sar,adx};
EOF
 ./node_modules/.bin/esbuild pilot-entry.ts --bundle --format=iife --global-name=RendererPilot --outfile="$web/renderer.js"
 for package in . node_modules/lightweight-charts node_modules/oakscriptjs; do
   name="$(node -p "require('./$package/package.json').name" | tr / _)"
   for file in LICENSE LICENSE.md NOTICE package.json; do
     if [[ -f "$package/$file" ]]; then cp "$package/$file" "$web/licenses/$name-$file"; fi
   done
 done
)
printf '%s\n' 'KLineChart 10.1.1; Lightweight Charts 5.2.1; IndicatorRenderer 0.29.1 b986fb1655e066daab69bc0b3184f4f192defeb4; PineTS 0.14.0' > "$web/licenses/UPSTREAM.txt"
for file in "$web"/*.js; do node --check "$file"; done
shasum -a 256 "$web"/*.js > "$web/licenses/asset-sha256.txt"
