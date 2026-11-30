#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl --fail --location --retry 2 --max-time 60 https://www.lua.org/ftp/lua-5.4.9.tar.gz -o "$tmp/lua.tgz"
echo "2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6  $tmp/lua.tgz" | shasum -a 256 -c -
tar -xzf "$tmp/lua.tgz" -C "$tmp"
lua="$tmp/lua-5.4.9/src"
ta="$root/Vendor/CTALib/Sources/CTALib"
bridge="$root/Vendor/CLuaFormula"
# Formula runtime never opens standard libraries. Compile only the official
# Lua VM and auxiliary API; os.execute/system is unavailable on iOS.
sources=()
for unit in lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem lobject lopcodes lparser lstate lstring ltable ltm lundump lvm lzio lauxlib; do
  test -f "$lua/$unit.c"
  sources+=("$lua/$unit.c")
done
cc -O2 -I"$lua" -I"$ta/include" -I"$ta/private" -I"$bridge/include" "${sources[@]}" "$ta"/*.c "$bridge/qh_lua_formula.c" "$root/scripts/LuaFormulaSelfTest.c" -lm -o "$tmp/test"
"$tmp/test"

# Materialize the same verified sources for SwiftPM and host Swift tests.
if [ "${1:-}" = "--prepare-ios" ]; then
  generated="$bridge/lua-source"
  rm -rf "$generated"
  mkdir -p "$generated"
  for f in "${sources[@]}" "$lua"/*.h; do cp "$f" "$generated/"; done
  dest="${RUNNER_TEMP:?}/qihui-lua"
  rm -rf "$dest"
  mkdir -p "$dest"
  for f in "$generated"/*.c "$bridge/qh_lua_formula.c"; do
    cc -O2 -I"$generated" -I"$ta/include" -I"$bridge/include" -c "$f" -o "$dest/$(basename "$f" .c).o"
  done
  ar rcs "$dest/libqihuilua.a" "$dest"/*.o
fi
