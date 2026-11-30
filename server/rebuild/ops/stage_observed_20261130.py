#!/usr/bin/env python3
"""Stage exact candidate files against the observed production baseline.
No unit changes, restarts, SDK sessions, account access or database writes.
Run as root only on the already inventoried host.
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
def stage(root,files,name,env,market=False):
    dest=ROOT/(TARGET+"-"+name+"-candidate")
    if dest.exists():
        verify(dest,files,1)
        print("CANDIDATE_ALREADY_PRESENT",name,flush=True)
        return dest
    temp=Path(tempfile.mkdtemp(prefix=".qihui-candidate-",dir=ROOT))
    try:
        for name,(old,new) in files.items():
            data=(root/name).read_bytes() if old==new else fetch(new)
            if blob(data)!=new:
                raise RuntimeError("candidate_hash_mismatch:"+name)
            compile(data,name,"exec")
            p=temp/name
            p.parent.mkdir(parents=True,exist_ok=True)
            p.write_bytes(data)
        verify(temp,files,1)
        if market:
            deps=root/"backtest_deps"
            if not deps.is_dir() or deps.is_symlink():
                raise RuntimeError("missing_existing_backtrader_dependencies")
            shutil.copytree(deps,temp/"backtest_deps",symlinks=False)
            e=dict(env,PYTHONPATH=str(temp/"backtest_deps"))
            subprocess.run([str(PY),"-B","-c","import market,backtrader; assert backtrader.__version__=='1.9.78.123'"],cwd=temp,env=e,check=True,timeout=30,capture_output=True)
            closes=[100,100,103,106,110,109,109]
            body=dict(bars=[dict(time=1700000000+i*60,open=c,high=c+1,low=c-1,close=c,volume=10) for i,c in enumerate(closes)],
                signals=[dict(long=i==1) for i in range(7)],
                parameters=dict(initial=10000,multiplier=10,tick=1,marginRate=.1,feePerSide=2,slippageTicks=0,lots=1,stopRisk=100,targetR=0,ignoreMargin=True),startIndex=1)
            result=json.loads(subprocess.run([str(PY),"-B",str(temp/"backtest_worker.py")],input=json.dumps(body).encode(),cwd=temp,env=e,check=True,timeout=30,capture_output=True).stdout)
            if result.get("engine")!="Backtrader" or abs(result["final"]-10056)>1e-7:
                raise RuntimeError("offline_worker_mismatch")
            print("OFFLINE_BACKTEST_OK",flush=True)
        else:
            subprocess.run([str(PY),"-B","-c","from server.rebuild.production_trade import create_app; assert callable(create_app)"],cwd=temp,env=env,check=True,timeout=30,capture_output=True)
            print("SIMULATION_IMPORT_OK",flush=True)
        temp.chmod(0o755)
        os.rename(temp,dest)
    finally:
        if temp.exists():
            shutil.rmtree(temp)
    print("STAGED",dest,flush=True)
    return dest
def main():
    if os.geteuid()!=0:
        raise RuntimeError("root_required")
    m=active_pid(MARKET_UNIT,MARKET,"8765")
    t=active_pid(TRADE_UNIT,TRADE,"8766")
    if int(prop(LIVE_UNIT,"MainPID") or 0)!=0:
        raise RuntimeError("live_service_active")
    verify(MARKET,MARKET_FILES,0)
    verify(TRADE,TRADE_FILES,0)
    env={"PATH":os.defpath,"LANG":"C.UTF-8","PYTHONDONTWRITEBYTECODE":"1","OPENBLAS_NUM_THREADS":"1","OMP_NUM_THREADS":"1","MKL_NUM_THREADS":"1","QIHUI_TRADE_MODE":"simulation"}
    stage(MARKET,MARKET_FILES,"market",env,market=True)
    stage(TRADE,TRADE_FILES,"trade",env)
    if active_pid(MARKET_UNIT,MARKET,"8765")!=m or active_pid(TRADE_UNIT,TRADE,"8766")!=t:
        raise RuntimeError("service_changed_during_stage")
    print("STAGE_ONLY_OK market_pid="+str(m)+" trade_pid="+str(t),flush=True)
if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        print("STAGE_FAILED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        sys.exit(1)
