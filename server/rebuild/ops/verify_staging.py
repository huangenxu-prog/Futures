#!/usr/bin/env python3
"""Read-only verification of a pinned offline staging tree; never install it."""
import argparse
import hashlib
import json
from pathlib import Path

MARKET = {"server/rebuild/"+p for p in (
    "market.py","quotes.py","catalog.py","options.py","history.py","cold_history.py",
    "serial_history.py","backtest_http.py","backtest_worker.py","ohlc_backtest.py")}
TRADE = {"server/rebuild/live_cutover/"+p for p in (
    "__init__.py","client_v1.py","margin_preview.py","trade_gateway.py","production_trade.py")}
REQUIREMENTS = {"server/rebuild/requirements.txt","server/rebuild/requirements-backtest.txt"}

def verify(root, manifest):
    root=Path(root).resolve()
    groups=manifest["groups"]
    required={"market":MARKET,"trade":TRADE}
    if set(groups)!=set(required) or any(set(groups[g])!=paths for g,paths in required.items()):
        raise ValueError("incomplete dependency group")
    if set(manifest["requirements"])!=REQUIREMENTS:
        raise ValueError("incomplete requirements")
    files={**groups["market"],**groups["trade"],**manifest["requirements"]}
    issues=[]
    for name, expected in sorted(files.items()):
        path=root/name
        # Do not follow symlinks, including symlinked parent directories.
        if path.resolve()!=path or not path.is_file():
            issues.append({"path":name,"status":"missing_or_symlink"})
            continue
        data=path.read_bytes()
        actual=hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
        if actual!=expected:
            issues.append({"path":name,"status":"hash_mismatch"})
    return {"source_commit":manifest["source_commit"],"files":len(files),
            "verified":len(files)-len(issues),"issues":issues,"ok":not issues}

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root",type=Path,help="offline tree with repository-relative paths")
    parser.add_argument("manifest",type=Path)
    args=parser.parse_args()
    result=verify(args.root,json.loads(args.manifest.read_text(encoding="utf-8")))
    print(json.dumps(result,ensure_ascii=False))
    return 0 if result["ok"] else 1

if __name__=="__main__":
    raise SystemExit(main())
