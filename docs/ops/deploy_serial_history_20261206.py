#!/usr/bin/env python3
"""Market-only guarded deployment for the reviewed 2026-12-06 candidate."""
import fcntl
import hashlib
import json
import os
import shutil
import sqlite3
import stat
import subprocess
import sys
import tempfile
import time
import urllib.request
from datetime import datetime, timezone, timedelta
from pathlib import Path
from urllib.parse import urlencode

REPO="huangenxu-prog/Futures"
COMMIT="6c4fe85cbe57c3fbd33a83cdb418f23c1a320726"
RUN=47600010384
BASE="a2fd4d5d0f727fd3bb2adb103c3ecca5439a838a"
TARGET={"market.py":"5fd0fcb433245bf6c91c80517d9334e27bc16c86",
        "serial_history.py":"96dc945eb27106b2a94f7636ae6274c8bcbd8818"}
UNIT="qihui-rebuild-market.service"
TRADE="qihui-trade.service"
DROP=Path("/etc/systemd/system/qihui-rebuild-market.service.d/99-serial-history.conf")
DROP_BYTES=b"[Service]\nEnvironment=QIHUI_REBUILD_SERIAL_HISTORY=1\n"
BACKUP=Path("/var/backups/qihui-serial-history-6c4fe85")
CHINA=timezone(timedelta(hours=8))

