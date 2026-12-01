#!/usr/bin/env python3
"""Deploy only the CI-tested simulation funding adapter; never login or order."""
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
import time
import urllib.error
import urllib.request

UNIT="qihui-trade.service"
MARKET="qihui-rebuild-market.service"
LIVE="qihui-live-readonly.service"
BASE="http://127.0.0.1:8766/v1/trade/"
FILES={
    "server/trade_gateway.py":("4d945b604bdaa946f76167fa4595552943cdb1f8","71828ee3ab673bf55c00dbf35eab978dc2b1de74"),
    "server/rebuild/production_trade.py":("a6b097298c3b153b3936ce8c22a784263a80f522","a6b097298c3b153b3936ce8c22a784263a80f522"),
}
def run(*args, timeout=120):
    return subprocess.run(args,check=True,capture_output=True,text=True,timeout=timeout).stdout.strip()
def prop(unit,key):
    return run("systemctl","show",unit,"-p",key,"--value",timeout=10)
def pid(unit):
    return int(prop(unit,"MainPID") or 0)
def sha(data):
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
def fetch(blob):
    req=urllib.request.Request("https://api.github.com/repos/huangenxu-prog/Futures/git/blobs/"+blob,headers={"User-Agent":"qihui-funding-deploy"})
    with urllib.request.urlopen(req,timeout=30) as response:
        data=base64.b64decode(json.load(response)["content"])
    if sha(data)!=blob:
        raise RuntimeError("download_hash_mismatch")
    return data
