#!/usr/bin/env bash
set -euo pipefail
umask 077
paper=/opt/qihui-paper-ios
back=/opt/qihui-backtest-pwa
psvc=qihui-paper-ios.service
bsvc=qihui-backtest-pwa.service
tmp=$(mktemp -d)
stage=package
changed=0
backup=
rollback() {
  rc=$?; trap - EXIT
  if (( rc )); then
    if (( changed )); then
      install -m 0644 "$backup/paper/engine.py" "$paper/engine.py"
      install -m 0644 "$backup/paper/server.py" "$paper/server.py"
      install -m 0644 "$backup/backtest/engine.py" "$back/engine.py"
      install -m 0644 "$backup/backtest/server.py" "$back/server.py"
      systemctl restart "$bsvc" "$psvc" || true
      echo "PAPER_REVERSE_ROLLBACK"
    fi
    echo "PAPER_REVERSE_FAILED stage=$stage" >&2
  fi
  rm -rf "$tmp"; exit "$rc"
}
trap rollback EXIT
awk '/^__PAYLOAD__$/ {p=1;next} p' "$0" | base64 -d > "$tmp/payload.tgz"
printf '%s  %s\n' '__SHA_PAYLOAD__' "$tmp/payload.tgz" | sha256sum -c --status
tar -xzf "$tmp/payload.tgz" --no-same-owner -C "$tmp"
(cd "$tmp/paper" && PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -q)
if [[ ${1:-} == --verify ]]; then echo PAPER_REVERSE_PACKAGE_OK; exit 0; fi
stage=preflight
[[ $# -eq 0 && $EUID -eq 0 && -x "$back/venv/bin/python" ]]
exec 9>/run/lock/qihui-paper-upgrade.lock
flock -n 9
get() { curl --noproxy '*' -fsS --max-time 3 "$1" -o "$2"; }
paper_state=http://127.0.0.1:8097/api/state
back_cfg=http://127.0.0.1:8096/api/config
stopped() { get "$paper_state" "$1" && python3 -c 'import json,sys; sys.exit(json.load(open(sys.argv[1]))["status"]!="stopped")' "$1"; }
stopped "$tmp/state-before" || { echo PAPER_STOP_STRATEGY_FIRST; exit 1; }
market_pid=$(systemctl show qihui-rebuild-market.service -p MainPID --value)
trade_pid=$(systemctl show qihui-trade.service -p MainPID --value 2>/dev/null || true)
systemctl is-active --quiet "$bsvc"
if get "$back_cfg" "$tmp/config-before" && python3 - "$tmp/state-before" "$tmp/config-before" <<'PY'
import json,sys
sys.exit(not all(json.load(open(p)).get("exit_rule")=="stop-or-reverse-v1" for p in sys.argv[1:]))
PY
then echo PAPER_REVERSE_READY; exit 0; fi
printf '%s  %s\n' ca48e1b1c5dd666a6314ed4c2ce6496a59e9ed6aaaa242e6b1435b56f318517a "$paper/engine.py" bd6da44b1bb4d55cb4bcc5dfd76751b961fae4fa42ebbfdc69c6b0c0e97f5514 "$paper/server.py" f05730f83b64be639dfc82408a2f333524877caa31ca6a97cefe7d0569c712f0 "$back/engine.py" cb03c23c643fc63d6a2c3ab705a065895de4e190a9fa7dcc1d0c70ef9dd36ebb "$back/server.py" > "$tmp/base"
# Use only the expected exact previously deployed revisions.
sha256sum -c --status "$tmp/base" || { echo PAPER_REVERSE_VERSION_MISMATCH; exit 1; }
stage=test_replay
(cd "$tmp/backtest" && PYTHONDONTWRITEBYTECODE=1 "$back/venv/bin/python" -W ignore -m unittest discover -q)
backup=$(mktemp -d /var/backups/qihui-reverse.XXXXXX)
mkdir "$backup/paper" "$backup/backtest"
cp -p "$paper/"{engine.py,server.py} "$backup/paper/"
cp -p "$back/"{engine.py,server.py} "$backup/backtest/"
stopped "$tmp/state-before" || { echo PAPER_STOP_STRATEGY_FIRST; exit 1; }
stage=restart
changed=1
for f in engine.py server.py; do
  install -m 0644 "$tmp/paper/$f" "$paper/.$f.reverse"
  install -m 0644 "$tmp/backtest/$f" "$back/.$f.reverse"
  mv -f "$paper/.$f.reverse" "$paper/$f"
  mv -f "$back/.$f.reverse" "$back/$f"
done
systemctl restart "$bsvc" "$psvc"
ready=0
for _ in {1..16}; do
  if stopped "$tmp/state-after" 2>/dev/null && get "$back_cfg" "$tmp/config-after" 2>/dev/null; then ready=1; break; fi
  sleep 1
done
[[ "$ready" == 1 ]]
stage=verify
python3 - "$tmp/state-before" "$tmp/state-after" "$tmp/config-after" <<'PY'
import json,sys
before,after,config=(json.load(open(p)) for p in sys.argv[1:])
assert after["exit_rule"]==config["exit_rule"]=="stop-or-reverse-v1"
assert all(before[k]==after[k] for k in ("plans","fills","positions","net_pnl","fees"))
PY
[[ "$market_pid" == "$(systemctl show qihui-rebuild-market.service -p MainPID --value)" ]]
[[ "$trade_pid" == "$(systemctl show qihui-trade.service -p MainPID --value 2>/dev/null || true)" ]]
echo "PAPER_REVERSE_READY"
exit 0
__PAYLOAD__
