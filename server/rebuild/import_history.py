"""Explicit offline import using the official professional TqSdk API.

Run in an isolated environment with a permitted session, never from the
HTTP handler. No automatic purchase, no permission fallback, no orders.
"""
import argparse
import json
from datetime import datetime,timezone
from pathlib import Path

from history import Archive
from market import normalize,PERIODS,convert

def run(api,archive,symbol,period,start,end):
    if period not in PERIODS or start>=end or end>datetime.now(timezone.utc):
        raise ValueError("invalid completed historical interval")
    symbol=normalize(symbol)
    frame=api.get_kline_data_series(symbol=symbol,duration_seconds=period,
                                   start_dt=start,end_dt=end)
    bars=convert(frame)
    if not bars:
        raise RuntimeError("no valid official history; archive unchanged")
    # Conservative boundary: omit final bar even if already complete.
    complete=[b for b in bars[:-1] if start.timestamp()<=b["time"]<end.timestamp()]
    if not complete:
        raise RuntimeError("no completed bars; archive unchanged")
    archive.initialize()
    archive.save((symbol,period),complete)
    return len(complete)

def main():
    from tqsdk import TqApi,TqAuth,TqSim
    p=argparse.ArgumentParser()
    p.add_argument("--source",required=True,type=Path)
    p.add_argument("--pilot",required=True,type=Path)
    p.add_argument("--auth",required=True,type=Path)
    p.add_argument("--symbol",required=True)
    p.add_argument("--period",required=True,type=int)
    p.add_argument("--start",required=True,help="ISO8601 with explicit UTC offset")
    p.add_argument("--end",required=True,help="ISO8601 with explicit UTC offset")
    p.add_argument("--confirm-isolated-session",action="store_true",required=True)
    args=p.parse_args()
    start,end=datetime.fromisoformat(args.start),datetime.fromisoformat(args.end)
    if start.tzinfo is None or end.tzinfo is None:
        p.error("explicit UTC offsets required")
    if (end-start).days>366:
        p.error("pilot limits each import to 366 days")
    archive=Archive(args.source,args.pilot)
    auth=json.loads(args.auth.read_text(encoding="utf-8"))
    api=TqApi(account=TqSim(),auth=TqAuth(auth["username"],auth["password"]))
    try:
        count=run(api,archive,args.symbol,args.period,start,end)
        print("IMPORTED_COMPLETED_BARS",count)
    except Exception as exc:
        print("IMPORT_FAILED",type(exc).__name__)
        raise SystemExit(1) from None
    finally:
        api.close()

if __name__=="__main__":
    main()
