#!/usr/bin/env python3
"""Owner-invoked release update. No order requests, no config or database writes."""
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import urllib.request

REPO = "huangenxu-prog/Futures"
SOURCE = "fbe3abc5e3a8e053722fc318a3f2ff811c772295"
BRANCH = "rebuild/native-chart-dual"
GATES = (49320020190, 49320020035)
RELEASES = Path("/opt/qihui-rebuild/releases").resolve()
MARKET = {
    "market.py":"5790d98dbd0b2cc453d6f052dc0e5c39c864c284",
    "quotes.py":"6f0c68050486b933b282f998834d866480f62204",
    "catalog.py":"12618be2b962bfb5a81334f6e338efe802ac313c",
    "options.py":"ff1db27c912ef39e257cadb0a3003e89836d9fbb",
    "history.py":"f095d01727109f74a4e0ffafa3f5d22fc83bc118",
    "serial_history.py":"cb3b266f6205b4cd643e7a50f58f36e4c2f21226",
    "ranking.py":"be6ce4f153231d360157e9ba0feb97864c731175",
    "option_greeks.py":"9359136b357657a387885fd9b38aa9fe57b52011",
}
TRADE = {
    "server/rebuild/live_cutover/__init__.py":"e69de29bb2d1d6434b8b29ae775ad8c2e48c5391",
    "server/rebuild/live_cutover/client_v1.py":"2809c84e7265ceb42e8637a6125ad29436e5d40d",
    "server/rebuild/live_cutover/margin_preview.py":"8df365ef1bd19de18596dd9cb0d0babf756b1c0f",
    "server/rebuild/live_cutover/production_trade.py":"4ec71833b444180419dbbf015b009b681157ffd7",
    "server/rebuild/live_cutover/trade_gateway.py":"6eafe7e64dff1fecd28f7594a8a6a2306c6bea65",
}
def require(ok,message):
    if not ok: raise RuntimeError(message)
def run(*args,timeout=180):
    return subprocess.check_output(args,text=True,stderr=subprocess.STDOUT,timeout=timeout).strip()
def prop(unit,name):
    return run("systemctl","show",unit,"-p",name,"--value",timeout=10)
def pid(unit):
    return int(prop(unit,"MainPID") or 0)
def blob(data):
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
def fetch(url):
    req=urllib.request.Request(url,headers={"User-Agent":"Qihui-SDK-Direct-Release"})
    with urllib.request.urlopen(req,timeout=20) as r: return r.read()
def gate():
    for n in GATES:
        r=json.loads(fetch(f"https://api.github.com/repos/{REPO}/actions/runs/{n}"))
        require(r.get("head_sha")==SOURCE and r.get("head_branch")==BRANCH and r.get("conclusion")=="success",
                "CI_NOT_PASSED_NO_CHANGES:"+str(n))
        print("CI_OK",n,flush=True)
def get_file(path,expected):
    if expected==blob(b""): return b""
    for url in (f"https://raw.githubusercontent.com/{REPO}/{SOURCE}/{path}",
                f"https://api.github.com/repos/{REPO}/git/blobs/{expected}",
                f"https://cdn.jsdelivr.net/gh/{REPO}@{SOURCE}/{path}"):
        try:
            data=fetch(url)
            if "/git/blobs/" in url: data=base64.b64decode(json.loads(data)["content"])
            if blob(data)==expected: return data
        except (OSError,ValueError,KeyError): pass
    raise RuntimeError("PINNED_DOWNLOAD_FAILED:"+path)
def runtime(kind,unit):
    n=pid(unit);require(n>0,"SERVICE_NOT_RUNNING")
    proc=Path("/proc")/str(n)
    args=proc.joinpath("cmdline").read_bytes().rstrip(b"\0").decode().split("\0")
    port="8765" if kind=="market" else "8766"
    entry="market:app_factory" if kind=="market" else "server.rebuild.live_cutover.production_trade:app_factory"
    require(entry in args and "--app-dir" in args and "--port" in args and args[args.index("--port")+1]==port,
            "UNEXPECTED_ENTRYPOINT_NO_CHANGES")
    root=Path(args[args.index("--app-dir")+1]).resolve()
    require(root.is_relative_to(RELEASES),"UNEXPECTED_RELEASE_PATH_NO_CHANGES")
    py=Path(args[0]);require(py.is_absolute() and py.is_file(),"UNEXPECTED_PYTHON")
    env=dict(x.split(b"=",1) for x in proc.joinpath("environ").read_bytes().split(b"\0") if b"=" in x)
    key=env.get(b"QIHUI_MARKET_ACCESS_KEY" if kind=="market" else b"QIHUI_TRADE_ACCESS_KEY",b"")
    require(len(key)>=32,"EXISTING_KEY_NOT_FOUND")
    return n,root,py,key
def health(kind,key):
    port,path,header=(8765,"/health","X-Qihui-Market-Access") if kind=="market" else (8766,"/v1/trade/health","X-Qihui-Access")
    req=urllib.request.Request(f"http://127.0.0.1:{port}{path}",headers={header:key.decode("ascii")})
    with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(req,timeout=5) as r: return json.load(r)
