#!/usr/bin/env bash
set -euo pipefail
root=/opt/qihui-rebuild
service=${1:-market}
case "$service" in
  market) ;;
  sim) root=/opt/qihui-rebuild-sim ;;
  *) echo "Expected market or sim" >&2; exit 2 ;;
esac
unit="qihui-rebuild-$service.service"
exec 9>"$root/deploy.lock"
flock -x 9
if [[ -d "/etc/systemd/system/$unit.d" ]]; then
  echo "Refusing generic rollback of an overridden unit; use the verified cutover-specific rollback." >&2
  exit 3
fi
systemctl stop "$unit"
previous=$(readlink "$root/previous" || true)
if [[ -z $previous ]]; then
  echo "First-install rollback: isolated unit stopped. Pilot database retained."
  exit 0
fi
[[ $previous == "$root/releases/"* && -f "$previous/ready" ]]
ln -sfn "$previous" "$root/current.rollback"
mv -Tf "$root/current.rollback" "$root/current"
install -m 0644 "$previous/server/rebuild/ops/$unit" "/etc/systemd/system/$unit"
systemctl daemon-reload
systemctl start "$unit"
systemctl is-active "$unit"
