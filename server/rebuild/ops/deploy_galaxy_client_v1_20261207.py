#!/usr/bin/env python3
"""Cut over the existing qihui-trade service to frozen client V1. No account input."""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

UNIT = "qihui-trade.service"
MARKET = "qihui-rebuild-market.service"
READONLY = "qihui-live-readonly.service"
BASE = "http://127.0.0.1:8766/v1/trade/"
REPO = "huangenxu-prog/Futures"
BRANCH = "rebuild/pinets-pilot"
PACKAGE = "server/rebuild/live_cutover/"
FILES = {
    "__init__.py": "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391",
    "client_v1.py": "78b313ab037c34d335d8b3d60da5947b2a0b1560",
    "trade_gateway.py": "b6b270c6b3ac0762a7476d10bb0a5b4a9c675ecd",
    "production_trade.py": "69e02bb250de91152c4a971f6673bbe1634ba735",
}
DROP = Path("/etc/systemd/system/qihui-trade.service.d/99-galaxy-v1.conf")

def run(*args, timeout=120):
    return subprocess.run(args,check=True,capture_output=True,text=True,timeout=timeout).stdout.strip()

def prop(unit, name):
    return run("systemctl","show",unit,"-p",name,"--value",timeout=10)

def pid(unit):
    return int(prop(unit,"MainPID") or 0)

def environment(p):
    return dict(x.split(b"=",1) for x in Path("/proc",str(p),"environ").read_bytes().split(b"\0") if b"=" in x)

def get_key(p):
    key = environment(p).get(b"QIHUI_TRADE_ACCESS_KEY",b"").decode("ascii")
    if len(key)<32:
        raise RuntimeError("missing_existing_gateway_key")
    return key

def request(action, key=None, body=None):
    headers = {} if key is None else {"X-Qihui-Access":key}
    payload = None if body is None else json.dumps(body,separators=(",",":")).encode()
    if payload is not None:
        headers["Content-Type"] = "application/json"
    try:
        req = urllib.request.Request(BASE+action,headers=headers,data=payload)
        with urllib.request.urlopen(req,timeout=5) as r:
            return r.status,json.load(r)
    except urllib.error.HTTPError as exc:
        return exc.code,None

def health(key):
    code, data = request("health",key)
    if code!=200 or not isinstance(data,dict):
        raise RuntimeError("health_unavailable")
    return data

def sha(data):
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()

def fetch(name, expected):
    if expected==sha(b""):
        return b""
    path=PACKAGE+name
    sources=[
        ("https://api.github.com/repos/"+REPO+"/git/blobs/"+expected,True),
        ("https://cdn.jsdelivr.net/gh/"+REPO+"@"+BRANCH+"/"+path,False),
        ("https://fastly.jsdelivr.net/gh/"+REPO+"@"+BRANCH+"/"+path,False),
        ("https://raw.githubusercontent.com/"+REPO+"/"+BRANCH+"/"+path,False),
    ]
    for url,api in sources:
        try:
            req=urllib.request.Request(url,headers={"User-Agent":"qihui-galaxy-v1-deploy"})
            with urllib.request.urlopen(req,timeout=15) as r:
                data=base64.b64decode(json.load(r)["content"]) if api else r.read()
            if sha(data)==expected:
                return data
        except Exception:
            pass
    raise RuntimeError("download_or_hash_failed:"+name)

def safe_path(path):
    if not re.fullmatch(r"/[A-Za-z0-9_./-]+",str(path)):
        raise RuntimeError("unexpected_path")
    return str(path)

def private_write(path,data,mode=0o600):
    fd,name=tempfile.mkstemp(prefix=".galaxy-v1-",dir=path.parent)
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

def drained(audit_path,since):
    for path in (audit_path,Path(str(audit_path)+".1")):
        if not path.is_file():
            continue
        with path.open("rb") as f:
            f.seek(max(0,path.stat().st_size-262144))
            for line in f:
                try:
                    row=json.loads(line)
                    if row.get("event")=="maintenance_drained" and row.get("time_ns",0)>=since:
                        return True
                except (ValueError,AttributeError,TypeError):
                    pass
    return False

