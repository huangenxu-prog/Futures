#!/usr/bin/env bash
set -Eeuo pipefail
umask 022
svc=qihui-paper-ios.service
unit=/etc/systemd/system/$svc
app=/opt/qihui-paper-ios
market=qihui-rebuild-market.service
oldback=qihui-backtest-pwa.service
cfg=/etc/nginx/qihui-web/locations.conf
auth=/etc/nginx/qihui-web/htpasswd
key=/etc/qihui-backtest-pwa.market-key
old=/opt/qihui-backtest-pwa
url=https://qh.artfish.top/qihui-paper/
tmp=$(mktemp -d); appcreated=0; unitcreated=0; changed=0; stage=package
done_all() {
  rc=$?; trap - EXIT
  if ((rc)); then
    if ((changed)); then cp -a "$tmp/original" "$cfg" && nginx -t -q && systemctl reload nginx || true; fi
    if ((unitcreated)); then systemctl disable --now "$svc" >/dev/null 2>&1 || true; rm -f "$unit"; systemctl daemon-reload || true; fi
    if ((appcreated)); then rm -rf "$app"; fi
    echo "PAPER_IOS_FAILED stage=$stage"
  fi
  rm -rf "$tmp"; exit "$rc"
}
trap done_all EXIT
awk '/^__PAPER_APP__$/ {p=1;next} p' "$0" | base64 -d > "$tmp/backend.tgz"
printf '%s  %s\n' '__APP_PAYLOAD_SHA__' "$tmp/backend.tgz" | sha256sum -c --status
if [[ ${1:-} == --verify ]]; then tar -tzf "$tmp/backend.tgz"; echo PAPER_IOS_PACKAGE_OK; exit 0; fi
[[ $# -eq 0 && $EUID -eq 0 ]]
stage=preflight
[[ ! -e "$app" && ! -e "$unit" && -z "$(ss -H -ltn 'sport = :8097')" ]]
[[ -f "$cfg" && ! -L "$cfg" && -s "$auth" && -s "$key" ]]
[[ -x "$old/node-v22.24.0-linux-x64/bin/node" && -r "$old/pine/pinets.js" ]]
command -v python3.12 >/dev/null
nginx -t -q
nginx -T > "$tmp/active" 2>"$tmp/nginx-test"
grep -Fq "include $cfg;" "$tmp/active"
grep -Eq 'server_name[[:space:]]+qh\.artfish\.top[[:space:]]*;' "$tmp/active"
if grep -Fq '/qihui-paper/' "$tmp/active"; then echo PAPER_IOS_ROUTE_ALREADY_EXISTS; exit 1; fi
systemctl is-active --quiet "$market"
systemctl is-active --quiet "$oldback"
pid=$(systemctl show "$market" -p MainPID --value)
oldpid=$(systemctl show "$oldback" -p MainPID --value)
tradepid=$(systemctl show qihui-trade.service -p MainPID --value 2>/dev/null || true)
echo PAPER_IOS_PREFLIGHT_OK
stage=isolated_backend
mkdir "$app"; appcreated=1
tar -xzf "$tmp/backend.tgz" --no-same-owner -C "$app"
(cd "$app" && PYTHONDONTWRITEBYTECODE=1 python3.12 -m unittest -q)
cat > "$unit" <<'UNIT'
[Unit]
Description=Qihui strategy paper-only engine
After=network.target qihui-rebuild-market.service qihui-backtest-pwa.service

[Service]
Type=simple
DynamicUser=yes
StateDirectory=qihui-paper-ios
StateDirectoryMode=0700
WorkingDirectory=/opt/qihui-paper-ios
Environment=QH_PAPER_STATE=/var/lib/qihui-paper-ios/desk.json
Environment=QH_PAPER_FEED=1
Environment=QH_PAPER_PORT=8097
Environment=QH_PINE_ASSETS=/opt/qihui-backtest-pwa/pine
Environment=PATH=/opt/qihui-backtest-pwa/node-v22.24.0-linux-x64/bin:/usr/bin:/bin
Environment=PYTHONDONTWRITEBYTECODE=1
LoadCredential=market-key:/etc/qihui-backtest-pwa.market-key
ExecStart=/usr/bin/python3.12 /opt/qihui-paper-ios/server.py
Restart=on-failure
RestartSec=4s
CPUQuota=60%
MemoryMax=384M
TasksMax=32
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
IPAddressDeny=any
IPAddressAllow=localhost

[Install]
WantedBy=multi-user.target
UNIT
unitcreated=1
systemctl daemon-reload
systemctl start "$svc"
for _ in {1..20}; do
  if curl --noproxy '*' -fsS --max-time 1 http://127.0.0.1:8097/api/state -o "$tmp/state" 2>/dev/null; then break; fi
  sleep 1
done
python3.12 - "$tmp/state" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
assert d["status"]=="stopped" and d["fills"]==[] and d["positions"]==[]
print("PAPER_IOS_STOPPED_SMOKE_OK")
PY
stage=read_only_market
# Validate real history transport without arming the paper desk or creating orders/fills.
cd "$app"
QH_TEST_KEY_PATH="$key" QH_TEST_ASSETS="$old/pine" PATH="$old/node-v22.24.0-linux-x64/bin:$PATH" python3.12 - "$tmp" <<'PY'
import json,os,sys,threading
from pathlib import Path
from server import Desk,Feed,bar,contract_spec
key=Path(os.environ["QH_TEST_KEY_PATH"]).read_text().strip()
desk=Desk(Path(sys.argv[1])/"probe-state",resolve=lambda symbol:contract_spec(key,symbol))
loop=Feed(desk,key,os.environ["QH_TEST_ASSETS"])
for symbol in ("DCE.v2705","DCE.p2705","CZCE.SH2703"):
    spec=contract_spec(key,symbol)
    desk.specs[symbol]=spec
    frames=loop.frames(symbol,900,threading.Event())
    try:
        for snapshot in frames:
            if isinstance(snapshot.get("bars"),list):
                rs=[bar(x) for x in snapshot["bars"]]
                assert 110<=len(rs)<=1500 and all(y[0]>x[0] for x,y in zip(rs,rs[1:]))
                assert loop.brt(rs[:-1],symbol,900) in (-1,0,1)
                print(f"PAPER_IOS_CONTRACT_OK {symbol} bars={len(rs)} tick={spec['tick']} multiplier={spec['multiplier']}")
                break
        else:raise RuntimeError(f"No exact history for {symbol}")
    finally:
        frames.close()

PY
stage=private_route
cp -a "$cfg" "$tmp/original"
backup=$(mktemp /var/backups/qihui-web-locations.pre-paper.XXXXXX)
cp -a "$cfg" "$backup"
reserve=$(mktemp /etc/nginx/qihui-web/.paper-route.XXXXXX)
cp -a "$cfg" "$reserve"
cat >> "$reserve" <<'NGINX'

# BEGIN QIHUI PAPER IOS
location ^~ /qihui-paper/ {
    auth_basic "Qihui";
    auth_basic_user_file /etc/nginx/qihui-web/htpasswd;
    client_max_body_size 16k;
    proxy_set_header Host $host;
    proxy_set_header Authorization "";
    proxy_http_version 1.1;
    proxy_read_timeout 22s;
    proxy_pass http://127.0.0.1:8097/;
}
# END QIHUI PAPER IOS
NGINX
mv -f "$reserve" "$cfg"; changed=1
nginx -t -q
systemctl reload nginx
code=000
for n in {1..12}; do
  code=$(curl --noproxy '*' -sS --max-time 3 --resolve qh.artfish.top:443:127.0.0.1 -o /dev/null -w '%{http_code}' "${url}api/state") || code=000
  [[ "$code" == 404 || "$code" == 000 ]] || break
  sleep 1
done
echo "PAPER_IOS_ROUTE_HTTP=$code"; [[ "$code" == 401 ]]
[[ "$(systemctl show "$market" -p MainPID --value)" == "$pid" ]]
[[ "$(systemctl show "$oldback" -p MainPID --value)" == "$oldpid" ]]
[[ "$(systemctl show qihui-trade.service -p MainPID --value 2>/dev/null || true)" == "$tradepid" ]]
systemctl enable "$svc" >/dev/null
echo PAPER_IOS_PRIVATE_READY
exit 0
__PAPER_APP__
