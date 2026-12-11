#!/usr/bin/env python3
"""Incremental profit calendar installation. Existing trade code preserved.

Run only when the live trade session is logged out and no orders remain.
Download pinned blobs; patch exact lifecycle/route anchors, or stop.
No credentials are printed or persisted. No change to market or nginx.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import urllib.request
import urllib.error
import fcntl

UNIT = "qihui-trade.service"
REPO = "huangenxu-prog/Futures"
SOURCE = "fa29ed0eb31e991b2964da5d2b63d581edcdd171"
FILES = {
    "server/profit/daily_profit.py": "836278216eeb3d490a13c1734f01eb2d92900e34",
    "server/profit/import_settlement.py": "328ec5d52af493d76d450c4ce5313ce57f495966",
    "server/profit/snapshot_capture.py": "570470a67c628844ebec4d4664a9495ce0bec717",
    "server/profit/test_daily_profit.py": "4ca59ee3e62326f16da10fed2fa126bee86cbc73",
    "server/profit/test_snapshot_capture.py": "21547d08e6eac2e06efd836adbe3275d33d844ee"
}
PATCHES = [
    [
        "def create_app(access, ledger_path, *, audit_path=None):",
        "def create_app(access, ledger_path, *, audit_path=None, profit_capture=False):"
    ],
    [
        "    @asynccontextmanager\n    async def lifespan(app):",
        "    def read_profit_snapshot():\n        with sdk.LOCK:\n            s = sdk.SESSION\n            if s is None or s.closing or s.stop.is_set() or sdk.MAINTENANCE.is_set():\n                return None\n            scope = s.ledger_namespace()\n        data = s.read()\n        with sdk.LOCK:\n            if s is not sdk.SESSION or s.closing or s.stop.is_set():\n                return None\n        return scope, data\n\n    @asynccontextmanager\n    async def lifespan(app):"
    ],
    [
        "        try:\n            yield\n        finally:\n            sdk.MAINTENANCE.set()",
        "        capture_stop = threading.Event()\n        capture_thread = None\n        if profit_capture:\n            from server.profit.snapshot_capture import run_capture\n            profit_path = Path(ledger_path).resolve().parent / \"daily-profit.sqlite3\"\n            capture_thread = threading.Thread(target=run_capture,\n                args=(capture_stop,profit_path,read_profit_snapshot),\n                name=\"qihui-profit-capture\",daemon=True)\n            capture_thread.start()\n        try:\n            yield\n        finally:\n            capture_stop.set()\n            sdk.MAINTENANCE.set()\n            if capture_thread is not None:\n                await asyncio.to_thread(capture_thread.join, 5)"
    ],
    [
        "    @app.get(\"/v1/trade/snapshot\")",
        "    @app.get(\"/v1/trade/profit-calendar\")\n    def profit_calendar(year: int, authorization: str = Header(default=\"\")):\n        from server.profit.daily_profit import BASIS, Ledger\n        from datetime import datetime\n        with sdk.LOCK:\n            session = authenticated(authorization)\n            scope = session.ledger_namespace()\n        current_year = datetime.now(client_v1.TZ).year\n        if not current_year - 30 <= year <= current_year:\n            raise HTTPException(400)\n        # Never hold the SDK admission lock across database IO. Do not open\n        # another brokerage session or change the authenticated trade state.\n        try:\n            profit_path = Path(ledger_path).resolve().parent / \"daily-profit.sqlite3\"\n            records = Ledger(profit_path).read(scope, f\"{year:04d}-01-01\", f\"{year:04d}-12-31\")\n        except Exception:\n            raise HTTPException(503, \"profit_calendar_unavailable\")\n        with sdk.LOCK:\n            if authenticated(authorization) is not session:\n                raise HTTPException(401)\n        return {\"year\": year, \"basis\": BASIS, \"records\": records}\n\n    @app.get(\"/v1/trade/snapshot\")"
    ],
    [
        "audit_path=path.parent/\"live-trade-audit.jsonl\")",
        "audit_path=path.parent/\"live-trade-audit.jsonl\", profit_capture=True)"
    ]
]

def run(*args, timeout=45):
    return subprocess.run(args,check=True,capture_output=True,text=True,timeout=timeout).stdout.strip()

def prop(key):
    return run("systemctl","show",UNIT,"-p",key,"--value")

def process():
    pid=int(prop("MainPID"))
    if pid<=0: raise RuntimeError("TRADE_NOT_ACTIVE")
    root=Path("/proc")/str(pid)
    args=root.joinpath("cmdline").read_bytes().decode().rstrip("\0").split("\0")
    env=dict(v.split(b"=",1) for v in root.joinpath("environ").read_bytes().split(b"\0") if b"=" in v)
    if "--app-dir" not in args or "server.rebuild.live_cutover.production_trade:app_factory" not in args:
        raise RuntimeError("UNEXPECTED_TRADE_RUNTIME")
    release=Path(args[args.index("--app-dir")+1]).resolve()
    if Path("/opt/qihui-rebuild/releases") not in release.parents:
        raise RuntimeError("UNEXPECTED_RELEASE_DIRECTORY")
    key=env[b"QIHUI_TRADE_ACCESS_KEY"].decode("ascii")
    return release,args[0],key

def query(key, route):
    req=urllib.request.Request("http://127.0.0.1:8766/v1/trade/"+route,headers={"X-Qihui-Access":key})
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(req,timeout=4) as response:
            return response.status,json.load(response)
    except urllib.error.HTTPError as exc:
        return exc.code,None

def idle(key):
    code,h=query(key,"health")
    if code!=200 or h.get("mode")!="live" or h.get("session_active") is not False or h.get("maintenance") is not False:
        raise RuntimeError("LOG_OUT_TRADE_ACCOUNT_BEFORE_DEPLOY")

def download(path, expected):
    for base in (
        f"https://fastly.jsdelivr.net/gh/{REPO}@{SOURCE}/",
        f"https://cdn.jsdelivr.net/gh/{REPO}@{SOURCE}/",
        f"https://raw.githubusercontent.com/{REPO}/{SOURCE}/"):
        r=subprocess.run(["curl","-fsSL","--connect-timeout","5","--max-time","15",base+path],capture_output=True)
        raw=r.stdout
        if r.returncode==0 and hashlib.sha1(f"blob {len(raw)}\0".encode()+raw).hexdigest()==expected:
            print("VERIFIED",path,flush=True)
            return raw
    raise RuntimeError("DOWNLOAD_FAILED "+path)

def replace_file(dest,raw,old=None):
    dest.parent.mkdir(parents=True,exist_ok=True)
    fd,name=tempfile.mkstemp(dir=dest.parent,prefix=".profit-")
    try:
        with os.fdopen(fd,"wb") as stream:
            stream.write(raw)
            os.fchmod(stream.fileno(),0o644 if old is None else old.st_mode & 0o777)
            if old is not None: os.fchown(stream.fileno(),old.st_uid,old.st_gid)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(name,dest)
    finally:
        if os.path.exists(name): os.unlink(name)

def main():
    if os.geteuid()!=0: raise RuntimeError("ROOT_REQUIRED")
    lock=open("/run/lock/qihui-profit-deploy.lock","w")
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    release,python,key=process()
    idle(key)
    main_path=release/"server/rebuild/live_cutover/production_trade.py"
    old=main_path.read_bytes()
    source=old.decode()
    if "/v1/trade/profit-calendar" not in source:
        for before,after in PATCHES:
            if source.count(before)!=1: raise RuntimeError("PATCH_ANCHOR_MISMATCH")
            source=source.replace(before,after,1)
    else:
        if not all(after in source for _,after in PATCHES): raise RuntimeError("EXISTING_PROFIT_PATCH_DIFFERS")
    compile(source,str(main_path),"exec")
    files={release/path:download(path,sha) for path,sha in FILES.items()}
    with tempfile.TemporaryDirectory(prefix="qihui-profit-test-") as td:
        stage=Path(td)
        for path,raw in files.items():
            f=stage/path.relative_to(release);f.parent.mkdir(parents=True,exist_ok=True);f.write_bytes(raw)
        subprocess.run([python,"-m","unittest","discover","-s","server/profit","-p","test_*.py","-v"],cwd=stage,check=True,timeout=30)
    idle(key)
    backup=Path(tempfile.mkdtemp(prefix="qihui-profit-",dir="/var/backups"))
    print("BACKUP",backup,flush=True)
    targets={main_path:source.encode(),**files}
    for path in targets:
        if path.exists():
            b=backup/path.relative_to(release);b.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(path,b)
    # Require an idle authenticated gateway immediately before restart.
    idle(key)
    stopped=False
    try:
        run("systemctl","stop",UNIT,timeout=60);stopped=True
        for path,raw in targets.items():
            replace_file(path,raw,path.stat() if path.exists() else None)
        run("systemctl","start",UNIT,timeout=60)
        for attempt in range(15):
            try:
                idle(key)
                code,_=query(key,"profit-calendar?year="+str(__import__("datetime").datetime.now(__import__("zoneinfo").ZoneInfo("Asia/Shanghai")).year))
                if code==401:
                    print("PROFIT_DEPLOY_OK",flush=True)
                    print("PROFIT_ROUTE_AUTH_OK",flush=True)
                    print("Provisional capture only; official settlement query not enabled.",flush=True)
                    return
            except (OSError,RuntimeError):
                pass
            time.sleep(1)
        raise RuntimeError("POST_DEPLOY_HEALTH_FAILED")
    except Exception:
        if stopped:
            subprocess.run(["systemctl","stop",UNIT],timeout=60)
            for path in targets:
                b=backup/path.relative_to(release)
                if b.exists(): shutil.copy2(b,path)
                elif path.exists(): path.unlink()
            run("systemctl","start",UNIT,timeout=60)
            print("PROFIT_ROLLBACK",flush=True)
        raise

if __name__=="__main__":
    try: main()
    except Exception as exc:
        print("PROFIT_DEPLOY_FAILED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        raise SystemExit(1)
