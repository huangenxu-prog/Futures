#!/usr/bin/env python3
"""Explicit single-host production MARKET cutover, no trade service changes.

Requires the verified flat market release staged by the operator. Does not
start a second market SDK session. Original service and archive are retained
for rollback; only the new market unit is enabled after acceptance.
"""
import base64
import hashlib
import json
import os
import pathlib
import re
import sqlite3
import subprocess
import time
import urllib.request
from urllib.parse import urlencode

OLD="qihui-gateway.service"
NEW="qihui-rebuild-market.service"
TRADE="qihui-trade.service"
RELEASE=pathlib.Path("/opt/qihui-rebuild/releases/b4503011c1c8b1013f24c8c2a152cac890d599ec")
CONF=pathlib.Path("/etc/qihui-rebuild")
SOURCE=pathlib.Path("/root/tq_test/data/futures_history.db")
COPY=pathlib.Path("/var/lib/qihui-rebuild-source/history.db")
UNIT=pathlib.Path("/etc/systemd/system")/NEW
PERIODS=(300,900,1800,3600,7200,86400)
BLOBS={"catalog.py":"a0b15bc0323c74f48cea525ee6eb7eca4ec90b87",
       "cold_history.py":"c142420f69c3c7ad7160f0b005be8bac411d060d",
       "history.py":"79ed4fccde66caafc2450e8a101d09fe7c8910d9",
       "market.py":"326ac7dd3ba66435a6e40affa590c8f061def1ef",
       "options.py":"57c59fbd52577411b76b63edccd1b3b675ec09cd",
       "quotes.py":"18fdf4974a53ce0a958b7d67ceb239a81ba58182",
       "requirements.txt":"eb456f7c57b2e405c38d900739432028fd56bef0"}

def run(*args,check=True):
    return subprocess.run(args,check=check,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=60)

def active(unit):
    return run("systemctl","is-active",unit,check=False).stdout.strip()=="active"

def private_write(path,content):
    tmp=path.with_suffix(path.suffix+".new")
    fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_TRUNC|os.O_NOFOLLOW,0o600)
    with os.fdopen(fd,"w") as f:
        f.write(content)
    os.chmod(tmp,0o600)
    os.replace(tmp,path)

def env_quote(value):
    if "\n" in value or "\r" in value or "\0" in value:
        raise ValueError("invalid environment value")
    return '"' + value.replace("\\","\\\\").replace('"','\\"').replace("$","\\$").replace("`","\\`") + '"'

