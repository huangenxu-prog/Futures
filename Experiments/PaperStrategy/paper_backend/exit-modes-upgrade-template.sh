#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
app=/opt/qihui-paper-ios
svc=qihui-paper-ios.service
state=/var/lib/qihui-paper-ios/desk.json
url=http://127.0.0.1:8097/api/state
tmp=$(mktemp -d)
stage=package
stopped=0
changed=0
backup=
finish() {
  rc=$?
  trap - EXIT
  if (( rc )); then
    if (( changed )); then
      systemctl stop "$svc" || true
      cp -p "$backup/engine.py" "$backup/server.py" "$app/" || echo PAPER_EXIT_MODE_ROLLBACK_FILES_FAILED >&2
    fi
    if (( stopped )); then systemctl start "$svc" || echo PAPER_EXIT_MODE_ROLLBACK_START_FAILED >&2; fi
    echo "PAPER_EXIT_MODE_FAILED stage=$stage" >&2
  fi
  rm -rf "$tmp"
  exit "$rc"
}
trap finish EXIT
awk '/^__PAYLOAD__$/ {p=1;next} p' "$0" | base64 -d > "$tmp/payload.tgz"
printf '%s  %s\n' '__PAYLOAD_SHA__' "$tmp/payload.tgz" | sha256sum -c --status
tar --no-same-owner -xzf "$tmp/payload.tgz" -C "$tmp"
(cd "$tmp" && PYTHONDONTWRITEBYTECODE=1 python3.12 -m unittest discover -q)
if [[ "$#" == 1 && "$1" == --verify ]]; then echo PAPER_EXIT_MODE_PACKAGE_OK; exit 0; fi
stage=preflight
[[ "$#" == 0 && "$EUID" == 0 ]]
exec 9>/run/lock/qihui-paper-upgrade.lock
flock -n 9
systemctl is-active --quiet "$svc"
[[ "$(systemctl show "$svc" -p WorkingDirectory --value)" == "$app" ]]
[[ "$(systemctl show "$svc" -p ExecStart --value)" == *" /opt/qihui-paper-ios/server.py "* ]]
read_state() { curl --noproxy '*' -fsS --max-time 3 "$url" -o "$1"; }
read_state "$tmp/before"
idle() {
  python3.12 - "$1" <<'PY'
import json,sys
from pathlib import Path
p=Path(sys.argv[1])
if p.exists():
    d=json.loads(p.read_text())
    raise SystemExit(not (d["status"]=="stopped" and not d["positions"] and not d.get("pending") and not d.get("started_contracts")))
PY
}
idle "$tmp/before" || { echo PAPER_EXIT_MODE_STOPPED_FLAT_REQUIRED; exit 1; }
if cmp -s "$tmp/engine.py" "$app/engine.py" && cmp -s "$tmp/server.py" "$app/server.py"; then
  python3.12 -c 'import json,sys; assert set(json.load(open(sys.argv[1]))["supported_exit_modes"])=={"fixed","exit_only","reverse"}' "$tmp/before"
  echo PAPER_EXIT_MODE_READY; exit 0
fi
(cd "$app" && sha256sum -c --status "$tmp/BASE.sha256") || { echo PAPER_EXIT_MODE_BASE_MISMATCH; exit 1; }
backup=$(mktemp -d /var/backups/qihui-paper-exit-modes.XXXXXX)
cp -p "$app/engine.py" "$app/server.py" "$backup/"
stage=restart
stopped=1
systemctl stop "$svc"
idle "$state" || { echo PAPER_EXIT_MODE_STOPPED_FLAT_REQUIRED; exit 1; }
if [[ -f "$state" ]]; then cp -p "$state" "$backup/desk.json"; fi
changed=1
for f in engine.py server.py; do
  install -m 0644 "$tmp/$f" "$app/.$f.exit-modes"
  mv -f "$app/.$f.exit-modes" "$app/$f"
done
systemctl start "$svc"
ready=0
for _ in {1..16}; do
  if read_state "$tmp/after" 2>/dev/null; then ready=1; break; fi
  sleep 1
done
[[ "$ready" == 1 ]]
stage=verify
python3.12 - "$tmp/before" "$tmp/after" <<'PY'
import json,sys
a,b=[json.load(open(p)) for p in sys.argv[1:]]
assert set(b["supported_exit_modes"])=={"fixed","exit_only","reverse"}
assert b["status"]=="stopped" and not b["positions"]
def normalize(x):
    if isinstance(x,dict): return {k:normalize(v) for k,v in x.items() if not (k=="exit_mode" and v=="reverse")}
    if isinstance(x,list): return [normalize(v) for v in x]
    return x
for k in ("plans","fills","positions","terminated_plans","net_pnl","fees"):
    assert normalize(a[k])==normalize(b[k]),k
PY
if [[ -f "$backup/desk.json" ]]; then cmp -s "$state" "$backup/desk.json"; else [[ ! -e "$state" ]]; fi
echo PAPER_EXIT_MODE_READY
exit 0
__PAYLOAD__
