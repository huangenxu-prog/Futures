#!/usr/bin/env bash
# Isolated staging only. Run from a clean rebuild/mature-stack checkout.
set -euo pipefail
root=/opt/qihui-rebuild
unit=qihui-rebuild-market.service
repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
[[ $(id -u) == 0 && $(git -C "$repo" branch --show-current) == rebuild/mature-stack ]]
[[ -z $(git -C "$repo" status --porcelain --untracked-files=no) ]]
install -d -m 0755 "$root/releases"
exec 9>"$root/deploy.lock"
flock -x 9
sha=$(git -C "$repo" rev-parse HEAD)
release="$root/releases/$sha"
if [[ ! -f "$release/ready" ]]; then
  install -d -m 0755 "$release"
  git -C "$repo" archive "$sha" server/rebuild | tar -x -C "$release"
  python3 -m venv "$release/venv"
  "$release/venv/bin/pip" install -r "$release/server/rebuild/requirements.txt"
  "$release/venv/bin/python" -c 'import fastapi, uvicorn, tqsdk, talib'
  install -m 0755 "$release/server/rebuild/ops/start-market" "$release/start-market"
  touch "$release/ready"
fi
# Installation deliberately stages files only. Activation is a separate step.
old=$(readlink "$root/current" || true)
link() { ln -sfn "$1" "$root/$2.new"; mv -Tf "$root/$2.new" "$root/$2"; }
if [[ -n $old && $old != "$release" ]]; then link "$old" previous; fi
link "$release" current
install -m 0644 "$release/server/rebuild/ops/$unit" "/etc/systemd/system/$unit"
systemctl daemon-reload
echo "Staged $sha. Configure /etc/qihui-rebuild, then start the isolated unit for acceptance."