def main():
    if os.geteuid()!=0 or not active(OLD) or active(NEW) or not active(TRADE):
        raise RuntimeError("precondition: old market and trade active, new inactive")
    for name,sha in BLOBS.items():
        data=(RELEASE/name).read_bytes()
        if hashlib.sha1((f"blob {len(data)}\0").encode()+data).hexdigest()!=sha:
            raise RuntimeError("release checksum mismatch")
    run(str(RELEASE/"venv/bin/python"),"-c","import fastapi,uvicorn,tqsdk,talib")
    pid=run("systemctl","show",OLD,"-p","MainPID","--value").stdout.strip()
    env=dict(x.split(b"=",1) for x in pathlib.Path("/proc",pid,"environ").read_bytes().split(b"\0") if b"=" in x)
    key=env.get(b"QIHUI_MARKET_ACCESS_KEY",b"").decode("ascii")
    if not key:
        # Legacy market allows an empty key; do not carry anonymous access
        # into the new gateway. Operator must save this key on the existing
        # iOS settings page before cutover. Never print it to service logs.
        provisioned=CONF/"migration-market.key"
        if not provisioned.is_file() or provisioned.is_symlink():
            raise RuntimeError("provision market key and configure iOS first")
        st=provisioned.stat()
        if st.st_uid!=0 or st.st_mode & 0o077:
            raise RuntimeError("migration key file must be root private")
        key=provisioned.read_text(encoding="ascii").strip()
        print("USING_PROVISIONED_MARKET_KEY",flush=True)
    if not 32<=len(key)<=256 or any(not 33<=ord(c)<=126 for c in key):
        raise RuntimeError("invalid market access configuration")
    authpath=pathlib.Path(os.fsdecode(env.get(b"TQ_AUTH_FILE",b"/root/tq_test/auth.json")))
    auth=json.loads(authpath.read_text())
    if not all(isinstance(auth.get(k),str) and auth[k] for k in ("username","password")):
        raise RuntimeError("invalid original auth file")
    def get(path,params=None,timeout=5):
        url="http://127.0.0.1:8765"+path+("?"+urlencode(params) if params else "")
        req=urllib.request.Request(url,headers={"X-Qihui-Market-Access":key})
        with urllib.request.urlopen(req,timeout=timeout) as response:
            return json.load(response)
    old=get("/v1/main-contracts")
    selected=[]
    for product in ("CZCE.SR","CZCE.MA","DCE.m","SHFE.ag","CFFEX.IM","SHFE.rb"):
        row=old.get(product,{})
        code=row.get("code","")
        if re.fullmatch(r"(?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+[0-9]{3,4}",code) and code not in selected:
            selected.append(code)
        if len(selected)==4:
            break
    if len(selected)<2:
        raise RuntimeError("not enough verified main contracts in original feed")
    keys=[(s,p) for s in selected for p in PERIODS]
    print("VERIFIED_MAIN",selected,flush=True)
    print("PREWARM_SERIES",len(keys),flush=True)
    # Snapshot database with SQLite's own online backup API; original read-only.
    COPY.parent.mkdir(parents=True,exist_ok=True,mode=0o755)
    os.chmod(COPY.parent,0o755)
    tmp=COPY.with_suffix(".new")
    if tmp.exists():
        tmp.unlink()
    if not SOURCE.is_file():
        raise RuntimeError("original archive missing")
    print("BACKUP_HISTORY",flush=True)
    src=sqlite3.connect(SOURCE.resolve().as_uri()+"?mode=ro",uri=True,timeout=5)
    dst=sqlite3.connect(tmp)
    try:
        src.backup(dst,pages=1024,sleep=.05)
        # A read-only DynamicUser cannot create WAL sidecars in this directory.
        if dst.execute("PRAGMA journal_mode=DELETE").fetchone()[0]!="delete":
            raise RuntimeError("archive backup journal conversion failed")
        if dst.execute("PRAGMA quick_check").fetchone()[0]!="ok":
            raise RuntimeError("archive backup failed integrity check")
    finally:
        dst.close()
        src.close()
    os.chmod(tmp,0o644)
    os.replace(tmp,COPY)
    CONF.mkdir(parents=True,exist_ok=True,mode=0o700)
    os.chmod(CONF,0o700)
    private_write(CONF/"tq-auth.json",json.dumps({"username":auth["username"],"password":auth["password"]}))
    private_write(CONF/"market.env","\n".join([
        "QIHUI_REBUILD_KEYS="+env_quote(json.dumps(keys,separators=(",",":"))),
        "QIHUI_MARKET_ACCESS_KEY="+env_quote(key),
        "QIHUI_REBUILD_ARCHIVE="+str(COPY),
        "QIHUI_REBUILD_PILOT_ARCHIVE=/var/lib/qihui-rebuild/history.db",
        "HOME=/var/lib/qihui-rebuild",
    ])+"\n")
    unit=f"""[Unit]
Description=Qihui replacement market service (verified rebuild)
After=network-online.target

[Service]
Type=simple
DynamicUser=yes
StateDirectory=qihui-rebuild
WorkingDirectory=/var/lib/qihui-rebuild
EnvironmentFile={CONF}/market.env
LoadCredential=tq-auth.json:{CONF}/tq-auth.json
Environment=TQ_AUTH_FILE=%d/tq-auth.json
ExecStart={RELEASE}/venv/bin/python -m uvicorn market:app_factory --app-dir {RELEASE} --factory --host 127.0.0.1 --port 8765 --workers 1
Restart=on-failure
RestartSec=5
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
UMask=0077
TimeoutStopSec=20

[Install]
WantedBy=multi-user.target
"""
    # Preserve any earlier isolated unit file, not the original service.
    if UNIT.exists():
        private_write(CONF/"previous-isolated-unit",UNIT.read_text())
    UNIT.write_text(unit)
    os.chmod(UNIT,0o644)
    run("systemctl","daemon-reload")
    run("systemd-analyze","verify",str(UNIT))
    print("PREPARED_NO_DOWNTIME_YET",flush=True)
    old_enabled=run("systemctl","is-enabled",OLD,check=False).stdout.strip()=="enabled"
    switching=False
    try:
        switching=True
        print("STOP_OLD_MARKET",flush=True)
        run("systemctl","stop",OLD)
        if active(OLD):
            raise RuntimeError("old service still active")
        run("systemctl","start",NEW)
        print("NEW_MARKET_START",flush=True)
        deadline=time.monotonic()+120
        while time.monotonic()<deadline:
            try:
                h=get("/health")
                k=h["kline_cache"]
                if k["mode"]!="official-async-pilot":
                    raise RuntimeError("wrong market service")
                if k["ready"]>=len(keys) and h["catalog"]["contracts"]>0:
                    catalog=get("/v1/catalog")
                    main=get("/v1/main-contracts")
                    if catalog and all(any(x.get("code")==s for x in main.values()) for s in selected):
                        break
                print("READINESS",k["ready"],k["tracked"],h["catalog"]["contracts"],h["quote_feed"]["products"],flush=True)
            except Exception as exc:
                print("WAIT",type(exc).__name__,flush=True)
            time.sleep(3)
        else:
            raise RuntimeError("readiness timeout")
        def fetch(s,p):
            data=get("/v1/klines",{"symbol":s,"period":p,"count":200})
            bars=data["bars"]
            stamps=[x["time"] for x in bars]
            if data["symbol"]!=s or data["period"]!=p or len(bars)<5 or stamps!=sorted(set(stamps)):
                raise RuntimeError("invalid bars")
            return stamps[-1]
        before=get("/health")["kline_cache"]["sdk_sessions"]
        tails={}
        samples=[]
        for i in range(100):
            pair=keys[i%len(keys)]
            started=time.perf_counter()
            tail=fetch(*pair)
            samples.append((time.perf_counter()-started)*1000)
            if pair in tails and tail<tails[pair]:
                raise RuntimeError("regressed candle")
            tails[pair]=tail
        after=get("/health")["kline_cache"]["sdk_sessions"]
        if before!=1 or after!=before or not active(TRADE):
            raise RuntimeError("session or trade health changed")
        # Verify first complete SSE frame. No streaming mutation.
        sym,period=keys[0]
        url="http://127.0.0.1:8765/v1/stream/klines?"+urlencode({"symbol":sym,"period":period,"count":200})
        with urllib.request.urlopen(urllib.request.Request(url,headers={"X-Qihui-Market-Access":key}),timeout=6) as response:
            while True:
                line=response.readline()
                if not line:
                    raise RuntimeError("SSE ended before data")
                if line.startswith(b"data:"):
                    frame=json.loads(line[5:])
                    if frame.get("symbol")!=sym or not frame.get("bars"):
                        raise RuntimeError("invalid SSE initial snapshot")
                    break
        run("systemctl","enable",NEW)
        if old_enabled:
            run("systemctl","disable",OLD)
        samples.sort()
        print("BENCHMARK",json.dumps({"samples":len(samples),"series":len(keys),"p50_ms":round(samples[49],2),"p95_ms":round(samples[94],2),"max_ms":round(samples[-1],2),"sdk_sessions":after}),flush=True)
        print("CUTOVER_OK",flush=True)
    except BaseException as exc:
        print("CUTOVER_FAILED",type(exc).__name__,flush=True)
        if switching:
            run("systemctl","stop",NEW,check=False)
            run("systemctl","disable",NEW,check=False)
            if old_enabled:
                run("systemctl","enable",OLD,check=False)
            run("systemctl","start",OLD,check=False)
            print("ROLLBACK", "OLD_ACTIVE" if active(OLD) else "OLD_NOT_ACTIVE",flush=True)
        raise SystemExit(1) from None

if __name__=="__main__":
    main()
