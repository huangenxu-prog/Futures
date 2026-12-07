#!/usr/bin/env python3
"""Read-only capability verification; invoke with deployed Python and private auth file."""
import argparse
import json
from pathlib import Path
from datetime import date, timedelta
from importlib.metadata import version


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--auth", required=True, type=Path)
    p.add_argument("--symbol", default="CZCE.MA701")
    p.add_argument("--main", default="KQ.m@CZCE.MA")
    a = p.parse_args()
    from tqsdk import TqApi, TqAuth, TqSim
    c = json.loads(a.auth.read_text())
    print("TQSDK", version("tqsdk"), flush=True)
    api = TqApi(account=TqSim(), auth=TqAuth(c["username"], c["password"]))
    try:
        for label, run in [
            ("CALENDAR", lambda: api.get_trading_calendar(date.today()-timedelta(days=7), date.today()).to_dict("records")),
            ("HISTORICAL_MAIN", lambda: api.query_his_cont_quotes(a.main, n=5).to_dict("records")),
            ("TRADING_STATUS", lambda: api.get_trading_status(a.symbol).trade_status),
        ]:
            try:
                print(label, json.dumps(run(), default=str, ensure_ascii=False), flush=True)
            except Exception as e:
                print(label, "UNAVAILABLE", type(e).__name__, flush=True)
    finally:
        api.close()


if __name__ == "__main__":
    main()
