#!/usr/bin/env python3
"""Production market-only full-window cutover. Refuse any unverified baseline."""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
import urllib.request
from urllib.parse import urlencode

UNIT="qihui-rebuild-market.service"
TRADE="qihui-trade.service"
ROOT=Path("/opt/qihui-rebuild/releases")
DROP=Path("/etc/systemd/system")/(UNIT+".d")/"95-authoritative-preview.conf"
OLD_SHA="9b31d2ba23d1a0a1c6b09d7ec5d8119853a6bd7e"
NEW_SHA="e747e72b90b57dfece462f1ecb91147903bfc256"
NEW=ROOT/("full-window-"+NEW_SHA)
BACKUP=ROOT/("full-window-"+NEW_SHA+".previous.conf")

def run(*args,timeout=90):
    return subprocess.run(args,check=True,capture_output=True,text=True,timeout=timeout).stdout.strip()
def prop(unit,key):
    return run("systemctl","show",unit,"-p",key,"--value")
def pid(unit):
    return int(prop(unit,"MainPID") or 0)
def sha(data):
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
def atomic(path,data):
    tmp=path.with_name(path.name+".new")
    tmp.write_bytes(data)
    os.chmod(tmp,0o600 if path==BACKUP else 0o644)
    os.replace(tmp,path)
def main():
    if os.geteuid()!=0: raise RuntimeError("root_required")
    fd=os.open("/run/lock/qihui-full-window.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
    marketpid,tradepid=pid(UNIT),pid(TRADE)
    if min(marketpid,tradepid)<=0 or prop(UNIT,"ActiveState")!="active" or prop(TRADE,"ActiveState")!="active":
        raise RuntimeError("unexpected_service_state")
    args=Path("/proc",str(marketpid),"cmdline").read_bytes().decode().split("\0")
    if "--app-dir" not in args or "--port" not in args or args[args.index("--port")+1]!="8765":
        raise RuntimeError("unexpected_market_command")
    olddir=Path(args[args.index("--app-dir")+1]).resolve()
    if olddir.parent!=ROOT.resolve() or not DROP.is_file():
        raise RuntimeError("unexpected_market_layout")
    old=DROP.read_bytes()
    current_sha=sha((olddir/"market.py").read_bytes())
    print("MARKET_BASELINE",current_sha,flush=True)
    if current_sha==NEW_SHA:
        print("ALREADY_DEPLOYED",flush=True)
        return
    if current_sha!=OLD_SHA or str(olddir).encode() not in old:
        raise RuntimeError("unexpected_source_baseline")
    if not (olddir/"backtest_http.py").is_file() or not (olddir/"backtest_worker.py").is_file():
        raise RuntimeError("backtest_baseline_missing")
    env=dict(x.split(b"=",1) for x in Path("/proc",str(marketpid),"environ").read_bytes().split(b"\0") if b"=" in x)
    key=env[b"QIHUI_MARKET_ACCESS_KEY"].decode("ascii")
    keys=json.loads(env[b"QIHUI_REBUILD_KEYS"])
    del env
    def req(path,params=None):
        url="http://127.0.0.1:8765"+path+("?" + urlencode(params) if params else "")
        return urllib.request.urlopen(urllib.request.Request(url,headers={"X-Qihui-Market-Access":key}),timeout=12)
    def get(path,params=None):
        with req(path,params) as r: return json.load(r)
    if get("/health")["kline_cache"]["mode"]!="official-async-pilot":
        raise RuntimeError("unexpected_health")
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/Futures/git/blobs/"+NEW_SHA,timeout=30) as r:
        data=base64.b64decode(json.load(r)["content"])
    if sha(data)!=NEW_SHA: raise RuntimeError("source_hash_mismatch")
    compile(data,"market.py","exec")
    # Only market.py changes. Preserve all other runtime files, including
    # backtest dependencies. Never touch the production databases.
    if NEW.exists(): raise RuntimeError("candidate_release_exists_inspect_before_retry")
    staging=NEW.with_name(NEW.name+".staging")
    if staging.exists(): raise RuntimeError("staging_exists")
    shutil.copytree(olddir,staging,symlinks=True)
    atomic(staging/"market.py",data)
    os.rename(staging,NEW)
    atomic(BACKUP,old)
    if pid(UNIT)!=marketpid or pid(TRADE)!=tradepid: raise RuntimeError("service_changed_before_cutover")
    override=old.replace(str(olddir).encode(),str(NEW).encode())
    try:
        atomic(DROP,override)
        run("systemctl","daemon-reload")
        run("systemctl","restart",UNIT)
        deadline=time.monotonic()+150
        while time.monotonic()<deadline:
            try:
                h=get("/health")
                if h["kline_cache"]["ready"]>=len(keys) and h["kline_cache"]["sdk_sessions"]==1 and h["catalog"]["contracts"]>0:
                    break
            except (OSError,ValueError,KeyError): pass
            time.sleep(2)
        else: raise RuntimeError("market_readiness_failed")
        for s,p in keys[:6]:
            q=dict(symbol=s,period=p,count=200)
            a=get("/v1/klines",dict(q,local=1,ready_only=1))
            with req("/v1/stream/klines",q) as stream:
                b=json.loads(next(line[5:] for line in stream if line.startswith(b"data:")))
            if b.get("symbol")!=s or b.get("period")!=p or "bar" in b or not b.get("bars") or a.get("source")!="live":
                raise RuntimeError("invalid_full_window")
            stamps=[v["time"] for v in b["bars"]]
            if stamps!=sorted(set(stamps)): raise RuntimeError("unordered_window")
            x={v["time"]:v for v in a["bars"][:-1]}
            y={v["time"]:v for v in b["bars"][:-1]}
            common=x.keys() & y.keys()
            if not common or any(x[t]!=y[t] for t in common): raise RuntimeError("closed_history_mismatch")
            print("FULL_WINDOW_OK",s,p,len(stamps),len(common),flush=True)
        if pid(TRADE)!=tradepid or prop(TRADE,"ActiveState")!="active":
            raise RuntimeError("trade_service_changed")
        print("PRODUCTION_FULL_WINDOW_OK",flush=True)
        print("ROLLBACK_CONF",BACKUP,flush=True)
    except BaseException as exc:
        print("CUTOVER_FAILED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        atomic(DROP,old)
        run("systemctl","daemon-reload")
        run("systemctl","restart",UNIT)
        print("ROLLBACK_ACTIVE",prop(UNIT,"ActiveState"),flush=True)
        raise SystemExit(1) from None

if __name__=="__main__":
    try: main()
    except Exception as exc:
        print("ERROR",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        sys.exit(1)
