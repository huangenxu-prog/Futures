#!/usr/bin/env python3
"""Promote tested market + isolated Backtrader route, preserving rollback."""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import subprocess
import time
import urllib.error
import urllib.request
from urllib.parse import urlencode

UNIT="qihui-rebuild-market.service"
TRADE="qihui-trade.service"
ROOT=Path("/opt/qihui-rebuild/releases")
OLD=ROOT/"31aa24fbd2c39887d83fe7302307bafafec0225c"
NEW=ROOT/"9bd51a04bfe414ec275eeb0762506cb62825ce36"
PY=ROOT/"b4503011c1c8b1013f24c8c2a152cac890d599ec"/"venv/bin/python"
DROP=Path("/etc/systemd/system")/(UNIT+".d")/"95-authoritative-preview.conf"
UNCHANGED={"catalog.py":"a0b15bc0323c74f48cea525ee6eb7eca4ec90b87","cold_history.py":"c142420f69c3c7ad7160f0b005be8bac411d060d","history.py":"79ed4fccde66caafc2450e8a101d09fe7c8910d9","options.py":"57c59fbd52577411b76b63edccd1b3b675ec09cd","quotes.py":"18fdf4974a53ce0a958b7d67ceb239a81ba58182"}
NEWFILES={"market.py":"9b31d2ba23d1a0a1c6b09d7ec5d8119853a6bd7e","backtest_http.py":"afadfb38a2efa370b927bff6bac68686f3f9ea1a","backtest_worker.py":"556b9bac637b15fd0d5d1afaee2a0d5a812e69dc","ohlc_backtest.py":"396c9c5f9544e95565c4f2cef59d61b858cb9dab"}
def run(*args,timeout=90,**kw):
    return subprocess.run(args,check=True,capture_output=True,text=True,timeout=timeout,**kw)
def prop(unit,key):
    return run("systemctl","show",unit,"-p",key,"--value").stdout.strip()
def pid(unit):
    return int(prop(unit,"MainPID") or 0)
def sha(data):
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
def atomic(path,data):
    tmp=path.with_name(path.name+".new")
    tmp.write_bytes(data)
    os.chmod(tmp,0o644)
    os.replace(tmp,path)
