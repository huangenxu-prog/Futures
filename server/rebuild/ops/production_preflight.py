#!/usr/bin/env python3
"""Read-only inventory of the existing production services. Never print credentials."""
import hashlib
import json
import re
import shutil
from pathlib import Path
import subprocess
import urllib.request
import urllib.error

UNITS=("qihui-rebuild-market.service","qihui-trade.service","qihui-live-readonly.service")
MARKET_FILES=("market.py","quotes.py","catalog.py","options.py","history.py","cold_history.py",
              "serial_history.py","backtest_http.py","backtest_worker.py","ohlc_backtest.py")
TRADE_FILES=("server/trade_gateway.py","server/rebuild/production_trade.py")
LIVE_FILES=tuple("server/rebuild/live_cutover/"+name for name in
                 ("__init__.py","client_v1.py","margin_preview.py","trade_gateway.py","production_trade.py"))
MARKET_ENV=("QIHUI_MARKET_ACCESS_KEY","QIHUI_REBUILD_KEYS","TQ_AUTH_FILE",
            "QIHUI_REBUILD_ARCHIVE","QIHUI_REBUILD_PILOT_ARCHIVE","QIHUI_REBUILD_HISTORY_AUTH_FILE",
            "QIHUI_REBUILD_SERIAL_HISTORY","QIHUI_MARKET_WARM_ALL_MAIN","QIHUI_MARKET_LIVE_DEPTH")
TRADE_ENV=("QIHUI_TRADE_ACCESS_KEY","QIHUI_TRADE_MODE","QIHUI_TRADE_INTENT_DB","QIHUI_LIVE_INTENT_DB","QIHUI_TRADE_AUTO_LOGIN")

def prop(unit,key):
    return subprocess.run(["systemctl","show",unit,"--property="+key,"--value"],
        check=True,capture_output=True,text=True,timeout=10).stdout.strip()

def blob(path):
    if not path.is_file(): return None
    data=path.read_bytes()
    return hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()

def app_root(cwd, app_dir):
    return (cwd / app_dir).resolve() if app_dir else cwd

# Report only literal timing/capacity values, never the full configuration,
# upstream URLs, headers, credentials, or arbitrary directive arguments.
PROXY_FIELDS=("proxy_connect_timeout","proxy_read_timeout","proxy_send_timeout",
              "client_body_timeout","client_header_timeout","send_timeout",
              "client_max_body_size","proxy_buffering","proxy_request_buffering")
PROXY_VALUE=re.compile(r"(?:[0-9]+(?:ms|[smhdwMykKgG])?|on|off)")

def proxy_directives(config):
    result={k:[] for k in PROXY_FIELDS}
    for line in config.splitlines():
        match=re.fullmatch(r"\s*([a-z_]+)\s+([^;\s]+)\s*;\s*(?:#.*)?",line)
        if match and match[1] in result and PROXY_VALUE.fullmatch(match[2]):
            result[match[1]].append(match[2])
    return {k:sorted(set(v)) for k,v in result.items() if v}

def proxy_inventory():
    binary=shutil.which("nginx")
    if not binary:
        return {"status":"nginx_not_found"}
    try:
        p=subprocess.run([binary,"-T"],capture_output=True,text=True,timeout=15)
        if p.returncode:
            return {"status":"config_unavailable","exit_code":p.returncode}
        return {"status":"observed","explicit_values":proxy_directives(p.stdout),
                "scope":"all parsed explicit directives; route inheritance and effective values not verified"}
    except Exception as exc:
        return {"status":"config_unavailable","error_type":type(exc).__name__}

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None

