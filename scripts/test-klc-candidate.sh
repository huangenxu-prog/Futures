#!/usr/bin/env bash
set -euo pipefail
APP="$1"
OUT="$2"
mkdir -p "$OUT"
UDID=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; d=json.load(sys.stdin)["devices"]; p=[x for xs in d.values() for x in xs if x["name"].startswith("iPhone")]; print(next((x["udid"] for x in p if x["name"]=="iPhone 17"),p[0]["udid"]))')
BUNDLE=com.huangenxu.futures
xcrun simctl boot "$UDID" || true
python3 - "$UDID" <<'PY'
import subprocess,sys
subprocess.run(["xcrun","simctl","bootstatus",sys.argv[1],"-b"],check=True,timeout=180)
PY
xcrun simctl terminate "$UDID" "$BUNDLE" || true
xcrun simctl install "$UDID" "$APP"
DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
rm -f "$DATA/Documents/klc-candidate.json" "$DATA/Documents/chart-replay.json"
xcrun simctl launch "$UDID" "$BUNDLE" -qihui-chart-replay
for i in $(seq 1 60); do
  if [[ -s "$DATA/Documents/klc-candidate.json" ]] && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get("volume")==524 and d.get("ok") else 1)' "$DATA/Documents/klc-candidate.json"; then break; fi
  sleep 1
done
xcrun simctl io "$UDID" screenshot "$OUT/screenshot.png"
cp "$DATA/Documents/klc-candidate.json" "$OUT/result.json"
python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d); assert d["ok"] and d["rows"]==500 and d["volume"]==524 and d["time"]==1795499400 and d["tailUpdates"]>0 and d["indicatorCount"]>0 and d["nativeProbe"]["indicatorCreated"] and d["nativeProbe"]["overlayCreated"] and d["nativeProbe"]["indicatorCount"]>=26 and d["nativeProbe"]["overlayCount"]>=16' "$OUT/result.json"
