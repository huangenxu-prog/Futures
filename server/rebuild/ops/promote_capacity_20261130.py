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
MARKET=ROOT/"69eabc16552f4c00377691785a91bbc03a785c54-market-candidate"
TRADE=ROOT/"d8d04d1cbeb0ee7c453f23d49661d094da3c3bfa-trade"
TARGET="bd9ac32d1c1d3cff558d38844c8f1c02e8aaca52"
MARKET_UNIT="qihui-rebuild-market.service"
TRADE_UNIT="qihui-trade.service"
LIVE_UNIT="qihui-live-readonly.service"
# Old and target blob hashes, from the host inventory and CI-tested tree.
MARKET_FILES={
 "market.py":("bb845389f0c9a2bd7480810cf418c80d750aaac1","be025a404482c6334fe967814e5c53fc818e0055"),
 "quotes.py":("f2e58eeecf6a654783c1937e4c2d984e0d08e327",)*2,
 "catalog.py":("a0b15bc0323c74f48cea525ee6eb7eca4ec90b87",)*2,
 "options.py":("57c59fbd52577411b76b63edccd1b3b675ec09cd",)*2,
 "history.py":("c6c62e8ad419481e872c7459bb5d226b58f3d0c6",)*2,
 "cold_history.py":("c142420f69c3c7ad7160f0b005be8bac411d060d",)*2,
 "backtest_http.py":("afadfb38a2efa370b927bff6bac68686f3f9ea1a",)*2,
 "backtest_worker.py":("556b9bac637b15fd0d5d1afaee2a0d5a812e69dc",)*2,
 "ohlc_backtest.py":("5147e5a0def03d0b57ae1736705de366367c9bdc",)*2,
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

SETTINGS = {"QIHUI_MARKET_MAX_LIVE_SERIES":"1024","QIHUI_MARKET_WARM_LIMIT":"534","QIHUI_MARKET_WARM_ALL_MAIN":"1"}
SYMBOLS=("CZCE.PL701","CZCE.SM701","CZCE.RS701","CZCE.SO705","CZCE.UR701","DCE.b2701","DCE.bb2701","DCE.bz2701")

def available():
    return int(next(l for l in Path("/proc/meminfo").read_text().splitlines() if l.startswith("MemAvailable:")).split()[1])

def stage():
    if NEW.exists():
        verify(NEW,MARKET_FILES,1)
        if not (NEW/"backtest_deps").is_dir():
            raise RuntimeError("missing_backtest_deps")
        return
    temp=Path(tempfile.mkdtemp(prefix=".qihui-capacity-",dir=ROOT))
    try:
        for name,(old,new) in MARKET_FILES.items():
            data=(MARKET/name).read_bytes() if old==new else fetch(new)
            if blob(data)!=new:
                raise RuntimeError("candidate_hash_mismatch")
            compile(data,name,"exec")
            (temp/name).write_bytes(data)
        shutil.copytree(MARKET/"backtest_deps",temp/"backtest_deps",symlinks=False)
        verify(temp,MARKET_FILES,1)
        e={"PATH":os.defpath,"LANG":"C.UTF-8","PYTHONPATH":str(temp/"backtest_deps")}
        subprocess.run([str(PY),"-B","-c","import market,backtrader; assert market.MAX_LIVE_SERIES==1024; assert backtrader.__version__=='1.9.78.123'"],cwd=temp,env=e,check=True,timeout=30,capture_output=True)
        temp.chmod(0o755)
        os.rename(temp,NEW)
    finally:
        if temp.exists():
            shutil.rmtree(temp)
    print("STAGED",NEW,flush=True)

def config(old):
    if old.count(str(MARKET).encode())!=1 or any(k.encode() in old for k in SETTINGS):
        raise RuntimeError("unexpected_override")
    return old.replace(str(MARKET).encode(),str(NEW).encode())+b"\n[Service]\n"+b"".join(('Environment="'+k+'='+v+'"\n').encode() for k,v in SETTINGS.items())

def trial(key):
    pending=set(SYMBOLS)
    deadline=time.monotonic()+100
    while pending and time.monotonic()<deadline:
        for symbol in sorted(pending):
            try:
                d=get(key,"/v1/klines",dict(symbol=symbol,period=1800,count=5))
                if d.get("symbol")!=symbol or len(d.get("bars",[]))!=5 or d.get("source")!="live":
                    raise RuntimeError("invalid_probe_window:"+symbol)
                pending.remove(symbol)
                print("FORMER_503_OK",symbol,flush=True)
            except urllib.error.HTTPError as e:
                reason=json.loads(e.read()).get("detail")
                if reason not in ("kline_not_ready","contract_not_verified"):
                    raise RuntimeError(symbol+":"+str(reason))
        if pending:
            time.sleep(2)
    if pending:
        raise RuntimeError("probe_not_ready:"+",".join(sorted(pending)))

def main():
    if os.geteuid()!=0 or sys.argv[1:] not in ([],["--rollback"]):
        raise RuntimeError("root_or_arguments")
    fd=os.open("/run/lock/qihui-market-candidate.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
    trade=int(prop(TRADE_UNIT,"MainPID"))
    if trade<=0 or prop(TRADE_UNIT,"ActiveState")!="active":
        raise RuntimeError("trade_not_active")
    if int(prop(LIVE_UNIT,"MainPID") or 0)!=0:
        raise RuntimeError("live_service_active")
    verify(MARKET,MARKET_FILES,0)
    rollback=bool(sys.argv[1:])
    m=active_pid(MARKET_UNIT,NEW if rollback else MARKET,"8765")
    if not DROP.is_file() or DROP.is_symlink():
        raise RuntimeError("missing_override")
    mode=DROP.stat().st_mode & 0o777
    current=DROP.read_bytes()
    env=environment(m)
    key=env[b"QIHUI_MARKET_ACCESS_KEY"].decode("ascii")
    keys=list(dict.fromkeys((str(s),int(p)) for s,p in json.loads(env[b"QIHUI_REBUILD_KEYS"])))
    if not keys or len(key)<32 or not all(Path(env[k].decode()).is_file() for k in (b"QIHUI_REBUILD_ARCHIVE",b"QIHUI_REBUILD_PILOT_ARCHIVE")):
        raise RuntimeError("missing_existing_configuration")
    del env
    print("BEFORE",json.dumps(get(key,"/health")),flush=True)
    if rollback:
        if not BACKUP.is_file() or BACKUP.is_symlink():
            raise RuntimeError("missing_backup")
        old=BACKUP.read_bytes()
        if current!=config(old):
            raise RuntimeError("rollback_baseline_mismatch")
        atomic(DROP,old,mode)
        run("systemctl","daemon-reload")
        run("systemctl","restart",MARKET_UNIT)
        ready(key,keys,MARKET)
        print("MANUAL_ROLLBACK_OK",flush=True)
        return
    if available()<2*1024*1024:
        raise RuntimeError("available_memory_below_2GiB")
    old=current
    updated=config(old)
    if BACKUP.exists():
        raise RuntimeError("existing_backup")
    stage()
    with open(BACKUP,"xb") as f:
        os.fchmod(f.fileno(),0o600)
        f.write(old)
        f.flush()
        os.fsync(f.fileno())
    if active_pid(MARKET_UNIT,MARKET,"8765")!=m or int(prop(TRADE_UNIT,"MainPID"))!=trade:
        raise RuntimeError("process_changed")
    try:
        atomic(DROP,updated,mode)
        run("systemctl","daemon-reload")
        run("systemctl","restart",MARKET_UNIT)
        h=ready(key,keys,NEW)
        k=h["kline_cache"]
        if k["max_live_series"]!=1024 or k["warm_ceiling"]!=534 or k["warm_all_main"] is not True:
            raise RuntimeError("capacity_settings_not_effective")
        p=active_pid(MARKET_UNIT,NEW,"8765")
        e=environment(p)
        if any(e.get(k.encode())!=v.encode() for k,v in SETTINGS.items()):
            raise RuntimeError("environment_mismatch")
        del e
        check(key,keys)
        trial(key)
        if int(prop(TRADE_UNIT,"MainPID"))!=trade or int(prop(LIVE_UNIT,"MainPID") or 0)!=0:
            raise RuntimeError("other_service_changed")
        print("AFTER",json.dumps(get(key,"/health")),flush=True)
        print("AVAILABLE_KIB",available(),flush=True)
        print("CAPACITY_CUTOVER_OK market_pid="+str(p)+" trade_pid="+str(trade),flush=True)
        print("ROLLBACK_CONF",BACKUP,flush=True)
    except BaseException as exc:
        print("CUTOVER_FAILED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        atomic(DROP,old,mode)
        run("systemctl","daemon-reload")
        run("systemctl","restart",MARKET_UNIT)
        ready(key,keys,MARKET)
        print("ROLLBACK_OK",flush=True)
        raise SystemExit(1) from None

if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        print("ERROR",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        sys.exit(1)
