#!/usr/bin/env python3
"""Exact-baseline, market-only ranking/Greeks overlay. Default is read-only preflight."""
import argparse
import base64
import difflib
import fcntl
import hashlib
import json
import os
import shlex
import stat
import subprocess
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

REPO = "huangenxu-prog/Futures"
REF = "4015d04c358ded7b8827219ec365b8c7c246703b"
UNIT = "qihui-rebuild-market.service"
TRADE = "qihui-trade.service"
ROOT = Path("/opt/qihui-rebuild/releases/live-alignment-probe-be025a404482")
OLD = {
    "market.py": "1656746fc06bf7fab1ac57241edbd71209c65c4b",
    "options.py": "e21d49a4ad314f5d80b90101aa18deea31b4fcb3",
    "catalog.py": "27a743a4e60642d54ddf3eb1d44647661f673df2",
    "quotes.py": "dd2edd9bdb06a5aef2e0adc50b72e7a756abbbff",
    "serial_history.py": "736a092b7ba8c306d1af5a5ef58f6b2f084d0418",
}
NEW = {
    "market.py": ("0e9f810339179145cc9d6360e1e13c32fb1ce9ad", "docs/ops/analysis_market_overlay_20261208.py"),
    "ranking.py": ("38eaeec8b11b68c5fb987f0b2fc2155a1ecf9b22", "server/rebuild/ranking.py"),
    "option_greeks.py": ("dee6b63fddf4a30413febbc554901590683a960a", "server/rebuild/option_greeks.py"),
}

def require(ok, msg):
    if not ok:
        raise RuntimeError(msg)

def run(*args, timeout=60):
    return subprocess.check_output(args, stderr=subprocess.DEVNULL, text=True, timeout=timeout).strip()

def prop(unit, key):
    return run("systemctl", "show", unit, "-p", key, "--value")

def digest(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()

def runtime():
    pid = prop(UNIT, "MainPID")
    require(pid.isdecimal() and int(pid) > 0, "MARKET_NOT_RUNNING")
    args = Path(f"/proc/{pid}/cmdline").read_bytes().rstrip(b"\0").decode().split("\0")
    require("market:app_factory" in args and "--app-dir" in args and "--port" in args, "UNEXPECTED_RUNTIME")
    require(Path(args[args.index("--app-dir")+1]).resolve() == ROOT, "RELEASE_CHANGED")
    require(args[args.index("--port")+1] == "8765", "UNEXPECTED_PORT")
    return pid, args[0]

def verify_base():
    for name, sha in OLD.items():
        p = ROOT / name
        require(p.is_file() and not p.is_symlink() and digest(p.read_bytes()) == sha, "BASELINE_MISMATCH:"+name)
    for name in ("ranking.py", "option_greeks.py"):
        p = ROOT / name
        require(not p.exists() and not p.is_symlink(), "MODULE_ALREADY_EXISTS:"+name)

def key_for(pid):
    try:
        env = dict(x.split(b"=",1) for x in Path(f"/proc/{pid}/environ").read_bytes().split(b"\0") if b"=" in x)
        key = env.get(b"QIHUI_MARKET_ACCESS_KEY", b"").decode("ascii")
    except (PermissionError, OSError):
        # Read only the configured key assignment, never print credentials.
        key = ""
        p = Path("/etc/qihui-rebuild/market.env")
        for line in p.read_text().splitlines():
            if line.startswith("QIHUI_MARKET_ACCESS_KEY="):
                parts = shlex.split(line.split("=",1)[1], comments=False)
                require(len(parts) == 1, "INVALID_ACCESS_KEY_CONFIG")
                key = parts[0]
    require(len(key) >= 32 and key.isascii() and not any(c.isspace() for c in key), "MARKET_ACCESS_KEY_UNAVAILABLE")
    return key

def download(name):
    sha, path = NEW[name]
    refs = (REF, "rebuild/pinets-pilot") if name != "market.py" else ("rebuild/pinets-pilot",)
    urls = [f"https://api.github.com/repos/{REPO}/git/blobs/{sha}"]
    for ref in refs:
        urls += [f"https://raw.githubusercontent.com/{REPO}/{ref}/{path}",
                 f"https://fastly.jsdelivr.net/gh/{REPO}@{ref}/{path}"]
    for url in urls:
        try:
            req = urllib.request.Request(url, headers={"User-Agent":"Qihui-Analysis-Overlay"})
            with urllib.request.urlopen(req,timeout=20) as r:
                data = r.read()
            if "/git/blobs/" in url:
                data = base64.b64decode(json.loads(data)["content"])
            if digest(data) == sha:
                return data
        except (OSError, ValueError, KeyError):
            pass
    raise RuntimeError("PINNED_DOWNLOAD_FAILED:"+name)

def get(key, path, params=None, timeout=8, authorized=True):
    url = "http://127.0.0.1:8765"+path
    if params:
        url += "?"+urllib.parse.urlencode(params)
    headers = {"X-Qihui-Market-Access": key} if authorized else {}
    req = urllib.request.Request(url, headers=headers)
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open(req, timeout=timeout) as r:
            return r.status, json.load(r)
    except urllib.error.HTTPError as e:
        return e.code, None

def health(key):
    status, data = get(key, "/health")
    require(status == 200 and data.get("ok") is True, "MARKET_HEALTH_FAILED")
    return data

def atomic(path, data, mode, uid, gid):
    fd, tmp = tempfile.mkstemp(prefix=".qihui-analysis-", dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as f:
            os.fchmod(f.fileno(),mode)
            os.fchown(f.fileno(),uid,gid)
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp,path)
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)