def atomic(path,data,info):
    fd,name=tempfile.mkstemp(prefix=".funding-",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as f:
            os.fchown(f.fileno(),info.st_uid,info.st_gid)
            os.fchmod(f.fileno(),stat.S_IMODE(info.st_mode))
            f.write(data);f.flush();os.fsync(f.fileno())
        os.replace(name,path)
    finally:
        if os.path.exists(name): os.unlink(name)
def request(action,key=None,body=None):
    headers={} if key is None else {"X-Qihui-Access":key}
    data=None if body is None else json.dumps(body).encode()
    if data is not None: headers["Content-Type"]="application/json"
    try:
        with urllib.request.urlopen(urllib.request.Request(BASE+action,headers=headers,data=data),timeout=3) as r:
            return r.status,json.load(r)
    except urllib.error.HTTPError as exc:
        return exc.code,None
def health(key):
    code,h=request("health",key)
    if code!=200 or not isinstance(h,dict) or h.get("mode")!="simulation" or h.get("transport")!="fastapi-uvicorn" or h.get("maintenance") is not False:
        raise RuntimeError("simulation_health_unverified")
    return h
def idle(key):
    h=health(key)
    if h.get("session_active") is not False or h.get("snapshot_ready") is not False:
        raise RuntimeError("LOGOUT_SIMULATION_AND_CLOSE_APP_FIRST")
    return h
def stopped_successfully():
    if pid(UNIT)!=0 or prop(UNIT,"ActiveState")!="inactive" or prop(UNIT,"Result")!="success":
        return False
    # Uvicorn may re-raise SIGTERM after completing lifespan shutdown.
    # CLD_EXITED=1/status=0 or CLD_KILLED=2/status=SIGTERM(15).
    return (prop(UNIT,"ExecMainCode"),prop(UNIT,"ExecMainStatus")) in {("1","0"),("2","15")}
def stop(audit_path):
    since=time.time_ns()
    run("systemctl","stop",UNIT)
    if not stopped_successfully():
        raise RuntimeError("uncertain_shutdown_no_file_changes")
    # A successful SIGTERM alone does not prove SDK shutdown completed.
    # Require the production lifespan's own fresh drain marker.
    drained=False
    for path in (audit_path,Path(str(audit_path)+".1")):
        if not path.is_file(): continue
        with path.open("rb") as f:
            f.seek(max(0,path.stat().st_size-262144))
            for line in f:
                try:
                    row=json.loads(line)
                    if row.get("event")=="maintenance_drained" and row.get("time_ns",0)>=since:
                        drained=True
                except (ValueError,TypeError,AttributeError): pass
    if not drained:
        raise RuntimeError("maintenance_drain_marker_missing")
    print("SHUTDOWN_DRAIN_CONFIRMED",flush=True)
def ready(key,new):
    until=time.monotonic()+30
    while time.monotonic()<until:
        try:
            h=health(key)
            if pid(UNIT)>0 and prop(UNIT,"ActiveState")=="active":
                if request("health")[0]!=403 or request("snapshot",key)[0]!=401:
                    raise RuntimeError("auth_check_failed")
                if new and request("funding",key,{"symbol":"CZCE.MA701"})[0]!=401:
                    raise RuntimeError("funding_auth_check_failed")
                return h
        except (OSError,ValueError):
            pass
        except RuntimeError as exc:
            if str(exc)!="simulation_health_unverified": raise
        time.sleep(.5)
    raise RuntimeError("health_timeout")
def main():
    if os.geteuid()!=0:
        raise RuntimeError("root_required")
    lock=os.open("/run/lock/qihui-trade-funding.lock",os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
    fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
    oldpid=pid(UNIT);marketpid=pid(MARKET);livepid=pid(LIVE)
    if oldpid<=0 or marketpid<=0 or prop(UNIT,"ActiveState")!="active" or prop(MARKET,"ActiveState")!="active":
        raise RuntimeError("unexpected_service_state")
    proc=Path("/proc",str(oldpid))
    args=proc.joinpath("cmdline").read_bytes().decode().rstrip("\0").split("\0")
    if "--app-dir" not in args or "--port" not in args or args[args.index("--port")+1]!="8766" or "server.rebuild.production_trade:app_factory" not in args or "uvicorn" not in args:
        raise RuntimeError("unexpected_runtime")
    root=Path(args[args.index("--app-dir")+1]).resolve()
    releases=Path("/opt/qihui-rebuild/releases").resolve()
    if releases not in root.parents:
        raise RuntimeError("unexpected_release_path")
    python=Path(args[0])
    if not python.is_absolute() or not python.is_file():
        raise RuntimeError("unexpected_python")
    env=dict(x.split(b"=",1) for x in proc.joinpath("environ").read_bytes().split(b"\0") if b"=" in x)
    if env.get(b"QIHUI_TRADE_MODE",b"simulation")!=b"simulation":
        raise RuntimeError("not_simulation")
    key=env.get(b"QIHUI_TRADE_ACCESS_KEY",b"").decode("ascii")
    auto=env.get(b"QIHUI_TRADE_AUTO_LOGIN",b"0")==b"1"
    ledger_raw=env.get(b"QIHUI_TRADE_INTENT_DB",b"trade-intents.sqlite3").decode()
    ledger=Path(ledger_raw)
    if not ledger.is_absolute(): ledger=proc.joinpath("cwd").resolve()/ledger
    if not ledger.is_file() or ledger.is_symlink(): raise RuntimeError("ledger_missing")
    ledger_identity=(ledger.stat().st_dev,ledger.stat().st_ino)
    del env
    if auto: raise RuntimeError("AUTO_LOGIN_ENABLED_NO_SAFE_IDLE_DEPLOY")
    if len(key)<32: raise RuntimeError("missing_access")
    sdk=run(str(python),"-c","from importlib.metadata import version; print(version('tqsdk'))",timeout=20)
    if sdk!="3.10.6": raise RuntimeError("unexpected_sdk_version:"+sdk)
    old={};new={};infos={};states=[]
    for rel,(before,after) in FILES.items():
        p=root/rel
        if not p.is_file() or p.is_symlink() or p.resolve()!=p:
            raise RuntimeError("invalid_source_path:"+rel)
        old[rel]=p.read_bytes();infos[rel]=p.stat()
        current=sha(old[rel])
        if current not in (before,after):
            raise RuntimeError("BASELINE_MISMATCH:"+rel+":"+current)
        if before!=after: states.append(current==after)
    if all(states):
        if request("funding",key,{"symbol":"CZCE.MA701"})[0]!=401:
            raise RuntimeError("new_files_present_but_endpoint_not_verified")
        print("ALREADY_DEPLOYED",flush=True);return
    if any(states): raise RuntimeError("mixed_baseline_no_changes")
    idle(key)
    for rel,(_,after) in FILES.items():
        new[rel]=old[rel] if FILES[rel][0]==after else fetch(after)
        compile(new[rel],rel,"exec")
    # Verify candidate in an isolated import tree and simulate a reply.
    # No SDK session, no real orders and no production ledger write.
    with tempfile.TemporaryDirectory(prefix="qihui-funding-stage-") as td:
        stage=Path(td)
        for rel,data in new.items():
            dst=stage/rel;dst.parent.mkdir(parents=True,exist_ok=True);dst.write_bytes(data)
        subprocess.run([str(python),"-c",'''
from types import SimpleNamespace as NS
from server import trade_gateway as sdk
from server.rebuild.production_trade import create_app
assert sdk.OrderIntentLedger and sdk.ClosedProfitTracker and sdk.RecoverySupervisor
api=NS(_account=NS(_get_account_key=lambda a:"key",_get_account_id=lambda a:"user"),
       _data={"trade":{"key":{"pre_insert_orders":{}}}})
sent=[]
api._send_pack=lambda pack:sent.append(pack)
p=sdk.FundingPreview()
p.enabled=True
symbol="DCE.y2701-C-8700"
p.quotes[symbol]=NS(instrument_id=symbol,underlying_symbol="DCE.y2701",option_class="CALL",strike_price=8700.,pre_settlement=50.,volume_multiple=10,expired=False)
p.quotes["DCE.y2701"]=NS(instrument_id="DCE.y2701",ins_class="FUTURE",pre_settlement=8600.,volume_multiple=10,expired=False)
assert p.request(symbol)["sell_per_lot"] is None
p.step(api,None)
pack=sent[-1]
assert pack["aid"]=="pre_insert_order" and pack["instrument_id"]=="y2701" and pack["direction"]=="SELL"
api._data["trade"]["key"]["pre_insert_orders"][pack["order_id"]]=dict(exchange_id=pack["exchange_id"],instrument_id=pack["instrument_id"],direction=pack["direction"],pre_margin=8000.)
p.step(api,None)
assert p.request(symbol)["sell_per_lot"]==8000.
assert p.request(symbol)["source"]=="commodity_margin_estimate"
assert sent[-1]["instrument_id"]==""
other="DCE.y2701-C-8800"
p.quotes[other]=NS(instrument_id=other,underlying_symbol="DCE.y2701",option_class="CALL",strike_price=8800.,pre_settlement=50.,volume_multiple=10,expired=False)
p.request(other)
count=len(sent)
p.step(api,None)
assert len(sent)==count and p.request(other)["sell_per_lot"]==7500.
assert sdk.FundingPreview.option_margin(50,8600,8500,10,8000,"P")==8000.
assert sdk.FundingPreview.option_margin(50,8600,10000,10,8000,"C")==4500.
print("COMMODITY_MARGIN_SMOKE_OK",flush=True)
app=create_app("a"*32,"unused-test-ledger")
assert any(r.path=="/v1/trade/funding" for r in app.routes)
from datetime import datetime, timezone, timedelta
symbol="DCE.y2701-P-8500"
stamp=datetime.fromtimestamp(sdk.time.time(),timezone(timedelta(hours=8))).strftime("%Y-%m-%d %H:%M:%S")
p.option_quotes[symbol]=NS(datetime=stamp,bid_price1=49.5)
p.request(symbol)
p.step(api,None)
priced=sent[-1]
assert priced["limit_price"]==49.5 and priced["aid"]=="pre_insert_order"
api._data["trade"]["key"]["pre_insert_orders"][priced["order_id"]]=dict(exchange_id=priced["exchange_id"],instrument_id=priced["instrument_id"],direction=priced["direction"],pre_margin=9888.)
p.step(api,None)
assert p.request(symbol)["sell_per_lot"]==9888.
print("OPTION_PREVIEW_SMOKE_OK",flush=True)
print("BACKPORT_SMOKE_OK",flush=True)
'''],cwd=stage,check=True,timeout=30)
    backup=Path(tempfile.mkdtemp(prefix="qihui-funding-backup-",dir="/root"))
    for rel,data in old.items():
        dst=backup/rel;dst.parent.mkdir(parents=True,exist_ok=True);dst.write_bytes(data);dst.chmod(0o600)
    print("PREFLIGHT_OK sdk="+sdk+" auto_login="+str(auto)+" root="+str(root),flush=True)
    print("BACKUP",backup,flush=True)
    if pid(UNIT)!=oldpid or pid(MARKET)!=marketpid or pid(LIVE)!=livepid:
        raise RuntimeError("service_changed_before_stop")
    idle(key)
    try:
        stop(ledger.parent/"trade-audit.jsonl")
    except Exception:
        # Still the old, byte-verified production files. Restore availability
        # if systemd confirms the process is gone; never start over live PID.
        if stopped_successfully():
            run("systemctl","start",UNIT)
            ready(key,False)
            print("ORIGINAL_SERVICE_RESTORED",flush=True)
        raise
    print("DRAINED_STOP_OK",flush=True)
    try:
        for rel,data in new.items():
            if data!=old[rel]: atomic(root/rel,data,infos[rel])
        # Validate without loading service credentials or starting any SDK session.
        subprocess.run([str(python),"-c","from server.rebuild.production_trade import create_app; assert callable(create_app)"],cwd=root,check=True,capture_output=True,timeout=20)
        run("systemctl","start",UNIT)
        h=ready(key,True)
        if pid(MARKET)!=marketpid or pid(LIVE)!=livepid:
            raise RuntimeError("other_service_changed")
        if (ledger.stat().st_dev,ledger.stat().st_ino)!=ledger_identity:
            raise RuntimeError("ledger_identity_changed")
        print("LEDGER_PRESERVED",flush=True)
        print("HEALTH",json.dumps(h),flush=True)
        print("COMMODITY_MARGIN_DEPLOY_OK",flush=True)
    except BaseException as exc:
        print("DEPLOY_FAILED",type(exc).__name__,flush=True)
        if pid(UNIT)>0:
            # Do not automatically restart a potentially active new account.
            idle(key);stop(ledger.parent/"trade-audit.jsonl")
        elif prop(UNIT,"ActiveState") not in ("inactive","failed"):
            raise RuntimeError("uncertain_state_no_rollback")
        for rel,data in old.items():
            if (root/rel).read_bytes()!=data: atomic(root/rel,data,infos[rel])
        run("systemctl","start",UNIT)
        ready(key,False)
        print("ROLLBACK_OK",flush=True)
        raise SystemExit(1) from None
if __name__=="__main__":
    try: main()
    except Exception as exc:
        print("ERROR",type(exc).__name__,str(exc) if isinstance(exc,RuntimeError) else "",flush=True)
        raise SystemExit(1) from None
