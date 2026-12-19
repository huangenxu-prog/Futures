#!/usr/bin/env bash
set -euo pipefail
umask 077
root=/opt/qihui-backtest-pwa
unit=qihui-backtest-pwa.service
tmp=$(mktemp -d)
changed=0
backup=
stage=package
finish() {
  rc=$?; trap - EXIT
  if (( rc )); then
    if (( changed )); then
      install -m 0644 "$backup/server.py" "$root/.server.py.grid53"
      mv -f "$root/.server.py.grid53" "$root/server.py"
      systemctl restart "$unit" || true
      echo GRID53_ROLLBACK >&2
    fi
    echo "GRID53_UPGRADE_FAILED stage=$stage" >&2
  fi
  rm -rf "$tmp"
  exit "$rc"
}
trap finish EXIT
awk '/^__PAYLOAD__$/ {p=1;next} p' "$0" | base64 -d > "$tmp/payload.tgz"
printf '%s  %s\n' '__SHA_PAYLOAD__' "$tmp/payload.tgz" | sha256sum -c --status
tar -xzf "$tmp/payload.tgz" --no-same-owner -C "$tmp"
if [[ ${1:-} == --verify ]]; then python3 -m py_compile "$tmp/server.py"; echo GRID53_PACKAGE_OK; exit 0; fi
stage=preflight
[[ $# -eq 0 && $EUID -eq 0 && -x "$root/venv/bin/python" ]]
exec 9>/run/lock/qihui-paper-upgrade.lock
flock -n 9
pid() { systemctl show "$1" -p MainPID --value 2>/dev/null || true; }
cfg() { curl --noproxy '*' -fsS --max-time 3 http://127.0.0.1:8096/api/config -o "$1"; }
ready() { cfg "$tmp/cfg" && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(not(d.get("grid53_v1") is True and d.get("optimizer_v1") is True and d.get("supported_directions")==["both","long","short"]))' "$tmp/cfg"; }
if ready; then echo GRID53_READY; exit 0; fi
printf '%s  %s\n' '__SHA_BASE__' "$root/server.py" | sha256sum -c --status || { echo GRID53_VERSION_MISMATCH >&2; exit 1; }
paper_pid=$(pid qihui-paper-ios.service)
market_pid=$(pid qihui-rebuild-market.service)
trade_pid=$(pid qihui-trade.service)
stage=test
(cd "$tmp" && PYTHONDONTWRITEBYTECODE=1 "$root/venv/bin/python" -W ignore -m unittest discover -q)
stage=restart
backup=$(mktemp -d /var/backups/qihui-grid53.XXXXXX)
cp -p "$root/server.py" "$backup/"
install -m 0644 "$tmp/server.py" "$root/.server.py.grid53"
changed=1
mv -f "$root/.server.py.grid53" "$root/server.py"
systemctl restart "$unit"
stage=verify
ok=0
for _ in {1..16}; do if ready 2>/dev/null; then ok=1; break; fi; sleep 1; done
[[ $ok == 1 ]]
[[ "$paper_pid" == "$(pid qihui-paper-ios.service)" && "$market_pid" == "$(pid qihui-rebuild-market.service)" && "$trade_pid" == "$(pid qihui-trade.service)" ]]
echo GRID53_READY
exit 0
__PAYLOAD__
