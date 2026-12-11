#!/usr/bin/env bash
# Install only the independent calendar service, from this exact checkout.
# Does not change trade/market units, credentials, or public HTTPS proxy.
set -euo pipefail
[[ $(id -u) == 0 ]] || { echo ROOT_REQUIRED; exit 2; }
repo=$(cd "$(dirname "$0")/../../.." && pwd)
src="$repo/server/calendar"
dest=/opt/qihui-calendar
units=(qihui-calendar.service qihui-calendar-refresh.service qihui-calendar-refresh.timer)
exec 9>/run/lock/qihui-calendar-deploy.lock
flock -n 9 || { echo DEPLOY_IN_PROGRESS; exit 2; }
python3 -c 'import sys,zoneinfo; assert sys.version_info >= (3,9); zoneinfo.ZoneInfo("Asia/Shanghai")'
if ! systemctl is-active --quiet qihui-calendar.service && ss -H -ltn 'sport = :8774' | grep -q .; then
    echo PORT_8774_IN_USE; exit 2
fi
python3 -m unittest discover -s "$src" -p 'test_*.py' -v
for unit in "${units[@]}"; do
    systemd-analyze verify "$src/ops/$unit" >/dev/null 2>&1 || true
done
backup=$(mktemp -d /var/backups/qihui-calendar-XXXXXX)
chmod 700 "$backup"
if [[ -d "$dest" ]]; then cp -a "$dest" "$backup/code"; fi
for unit in "${units[@]}"; do
    if [[ -f /etc/systemd/system/$unit ]]; then cp -a "/etc/systemd/system/$unit" "$backup/$unit"; fi
    if systemctl is-active --quiet "$unit"; then touch "$backup/$unit.active"; fi
    if systemctl is-enabled --quiet "$unit" 2>/dev/null; then touch "$backup/$unit.enabled"; fi
done
rollback() {
    trap - ERR
    systemctl stop qihui-calendar-refresh.timer qihui-calendar-refresh.service qihui-calendar.service || true
    systemctl disable qihui-calendar-refresh.timer qihui-calendar.service >/dev/null 2>&1 || true
    rm -f "$dest"/{wscn_calendar,official_calendar,calendar_service}.py
    if [[ -d "$backup/code" ]]; then cp -a "$backup/code/." "$dest/"; fi
    for unit in "${units[@]}"; do
        if [[ -f "$backup/$unit" ]]; then
            cp -a "$backup/$unit" "/etc/systemd/system/$unit"
        else
            rm -f "/etc/systemd/system/$unit"
        fi
    done
    systemctl daemon-reload
    for unit in qihui-calendar.service qihui-calendar-refresh.timer; do
        if [[ -f "$backup/$unit.enabled" ]]; then systemctl enable "$unit" >/dev/null 2>&1 || true; fi
        if [[ -f "$backup/$unit.active" ]]; then systemctl start "$unit" || true; fi
    done
    echo "CALENDAR_ROLLBACK $backup"
}
trap 'rc=$?; rollback; exit "$rc"' ERR
systemctl stop qihui-calendar-refresh.timer qihui-calendar-refresh.service qihui-calendar.service 2>/dev/null || true
install -d -m 0755 "$dest"
for file in wscn_calendar.py official_calendar.py calendar_service.py; do
    install -m 0644 "$src/$file" "$dest/$file"
done
for unit in "${units[@]}"; do
    install -m 0644 "$src/ops/$unit" "/etc/systemd/system/$unit"
done
systemd-analyze verify /etc/systemd/system/qihui-calendar{,-refresh}.service /etc/systemd/system/qihui-calendar-refresh.timer
systemctl daemon-reload
systemctl start qihui-calendar.service
# Initial refresh may use cached days. A failed upstream source is surfaced
# below through coverage validation rather than reporting empty success.
systemctl start qihui-calendar-refresh.service || true
python3 - <<'PY'
import json, time
from datetime import datetime, timedelta
from urllib.request import urlopen
from urllib.parse import urlencode
from zoneinfo import ZoneInfo
root = "http://127.0.0.1:8774/v1/calendar/"
def get(route, **params):
    with urlopen(root+route+("?" + urlencode(params) if params else ""), timeout=5) as r:
        return json.load(r)
for attempt in range(10):
    try:
        h=get("health")
        assert h["ok"] and h["cached_days"] > 0
        break
    except Exception:
        if attempt==9: raise
        time.sleep(1)
today=datetime.now(ZoneInfo("Asia/Shanghai")).date()
start,end=today.isoformat(),(today+timedelta(days=6)).isoformat()
for category in ("economic","industry"):
    result=get("events",start=start,end=end,category=category)
    assert result["version"]==1 and result["category"]==category
    assert len(result["coverage"])==7
    assert all(row["status"]=="fresh" for row in result["coverage"]), result["coverage"]
    print(category.upper(),len(result["events"]),"events")
holiday=get("holidays",start=start,end=end)
assert holiday["coverage"]=="fresh" and len(holiday["days"])==7
assert all(row["status"]!="unknown" for row in holiday["days"]), "HOLIDAY_COVERAGE_INCOMPLETE"
print("HOLIDAYS_OK")
PY
systemctl enable qihui-calendar.service qihui-calendar-refresh.timer >/dev/null
systemctl start qihui-calendar-refresh.timer
trap - ERR
echo "CALENDAR_DEPLOY_OK BACKUP=$backup"
echo "LOCAL_ONLY: HTTPS route still needs production proxy verification."
