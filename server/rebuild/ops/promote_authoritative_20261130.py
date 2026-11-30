#!/usr/bin/env python3
"""Promote the CI-tested authoritative preview release on the existing market unit."""
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
import urllib.request
from urllib.parse import urlencode

UNIT = "qihui-rebuild-market.service"
TRADE = "qihui-trade.service"
OLD = Path("/opt/qihui-rebuild/releases/b4503011c1c8b1013f24c8c2a152cac890d599ec")
NEW = Path("/opt/qihui-rebuild/releases/31aa24fbd2c39887d83fe7302307bafafec0225c")
DROP = Path("/etc/systemd/system") / (UNIT + ".d") / "95-authoritative-preview.conf"
BLOBS = {"market.py":"33efea77e46e4717895f7a6806e8491db206c286",
"catalog.py":"a0b15bc0323c74f48cea525ee6eb7eca4ec90b87",
"cold_history.py":"c142420f69c3c7ad7160f0b005be8bac411d060d",
"history.py":"79ed4fccde66caafc2450e8a101d09fe7c8910d9",
"options.py":"57c59fbd52577411b76b63edccd1b3b675ec09cd",
"quotes.py":"18fdf4974a53ce0a958b7d67ceb239a81ba58182"}

def run(*args, check=True):
    return subprocess.run(args, check=check, capture_output=True, text=True, timeout=60)

def active(unit):
    return run("systemctl", "is-active", unit, check=False).stdout.strip()=="active"

def sha(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest()

def main():
    if os.geteuid()!=0 or not active(UNIT) or not active(TRADE) or active("qihui-gateway.service"):
        raise RuntimeError("unexpected service state")
    pid=run("systemctl","show",UNIT,"-p","MainPID","--value").stdout.strip()
    env=dict(x.split(b"=",1) for x in Path("/proc",pid,"environ").read_bytes().split(b"\0") if b"=" in x)
    key=env[b"QIHUI_MARKET_ACCESS_KEY"].decode("ascii")
    keys=json.loads(env[b"QIHUI_REBUILD_KEYS"])
    if not keys or len(key)<32:
        raise RuntimeError("missing configured market identity")
    def request(path):
        return urllib.request.Request("http://127.0.0.1:8765"+path,headers={"X-Qihui-Market-Access":key})
    def get(path):
        with urllib.request.urlopen(request(path),timeout=8) as r:
            return json.load(r)
    if get("/health")["kline_cache"]["mode"]!="official-async-pilot":
        raise RuntimeError("unexpected gateway")
    NEW.mkdir(mode=0o755,parents=True,exist_ok=True)
    for name,blob in BLOBS.items():
        if name=="market.py":
            with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/Futures/git/blobs/"+blob,timeout=30) as r:
                data=base64.b64decode(json.load(r)["content"])
        else:
            data=(OLD/name).read_bytes()
        if sha(data)!=blob:
            raise RuntimeError("unverified "+name)
        compile(data,str(NEW/name),"exec")
        temp=NEW/(name+".new")
        temp.write_bytes(data)
        os.chmod(temp,0o644)
        os.replace(temp,NEW/name)
    py=OLD/"venv/bin/python"
    subprocess.run([str(py),"-c","import market; assert callable(market.app_factory)"],cwd=NEW,check=True,timeout=30)
    DROP.parent.mkdir(parents=True,exist_ok=True)
    old=DROP.read_bytes() if DROP.exists() else None
    override=f"[Service]\nExecStart=\nExecStart={py} -m uvicorn market:app_factory --app-dir {NEW} --factory --host 127.0.0.1 --port 8765 --workers 1\n"
    print("RELEASE_VERIFIED",flush=True)
    try:
        DROP.write_text(override)
        run("systemctl","daemon-reload")
        run("systemctl","restart",UNIT)
        deadline=time.monotonic()+120
        while time.monotonic()<deadline:
            try:
                h=get("/health")
                k=h["kline_cache"]
                if k["mode"]=="official-async-pilot" and k["ready"]>=len(keys) and h["catalog"]["contracts"]>0:
                    break
            except Exception:
                pass
            time.sleep(2)
        else:
            raise RuntimeError("readiness timeout")
        for sym,p in keys:
            q="?"+urlencode({"symbol":sym,"period":p,"count":200})
            a=get("/v1/klines"+q+"&local=1&ready_only=1")
            if a.get("source")!="live" or a["symbol"]!=sym or a["period"]!=p or not a["bars"]:
                raise RuntimeError("invalid preview")
            t=[bar["time"] for bar in a["bars"]]
            if t!=sorted(set(t)):
                raise RuntimeError("unordered snapshot")
            b=get("/v1/klines"+q)
            if b.get("source")!="live" or not b["bars"] or b["bars"][-1]["time"]<t[-1]:
                raise RuntimeError("invalid live snapshot")
        sym,p=keys[0]
        q="?"+urlencode({"symbol":sym,"period":p,"count":200})
        with urllib.request.urlopen(request("/v1/stream/klines"+q),timeout=8) as r:
            for line in r:
                if line.startswith(b"data:"):
                    frame=json.loads(line[5:])
                    if frame.get("symbol")!=sym or not frame.get("bars"):
                        raise RuntimeError("invalid SSE initial window")
                    break
            else:
                raise RuntimeError("no SSE data")
        h=get("/health")
        if not active(TRADE) or h["kline_cache"]["sdk_sessions"]!=1:
            raise RuntimeError("trade or SDK state changed")
        print("VERIFIED_SERIES",len(keys),flush=True)
        print("HEALTH",json.dumps(h),flush=True)
        print("PROMOTE_OK",flush=True)
    except BaseException as exc:
        print("PROMOTE_FAILED",type(exc).__name__,flush=True)
        if old is None:
            DROP.unlink(missing_ok=True)
        else:
            DROP.write_bytes(old)
        run("systemctl","daemon-reload",check=False)
        run("systemctl","restart",UNIT,check=False)
        print("ROLLBACK_ACTIVE",active(UNIT),flush=True)
        raise SystemExit(1) from None

if __name__=="__main__":
    main()