def inventory(unit):
    result={"unit":unit,"state":prop(unit,"ActiveState"),"pid":int(prop(unit,"MainPID") or 0)}
    if not result["pid"]: return result
    proc=Path("/proc")/str(result["pid"])
    args=proc.joinpath("cmdline").read_bytes().decode().strip("\0").split("\0")
    env=dict(x.split(b"=",1) for x in proc.joinpath("environ").read_bytes().split(b"\0") if b"=" in x)
    cwd=proc.joinpath("cwd").resolve()
    def arg(name):
        i=args.index(name) if name in args else -1
        return args[i+1] if 0<=i<len(args)-1 else None
    result["cwd"]=str(cwd)
    result["app_dir"]=arg("--app-dir")
    result["port"]=arg("--port")
    result["python"]=args[0] if args and args[0].startswith("/") else None
    if unit==UNITS[0]:
        root=app_root(cwd,result["app_dir"])
        result["blobs"]={name:blob(root/name) for name in MARKET_FILES}
        result["env_present"]={k:bool(env.get(k.encode())) for k in MARKET_ENV}
        result["archive_exists"]={k:Path(env[k.encode()].decode()).is_file() if env.get(k.encode()) else False
                                 for k in ("QIHUI_REBUILD_ARCHIVE","QIHUI_REBUILD_PILOT_ARCHIVE")}
        result["configured_series"]=len(json.loads(env[b"QIHUI_REBUILD_KEYS"])) if env.get(b"QIHUI_REBUILD_KEYS") else None
        if result["port"]=="8765" and env.get(b"QIHUI_MARKET_ACCESS_KEY"):
            result["health"]=health(8765,"/health","X-Qihui-Market-Access",env[b"QIHUI_MARKET_ACCESS_KEY"])
    elif unit==UNITS[1]:
        root=app_root(cwd,result["app_dir"])
        live_entry="server.rebuild.live_cutover.production_trade:app_factory" in args
        result["entrypoint"]="live_cutover" if live_entry else "legacy_or_other"
        result["blobs"]={name:blob(root/name) for name in (LIVE_FILES if live_entry else TRADE_FILES)}
        result["legacy_gateway_blob"]=blob(root/"trade_gateway.py")
        result["env_present"]={k:bool(env.get(k.encode())) for k in TRADE_ENV}
        mode=env.get(b"QIHUI_TRADE_MODE")
        result["simulation_mode"]=None if mode is None else mode==b"simulation"
        result["auto_login"]=env.get(b"QIHUI_TRADE_AUTO_LOGIN")==b"1"
        ledger_value=env.get(b"QIHUI_LIVE_INTENT_DB") if live_entry else env.get(b"QIHUI_TRADE_INTENT_DB",b"trade-intents.sqlite3")
        ledger=Path(ledger_value.decode()) if ledger_value else None
        if ledger is not None and not ledger.is_absolute(): ledger=cwd/ledger
        result["ledger_exists"]=bool(ledger is not None and ledger.is_file() and not ledger.is_symlink())
        if result["port"]=="8766" and env.get(b"QIHUI_TRADE_ACCESS_KEY"):
            result["health"]=health(8766,"/v1/trade/health","X-Qihui-Access",env[b"QIHUI_TRADE_ACCESS_KEY"])
    return result

def health(port,path,header,key):
    try:
        req=urllib.request.Request("http://127.0.0.1:"+str(port)+path,headers={header:key.decode("ascii")})
        with urllib.request.build_opener(urllib.request.ProxyHandler({}),NoRedirect()).open(req,timeout=5) as response:
            data=json.load(response)
        allowed=("ok","kline_cache","quote_feed","catalog","mode","transport","maintenance","session_active","snapshot_ready","protocol_version","broker_connection_verified")
        # Return only known aggregate fields, never account data.
        return {k:data[k] for k in allowed if k in data}
    except urllib.error.HTTPError as exc:
        return {"http_status":exc.code}
    except Exception as exc:
        return {"error_type":type(exc).__name__}

if __name__=="__main__":
    for unit in UNITS:
        try:
            print(json.dumps(inventory(unit),ensure_ascii=False),flush=True)
        except Exception as exc:
            print(json.dumps({"unit":unit,"error_type":type(exc).__name__}),flush=True)
    print(json.dumps({"reverse_proxy":proxy_inventory()},ensure_ascii=False),flush=True)
    print("READ_ONLY_PREFLIGHT_COMPLETE")
