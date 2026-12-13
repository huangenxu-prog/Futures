"""Offline synthetic gateway benchmark. Never connects to an SDK account or server.

Run from the repository with its pinned dependencies and httpx installed:
    python benchmarks/kline_gateway.py
The lookup-only mode needs only the Python standard library:
    python benchmarks/kline_gateway.py --lookup-only
ASGI timings exclude TCP, TLS, production proxy, SDK and device rendering.
"""
import argparse
import asyncio
from bisect import bisect_left
import json
import math
from pathlib import Path
import platform
import random
import resource
import statistics
import sys
import tempfile
import time
from timeit import repeat

PERIODS = (60, 180, 300, 600, 900, 1800, 3600, 7200, 86400, 604800)
SYMBOL = "DCE.m2701"
ACCESS = "x" * 32
HEADERS = {"X-Qihui-Market-Access": ACCESS, "Accept-Encoding": "identity"}


def candles(n, period):
    return tuple(dict(time=1700000000+i*period, open=1., high=2., low=1.,
                      close=2., volume=i) for i in range(n))


def old_lookup(rows, before, count):
    # Reference: pre-a2b3e0ed market.py, excluding the common payload wrapper.
    page = [row for row in rows if row["time"] < before][-count:]
    if len(page) == count and any(row["time"] == before for row in rows):
        return page


def new_lookup(rows, before, count):
    # Reference: current market.py history_page, with the same list conversion.
    end = bisect_left(rows, before, key=lambda row: row["time"])
    if count <= end < len(rows) and rows[end]["time"] == before:
        return list(rows[end-count:end])


def lookup_benchmark():
    rng = random.Random(20261213)
    for n in (1200, 5000, 10000):
        rows = candles(n, 60)
        for _ in range(1000):
            before = rows[0]["time"]+60*rng.randrange(-1,n+2)+rng.choice((0,0,1))
            count = rng.choice((1,10,100,300,1000))
            assert old_lookup(rows,before,count) == new_lookup(rows,before,count)
        before = rows[-1]["time"]
        old = statistics.median(repeat(lambda: old_lookup(rows,before,300), number=1000, repeat=5))*1000
        new = statistics.median(repeat(lambda: new_lookup(rows,before,300), number=1000, repeat=5))*1000
        print(json.dumps(dict(test="lookup_only", rows=n, comparisons=1000,
                              old_us=old, new_us=new, speedup=old/new)), flush=True)


def report(test, samples, sizes, cpu_ms, **extra):
    print(json.dumps(dict(test=test, n=len(samples), p50_ms=statistics.median(samples),
                          p95_ms=sorted(samples)[math.ceil(.95*len(samples))-1],
                          cpu_ms=cpu_ms, rss_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
                          body_bytes=statistics.mean(sizes), **extra)), flush=True)


async def measure(directory, samples):
    import httpx
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "server/rebuild"))
    from market import Config, create_app

    keys = tuple((SYMBOL, period) for period in PERIODS)
    app = create_app(Config(keys, ACCESS, directory, directory/"db"), start_feed=False)
    store = app.state.snapshots
    for key in keys:
        store.publish(key, candles(1200, key[1]))
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://fixture",
                                 headers=HEADERS) as client:
        for period in PERIODS:
            rows = store.rows[SYMBOL,period]
            for name,path,params,expected in (
                ("warm_http", "/v1/klines", dict(symbol=SYMBOL,period=period,count=200), list(rows[-200:])),
                ("live_history", "/v1/history", dict(symbol=SYMBOL,period=period,before=rows[-200]["time"],count=300,depth=10000), list(rows[-500:-200])),
            ):
                warm = await client.get(path, params=params)
                warm.raise_for_status()
                assert warm.json()["bars"] == expected
                times, sizes = [], []
                cpu = time.process_time()
                for _ in range(samples):
                    start = time.perf_counter_ns()
                    reply = await client.get(path, params=params)
                    times.append((time.perf_counter_ns()-start)/1e6)
                    reply.raise_for_status()
                    assert reply.json()["bars"] == expected
                    sizes.append(len(reply.content))
                report(name,times,sizes,(time.process_time()-cpu)*1000,period=period)

    # Same finite ASGI replay pattern as test_native_sse_wire_format.
    # First data frame is full; replace only the tail and then end the stream.
    key = (SYMBOL,900)
    base = candles(1200,key[1])
    tail = base[:-1]+(dict(base[-1],close=1.5),)
    for count in (200,1200):
        for delta in (False,True):
            first_times, next_times, first_sizes, next_sizes = [], [], [], []
            cpu = time.process_time()
            for _ in range(samples):
                store.publish(key,base)
                frames = []
                published = None
                async def wrapped(scope,receive,send):
                    async def observe(message):
                        nonlocal published
                        await send(message)
                        body = message.get("body",b"")
                        if message["type"] != "http.response.body" or b"data:" not in body:
                            return
                        now = time.perf_counter_ns()
                        frames.append((now,body))
                        if len(frames) == 1:
                            published = time.perf_counter_ns()
                            store.publish(key,tail,tail_only=True)
                        elif len(frames) == 2:
                            store.invalidate(key)
                    await app(scope,receive,observe)
                async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped), base_url="http://fixture",headers=HEADERS) as client:
                    start = time.perf_counter_ns()
                    response = await asyncio.wait_for(client.get("/v1/stream/klines",params=dict(symbol=SYMBOL,period=key[1],count=count,delta=str(delta).lower())),timeout=5)
                response.raise_for_status()
                assert response.headers["content-type"].startswith("text/event-stream")
                assert len(frames) == 2 and published is not None
                payloads = [json.loads(line[5:]) for line in response.text.splitlines() if line.startswith("data:")]
                assert payloads == [dict(symbol=SYMBOL,period=key[1],bars=list(base[-count:])),
                                    dict(symbol=SYMBOL,period=key[1],bar=tail[-1]) if delta else dict(symbol=SYMBOL,period=key[1],bars=list(tail[-count:]))]
                first_times.append((frames[0][0]-start)/1e6)
                next_times.append((frames[1][0]-published)/1e6)
                first_sizes.append(len(frames[0][1]))
                next_sizes.append(len(frames[1][1]))
            # CPU total includes both frames and fixture/client/validation work.
            total_cpu=(time.process_time()-cpu)*1000
            report("sse_first_frame",first_times,first_sizes,total_cpu,period=900,count=count,delta=delta,cpu_scope="both_frames_and_fixture")
            report("sse_tail_update",next_times,next_sizes,total_cpu,period=900,count=count,delta=delta,cpu_scope="both_frames_and_fixture")


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lookup-only",action="store_true")
    parser.add_argument("--samples",type=int,default=100)
    args=parser.parse_args()
    if args.samples < 1:
        parser.error("--samples must be positive")
    print(json.dumps(dict(python=sys.version, machine=platform.machine(), scope="offline_synthetic")),flush=True)
    if args.lookup_only:
        lookup_benchmark()
    else:
        with tempfile.TemporaryDirectory() as tmp:
            asyncio.run(measure(Path(tmp),args.samples))
