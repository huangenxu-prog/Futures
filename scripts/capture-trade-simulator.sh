#!/usr/bin/env bash
# Run from a disposable checkout on macOS. No installed credentials, endpoint or SDK account.
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
capture_dir=${1:?absolute output directory}
mkdir -p "$capture_dir"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
git -C "$repo" archive HEAD | tar -x -C "$work"
cd "$work"
cat scripts/trade-simulator-fixture.swift.txt >>App/Views/CloudTradingAccountView.swift
cat > App/QihuiappApp.swift <<'SWIFT'
import SwiftUI
@main struct TradeCaptureApp: App {
    var body: some Scene {
        WindowGroup { NavigationStack { TradingCenterView.screenshot(ProcessInfo.processInfo.arguments.last ?? "futures") } }
    }
}
SWIFT
swift scripts/generate-app-icon.swift
xcodegen generate
udid=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(d["udid"] for k,ds in sorted(json.load(sys.stdin)["devices"].items(),reverse=True) if "iOS" in k for d in ds if "iPhone" in d["name"]))')
xcrun simctl boot "$udid" || xcrun simctl bootstatus "$udid" -b
xcrun simctl bootstatus "$udid" -b
xcodebuild -quiet -project Futures.xcodeproj -scheme Futures -configuration Debug -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$work/build" INFOPLIST_KEY_QIHUI_API_BASE_URL=https://127.0.0.1:1 build
xcrun simctl install "$udid" "$work/build/Build/Products/Debug-iphonesimulator/Futures.app"
for scene in futures option confirm notice; do
  xcrun simctl launch --terminate-running-process "$udid" com.huangenxu.futures "$scene"
  sleep 2
  xcrun simctl io "$udid" screenshot "$capture_dir/$scene.png"
done