def main():
    if os.geteuid()!=0: raise RuntimeError("root_required")
    fd=os.open("/run/lock/qihui-backtrader-deploy.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
    marketpid,tradepid=pid(UNIT),pid(TRADE)
    if min(marketpid,tradepid)<=0 or prop(UNIT,"ActiveState")!="active" or prop(TRADE,"ActiveState")!="active":
        raise RuntimeError("unexpected_service_state")
    if not DROP.is_file() or sha((OLD/"market.py").read_bytes())!="33efea77e46e4717895f7a6806e8491db206c286":
        raise RuntimeError("unexpected_market_baseline")
    old=DROP.read_bytes()
    if str(OLD).encode() not in old: raise RuntimeError("unexpected_service_override")
    env=dict(x.split(b"=",1) for x in Path("/proc",str(marketpid),"environ").read_bytes().split(b"\0") if b"=" in x)
    key=env[b"QIHUI_MARKET_ACCESS_KEY"].decode("ascii")
    keys=json.loads(env[b"QIHUI_REBUILD_KEYS"])
    del env
    def get(path,body=None,auth=True):
        headers={"X-Qihui-Market-Access":key} if auth else {}
        if body is not None: headers["Content-Type"]="application/json"
        req=urllib.request.Request("http://127.0.0.1:8765"+path,data=body,headers=headers)
        with urllib.request.urlopen(req,timeout=20) as r: return json.load(r)
    if get("/health")["kline_cache"]["mode"]!="official-async-pilot":
        raise RuntimeError("unexpected_health")
    NEW.mkdir(mode=0o755,parents=True,exist_ok=True)
    for name,blob in (UNCHANGED|NEWFILES).items():
        if name in UNCHANGED: data=(OLD/name).read_bytes()
        else:
            with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/Futures/git/blobs/"+blob,timeout=30) as r:
                data=base64.b64decode(json.load(r)["content"])
        if sha(data)!=blob: raise RuntimeError("source_hash_mismatch")
        compile(data,name,"exec")
        atomic(NEW/name,data)
    deps=NEW/"backtest_deps"
    # Dedicated target; shared market/trade virtual environment remains unchanged.
    run(str(PY),"-m","pip","install","--disable-pip-version-check","--no-deps","--target",str(deps),"backtrader==1.9.78.123","-i","https://mirrors.cloud.tencent.com/pypi/simple",timeout=180)
    closes=[100,100,103,106,110,109,109]
    bars=[dict(time=1700000000+i*60,open=c,high=c+1,low=c-1,close=c,volume=10) for i,c in enumerate(closes)]
    fixture=dict(bars=bars,signals=[dict(long=i==1) for i in range(len(bars))],parameters=dict(initial=10000,multiplier=10,tick=1,marginRate=.1,feePerSide=2,slippageTicks=0,lots=1,stopRisk=100,targetR=0,ignoreMargin=True),startIndex=1)
    body=json.dumps(fixture,separators=(",",":")).encode()
    worker_env={"PATH":os.defpath,"LANG":"C.UTF-8","PYTHONPATH":str(deps),"OPENBLAS_NUM_THREADS":"1","OMP_NUM_THREADS":"1"}
    result=run(str(PY),str(NEW/"backtest_worker.py"),input=body.decode(),env=worker_env,timeout=30)
    check=json.loads(result.stdout)
    if check.get("engine")!="Backtrader" or abs(check["final"]-10056)>1e-7: raise RuntimeError("worker_fixture_failed")
    print("OFFLINE_BACKTRADER_OK",flush=True)
    if pid(UNIT)!=marketpid or pid(TRADE)!=tradepid: raise RuntimeError("service_changed_before_cutover")
    override=old.replace(str(OLD).encode(),str(NEW).encode())
    try:
        atomic(DROP,override)
        run("systemctl","daemon-reload")
        run("systemctl","restart",UNIT)
        deadline=time.monotonic()+120
        while time.monotonic()<deadline:
            try:
                h=get("/health")
                if h["kline_cache"]["ready"]>=len(keys) and h["kline_cache"]["sdk_sessions"]==1 and h["catalog"]["contracts"]>0: break
            except (OSError,ValueError,KeyError): pass
            time.sleep(2)
        else: raise RuntimeError("market_readiness_failed")
        result=get("/v1/backtest/run",body)
        if result.get("engine")!="Backtrader" or abs(result["final"]-10056)>1e-7: raise RuntimeError("http_fixture_failed")
        try: get("/v1/backtest/run",body,False)
        except urllib.error.HTTPError as exc:
            if exc.code!=403: raise RuntimeError("unexpected_auth_status")
        else: raise RuntimeError("unauthorized_request_accepted")
        sym,period=keys[0]
        preview=get("/v1/klines?"+urlencode(dict(symbol=sym,period=period,count=200,local=1,ready_only=1)))
        if preview.get("source")!="live" or not preview["bars"] or pid(TRADE)!=tradepid or prop(TRADE,"ActiveState")!="active":
            raise RuntimeError("market_trade_verification_failed")
        print("MARKET_READY",h["kline_cache"]["ready"],flush=True)
        print("BACKTRADER_HTTP_OK",result["final"],flush=True)
        print("BACKTRADER_PROMOTE_OK",flush=True)
    except BaseException as exc:
        print("PROMOTE_FAILED",type(exc).__name__,flush=True)
        atomic(DROP,old)
        run("systemctl","daemon-reload")
        run("systemctl","restart",UNIT)
        print("ROLLBACK_ACTIVE",prop(UNIT,"ActiveState"),flush=True)
        raise SystemExit(1) from None
if __name__=="__main__":
    try: main()
    except Exception as exc:
        print("ERROR",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        raise SystemExit(1) from None
