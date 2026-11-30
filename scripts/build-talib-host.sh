#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
src="$root/Vendor/CTALib/Sources/CTALib"
dest="${RUNNER_TEMP:?}/qihui-talib"
mkdir -p "$dest"
for file in "$src"/*.c; do
  clang -O2 -I"$src/include" -I"$src/private" -c "$file" -o "$dest/$(basename "$file" .c).o"
done
ar rcs "$dest/libqihuitalib.a" "$dest"/*.o
swiftc -O -I "$src/include" -L "$dest" -lqihuitalib "$root/App/Models/TALibMath.swift" "$root/scripts/TALibMathSelfTest.swift" -o "$dest/check"
"$dest/check"
