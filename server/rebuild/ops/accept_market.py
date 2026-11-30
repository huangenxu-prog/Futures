"""Read-only staging probe. Run on the isolated host after market startup."""
import argparse
import http.client
import json
import os
import time
from urllib.parse import urlencode


def run(symbols, periods, port=18765):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=12)
    def get(path, params=None):
        url = path + ("?" + urlencode(params) if params else "")
        conn.request("GET", url, headers={"X-Qihui-Market-Access": os.environ["QIHUI_MARKET_ACCESS_KEY"]})
        response = conn.getresponse()
        data = response.read()
        if response.status != 200:
            raise RuntimeError(f"{path} returned HTTP {response.status}")
        return json.loads(data)
    keys = [(s, p) for p in periods for s in symbols]
    if not 2 <= len(keys) <= 100:
        raise ValueError("select 2..100 different contract/period pairs")
    def fetch(key):
        s, p = key
        data = get("/v1/klines", {"symbol": s, "period": p, "count": 200})
        times = [b["time"] for b in data["bars"]]
        if (data["symbol"], data["period"]) != key or not times or times != sorted(set(times)):
            raise ValueError(f"wrong identity or unordered window: {key}")
        return times[-1]
    try:
        initial = get("/health")["kline_cache"]
        if initial["mode"] != "official-async-pilot" or initial["sdk_sessions"] < 1:
            raise ValueError("expected isolated rebuild market with active SDK")
        # 'cold' here is the first probe read; the service may already be warm.
        tails = {key: fetch(key) for key in keys}
        samples = []
        for index in range(100):
            key = keys[index % len(keys)]
            started = time.perf_counter()
            last = fetch(key)
            samples.append((time.perf_counter()-started)*1000)
            if last < tails[key]:
                raise ValueError(f"regressed tail: {key}")
            tails[key] = last
        final = get("/health")["kline_cache"]
        samples.sort()
        result = dict(samples=len(samples), series=len(keys), p50_ms=samples[49],
                      p95_ms=samples[94], max_ms=samples[-1],
                      sessions_before=initial["sdk_sessions"], sessions_after=final["sdk_sessions"])
        print(json.dumps(result))
        return samples[-1] <= 100 and initial["sdk_sessions"] == final["sdk_sessions"]
    finally:
        conn.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=18765)
    parser.add_argument("--symbols", nargs="+", required=True)
    parser.add_argument("--periods", nargs="+", type=int, default=[300,900,1800,3600,7200])
    args = parser.parse_args()
    raise SystemExit(0 if run(list(dict.fromkeys(args.symbols)), list(dict.fromkeys(args.periods)), args.port) else 1)
