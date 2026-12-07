#!/usr/bin/env python3
"""Deploy the pinned server-only OTG preview patch; no account credentials or orders."""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import urllib.request

REPO="huangenxu-prog/Futures"
COMMIT="44b417eb9481d3825144bde556a1c004141a5097"
UNIT="qihui-trade.service"
MARKET="qihui-rebuild-market.service"
PACKAGE=Path("server/rebuild/live_cutover")
FILES={
    "client_v1.py":("09279e929dfa37efe2275ab560ed6a878b651e65","5f0fdcaa8c771c81ee1fa09764a8ab3a5ce3e319"),
    "trade_gateway.py":("66c125baae2fc9d2015e61a93bbb3a0159b27c59","5ecc1856c4955fddbd7fafb2f9262c9f8d497db5"),
    "margin_preview.py":("9109bef4f8eba4287fc2b22be11017a14ceac68a","5586985719eb9d32e81bd7775dad810048f22e73"),
}

def run(*args,timeout=120):
    try:
        return subprocess.check_output(args,text=True,stderr=subprocess.PIPE,timeout=timeout).strip()
    except subprocess.CalledProcessError as exc:
        # Never dump a full command, environment or secret-bearing output.
        raise RuntimeError("COMMAND_FAILED:"+Path(args[0]).name+":"+str(exc.returncode)) from None

def prop(unit,key):
    return run("systemctl","show",unit,"-p",key,"--value")

def status():
    # This installer already holds the deployment lock. Do not invoke the
    # original deployer's --status CLI: it attempts to acquire the same lock.
    pid=prop(UNIT,"MainPID")
    if not pid.isdecimal() or int(pid)<=0:
        raise RuntimeError("TRADE_SERVICE_NOT_RUNNING")
    env=dict(x.split(b"=",1) for x in Path(f"/proc/{pid}/environ").read_bytes().split(b"\0") if b"=" in x)
    key=env.get(b"QIHUI_TRADE_ACCESS_KEY",b"").decode("ascii")
    del env
    if len(key)<32:
        raise RuntimeError("MISSING_EXISTING_GATEWAY_KEY")
    req=urllib.request.Request("http://127.0.0.1:8766/v1/trade/health",headers={"X-Qihui-Access":key})
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(req,timeout=5) as response:
            data=json.load(response)
    except (OSError,ValueError) as exc:
        raise RuntimeError("LOCAL_TRADE_HEALTH_UNAVAILABLE:"+type(exc).__name__) from None
    if not isinstance(data,dict):
        raise RuntimeError("INVALID_TRADE_HEALTH")
    return data

