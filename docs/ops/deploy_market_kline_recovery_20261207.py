#!/usr/bin/env python3
"""Pinned market-only recovery and five-period all-main warm rollout."""
import base64, fcntl, hashlib, json, os, stat, subprocess, tempfile, time
from pathlib import Path
import urllib.request, urllib.parse

REPO="huangenxu-prog/Futures"
COMMIT="cb7a57afd3bfd6f8f9540e80ed58f744d55cbc35"
CI=47766399261
SOURCE="docs/ops/market_kline_recovery_candidate.py"
OLD="24917548783b5b145a8f2ab67e3939241d25bc76"
NEW="d79c647e0c926384042980787f9cc6bbe0a7dd91"
UNIT="qihui-rebuild-market.service"
TRADE="qihui-trade.service"
DROP=Path("/etc/systemd/system/qihui-rebuild-market.service.d/99-all-main-warm.conf")
CONFIG=b"[Service]\nEnvironment=QIHUI_MARKET_WARM_ALL_MAIN=1\n"
PERIODS=(1800,300,3600,900,86400)

def require(ok,msg):
    if not ok: raise RuntimeError(msg)
def run(*args,timeout=120):
    try: return subprocess.check_output(args,stderr=subprocess.PIPE,text=True,timeout=timeout).strip()
    except subprocess.CalledProcessError as exc: raise RuntimeError("COMMAND_FAILED:"+args[0]+":"+str(exc.returncode)) from None
def prop(unit,key):
    return run("systemctl","show",unit,"-p",key,"--value")
def runtime():
    pid=prop(UNIT,"MainPID")
    require(pid.isdecimal() and int(pid)>0,"MARKET_NOT_RUNNING")
    proc=Path("/proc")/pid
    args=proc.joinpath("cmdline").read_bytes().rstrip(b"\0").decode().split("\0")
    require("market:app_factory" in args and "--app-dir" in args and "--port" in args and args[args.index("--port")+1]=="8765","UNEXPECTED_RUNTIME")
    root=Path(args[args.index("--app-dir")+1]).resolve()
    require(root.is_relative_to(Path("/opt/qihui-rebuild/releases")),"UNEXPECTED_RELEASE")
    env=dict(x.split(b"=",1) for x in proc.joinpath("environ").read_bytes().split(b"\0") if b"=" in x)
    require(env.get(b"QIHUI_REBUILD_SERIAL_HISTORY")==b"1","SERIAL_HISTORY_NOT_ENABLED")
    return pid,root,args[0],env[b"QIHUI_MARKET_ACCESS_KEY"].decode()
def digest(data):
    return hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest()
def fetch(url):
    req=urllib.request.Request(url,headers={"User-Agent":"Qihui-Market-Recovery"})
    with urllib.request.urlopen(req,timeout=20) as r: return r.read()
def download():
    for url in (f"https://api.github.com/repos/{REPO}/git/blobs/{NEW}",f"https://raw.githubusercontent.com/{REPO}/{COMMIT}/{SOURCE}",f"https://fastly.jsdelivr.net/gh/{REPO}@{COMMIT}/{SOURCE}",f"https://cdn.jsdelivr.net/gh/{REPO}@{COMMIT}/{SOURCE}"):
        try:
            data=fetch(url)
            if "/git/blobs/" in url: data=base64.b64decode(json.loads(data)["content"])
            if digest(data)==NEW:return data
        except (OSError,ValueError,KeyError):pass
    raise RuntimeError("DOWNLOAD_FAILED")
def health(key,path="/health",params=None,timeout=5):
    url="http://127.0.0.1:8765"+path
    if params:url+="?"+urllib.parse.urlencode(params)
    req=urllib.request.Request(url,headers={"X-Qihui-Market-Access":key})
    with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(req,timeout=timeout) as r:return json.load(r)
