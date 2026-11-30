#!/usr/bin/env python3
"""Explicitly approved simulation-only cutover. No login, order or cancel.
Keep prior ledger and runtime; rollback only before candidate account use.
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

NEW=ROOT/(TARGET+"-trade-candidate")
MARKET_NEW=ROOT/(TARGET+"-market-candidate")
DROP=Path("/etc/systemd/system/qihui-trade.service.d/95-fastapi-simulation.conf")
BACKUP=ROOT/(TARGET+"-trade.previous.conf")

def run(*args):
    subprocess.run(args,check=True,capture_output=True,timeout=120)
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
def read_env(pid):
    return dict(x.split(b"=",1) for x in Path("/proc",str(pid),"environ").read_bytes().split(b"\0") if b"=" in x)
def request(path,key=None):
    headers={} if key is None else {"X-Qihui-Access":key}
    try:
        req=urllib.request.Request("http://127.0.0.1:8766/v1/trade/"+path,headers=headers)
        with urllib.request.urlopen(req,timeout=4) as r:
            return r.status,json.load(r)
    except urllib.error.HTTPError as exc:
        return exc.code,None
def idle_health(key):
    status,h=request("health",key)
    if (status!=200 or h.get("mode")!="simulation" or
        h.get("transport")!="fastapi-uvicorn" or h.get("maintenance") is not False or
        h.get("session_active") is not False or h.get("snapshot_ready") is not False):
        raise RuntimeError("simulation_not_idle")
    return h
def clean_stop():
    run("systemctl","stop",TRADE_UNIT)
    if (int(prop(TRADE_UNIT,"MainPID") or 0)!=0 or prop(TRADE_UNIT,"ActiveState")!="inactive"
        or prop(TRADE_UNIT,"Result")!="success" or prop(TRADE_UNIT,"ExecMainStatus")!="0"):
        raise RuntimeError("uncertain_trade_shutdown_no_restart")
def ready(root,key):
    deadline=time.monotonic()+30
    while time.monotonic()<deadline:
        try:
            p=active_pid(TRADE_UNIT,root,"8766")
            h=idle_health(key)
            if request("health")[0]!=403 or request("snapshot",key)[0]!=401:
                raise RuntimeError("authorization_failed")
            return p,h
        except (OSError,ValueError,RuntimeError,subprocess.SubprocessError):
            time.sleep(.5)
    raise RuntimeError("new_trade_health_failed")
def main():
    if os.geteuid()!=0 or sys.argv[1:]:
        raise RuntimeError("root_required_no_arguments")
    fd=os.open("/run/lock/qihui-trade-candidate.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
    market=active_pid(MARKET_UNIT,MARKET_NEW,"8765")
    oldpid=active_pid(TRADE_UNIT,TRADE,"8766")
    if int(prop(LIVE_UNIT,"MainPID") or 0)!=0:
        raise RuntimeError("live_service_active")
    verify(MARKET_NEW,MARKET_FILES,1)
    verify(TRADE,TRADE_FILES,0)
    verify(NEW,TRADE_FILES,1)
    env=read_env(oldpid)
    if env.get(b"QIHUI_TRADE_MODE")!=b"simulation" or env.get(b"QIHUI_TRADE_AUTO_LOGIN",b"0")!=b"0":
        raise RuntimeError("unexpected_trade_mode")
    key=env[b"QIHUI_TRADE_ACCESS_KEY"].decode("ascii")
    ledger=Path(env[b"QIHUI_TRADE_INTENT_DB"].decode())
    if not ledger.is_absolute():
        ledger=Path("/proc",str(oldpid),"cwd").resolve()/ledger
    del env
    if len(key)<32 or not ledger.is_file() or ledger.is_symlink():
        raise RuntimeError("unexpected_trade_configuration")
    ident=(ledger.stat().st_dev,ledger.stat().st_ino)
    if not DROP.is_file() or DROP.is_symlink() or BACKUP.exists():
        raise RuntimeError("unexpected_override_or_existing_backup")
    old=DROP.read_bytes()
    if old.count(str(TRADE).encode())!=1:
        raise RuntimeError("unexpected_trade_override")
    before=idle_health(key)
    print("BEFORE",json.dumps(before),flush=True)
    with open(BACKUP,"xb") as f:
        os.fchmod(f.fileno(),0o600)
        f.write(old)
        f.flush()
        os.fsync(f.fileno())
    if active_pid(TRADE_UNIT,TRADE,"8766")!=oldpid or active_pid(MARKET_UNIT,MARKET_NEW,"8765")!=market:
        raise RuntimeError("process_changed_before_switch")
    idle_health(key)
    clean_stop()
    print("DRAINED_STOP_OK",flush=True)
    try:
        atomic(DROP,old.replace(str(TRADE).encode(),str(NEW).encode()),0o644)
        run("systemctl","daemon-reload")
        run("systemctl","start",TRADE_UNIT)
        newpid,h=ready(NEW,key)
        if active_pid(MARKET_UNIT,MARKET_NEW,"8765")!=market or int(prop(LIVE_UNIT,"MainPID") or 0)!=0:
            raise RuntimeError("other_service_changed")
        if (ledger.stat().st_dev,ledger.stat().st_ino)!=ident:
            raise RuntimeError("ledger_identity_changed")
        print("AFTER",json.dumps(h),flush=True)
        print("LEDGER_PRESERVED",flush=True)
        print("TRADE_CUTOVER_OK trade_pid="+str(newpid)+" market_pid="+str(market),flush=True)
        print("ROLLBACK_CONF",BACKUP,flush=True)
    except BaseException as exc:
        print("CUTOVER_FAILED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        if int(prop(TRADE_UNIT,"MainPID") or 0)>0:
            # No automatic rollback if a client logged in or the state is unknown.
            idle_health(key)
            clean_stop()
        elif prop(TRADE_UNIT,"ActiveState") not in ("inactive","failed"):
            raise RuntimeError("uncertain_service_no_rollback")
        atomic(DROP,old,0o644)
        run("systemctl","daemon-reload")
        run("systemctl","start",TRADE_UNIT)
        ready(TRADE,key)
        print("ROLLBACK_SERVICE_ACTIVE",flush=True)
        raise SystemExit(1) from None
if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        print("ERROR",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        sys.exit(1)
