"""Linux in-process warm HTTP benchmark. No SDK connection or external requests."""
import asyncio
import json
import math
from pathlib import Path
import resource
import statistics
import sys
import tempfile
import time

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "server/rebuild"))
from market import Config, create_app

PERIODS = (60, 180, 300, 600, 900, 1800, 3600, 7200, 86400, 604800)


async def measure(directory):
    symbol = "DCE.m2701"
    keys = tuple((symbol, period) for period in PERIODS)
    app = create_app(Config(keys, "x"*32, directory, directory/"db"), start_feed=False)
    for key in keys:
        bars = tuple(dict(time=1700000000+i*key[1], open=1., high=2., low=1.,
                          close=2., volume=i) for i in range(1200))
        app.state.snapshots.publish(key, bars)
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://fixture",
                                 headers={"X-Qihui-Market-Access":"x"*32}) as client:
        for period in PERIODS:
            params = dict(symbol=symbol, period=period, count=200)
            await client.get("/v1/klines", params=params)
            samples = []
            size = 0
            cpu = time.process_time()
            for _ in range(100):
                start = time.perf_counter_ns()
                reply = await client.get("/v1/klines", params=params)
                samples.append((time.perf_counter_ns()-start)/1e6)
                reply.raise_for_status()
                size += len(reply.content)
            cpu_ms = (time.process_time()-cpu)*1000
            assert reply.json()["bars"] == list(app.state.snapshots.rows[symbol,period][-200:])
            print(json.dumps(dict(period=period, n=len(samples), p50_ms=statistics.median(samples),
                                  p95_ms=sorted(samples)[math.ceil(.95*len(samples))-1],
                                  cpu_ms=cpu_ms, rss_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
                                  body_bytes=size//len(samples))))


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        asyncio.run(measure(Path(tmp)))