def ready(key, baseline):
    end = time.monotonic()+180
    while time.monotonic() < end:
        try:
            h = health(key)
            c, before = h["kline_cache"], baseline["kline_cache"]
            for field in ("mode","max_live_series","warm_ceiling","warm_all_main","serial_history_enabled","startup_wait_seconds","live_depth"):
                require(c[field] == before[field], "MARKET_CONFIG_CHANGED:"+field)
            if c["ready"] > 0 and c["sdk_sessions"] > 0 and h["catalog"]["contracts"] > 0 and h["quote_feed"]["products"] > 0:
                return h
        except (OSError, ValueError, KeyError):
            pass
        time.sleep(2)
    raise RuntimeError("MARKET_READINESS_TIMEOUT")

def check_routes(key):
    tests = (
        ("/v1/ranking", {"symbol":"CZCE.MA701","kind":"INVALID"}),
        ("/v1/option-greeks", {"symbol":"CZCE.MA701","side":"INVALID"}),
    )
    for path, params in tests:
        require(get(key,path,params,authorized=False)[0] == 403, "AUTH_CHECK_FAILED:"+path)
        require(get(key,path,params)[0] == 400, "ROUTE_CHECK_FAILED:"+path)

def main(apply):
    require(os.geteuid() == 0,"ROOT_REQUIRED")
    lock = os.open("/run/lock/qihui-serial-history.lock", os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW, 0o600)
    fcntl.flock(lock, fcntl.LOCK_EX|fcntl.LOCK_NB)
    pid, python = runtime()
    trade = prop(TRADE,"MainPID")
    require(trade.isdecimal() and int(trade)>0,"TRADE_NOT_RUNNING")
    verify_base()
    key = key_for(pid)
    before = health(key)
    print("BASELINE_OK", ROOT, flush=True)
    files = {name:download(name) for name in NEW}
    original = (ROOT/"market.py").read_bytes()
    # Existing market statements must be byte-identical: additions only.
    diff = difflib.SequenceMatcher(None, original.splitlines(keepends=True), files["market.py"].splitlines(keepends=True), autojunk=False)
    require(all(tag in ("equal","insert") for tag,*_ in diff.get_opcodes()),"OVERLAY_NOT_ADDITIONS_ONLY")
    with tempfile.TemporaryDirectory(prefix="qihui-analysis-check-") as td:
        for name,data in files.items():
            compile(data,name,"exec")
            (Path(td)/name).write_bytes(data)
        env = os.environ.copy()
        env["PYTHONPATH"] = td+os.pathsep+str(ROOT)
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        code = "from pathlib import Path; from importlib.metadata import version; import market; from tqsdk import TqApi; assert callable(TqApi.query_symbol_ranking) and callable(TqApi.query_option_greeks); app=market.create_app(market.Config((('CZCE.MA701',900),),'x'*32,Path('noauth'),Path('noarchive')),start_feed=False); routes={r.path for r in app.routes}; assert {'/v1/ranking','/v1/option-greeks','/v1/klines','/v1/main-contracts','/health'}<=routes; print('SDK',version('tqsdk'))"
        subprocess.run([python,"-c",code],cwd=td,env=env,check=True,timeout=45)
    print("ANALYSIS_PREFLIGHT_OK", "apply="+str(apply),flush=True)
    if not apply:
        return
    require(runtime()[0]==pid and prop(TRADE,"MainPID")==trade,"RUNTIME_CHANGED")
    verify_base()
    st=(ROOT/"market.py").stat()
    mode=stat.S_IMODE(st.st_mode)
    backup=Path(tempfile.mkdtemp(prefix="qihui-analysis-",dir="/var/backups"))
    (backup/"market.py").write_bytes(original)
    print("BACKUP",backup,flush=True)
    run("systemctl","stop",UNIT)
    require(prop(UNIT,"MainPID")=="0","MARKET_STOP_NOT_VERIFIED")
    try:
        for name,data in files.items():
            atomic(ROOT/name,data,mode,st.st_uid,st.st_gid)
        run("systemctl","start",UNIT)
        after=ready(key,before)
        check_routes(key)
        require(prop(TRADE,"MainPID")==trade,"TRADE_PID_CHANGED")
    except BaseException:
        run("systemctl","stop",UNIT)
        require(prop(UNIT,"MainPID")=="0","ROLLBACK_STOP_NOT_VERIFIED")
        atomic(ROOT/"market.py",original,mode,st.st_uid,st.st_gid)
        for name in ("ranking.py","option_greeks.py"):
            (ROOT/name).unlink(missing_ok=True)
        run("systemctl","start",UNIT)
        ready(key,before)
        print("ORIGINAL_MARKET_RESTORED",flush=True)
        raise
    print("MARKET_READY",json.dumps({k:after["kline_cache"][k] for k in ("tracked","ready","sdk_sessions","errors")}),flush=True)
    print("TRADE_PID_UNCHANGED",trade,flush=True)
    print("ANALYSIS_DEPLOY_OK",flush=True)
    print("New routes and authorization verified; real exchange data still needs live acceptance.",flush=True)

if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply",action="store_true",help="Restart market only, during a maintenance window")
    try:
        main(parser.parse_args().apply)
    except Exception as exc:
        print("ANALYSIS_NOT_VERIFIED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        raise SystemExit(1)
