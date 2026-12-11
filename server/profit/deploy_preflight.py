"""Read-only deployment probe. Never prints keys, account IDs or credentials."""
import importlib.metadata
import json
import os
from pathlib import Path
import subprocess
import urllib.request
import urllib.error

def run(*args):
    result = subprocess.run(args, capture_output=True, text=True, timeout=15)
    return result.stdout.strip() if result.returncode == 0 else ""

def prop(unit,key):
    return run("systemctl","show",unit,"-p",key,"--value")

def main():
    for name in ("qihui-trade.service","qihui-rebuild-market.service","qihui-calendar.service","nginx.service","caddy.service"):
        print(name,prop(name,"ActiveState") or "unknown")
    pid=int(prop("qihui-trade.service","MainPID") or "0")
    if not pid:
        print("TRADE_PROCESS_UNAVAILABLE")
        return
    proc=Path("/proc")/str(pid)
    args=proc.joinpath("cmdline").read_bytes().decode().rstrip("\0").split("\0")
    if "--app-dir" not in args:
        print("TRADE_LAYOUT_UNKNOWN")
        return
    release=Path(args[args.index("--app-dir")+1]).resolve()
    print("TRADE_RELEASE",release)
    print("TRADE_PYTHON",args[0])
    env=dict(v.split(b"=",1) for v in proc.joinpath("environ").read_bytes().split(b"\0") if b"=" in v)
    db=env.get(b"QIHUI_LIVE_INTENT_DB",b"").decode()
    print("INTENT_DB_PRESENT",bool(db and Path(db).is_file()))
    print("SDK",run(args[0],"-c","import importlib.metadata as m; print(m.version('tqsdk'))"))
    print("SETTLEMENT_SUPPORT",run(args[0],"-c",
          "from tqsdk import TqApi; print('query='+str(hasattr(TqApi,'get_settlement_info'))); "
          "from tqsdk.lib import parse_settlement_info; print('parser='+str(callable(parse_settlement_info)))") or "unavailable")
    key=env.get(b"QIHUI_TRADE_ACCESS_KEY",b"").decode()
    if key:
        req=urllib.request.Request("http://127.0.0.1:8766/v1/trade/health",headers={"X-Qihui-Access":key})
        try:
            with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(req,timeout=5) as response:
                health=json.load(response)
            print("TRADE_HEALTH",json.dumps({k:health.get(k) for k in ("mode","session_active","snapshot_ready","maintenance")}))
        except Exception:
            print("TRADE_HEALTH_UNAVAILABLE")
    for port in (443,8765,8766,8774):
        print("LISTEN",port,bool(run("ss","-H","-ltn",f"sport = :{port}")))
    # Print only matching path/upstream tokens, never complete configuration.
    for root in (Path("/etc/caddy"),Path("/etc/nginx")):
        if not root.is_dir(): continue
        for f in sorted(root.rglob("*")):
            if not f.is_file() or f.suffix not in (".conf","") or f.stat().st_size>256000: continue
            try: contents=f.read_text()
            except (OSError,UnicodeError): continue
            if any(token in contents for token in ("8765","8766","8774")):
                print("PROXY_FILE",str(f),"ports",",".join(p for p in ("8765","8766","8774") if p in contents),
                      "calendar_path","/v1/calendar/" in contents)
    print("PREFLIGHT_OK")

if __name__=="__main__":
    main()