def sha(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest()

def fetch(name,expected):
    rel=str(PACKAGE/name)
    for url in [
        f"https://cdn.jsdelivr.net/gh/{REPO}@{COMMIT}/{rel}",
        f"https://fastly.jsdelivr.net/gh/{REPO}@{COMMIT}/{rel}",
        f"https://raw.githubusercontent.com/{REPO}/{COMMIT}/{rel}",
        f"https://api.github.com/repos/{REPO}/git/blobs/{expected}",
    ]:
        try:
            req=urllib.request.Request(url,headers={"User-Agent":"Qihui-Margin-V1"})
            with urllib.request.urlopen(req,timeout=15) as r:
                data=r.read()
            if "/git/blobs/" in url:
                data=base64.b64decode(json.loads(data)["content"])
            if sha(data)==expected:
                return data
        except Exception:
            pass
    raise RuntimeError("DOWNLOAD_FAILED:"+name)

def write(path,data):
    fd,name=tempfile.mkstemp(prefix=".margin-",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as f:
            os.fchmod(f.fileno(),0o644)
            f.write(data);f.flush();os.fsync(f.fileno())
        os.replace(name,path)
    finally:
        if os.path.exists(name):os.unlink(name)

def drain_marker(since):
    for p in (Path("/var/lib/qihui-trade/live-trade-audit.jsonl"),
              Path("/var/lib/qihui-trade/live-trade-audit.jsonl.1")):
        if not p.is_file():continue
        with p.open("rb") as f:
            f.seek(max(0,p.stat().st_size-262144))
            for line in f:
                try:
                    row=json.loads(line)
                    if row.get("event")=="maintenance_drained" and row.get("time_ns",0)>=since:
                        return True
                except (ValueError,TypeError,AttributeError):
                    pass
    return False

def main():
    if os.geteuid()!=0:raise RuntimeError("ROOT_REQUIRED")
    lock=os.open("/run/lock/qihui-galaxy-v1.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    h=status()
    if h.get("mode")!="live" or h.get("protocol_version")!=1 or h.get("maintenance") is not False:
        raise RuntimeError("UNEXPECTED_LIVE_SERVICE")
    if h.get("session_active") is not False:
        raise RuntimeError("LOGOUT_IN_APP_FIRST_NO_CHANGES")
    pid=prop(UNIT,"MainPID")
    marketpid=prop(MARKET,"MainPID")
    if pid=="0" or marketpid=="0":raise RuntimeError("SERVICE_NOT_RUNNING")
    args=Path(f"/proc/{pid}/cmdline").read_bytes().decode().rstrip("\0").split("\0")
    if "--app-dir" not in args or "server.rebuild.live_cutover.production_trade:app_factory" not in args:
        raise RuntimeError("UNEXPECTED_RUNTIME")
    root=Path(args[args.index("--app-dir")+1]).resolve()
    if Path("/opt/qihui-rebuild/releases").resolve() not in root.parents:
        raise RuntimeError("UNEXPECTED_RELEASE")
    package=root/PACKAGE
    if package.resolve()!=package:raise RuntimeError("UNSAFE_PACKAGE")
    old={};new={}
    for name,(before,after) in FILES.items():
        p=package/name
        if p.is_symlink():raise RuntimeError("UNSAFE_SOURCE:"+name)
        existing=p.read_bytes() if p.is_file() else None
        old[name]=existing
        if (sha(existing) if existing is not None else None)!=before:
            if all((package/n).is_file() and sha((package/n).read_bytes())==a for n,(_,a) in FILES.items()):
                print("ALREADY_DEPLOYED");return
            raise RuntimeError("BASELINE_MISMATCH:"+name)
        new[name]=fetch(name,after)
        compile(new[name],name,"exec")
        print("VERIFIED",name,flush=True)
    with tempfile.TemporaryDirectory(prefix="qihui-margin-stage-") as td:
        stage=Path(td)
        shutil.copytree(package,stage/PACKAGE,ignore=shutil.ignore_patterns("__pycache__"))
        for name,data in new.items():(stage/PACKAGE/name).write_bytes(data)
        subprocess.run([args[0],"-c","from server.rebuild.live_cutover.production_trade import create_app; from server.rebuild.live_cutover.margin_preview import MarginPreview; assert callable(create_app)"],cwd=stage,check=True,timeout=30)
    backup=Path(tempfile.mkdtemp(prefix="qihui-live-option-margin-",dir="/var/backups"))
    for name,data in old.items():
        if data is not None:
            (backup/name).write_bytes(data)
            (backup/name).chmod(0o600)
    print("BACKUP",backup,flush=True)
    if prop(UNIT,"MainPID")!=pid or prop(MARKET,"MainPID")!=marketpid or status().get("session_active") is not False:
        raise RuntimeError("STATE_CHANGED_NO_CHANGES")
    since=time.time_ns()
    run("systemctl","stop",UNIT)
    if prop(UNIT,"MainPID")!="0" or prop(UNIT,"ActiveState")!="inactive" or not drain_marker(since):
        raise RuntimeError("SHUTDOWN_NOT_VERIFIED_NO_SOURCE_CHANGES")
    try:
        for name,data in new.items():write(package/name,data)
        run("systemctl","start",UNIT)
    except Exception:
        # Only restore source when the service is confirmed stopped.
        if prop(UNIT,"MainPID")=="0" and prop(UNIT,"ActiveState") in ("inactive","failed"):
            for name,data in old.items():
                if data is None:(package/name).unlink(missing_ok=True)
                else:write(package/name,data)
            run("systemctl","start",UNIT)
            print("ORIGINAL_LIVE_SOURCE_RESTORED",flush=True)
        raise
    for _ in range(35):
        try:
            h=status()
            if h.get("mode")=="live" and h.get("protocol_version")==1 and h.get("maintenance") is False:
                if prop(MARKET,"MainPID")!=marketpid:raise RuntimeError("MARKET_PID_CHANGED")
                print("HEALTH",json.dumps(h,ensure_ascii=False))
                print("LIVE_OPTION_MARGIN_V1_DEPLOY_OK")
                return
        except (subprocess.SubprocessError,ValueError):
            pass
        except RuntimeError as exc:
            if str(exc)=="MARKET_PID_CHANGED":
                raise
            # The service may be starting and not yet listening on loopback.
        time.sleep(1)
    raise RuntimeError("NEW_SERVICE_HEALTH_NOT_VERIFIED")

if __name__=="__main__":
    try:main()
    except Exception as exc:
        print("DEPLOY_NOT_VERIFIED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        raise SystemExit(1)
