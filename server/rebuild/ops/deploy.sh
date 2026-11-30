#!/usr/bin/env bash
# Isolated staging only. Run from a clean rebuild/mature-stack checkout.
set -euo pipefail
root=/opt/qihui-rebuild
service=${1:-market}
case "$service" in
  market) ;;
  sim) root=/opt/qihui-rebuild-sim ;;
  *) echo "Expected market or sim" >&2; exit 2 ;;
esac
unit="qihui-rebuild-$service.service"
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
[[ $(id -u) == 0 && $(git -C "$repo" branch --show-current) == rebuild/mature-stack ]]
[[ -z $(git -C "$repo" status --porcelain --untracked-files=no) ]]
install -d -m 0755 "$root/releases"
exec 9>"$root/deploy.lock"
flock -x 9
# Refuse active units and external drop-ins; this script is staging only.
if systemctl is-active --quiet "$unit" || [[ -d "/etc/systemd/system/$unit.d" ]]; then
  echo "Refusing to stage over an active or overridden unit; use a separate acceptance host." >&2
  exit 3
fi
sha=$(git -C "$repo" rev-parse HEAD)
release="$root/releases/$sha"
if [[ ! -f "$release/ready" ]]; then
  install -d -m 0755 "$release"
  git -C "$repo" archive "$sha" server/rebuild server/trade_gateway.py | tar -x -C "$release"
  python3 -m venv "$release/venv"
  "$release/venv/bin/pip" install -r "$release/server/rebuild/requirements.txt" -r "$release/server/rebuild/requirements-backtest.txt"
  "$release/venv/bin/pip" check
  "$release/venv/bin/python" -c 'import fastapi, uvicorn, tqsdk, talib, backtrader; assert backtrader.__version__ == "1.9.78.123"'
  if [[ $service == market ]]; then
    "$release/venv/bin/python" "$release/server/rebuild/ops/accept_backtest.py" --offline-worker "$release/server/rebuild/backtest_worker.py"
  fi
  install -m 0755 "$release/server/rebuild/ops/start-$service" "$release/start-$service"
  touch "$release/ready"
fi
# Recheck even an existing ready release before changing links.
"$release/venv/bin/python" -c 'import backtrader; assert backtrader.__version__ == "1.9.78.123"'
# Installation deliberately stages files only. Activation is a separate step.
old=$(readlink "$root/current" || true)
link() { ln -sfn "$1" "$root/$2.new"; mv -Tf "$root/$2.new" "$root/$2"; }
if [[ -n $old && $old != "$release" ]]; then link "$old" previous; fi
link "$release" current
install -m 0644 "$release/server/rebuild/ops/$unit" "/etc/systemd/system/$unit"
systemctl daemon-reload
echo "Staged $sha. Configure /etc/qihui-rebuild, then start the isolated unit for acceptance."