def atomic(path,data,mode,uid,gid):
    fd,tmp=tempfile.mkstemp(prefix=".qihui-market-",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as f:
            os.fchmod(f.fileno(),mode);os.fchown(f.fileno(),uid,gid);f.write(data);f.flush();os.fsync(f.fileno())
        os.replace(tmp,path)
    finally:
        if os.path.exists(tmp):os.unlink(tmp)
def readiness(key,warm):
    end=time.monotonic()+120
    while time.monotonic()<end:
        try:
            h=health(key)
            c=h["kline_cache"]
            if c["ready"]>0 and h["catalog"]["contracts"]>0 and c["serial_history_enabled"] and c["warm_all_main"]==warm:
                if not warm or (c["startup_wait_seconds"]==18 and c["max_live_series"] is None and c["warm_ceiling"] is None):
                    return h
        except (OSError,ValueError,KeyError):pass
        time.sleep(2)
    raise RuntimeError("MARKET_READINESS_TIMEOUT")
def main():
    require(os.geteuid()==0,"ROOT_REQUIRED")
    fd=os.open("/run/lock/qihui-serial-history.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(fd,fcntl.LOCK_EX|fcntl.LOCK_NB)
    ci=json.loads(fetch(f"https://api.github.com/repos/{REPO}/actions/runs/{CI}"))
    require(ci.get("head_sha")==COMMIT and ci.get("conclusion")=="success","CI_NOT_PASSED_NO_CHANGES")
    print("CI_OK",CI,flush=True)
    pid,root,python,key=runtime()
    p=root/"market.py"
    require(p.is_file() and not p.is_symlink(),"UNSAFE_SOURCE")
    old=p.read_bytes()
    require(digest(old)==OLD,"BASELINE_MISMATCH_NO_CHANGES")
    require(not DROP.exists() and not DROP.is_symlink(),"EXISTING_OVERRIDE_NO_CHANGES")
    h=health(key)
    require(h["kline_cache"]["warm_all_main"] is False,"UNEXPECTED_WARM_MODE")
    tradepid=prop(TRADE,"MainPID")
    require(tradepid.isdecimal() and int(tradepid)>0,"TRADE_SERVICE_NOT_RUNNING")
    data=download()
    compile(data,str(p),"exec")
    print("VERIFIED market.py",flush=True)
    st=p.stat()
    mode=stat.S_IMODE(st.st_mode)
    with tempfile.TemporaryDirectory(prefix="qihui-market-check-") as td:
        stage=Path(td)/"market.py";stage.write_bytes(data)
        e=os.environ.copy();e["PYTHONPATH"]=td+os.pathsep+str(root);e["PYTHONDONTWRITEBYTECODE"]="1"
        subprocess.run([python,"-c","import market; assert market.MAIN_WARM_PERIODS==(1800,300,3600,900,86400); assert market.LIVE_STARTUP_WAIT==18"],cwd=td,env=e,check=True,timeout=30)
    backup=Path(tempfile.mkdtemp(prefix="qihui-market-recovery-",dir="/var/backups"))
    (backup/"market.py").write_bytes(old)
    print("BACKUP",backup,flush=True)
    require(runtime()[0]==pid and digest(p.read_bytes())==OLD and prop(TRADE,"MainPID")==tradepid,"RUNTIME_CHANGED_NO_CHANGES")
    run("systemctl","stop",UNIT)
    require(prop(UNIT,"MainPID")=="0","MARKET_STOP_NOT_VERIFIED")
    try:
        atomic(p,data,mode,st.st_uid,st.st_gid)
        DROP.parent.mkdir(parents=True,exist_ok=True)
        atomic(DROP,CONFIG,0o644,0,0)
        run("systemctl","daemon-reload")
        run("systemctl","start",UNIT)
        h=readiness(key,True)
    except Exception:
        run("systemctl","stop",UNIT)
        require(prop(UNIT,"MainPID")=="0","ROLLBACK_STOP_NOT_VERIFIED")
        atomic(p,old,mode,st.st_uid,st.st_gid)
        if DROP.is_file() and DROP.read_bytes()==CONFIG:DROP.unlink()
        run("systemctl","daemon-reload");run("systemctl","start",UNIT)
        readiness(key,False)
        print("ORIGINAL_MARKET_RESTORED",flush=True)
        raise
    require(prop(TRADE,"MainPID")==tradepid,"TRADE_PID_CHANGED")
    print("HEALTH",json.dumps(h,ensure_ascii=False),flush=True)
    print("MARKET_RECOVERY_WARM_DEPLOY_OK",flush=True)
    print("WARM_TARGET_PERIODS",list(PERIODS),flush=True)
    print("Full warm-up continues through normal live subscriptions; check /health for ready counts.",flush=True)
if __name__=="__main__":
    try: main()
    except Exception as exc:
        print("DEPLOY_NOT_VERIFIED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        raise SystemExit(1)