def digest(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest()

def say(*args):
    print(*args,flush=True)

def require(ok,reason):
    if not ok:
        raise RuntimeError(reason)

def run(*args,timeout=90,**kwargs):
    return subprocess.run(args,check=True,timeout=timeout,**kwargs)

def prop(unit,name):
    return run("systemctl","show",unit,"--property="+name,"--value",
               capture_output=True,text=True,timeout=10).stdout.strip()

def runtime():
    pid=int(prop(UNIT,"MainPID") or 0)
    require(pid>0 and prop(UNIT,"ActiveState")=="active","market_service_not_active")
    proc=Path("/proc")/str(pid)
    args=proc.joinpath("cmdline").read_bytes().rstrip(b"\0").decode().split("\0")
    require("market:app_factory" in args and "8765" in args,"unexpected_market_runtime")
    python=args[0]
    require(Path(python).is_absolute() and Path(python).is_file(),"unknown_runtime_python")
    root=(Path(args[args.index("--app-dir")+1]) if "--app-dir" in args
          else Path(os.readlink(proc/"cwd"))).resolve()
    require(root.is_relative_to(Path("/opt/qihui-rebuild/releases")),"unexpected_market_release")
    require((root/"market.py").is_file() and not (root/"market.py").is_symlink(),
            "market_source_missing_or_symlink")
    env=dict(x.split(b"=",1) for x in (proc/"environ").read_bytes().split(b"\0") if b"=" in x)
    return pid,root,python,env

def fetch(url):
    req=urllib.request.Request(url,headers={"User-Agent":"qihui-serial-history-deploy"})
    with urllib.request.urlopen(req,timeout=40) as response:
        return response.read()

def get(access,path,params=None,timeout=38):
    url="http://127.0.0.1:8765"+path
    if params:
        url+="?"+urlencode(params)
    req=urllib.request.Request(url,headers={"X-Qihui-Market-Access":access})
    with urllib.request.urlopen(req,timeout=timeout) as response:
        return json.load(response)

def atomic(path,data,mode,uid=0,gid=0):
    fd,name=tempfile.mkstemp(prefix="."+path.name+".",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as handle:
            os.fchmod(handle.fileno(),mode)
            os.fchown(handle.fileno(),uid,gid)
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(name,path)
    finally:
        if os.path.exists(name):
            os.unlink(name)

def restart():
    run("systemctl","daemon-reload",capture_output=True)
    run("systemctl","restart",UNIT,capture_output=True,timeout=120)

def readiness(access,root,enabled):
    end=time.monotonic()+180
    while time.monotonic()<end:
        try:
            pid,actual,_,env=runtime()
            h=get(access,"/health",timeout=5)
            cache=h["kline_cache"]
            if (actual==root and bool(cache.get("serial_history_enabled",False))==enabled
                    and cache.get("ready",0)>0 and h["catalog"]["contracts"]>0
                    and h["quote_feed"]["products"]>0
                    and (not enabled or env.get(b"QIHUI_REBUILD_SERIAL_HISTORY")==b"1")):
                say("MARKET_READY",pid,"live_ready",cache["ready"],"serial_history",enabled)
                return
        except (OSError,RuntimeError,ValueError,KeyError,subprocess.SubprocessError):
            pass
        time.sleep(2)
    raise RuntimeError("market_readiness_timeout")

def restore(manifest,access,*,strict=False):
    root=Path(manifest["root"])
    market=root/"market.py"
    module=root/"serial_history.py"
    data=(BACKUP/"market.py").read_bytes()
    require(digest(data)==BASE,"backup_hash_mismatch")
    if strict:
        require(digest(market.read_bytes())==TARGET["market.py"],"installed_market_changed")
        require(module.is_file() and digest(module.read_bytes())==TARGET["serial_history.py"],
                "installed_module_changed")
        require(DROP.is_file() and DROP.read_bytes()==DROP_BYTES,"installed_override_changed")
    atomic(market,data,manifest["mode"],manifest["uid"],manifest["gid"])
    if module.exists():
        require(module.is_file() and not module.is_symlink() and digest(module.read_bytes())==TARGET["serial_history.py"],
                "rollback_module_changed")
        module.unlink()
    if DROP.exists():
        require(DROP.is_file() and not DROP.is_symlink() and DROP.read_bytes()==DROP_BYTES,
                "rollback_override_changed")
        DROP.unlink()
    restart()
    readiness(access,root,False)
    say("ROLLBACK_OK; verified history database retained")

def verify_series(access,symbol,period,minimum):
    params=dict(symbol=symbol,period=period,count=200)
    body=get(access,"/v1/klines",params)
    require(body["symbol"]==symbol and body["period"]==period,"initial_identity_mismatch")
    rows=body["bars"]
    stamps=[b["time"] for b in rows]
    require(len(stamps)==200 and stamps==sorted(set(stamps)),"initial_window_invalid")
    floor=int(datetime(2026,1,1,tzinfo=CHINA).timestamp())
    require(stamps[0]>=floor,"old_decade_in_live")
    pages=0
    last_status=None
    while len(stamps)<5000:
        count=min(300,5000-len(stamps))
        if count<5:
            break
        b=get(access,"/v1/history",dict(symbol=symbol,period=period,before=stamps[0],
                count=count,depth=max(500,len(stamps)+count)))
        require(b["symbol"]==symbol and b["period"]==period,"history_identity_mismatch")
        older=[x["time"] for x in b["bars"]]
        require(older==sorted(set(older)) and len(older)<=count,"history_order_invalid")
        last_status=b.get("history_status")
        if not older:
            require(last_status in ("source_window_start","rolling_window_limit"),"unverified_empty_page")
            break
        require(older[-1]<stamps[0] and older[0]>=floor,"old_decade_or_overlap")
        stamps=older+stamps
        pages+=1
        say("PAGE",symbol,period,"added",len(older),"total",len(stamps))
        if len(older)<count:
            require(last_status in ("source_window_start","rolling_window_limit"),"unverified_short_page")
            break
    require(minimum<=len(stamps)<=5000,"insufficient_verified_history")
    say("HISTORY_OK",symbol,period,len(stamps),"pages",pages,
        "earliest",datetime.fromtimestamp(stamps[0],CHINA).isoformat(),"status",last_status)

DRY_RUN=r"""
import json,os,sqlite3
from pathlib import Path
from market import convert
from serial_history import SerialHistory
from datetime import datetime,timezone,timedelta
s=SerialHistory(Path(os.environ["TEST_AUTH_FILE"]),Path("preflight.sqlite3"),convert)
try:
    s.cache.initialize()
    for period,minimum in [(900,4858),(86400,213)]:
        s.load("CZCE.MA701",period,"2701",5000)
        with sqlite3.connect("preflight.sqlite3") as conn:
            n,first=conn.execute("SELECT count(*),min(ts) FROM serial_bars WHERE period=?",(period,)).fetchone()
        floor=int(datetime(2026,1,1,tzinfo=timezone(timedelta(hours=8))).timestamp())
        if not (minimum<=n<=4999 and first>=floor):
            raise ValueError("unexpected_live_sdk_window")
        print("SDK_PREFLIGHT_OK",period,n,flush=True)
except Exception as exc:
    print("SDK_PREFLIGHT_FAILED",type(exc).__name__,flush=True)
    raise SystemExit(1)
finally:
    s.pool.shutdown(wait=True,cancel_futures=True)
"""

def main():
    require(os.geteuid()==0,"run_as_root")
    require(sys.argv[1:] in ([],["--rollback"]),"invalid_arguments")
    fd=os.open("/run/lock/qihui-serial-history.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
    pid,root,python,env=runtime()
    access=env[b"QIHUI_MARKET_ACCESS_KEY"].decode()
    if sys.argv[1:]:
        manifest=json.loads((BACKUP/"manifest.json").read_text())
        require(root==Path(manifest["root"]),"rollback_runtime_changed")
        restore(manifest,access,strict=True)
        return
    current=digest((root/"market.py").read_bytes())
    say("PRODUCTION_BASE",current)
    require(current==BASE,"BASELINE_MISMATCH; NO_CHANGES; expected "+BASE)
    require(not (root/"serial_history.py").exists() and not DROP.exists() and not BACKUP.exists(),
            "existing_deployment_or_backup; NO_CHANGES")
    require(not env.get(b"QIHUI_REBUILD_HISTORY_AUTH_FILE") and
            env.get(b"QIHUI_REBUILD_SERIAL_HISTORY")!=b"1","unexpected_history_configuration")
    auth=Path(os.fsdecode(env[b"TQ_AUTH_FILE"]))
    require(auth.is_file(),"market_auth_missing")
    require(Path(os.fsdecode(env[b"QIHUI_REBUILD_PILOT_ARCHIVE"])).is_file(),"pilot_archive_missing")
    trade_pid=prop(TRADE,"MainPID")
    health=get(access,"/health")
    require(health["catalog"]["contracts"]>0 and health["kline_cache"]["ready"]>0,
            "existing_market_not_ready")
    ci=json.loads(fetch(f"https://api.github.com/repos/{REPO}/actions/runs/{RUN}"))
    require(ci["head_sha"]==COMMIT and ci["conclusion"]=="success","candidate_CI_not_successful")
    say("CI_OK",RUN)
    files={}
    with tempfile.TemporaryDirectory(prefix="qihui-serial-preflight-") as tmp:
        tmp=Path(tmp)
        for name,sha in TARGET.items():
            source=("docs/ops/market_serial_history_candidate.py" if name=="market.py" else "server/rebuild/"+name)
            data=fetch(f"https://raw.githubusercontent.com/{REPO}/{COMMIT}/{source}")
            require(digest(data)==sha,"candidate_hash_mismatch:"+name)
            files[name]=data
            (tmp/name).write_bytes(data)
        run(python,"-m","py_compile",str(tmp/"market.py"),str(tmp/"serial_history.py"),
            cwd=tmp,capture_output=True)
        e=os.environ.copy()
        e.update(PYTHONPATH=str(tmp)+os.pathsep+str(root),PYTHONDONTWRITEBYTECODE="1",
                 TEST_AUTH_FILE=str(auth))
        result=subprocess.run([python,"-u","-c",DRY_RUN],cwd=tmp,env=e,
                              timeout=120,capture_output=True,text=True)
        for line in result.stdout.splitlines():
            if line.startswith(("SDK_PREFLIGHT_OK","SDK_PREFLIGHT_FAILED")):
                say(line)
        require(result.returncode==0,"actual_SDK_preflight_failed; NO_CHANGES")
    # Re-check production immediately before touching files.
    p2,r2,_,_=runtime()
    require((p2,r2)==(pid,root) and digest((root/"market.py").read_bytes())==BASE,
            "runtime_changed_during_preflight; NO_CHANGES")
    st=(root/"market.py").stat()
    manifest=dict(root=str(root),mode=stat.S_IMODE(st.st_mode),uid=st.st_uid,gid=st.st_gid)
    BACKUP.mkdir(mode=0o700)
    atomic(BACKUP/"market.py",(root/"market.py").read_bytes(),0o600)
    atomic(BACKUP/"manifest.json",json.dumps(manifest).encode(),0o600)
    DROP.parent.mkdir(parents=True,exist_ok=True)
    try:
        atomic(root/"serial_history.py",files["serial_history.py"],manifest["mode"],st.st_uid,st.st_gid)
        atomic(root/"market.py",files["market.py"],manifest["mode"],st.st_uid,st.st_gid)
        atomic(DROP,DROP_BYTES,0o644)
        restart()
        readiness(access,root,True)
        # Match the user's observed minima. All calls are read-only market
        # requests; new verified cache writes are normal gateway behavior.
        for symbol in ("CZCE.MA701","CZCE.SR701"):
            for period,minimum in [(300,5000),(900,4859),(1800,2536),(3600,1481),(86400,214)]:
                verify_series(access,symbol,period,minimum)
        require(prop(TRADE,"MainPID")==trade_pid,"trade_pid_changed")
        say("DEPLOY_OK",COMMIT,"trade_pid_unchanged")
    except BaseException as exc:
        say("DEPLOY_FAILED",type(exc).__name__)
        restore(manifest,access)
        raise RuntimeError("deployment_rolled_back") from None

if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        # No credentials, environment contents or SDK traceback on screen.
        # Only known internal errors are printed verbatim.
        if isinstance(exc,RuntimeError):
            say("STOP",str(exc))
        else:
            say("STOP",type(exc).__name__)
        sys.exit(1)
