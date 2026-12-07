#!/usr/bin/env python3
"""Read-only production baseline capture. No credentials are printed or read."""
import hashlib
import json
import subprocess
from pathlib import Path

UNIT = "qihui-rebuild-market.service"
TRADE = "qihui-trade.service"
MODULES = ("market.py", "options.py", "catalog.py", "quotes.py", "serial_history.py",
           "ranking.py", "option_greeks.py", "backtest.py", "backtest_http.py")

def prop(unit, field):
    return subprocess.check_output(["systemctl","show",unit,"-p",field,"--value"],
                                   text=True,timeout=10).strip()

def main():
    pid = int(prop(UNIT,"MainPID"))
    if pid <= 0:
        raise RuntimeError("market service inactive")
    args = Path(f"/proc/{pid}/cmdline").read_bytes().decode().rstrip("\0").split("\0")
    if "--app-dir" not in args or "market:app_factory" not in args:
        raise RuntimeError("unexpected market runtime")
    root = Path(args[args.index("--app-dir")+1]).resolve()
    if Path("/opt/qihui-rebuild/releases") not in root.parents:
        raise RuntimeError("unexpected release path")
    versions = {}
    for name in MODULES:
        p = root/name
        if not p.is_file() or p.is_symlink():
            versions[name] = None
            continue
        data = p.read_bytes()
        versions[name] = hashlib.sha1(f"blob {len(data)}\0".encode()+data).hexdigest()
    if int(prop(UNIT,"MainPID")) != pid:
        raise RuntimeError("market changed during preflight")
    sdk = subprocess.check_output([args[0], "-c", "from importlib.metadata import version;print(version('tqsdk'))"],
                                  text=True,timeout=15).strip()
    print(json.dumps({"market_pid":pid,"trade_pid":int(prop(TRADE,"MainPID")),
                      "release":str(root),"tqsdk":sdk,"files":versions},ensure_ascii=False,indent=2))
    print("ANALYSIS_PREFLIGHT_OK")

if __name__ == "__main__":
    main()
