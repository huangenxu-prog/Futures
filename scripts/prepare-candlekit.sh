#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# The pinned upstream implementation remains authoritative. Apply the
# digest-checked, owner-approved visual dispatch hook at generation time.
target="$PWD/build/dependencies/CandleKit"
mkdir -p "$(dirname "$target")"
tmp="$(mktemp -d "$(dirname "$target")/candlekit.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
git -C "$tmp" init --quiet
git -C "$tmp" fetch --quiet --depth=1 https://github.com/LalanaChami/CandleKit.git 834f5618578757da9095c6ed11bb91e20476cb4e
git -C "$tmp" checkout --quiet --detach FETCH_HEAD
python3 scripts/patch-candlekit-custom-drawing.py "$tmp"
rm -rf "$target"
mv "$tmp" "$target"
