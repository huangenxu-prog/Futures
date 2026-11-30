"""Standalone read-only market-data proof using documented TqSdk async API.

No production imports, service changes, cache writes or order APIs.
Reference: https://doc.shinnytech.com/tqsdk/master/advanced/multi_strategy.html
Run with the installed TqSdk environment, not a second account login unless
concurrent market sessions are permitted. Pass actual independent symbols.
"""
import argparse
import json
import math
import os
import time
from pathlib import Path

import tqsdk
from tqsdk import TqApi, TqAuth

def main():
    p = argparse.ArgumentParser()
    p.add_argument("--auth", default=os.environ.get("TQ_AUTH_FILE", "/root/tq_test/auth.json"))
    p.add_argument("--symbols", nargs="+", default=["CZCE.MA701", "GFEX.lc2701"])
    p.add_argument("--periods", nargs="+", type=int, default=[900, 1800, 3600, 7200, 86400])
    p.add_argument("--length", type=int, default=1200)
    p.add_argument("--seconds", type=int, default=60)
    args = p.parse_args()
    keys = list(dict.fromkeys((s, period) for s in args.symbols for period in args.periods))
    if not 1 <= len(keys) <= 128 or not 200 <= args.length <= 1200 or not 10 <= args.seconds <= 180:
        p.error("bounded proof: 1..128 keys, 200..1200 bars, 10..180 seconds")
    with Path(args.auth).open(encoding="utf-8") as f:
        auth = json.load(f)
    print("SDK", getattr(tqsdk, "__version__", "unknown"), "keys", len(keys), flush=True)
    api = TqApi(auth=TqAuth(auth["username"], auth["password"]))
    started = time.monotonic()
    ready = {}
    errors = {}
    updates = {}

    def report(kind, key, **fields):
        print(json.dumps(dict(event=kind, symbol=key[0], period=key[1],
                              elapsed_ms=round((time.monotonic()-started)*1000, 1),
                              **fields), ensure_ascii=False), flush=True)

    async def collect(key):
        try:
            serial = await api.get_kline_serial(key[0], duration_seconds=key[1], data_length=args.length)
            # Awaiting a serial is not itself proof of a complete valid window.
            def validate():
                rows = []
                for row in serial.itertuples(index=False):
                    try:
                        good = float(row.datetime) > 0 and all(math.isfinite(float(x)) for x in
                              (row.datetime, row.id, row.open, row.high, row.low, row.close))
                    except (ValueError, TypeError, OverflowError):
                        good = False
                    if not good:
                        if rows:
                            return None
                        continue
                    rows.append((int(row.id), int(row.datetime)))
                if not rows or any(b[0] != a[0]+1 or b[1] <= a[1] for a,b in zip(rows, rows[1:])):
                    return None
                return rows
            def publish():
                if not api.is_serial_ready(serial):
                    return
                rows = validate()
                if rows is None:
                    return
                if key not in ready:
                    ready[key] = len(rows)
                    updates[key] = 0
                    report("READY", key, bars=len(rows), last_ns=rows[-1][1])
                elif api.is_changing(serial):
                    updates[key] += 1
            publish()
            async with api.register_update_notify(serial) as chan:
                async for _ in chan:
                    publish()
        except Exception as exc:
            errors[key] = type(exc).__name__
            report("ERROR", key, error_type=type(exc).__name__)

    try:
        for key in keys:
            api.create_task(collect(key))
        while time.monotonic()-started < args.seconds:
            api.wait_update(deadline=time.time()+0.5)
        print(json.dumps({"event":"SUMMARY", "requested":len(keys), "ready":len(ready),
                          "errors":len(errors), "updates":sum(updates.values()),
                          "not_ready":[list(k) for k in keys if k not in ready]}), flush=True)
    finally:
        api.close()

if __name__ == "__main__":
    main()
