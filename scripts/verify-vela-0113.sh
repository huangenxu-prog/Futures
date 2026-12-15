#!/usr/bin/env bash
set -euo pipefail
# Offline candidate only: checked-in production scripts, gates and pins are untouched.
cd "$(dirname "$0")/.."
output="$(realpath "$1")"
tmp="$(mktemp -d)"
work="$tmp/work"
cleanup() { git worktree remove --force "$work" >/dev/null 2>&1 || true; rm -rf "$tmp"; }
trap cleanup EXIT
git worktree add --detach "$work" HEAD
mkdir -p "$output/licenses"
python3 - "$work" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
old = "3f2e31d42d96a87a064eacecf33cca4c881669ad"
new = "8368a670215bd1f1f6d3f86c24803d9c5af63456"
names = ("directional-candles", "adaptive-axis", "touch-series-anchor",
         "crosshair-readout", "native-average-style", "native-indicator-review", "detail-touch-zones")
for name in names:
    path = root / "scripts" / f"patch-vela-{name}.py"
    text = path.read_text()
    assert old in text or "0.11.2" in text, name
    # Exact version/commit pins only; patch bodies and acceptance remain unchanged.
    migrated = text.replace(old, new).replace("0.11.2", "0.11.3")
    assert migrated.replace(new, old).replace("0.11.3", "0.11.2") == text, name
    path.write_text(migrated)
path = root / "scripts/prepare-vela.sh"
text = path.read_text()
assert text.count(old) == 1
text = text.replace(old, new).replace("0.11.2", "0.11.3")
lines = text.splitlines(keepends=True)
matched = [i for i, line in enumerate(lines) if line.startswith("  npm run test -- ")]
assert len(matched) == 1
# Run all upstream tests, including the four existing copied Qihui suites.
lines[matched[0]] = "  npm run test\n"
path.write_text("".join(lines))
PY
git -C "$work" diff --check
test "$(git -C "$work" diff --name-only | wc -l | tr -d ' ')" = 8
git -C "$work" diff -- scripts > "$output/migration.diff"
# The original prepare script checks out the exact upstream commit, applies all
# seven patches in their original order (fail-closed anchors), runs tests, builds
# the real browser assets and pins the existing PineTS addon.
bash "$work/scripts/prepare-vela.sh"
(cd "$work" && node Experiments/VelaDemo/bridge-test.cjs)
cp "$work/ChartAssets/Vela/vela.global.min.js" "$output/"
cp "$work/ChartAssets/Vela/vela-pinets.global.min.js" "$output/"
cp -R "$work/ChartAssets/Vela/licenses/." "$output/licenses/"
python3 - "$output" <<'PY'
import json, sys
from pathlib import Path
p = Path(sys.argv[1]) / 'licenses'
assert json.loads((p / 'Vela-package.json').read_text())['version'] == '0.11.3'
assert '8368a670215bd1f1f6d3f86c24803d9c5af63456' in (p / 'Vela-Qihui-modifications.txt').read_text()
assert json.loads((p / 'Vela-PineTS-package.json').read_text())['version'] == '0.3.5'
PY
echo "VELA_0113_CANDIDATE_UPSTREAM_AND_PATCH_TESTS_OK"
