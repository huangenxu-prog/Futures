#!/usr/bin/env python3
"""Repair the bounded backtest HTTP upload only; preserve trade and market data."""
import base64, fcntl, hashlib, http.client, json, os, stat, subprocess, tempfile, time, urllib.request
from pathlib import Path

UNIT="qihui-rebuild-market.service"
OTHERS=("qihui-trade.service","qihui-live-readonly.service")
OLD="afadfb38a2efa370b927bff6bac68686f3f9ea1a"
NEW="d1af525d2e0cadbc75c79c66e6a537f993171d0e"
def run(*args,timeout=90):
    return subprocess.run(args,check=True,capture_output=True,text=True,timeout=timeout).stdout.strip()
def prop(unit,k):
    return run("systemctl","show",unit,"-p",k,"--value",timeout=10)
def pid(unit):
    return int(prop(unit,"MainPID") or 0)
def sha(data):
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
def fetch(digest):
    req=urllib.request.Request("https://api.github.com/repos/huangenxu-prog/Futures/git/blobs/"+digest,headers={"User-Agent":"Qihui-Deploy"})
    with urllib.request.urlopen(req,timeout=45) as r:
        data=base64.b64decode(json.load(r)["content"])
    if sha(data)!=digest: raise RuntimeError("download_hash_mismatch")
    return data
def atomic(path,data,info):
    fd,tmp=tempfile.mkstemp(prefix=".backtest-upload-",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as f:
            os.fchown(f.fileno(),info.st_uid,info.st_gid)
            os.fchmod(f.fileno(),stat.S_IMODE(info.st_mode))
            f.write(data);f.flush();os.fsync(f.fileno())
        os.replace(tmp,path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)
def request(key,path,body=None,chunked=False):
    c=http.client.HTTPConnection("127.0.0.1",8765,timeout=135 if body else 5)
    try:
        headers={"X-Qihui-Market-Access":key} if key is not None else {}
        if body is not None: headers["Content-Type"]="application/json"
        payload=iter((body[:4096],body[4096:])) if chunked else body
        c.request("POST" if body is not None else "GET",path,body=payload,headers=headers,encode_chunked=chunked)
        r=c.getresponse()
        return r.status,json.loads(r.read())
    finally: c.close()
def fixture(n):
    bars=[dict(time=1700000000+i*900,open=3000,high=3001,low=2999,close=3000,volume=100) for i in range(n)]
    signals=[dict(long=False,short=False,exit=False,exitLong=False,exitShort=False) for _ in bars]
    return json.dumps(dict(bars=bars,signals=signals,parameters=dict(initial=20000,multiplier=10,tick=1,marginRate=1,feePerSide=0,slippageTicks=1,lots=1,stopRisk=2000,targetR=1.5,ignoreMargin=True,breakEvenAfterProfit=True,reverseOnSignal=False),startIndex=500)).encode()
def verify(key,body,expect_chunk):
    fixed=request(key,"/v1/backtest/run",body)
    streamed=request(key,"/v1/backtest/run",body,True)
    print("FIXED_STATUS",fixed[0],"CHUNKED_STATUS",streamed[0],"BYTES",len(body),flush=True)
    if fixed[0]!=200 or fixed[1].get("engine")!="Backtrader" or fixed[1].get("final")!=20000:
        raise RuntimeError("fixed_length_backtest_failed:"+str(fixed[0])+":"+str(fixed[1].get("detail","")))
    if expect_chunk:
        if streamed[0]!=200 or streamed[1]!=fixed[1]:
            raise RuntimeError("chunked_backtest_failed:"+str(streamed[0]))
    else:
        print("BEFORE_CHUNK_DETAIL",streamed[1].get("detail",""),flush=True)
        if streamed[0] not in (200,413):
            raise RuntimeError("unexpected_preflight_chunked_status")
def ready(key):
    until=time.monotonic()+150
    while time.monotonic()<until:
        try:
            code,h=request(key,"/health")
            k=h.get("kline_cache",{})
            if code==200 and pid(UNIT)>0 and k.get("sdk_sessions")==1 and k.get("ready",0)>0 and h.get("catalog",{}).get("contracts",0)>0:
                return h
        except (OSError,ValueError,KeyError,http.client.HTTPException):
            pass
        time.sleep(2)
    raise RuntimeError("market_not_ready")
def main():
    if os.geteuid()!=0: raise RuntimeError("root_required")
    lock=os.open("/run/lock/qihui-backtest-upload.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    market=pid(UNIT)
    others={u:pid(u) for u in OTHERS}
    if market<=0 or prop(UNIT,"ActiveState")!="active": raise RuntimeError("market_not_active")
    proc=Path("/proc",str(market))
    args=proc.joinpath("cmdline").read_bytes().decode().rstrip("\0").split("\0")
    if "--app-dir" not in args or "--port" not in args or args[args.index("--port")+1]!="8765" or not any("market:app" in x for x in args):
        raise RuntimeError("unexpected_runtime")
    root=Path(args[args.index("--app-dir")+1]).resolve()
    if Path("/opt/qihui-rebuild/releases").resolve() not in root.parents:
        raise RuntimeError("unexpected_release")
    path=root/"backtest_http.py"
    if not path.is_file() or path.is_symlink() or path.resolve()!=path: raise RuntimeError("invalid_source")
    original=path.read_bytes();info=path.stat();current=sha(original)
    if current not in (OLD,NEW): raise RuntimeError("BASELINE_MISMATCH:"+current)
    env=dict(x.split(b"=",1) for x in proc.joinpath("environ").read_bytes().split(b"\0") if b"=" in x)
    key=env[b"QIHUI_MARKET_ACCESS_KEY"].decode();del env
    body=fixture(1001)
    print("PRODUCTION_BASELINE",root,current,flush=True)
    verify(key,body,current==NEW)
    if current==NEW:
        print("ALREADY_DEPLOYED",flush=True);return
    data=fetch(NEW);compile(data,"backtest_http.py","exec")
    backup=Path(tempfile.mkdtemp(prefix="qihui-backtest-upload-",dir="/root"))
    (backup/"backtest_http.py").write_bytes(original)
    (backup/"backtest_http.py").chmod(0o600)
    print("BACKUP",backup,flush=True)
    if pid(UNIT)!=market or any(pid(u)!=p for u,p in others.items()):
        raise RuntimeError("process_changed")
    try:
        atomic(path,data,info)
        run("systemctl","restart",UNIT)
        h=ready(key)
        verify(key,body,True)
        verify(key,fixture(8001),True)
        if request(None,"/v1/backtest/run",body)[0]!=403: raise RuntimeError("auth_regression")
        if any(pid(u)!=p for u,p in others.items()): raise RuntimeError("other_service_changed")
        print("MARKET_HEALTH",json.dumps(h),flush=True)
        print("BACKTEST_UPLOAD_DEPLOY_OK",flush=True)
    except BaseException:
        atomic(path,original,info)
        run("systemctl","restart",UNIT)
        ready(key)
        print("ROLLBACK_OK",flush=True)
        raise
if __name__=="__main__": main()
