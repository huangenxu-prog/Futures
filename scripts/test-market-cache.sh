#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources/CacheSelfTest"
cp "$root/App/Models/MarketBar.swift" "$root/App/Models/MarketSnapshotStore.swift" "$root/scripts/MarketSnapshotStoreSelfTest.swift" "$work/Sources/CacheSelfTest/"
cat > "$work/Package.swift" <<'EOF'
// swift-tools-version: 6.1
import PackageDescription
let package = Package(
    name: "QihuiMarketCacheCheck",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.0")],
    targets: [.executableTarget(name: "CacheSelfTest", dependencies: [.product(name: "GRDB", package: "GRDB.swift")])],
    swiftLanguageModes: [.v5]
)
EOF
swift run --package-path "$work" CacheSelfTest
