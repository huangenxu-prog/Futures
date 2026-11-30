#!/usr/bin/env python3
"""Explicitly authorized market-only promotion; rollback retains original service.
No trade restart, account login, order, or database deletion.
"""
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import urllib.request

ROOT=Path("/opt/qihui-rebuild/releases")
PY=ROOT/"b4503011c1c8b1013f24c8c2a152cac890d599ec/venv/bin/python"
MARKET=ROOT/"9bd51a04bfe414ec275eeb0762506cb62825ce36"
TRADE=ROOT/"d8d04d1cbeb0ee7c453f23d49661d094da3c3bfa-trade"
TARGET="69eabc16552f4c00377691785a91bbc03a785c54"
MARKET_UNIT="qihui-rebuild-market.service"
TRADE_UNIT="qihui-trade.service"
LIVE_UNIT="qihui-live-readonly.service"
# Old and target blob hashes, from the host inventory and CI-tested tree.
MARKET_FILES={
 "market.py":("9b31d2ba23d1a0a1c6b09d7ec5d8119853a6bd7e","bb845389f0c9a2bd7480810cf418c80d750aaac1"),
 "quotes.py":("18fdf4974a53ce0a958b7d67ceb239a81ba58182","f2e58eeecf6a654783c1937e4c2d984e0d08e327"),
 "catalog.py":("a0b15bc0323c74f48cea525ee6eb7eca4ec90b87",)*2,
 "options.py":("57c59fbd52577411b76b63edccd1b3b675ec09cd",)*2,
 "history.py":("79ed4fccde66caafc2450e8a101d09fe7c8910d9","c6c62e8ad419481e872c7459bb5d226b58f3d0c6"),
 "cold_history.py":("c142420f69c3c7ad7160f0b005be8bac411d060d",)*2,
 "backtest_http.py":("afadfb38a2efa370b927bff6bac68686f3f9ea1a",)*2,
 "backtest_worker.py":("556b9bac637b15fd0d5d1afaee2a0d5a812e69dc",)*2,
 "ohlc_backtest.py":("396c9c5f9544e95565c4f2cef59d61b858cb9dab","5147e5a0def03d0b57ae1736705de366367c9bdc"),
}
TRADE_FILES={
 "server/trade_gateway.py":("d81e1b3df15a97709a3ff4ab4a1fb70cb6bbabac","6b0a24171d8a51308a09beddb699c19bab1cd0b1"),
 "server/rebuild/production_trade.py":("ff45d5d05da5fbd766efc9768144b59f2d37b751","4dacbcf1610ccbe769b1d48108f3b981731dc1e0"),
}
def blob(data):
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
def prop(unit,key):
    return subprocess.run(["systemctl","show",unit,"--property="+key,"--value"],check=True,capture_output=True,text=True,timeout=10).stdout.strip()
def active_pid(unit,root,port):
    pid=int(prop(unit,"MainPID"))
    if pid<=0 or prop(unit,"ActiveState")!="active":
        raise RuntimeError("service_not_active")
    args=Path("/proc",str(pid),"cmdline").read_bytes().decode().rstrip("\0").split("\0")
    if args[0]!=str(PY) or args[args.index("--app-dir")+1]!=str(root) or args[args.index("--port")+1]!=port:
        raise RuntimeError("unexpected_runtime_path")
    return pid
def fetch(digest):
    with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/Futures/git/blobs/"+digest,timeout=45) as r:
        data=base64.b64decode(json.load(r)["content"])
    if blob(data)!=digest:
        raise RuntimeError("candidate_hash_mismatch")
    return data
def verify(root,files,index):
    for name,hashes in files.items():
        p=root/name
        if not p.is_file() or p.is_symlink() or blob(p.read_bytes())!=hashes[index]:
            raise RuntimeError("baseline_mismatch:"+name)

import fcntl
import time
import urllib.error
from urllib.parse import urlencode

NEW=ROOT/(TARGET+"-market-candidate")
DROP=Path("/etc/systemd/system/qihui-rebuild-market.service.d/95-authoritative-preview.conf")
BACKUP=ROOT/(TARGET+"-market.previous.conf")

def run(*args):
    subprocess.run(args,check=True,timeout=90,capture_output=True)