def ready(kind,key):
    end=time.monotonic()+120
    while time.monotonic()<end:
        try:
            h=health(kind,key)
            if kind=="market":
                if h.get("ok") and h["kline_cache"]["ready"]>0 and h["catalog"]["contracts"]>0:
                    return {"tracked":h["kline_cache"]["tracked"],"ready":h["kline_cache"]["ready"],"errors":h["kline_cache"]["errors"]}
            elif h.get("mode")=="live" and h.get("protocol_version")==1 and h.get("maintenance") is False:
                return {"mode":"live","session_active":h.get("session_active")}
        except (OSError,ValueError,KeyError): pass
        time.sleep(2)
    raise RuntimeError("HEALTH_TIMEOUT")
def atomic(path,data,meta):
    fd,tmp=tempfile.mkstemp(prefix=".sdk-direct-",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as out:
            os.fchmod(out.fileno(),stat.S_IMODE(meta.st_mode));os.fchown(out.fileno(),meta.st_uid,meta.st_gid)
            out.write(data);out.flush();os.fsync(out.fileno())
        os.replace(tmp,path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)
def main():
    require(os.geteuid()==0,"ROOT_REQUIRED")
    require(len(sys.argv)==2 and sys.argv[1] in ("market","trade"),"usage: update-sdk-direct-20261214.py market|trade")
    kind=sys.argv[1]
    unit="qihui-rebuild-market.service" if kind=="market" else "qihui-trade.service"
    other="qihui-trade.service" if kind=="market" else "qihui-rebuild-market.service"
    files=MARKET if kind=="market" else TRADE
    gate()
    oldpid,root,py,key=runtime(kind,unit)
    otherpid=pid(other)
    require(otherpid>0,"OTHER_SERVICE_NOT_RUNNING")
    h=health(kind,key)
    if kind=="trade":
        require(h.get("mode")=="live" and h.get("maintenance") is False and h.get("session_active") is False,
                "LOG_OUT_TRADE_FIRST_NO_CHANGES")
    require(run(str(py),"-c","from importlib.metadata import version; print(version('tqsdk'))",timeout=30)=="3.10.6","SDK_VERSION_MISMATCH_NO_CHANGES")
    originals={}
    for name in files:
        path=root/name
        require(path.is_file() and not path.is_symlink() and path.resolve().is_relative_to(root),
                "RUNTIME_FILE_NOT_VERIFIED_NO_CHANGES:"+name)
        originals[name]=(path.read_bytes(),path.stat())
    payloads={}
    for name,expected in files.items():
        src="server/rebuild/"+name if kind=="market" else name
        data=get_file(src,expected)
        compile(data,str(root/name),"exec")
        payloads[name]=data
        print("VERIFIED",name,expected,flush=True)
    if all(blob(originals[name][0])==sha for name,sha in files.items()):
        print("SOURCE_ALREADY_MATCHES",SOURCE,flush=True)
        return
    backup=Path(tempfile.mkdtemp(prefix="qihui-sdk-direct-"+kind+"-",dir="/var/backups"))
    os.chmod(backup,0o700)
    for name,(data,meta) in originals.items():
        dst=backup/name;dst.parent.mkdir(parents=True,exist_ok=True)
        dst.write_bytes(data)
        os.chmod(dst,stat.S_IMODE(meta.st_mode))
        os.chown(dst,meta.st_uid,meta.st_gid)
    (backup/"source.txt").write_text(str(root)+"\n"+SOURCE+"\n")
    print("BACKUP",backup,flush=True)
    require(pid(unit)==oldpid and pid(other)==otherpid,"RUNTIME_CHANGED_NO_CHANGES")
    require(all((root/name).read_bytes()==data for name,(data,_) in originals.items()),"FILES_CHANGED_NO_CHANGES")
    if kind=="trade": require(health(kind,key).get("session_active") is False,"LOG_OUT_TRADE_FIRST_NO_CHANGES")
    run("systemctl","stop",unit)
    require(pid(unit)==0,"STOP_NOT_VERIFIED_NO_FILES_CHANGED")
    try:
        for name,data in payloads.items(): atomic(root/name,data,originals[name][1])
        run("systemctl","start",unit)
        result=ready(kind,key)
        require(pid(other)==otherpid,"OTHER_SERVICE_PID_CHANGED")
        require(all(blob((root/name).read_bytes())==sha for name,sha in files.items()),"DEPLOY_HASH_MISMATCH")
    except Exception:
        run("systemctl","stop",unit)
        require(pid(unit)==0,"ROLLBACK_STOP_NOT_VERIFIED")
        for name,(data,meta) in originals.items(): atomic(root/name,data,meta)
        run("systemctl","start",unit)
        ready(kind,key)
        print("ORIGINAL_SOURCE_RESTORED",backup,flush=True)
        raise
    print("HEALTH",json.dumps(result,ensure_ascii=False),flush=True)
    print("SDK_DIRECT_DEPLOY_OK",kind,SOURCE,flush=True)
if __name__=="__main__":
    try:
        main()
    except Exception as exc:
        print("DEPLOY_NOT_VERIFIED",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        sys.exit(1)
