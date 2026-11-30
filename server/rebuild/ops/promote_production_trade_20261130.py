#!/usr/bin/env python3
"""Switch only the simulation trade HTTP transport; no login/order requests."""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import time
import urllib.error
import urllib.request

UNIT = "qihui-trade.service"
MARKET = "qihui-rebuild-market.service"
LIVE = "qihui-live-readonly.service"
STATE = Path("/var/lib/qihui-trade")
LEDGER = STATE / "trade-intents.sqlite3"
ROOT = Path("/opt/qihui-rebuild/releases/d8d04d1cbeb0ee7c453f23d49661d094da3c3bfa-trade")
PY = Path("/opt/qihui-rebuild/releases/b4503011c1c8b1013f24c8c2a152cac890d599ec/venv/bin/python")
DROP = Path("/etc/systemd/system/qihui-trade.service.d/95-fastapi-simulation.conf")
FILES = {"server/trade_gateway.py":"d81e1b3df15a97709a3ff4ab4a1fb70cb6bbabac",
         "server/rebuild/production_trade.py":"ff45d5d05da5fbd766efc9768144b59f2d37b751"}

def run(*args, timeout=120, check=True, **kwargs):
    return subprocess.run(args, check=check, timeout=timeout, capture_output=True, text=True, **kwargs)

def prop(unit,key):
    return run("systemctl","show",unit,"-p",key,"--value").stdout.strip()

def pid(unit):
    return int(prop(unit,"MainPID") or 0)

def active(unit):
    return prop(unit,"ActiveState")=="active"

def digest(data):
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()

def atomic(path,data,mode=0o644):
    path.parent.mkdir(parents=True,exist_ok=True)
    temp=path.with_name(path.name+".new")
    with open(temp,"wb") as f:
        os.fchmod(f.fileno(),mode)
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    os.replace(temp,path)

def clean_stop():
    run("systemctl","stop",UNIT)
    if pid(UNIT)!=0 or prop(UNIT,"ActiveState")!="inactive" or prop(UNIT,"Result")!="success" or prop(UNIT,"ExecMainStatus")!="0":
        raise RuntimeError("trade_stop_not_graceful")

def main():
    if os.geteuid()!=0:
        raise RuntimeError("root_required")
    lock=os.open("/run/lock/qihui-trade-fastapi.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    oldpid=pid(UNIT)
    marketpid=pid(MARKET)
    livepid=pid(LIVE)
    if oldpid<=0 or marketpid<=0 or not active(UNIT) or not active(MARKET):
        raise RuntimeError("unexpected_service_state")
    proc=Path("/proc",str(oldpid))
    env=dict(x.split(b"=",1) for x in (proc/"environ").read_bytes().split(b"\0") if b"=" in x)
    if env.get(b"QIHUI_TRADE_MODE",b"simulation")!=b"simulation":
        raise RuntimeError("not_simulation")
    key=env.get(b"QIHUI_TRADE_ACCESS_KEY",b"").decode("ascii")
    if len(key)<32 or (proc/"cwd").resolve()!=STATE or not LEDGER.is_file() or LEDGER.is_symlink():
        raise RuntimeError("unexpected_trade_configuration")
    if env.get(b"QIHUI_TRADE_AUTO_LOGIN",b"0")==b"1":
        raise RuntimeError("unexpected_auto_login")
    del env
    if DROP.exists():
        raise RuntimeError("promotion_already_configured")
    for rel,blob in FILES.items():
        with urllib.request.urlopen("https://api.github.com/repos/huangenxu-prog/Futures/git/blobs/"+blob,timeout=30) as response:
            data=base64.b64decode(json.load(response)["content"])
        if digest(data)!=blob:
            raise RuntimeError("blob_verification_failed")
        compile(data,rel,"exec")
        atomic(ROOT/rel,data)
    run(str(PY),"-c","import fastapi, uvicorn, tqsdk; from server.rebuild.production_trade import app_factory; assert callable(app_factory)",cwd=ROOT,timeout=30)
    with sqlite3.connect(LEDGER.resolve().as_uri()+"?mode=ro",uri=True,timeout=5) as db:
        if db.execute("PRAGMA quick_check").fetchone()[0]!="ok":
            raise RuntimeError("ledger_integrity_failed")
        tables={r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        if not {"intents","closed_profits"}<=tables:
            raise RuntimeError("unexpected_ledger_schema")
    print("RELEASE_VERIFIED",flush=True)
    if pid(UNIT)!=oldpid:
        raise RuntimeError("trade_process_changed")
    # Do not force a stop or start a second gateway if shutdown is uncertain.
    clean_stop()
    print("DRAINED_STOP_OK",flush=True)
    try:
        # Backup only; retain the same live ledger without restoring stale
        # records during rollback. No local or cloud account reset.
        backup=STATE/("trade-intents.pre-fastapi-"+str(time.time_ns())+".sqlite3")
        fd=os.open(backup,os.O_CREAT|os.O_EXCL|os.O_WRONLY|os.O_NOFOLLOW,0o600)
        os.close(fd)
        with sqlite3.connect(LEDGER) as src,sqlite3.connect(backup) as dst:
            src.backup(dst)
            if dst.execute("PRAGMA quick_check").fetchone()[0]!="ok":
                raise RuntimeError("backup_integrity_failed")
        override=("[Service]\nExecStart=\n"
                  f"ExecStart={PY} -m uvicorn server.rebuild.production_trade:app_factory --app-dir {ROOT} --factory --host 127.0.0.1 --port 8766 --workers 1 --no-access-log\n"
                  "Environment=QIHUI_TRADE_MODE=simulation\n"
                  f"Environment=QIHUI_TRADE_INTENT_DB={LEDGER}\n")
        atomic(DROP,override.encode())
        run("systemctl","daemon-reload")
        run("systemctl","start",UNIT)
        deadline=time.monotonic()+25
        health=None
        while time.monotonic()<deadline:
            try:
                req=urllib.request.Request("http://127.0.0.1:8766/v1/trade/health",headers={"X-Qihui-Access":key})
                with urllib.request.urlopen(req,timeout=2) as res:
                    health=json.load(res)
                if health.get("mode")=="simulation" and health.get("transport")=="fastapi-uvicorn" and not health.get("maintenance") and active(UNIT):
                    break
            except (OSError,ValueError):
                pass
            time.sleep(.5)
        else:
            raise RuntimeError("new_health_failed")
        def status(path,headers):
            try:
                with urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:8766"+path,headers=headers),timeout=3) as res:
                    return res.status
            except urllib.error.HTTPError as exc:
                return exc.code
        if status("/v1/trade/health",{})!=403 or status("/v1/trade/snapshot",{"X-Qihui-Access":key})!=401:
            raise RuntimeError("authorization_failed")
        if pid(MARKET)!=marketpid or pid(LIVE)!=livepid:
            raise RuntimeError("other_service_changed")
        print("HEALTH",json.dumps(health),flush=True)
        print("LEDGER_PRESERVED",flush=True)
        print("TRADE_PROMOTE_OK",flush=True)
    except BaseException as exc:
        print("PROMOTE_FAILED",type(exc).__name__,flush=True)
        if pid(UNIT)>0:
            clean_stop()
        elif prop(UNIT,"ActiveState") not in ("inactive","failed"):
            raise RuntimeError("uncertain_service_no_rollback")
        DROP.unlink(missing_ok=True)
        run("systemctl","daemon-reload")
        run("systemctl","start",UNIT)
        print("ROLLBACK_ACTIVE",active(UNIT),flush=True)
        raise SystemExit(1) from None

if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        print("ERROR",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        raise SystemExit(1) from None