def verify_live(key, marketpid):
    deadline=time.monotonic()+35
    while time.monotonic()<deadline:
        try:
            h=health(key)
            if h.get("mode")=="live" and h.get("protocol_version")==1 and h.get("maintenance") is False:
                assert request("health")[0]==403
                assert request("snapshot",key)[0]==401
                fields=dict(symbol="DCE.m2701",price_mode="opponent",limit_price="",quantity="1",holding_side="",change_basis="settlement")
                assert request("ticket",key,fields)[0]==401
                assert request("prepare",key,dict(fields,action="open_long",close_type=""))[0]==401
                assert request("confirm",key,{"confirmation_id":"invalid"})[0]==401
                assert request("order",key,{})[0]==404
                assert request("funding",key,{})[0]==404
                if pid(MARKET)!=marketpid or pid(READONLY)!=0:
                    raise RuntimeError("unrelated_service_changed")
                return h
        except (OSError,ValueError,RuntimeError):
            pass
        time.sleep(.5)
    raise RuntimeError("V1_health_not_verified")

def main():
    if os.geteuid()!=0:
        raise RuntimeError("root_required")
    lock=os.open("/run/lock/qihui-galaxy-v1.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    oldpid=pid(UNIT)
    if oldpid<=0:
        raise RuntimeError("existing_trade_service_not_running")
    key=get_key(oldpid)
    h=health(key)
    if "--status" in sys.argv:
        print(json.dumps(h,ensure_ascii=False),flush=True)
        return
    marketpid=pid(MARKET)
    if marketpid<=0 or pid(READONLY)!=0:
        raise RuntimeError("unexpected_market_or_readonly_service")
    if h.get("mode")=="live" and h.get("protocol_version")==1:
        print("ALREADY_DEPLOYED",json.dumps(verify_live(key,marketpid),ensure_ascii=False),flush=True)
        return
    if h.get("mode")!="simulation" or h.get("transport")!="fastapi-uvicorn" or h.get("maintenance") is not False:
        raise RuntimeError("unexpected_old_trade_service")
    if h.get("session_active") is not False or h.get("snapshot_ready") is not False:
        raise RuntimeError("old_simulation_session_not_idle")
    if prop(UNIT,"User") not in ("","root") or prop(UNIT,"DynamicUser")!="no":
        raise RuntimeError("unexpected_service_user")
    proc=Path("/proc",str(oldpid))
    args=proc.joinpath("cmdline").read_bytes().decode().rstrip("\0").split("\0")
    if "--app-dir" not in args or "--port" not in args or args[args.index("--port")+1]!="8766" or "server.rebuild.production_trade:app_factory" not in args:
        raise RuntimeError("unexpected_existing_runtime")
    oldroot=Path(args[args.index("--app-dir")+1]).resolve()
    releases=Path("/opt/qihui-rebuild/releases").resolve()
    if releases not in oldroot.parents:
        raise RuntimeError("unexpected_release_path")
    python=Path(args[0])
    if not python.is_absolute() or not python.is_file():
        raise RuntimeError("unexpected_python")
    state=proc.joinpath("cwd").resolve()
    if state!=Path("/var/lib/qihui-trade"):
        raise RuntimeError("unexpected_working_directory")
    env=environment(oldpid)
    oldledger=Path(env.get(b"QIHUI_TRADE_INTENT_DB",b"trade-intents.sqlite3").decode())
    if not oldledger.is_absolute():
        oldledger=state/oldledger
    if env.get(b"QIHUI_TRADE_AUTO_LOGIN",b"0")==b"1":
        raise RuntimeError("old_automatic_login_enabled")
    del env
    if not oldledger.is_file() or oldledger.is_symlink():
        raise RuntimeError("old_intent_ledger_missing")
    if DROP.exists() or (DROP.parent/"99-galaxy-live.conf").exists():
        raise RuntimeError("existing_live_override_review_required")
    ledger=state/"galaxy-live-intents.sqlite3"
    if ledger.is_symlink() or (ledger.exists() and not ledger.is_file()):
        raise RuntimeError("unsafe_live_intent_ledger")
    newroot=releases/("galaxy-v1-"+FILES["production_trade.py"][:12])
    for p in (python,newroot,state,ledger):
        safe_path(p)
    # Download and import all pinned bytes before stopping the existing gateway.
    stage=Path(tempfile.mkdtemp(prefix=".galaxy-v1-stage-",dir=releases))
    try:
        for name,expected in FILES.items():
            data=fetch(name,expected)
            compile(data,name,"exec")
            dst=stage/PACKAGE/name
            dst.parent.mkdir(parents=True,exist_ok=True)
            dst.write_bytes(data)
            print("VERIFIED",name,flush=True)
        subprocess.run([str(python),"-c",'''
from server.rebuild.live_cutover.production_trade import create_app
app=create_app("x"*48,"unused-test.sqlite3")
paths={r.path for r in app.routes}
assert all("/v1/trade/"+x in paths for x in ("login","snapshot","ticket","prepare","price_step","confirm","cancel","logout","health"))
assert "/v1/trade/order" not in paths and "/v1/trade/funding" not in paths
print("V1_IMPORT_OK",flush=True)
'''],cwd=stage,check=True,timeout=30)
        if newroot.exists():
            if newroot.is_symlink() or not newroot.is_dir():
                raise RuntimeError("unsafe_candidate_release")
            for name,expected in FILES.items():
                p=newroot/PACKAGE/name
                if p.is_symlink() or not p.is_file() or sha(p.read_bytes())!=expected:
                    raise RuntimeError("candidate_release_mismatch")
        else:
            os.replace(stage,newroot)
    finally:
        if stage.exists():
            shutil.rmtree(stage)
    backup=Path(tempfile.mkdtemp(prefix="qihui-galaxy-v1-",dir="/var/backups"))
    if DROP.parent.exists():
        shutil.copytree(DROP.parent,backup/"service.d")
    print("BACKUP",backup,flush=True)
    # Preserve an existing live ledger if retrying; never copy simulation intents.
    if not ledger.exists():
        fd=os.open(ledger,os.O_CREAT|os.O_EXCL|os.O_RDWR|os.O_NOFOLLOW,0o600)
        os.close(fd)
    os.chmod(ledger,0o600)
    if pid(UNIT)!=oldpid or pid(MARKET)!=marketpid or pid(READONLY)!=0:
        raise RuntimeError("service_changed_before_cutover")
    idle=health(key)
    if idle.get("mode")!="simulation" or idle.get("session_active") is not False or idle.get("snapshot_ready") is not False:
        raise RuntimeError("simulation_state_changed")
    since=time.time_ns()
    run("systemctl","stop",UNIT)
    if pid(UNIT)!=0 or prop(UNIT,"ActiveState")!="inactive" or not drained(oldledger.parent/"trade-audit.jsonl",since):
        raise RuntimeError("old_shutdown_not_verified_no_live_start")
    print("SIMULATION_STOPPED",flush=True)
    DROP.parent.mkdir(parents=True,exist_ok=True)
    config=(
        "[Service]\n"
        "ExecStart=\n"
        f"ExecStart={python} -m uvicorn server.rebuild.live_cutover.production_trade:app_factory --factory --app-dir {newroot} --host 127.0.0.1 --port 8766 --workers 1 --no-access-log\n"
        f"Environment=QIHUI_LIVE_INTENT_DB={ledger}\n"
        "Environment=QIHUI_TRADE_MODE=live\n"
        "UnsetEnvironment=QIHUI_TRADE_AUTO_LOGIN QIHUI_TQ_USERNAME QIHUI_TQ_PASSWORD QIHUI_LIVE_TQ_USERNAME QIHUI_LIVE_BROKER QIHUI_LIVE_ACCOUNT QIHUI_LIVE_PASSWORD\n"
        "TimeoutStopSec=120\n"
    )
    private_write(DROP,config.encode(),0o644)
    run("systemctl","daemon-reload")
    run("systemctl","start",UNIT)
    verified=verify_live(key,marketpid)
    print("HEALTH",json.dumps(verified,ensure_ascii=False),flush=True)
    print("GALAXY_V1_DEPLOY_OK",flush=True)
    print("No account credentials were requested or written. Use the installed App to connect.",flush=True)

if __name__=="__main__":
    try:
        main()
    except BaseException as exc:
        # Do not restart simulation or replay a live request on failure.
        print("DEPLOY_NOT_VERIFIED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        sys.exit(1)