def atomic(path,data,mode):
    fd,name=tempfile.mkstemp(prefix="."+path.name+".",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as f:
            os.fchmod(f.fileno(),mode)
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(name,path)
    finally:
        if os.path.exists(name):
            os.unlink(name)

def environment(pid):
    return dict(x.split(b"=",1) for x in Path("/proc",str(pid),"environ").read_bytes().split(b"\0") if b"=" in x)

def request(key,path,params=None,body=None,authorized=True):
    url="http://127.0.0.1:8765"+path+("?"+urlencode(params) if params else "")
    headers={"X-Qihui-Market-Access":key} if authorized else {}
    if body is not None:
        headers["Content-Type"]="application/json"
        body=json.dumps(body).encode()
    return urllib.request.urlopen(urllib.request.Request(url,headers=headers,data=body),timeout=15 if body is None else 120)

def get(key,path,params=None):
    with request(key,path,params) as r:
        return json.load(r)

def ready(key,keys,root):
    deadline=time.monotonic()+180
    while time.monotonic()<deadline:
        try:
            active_pid(MARKET_UNIT,root,"8765")
            h=get(key,"/health")
            k=h["kline_cache"]
            if (k["mode"]=="official-async-pilot" and k["sdk_sessions"]==1 and
                k["ready"]>=len(keys) and k["errors"]==0 and
                h["catalog"]["contracts"]>0 and h["quote_feed"]["products"]>0):
                # Counters alone are insufficient: all configured keys must be ready.
                for symbol,period in keys:
                    d=get(key,"/v1/klines",dict(symbol=symbol,period=period,count=5,local=1,ready_only=1))
                    if d.get("source")!="live" or not d.get("bars"):
                        raise RuntimeError("configured_series_unready")
                return h
        except (OSError,ValueError,KeyError,RuntimeError,subprocess.SubprocessError):
            pass
        time.sleep(2)
    raise RuntimeError("market_readiness_failed")

def check(key,keys):
    for symbol,period in keys[:6]:
        q=dict(symbol=symbol,period=period,count=200)
        a=get(key,"/v1/klines",dict(q,local=1,ready_only=1))
        with request(key,"/v1/stream/klines",q) as r:
            b=json.loads(next(line[5:] for line in r if line.startswith(b"data:")))
        for frame in (a,b):
            stamps=[v["time"] for v in frame["bars"]]
            if (frame["symbol"],frame["period"])!=(symbol,period) or len(stamps)!=200 or stamps!=sorted(set(stamps)):
                raise RuntimeError("invalid_window")
        if a.get("source")!="live" or "bar" in b:
            raise RuntimeError("unexpected_wire_format")
        x={v["time"]:v for v in a["bars"][:-1]}
        y={v["time"]:v for v in b["bars"][:-1]}
        common=x.keys() & y.keys()
        if not common or any(x[t]!=y[t] for t in common):
            raise RuntimeError("closed_history_mismatch")
        boundary=b["bars"][100]["time"]
        page=get(key,"/v1/history",dict(symbol=symbol,period=period,before=boundary,count=50))
        if (page["symbol"],page["period"])!=(symbol,period) or page["bars"]!=b["bars"][50:100]:
            raise RuntimeError("history_page_mismatch")
        print("WINDOW_HISTORY_OK",symbol,period,len(common),flush=True)
    catalog=get(key,"/v1/catalog")
    quotes=get(key,"/v1/main-contracts")
    if not catalog or not quotes:
        raise RuntimeError("market_catalog_or_quotes_empty")
    print("CATALOG_QUOTES_OK",len(catalog),len(quotes),flush=True)
    closes=[100,100,103,106,110,109,109]
    body=dict(bars=[dict(time=1700000000+i*60,open=c,high=c+1,low=c-1,close=c,volume=10) for i,c in enumerate(closes)],
              signals=[dict(long=i==1) for i in range(len(closes))],
              parameters=dict(initial=10000,multiplier=10,tick=1,marginRate=.1,feePerSide=2,slippageTicks=0,lots=1,stopRisk=100,targetR=0,ignoreMargin=True),startIndex=1)
    try:
        with request(key,"/v1/backtest/run",body=body,authorized=False):
            raise RuntimeError("anonymous_backtest_accepted")
    except urllib.error.HTTPError as exc:
        if exc.code!=403: raise
    with request(key,"/v1/backtest/run",body=body) as r:
        result=json.load(r)
    if result.get("engine")!="Backtrader" or abs(result["final"]-10056)>1e-7:
        raise RuntimeError("backtest_http_mismatch")
    print("BACKTRADER_HTTP_OK",flush=True)

def main():
    if os.geteuid()!=0 or sys.argv[1:] not in ([],["--rollback"]):
        raise RuntimeError("root_or_arguments")
    fd=os.open("/run/lock/qihui-market-candidate.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
    trade=active_pid(TRADE_UNIT,TRADE,"8766")
    if int(prop(LIVE_UNIT,"MainPID") or 0)!=0:
        raise RuntimeError("live_service_active")
    verify(MARKET,MARKET_FILES,0)
    verify(NEW,MARKET_FILES,1)
    if not DROP.is_file() or DROP.is_symlink():
        raise RuntimeError("market_override_missing")
    if sys.argv[1:]:
        m=active_pid(MARKET_UNIT,NEW,"8765")
        if not BACKUP.is_file() or BACKUP.is_symlink():
            raise RuntimeError("rollback_backup_missing")
        old=BACKUP.read_bytes()
        if str(MARKET).encode() not in old or DROP.read_bytes()!=old.replace(str(MARKET).encode(),str(NEW).encode()):
            raise RuntimeError("rollback_baseline_mismatch")
    else:
        m=active_pid(MARKET_UNIT,MARKET,"8765")
        old=DROP.read_bytes()
        if old.count(str(MARKET).encode())!=1 or str(NEW).encode() in old or BACKUP.exists():
            raise RuntimeError("unexpected_override_or_existing_backup")
    env=environment(m)
    key=env[b"QIHUI_MARKET_ACCESS_KEY"].decode("ascii")
    keys=list(dict.fromkeys((str(s),int(p)) for s,p in json.loads(env[b"QIHUI_REBUILD_KEYS"])))
    archives=[Path(env[k].decode()) for k in (b"QIHUI_REBUILD_ARCHIVE",b"QIHUI_REBUILD_PILOT_ARCHIVE")]
    if not keys or len(key)<32 or not all(p.is_file() for p in archives):
        raise RuntimeError("market_configuration_incomplete")
    del env
    before=get(key,"/health")
    print("BEFORE",json.dumps(before),flush=True)
    if not sys.argv[1:]:
        # Verify candidate imports/worker already passed staging; preserve the
        # exact override bytes as a private, non-overwritten rollback record.
        with open(BACKUP,"xb") as f:
            os.fchmod(f.fileno(),0o600)
            f.write(old)
            f.flush()
            os.fsync(f.fileno())
        if active_pid(MARKET_UNIT,MARKET,"8765")!=m or active_pid(TRADE_UNIT,TRADE,"8766")!=trade:
            raise RuntimeError("process_changed_before_switch")
        try:
            atomic(DROP,old.replace(str(MARKET).encode(),str(NEW).encode()),0o644)
            run("systemctl","daemon-reload")
            run("systemctl","restart",MARKET_UNIT)
            h=ready(key,keys,NEW)
            check(key,keys)
            if active_pid(TRADE_UNIT,TRADE,"8766")!=trade:
                raise RuntimeError("trade_process_changed")
            print("AFTER",json.dumps(h),flush=True)
            print("MARKET_CUTOVER_OK market_pid="+str(active_pid(MARKET_UNIT,NEW,"8765"))+" trade_pid="+str(trade),flush=True)
            print("ROLLBACK_CONF",BACKUP,flush=True)
            return
        except BaseException as exc:
            print("CUTOVER_FAILED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
            atomic(DROP,old,0o644)
            run("systemctl","daemon-reload")
            run("systemctl","restart",MARKET_UNIT)
            active_pid(MARKET_UNIT,MARKET,"8765")
            print("ROLLBACK_SERVICE_ACTIVE",flush=True)
            raise SystemExit(1) from None
    atomic(DROP,old,0o644)
    run("systemctl","daemon-reload")
    run("systemctl","restart",MARKET_UNIT)
    active_pid(MARKET_UNIT,MARKET,"8765")
    print("MANUAL_ROLLBACK_SERVICE_ACTIVE",flush=True)

if __name__=="__main__":
    try: main()
    except Exception as exc:
        print("ERROR",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        sys.exit(1)
