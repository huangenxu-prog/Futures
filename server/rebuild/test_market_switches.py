"""Loopback integration of the production collector, ASGI routes and SQLite writer.

Only the upstream SDK is replaced. The SDK double runs the subscription tasks
on the same owning thread as wait_update, including on-demand registrations.
"""
import asyncio
import json
import socket
import threading
import time
from types import SimpleNamespace

import httpx
import pandas as pd
import tqsdk
import uvicorn

from market import Config, create_app

SYMBOLS = ("DCE.m2701", "DCE.m2705", "DCE.m2709", "DCE.m2801")
PERIODS = (300, 900, 1800, 3600, 7200)
ACCESS = "offline-loopback-key".ljust(32, ".")


class Notifications:
    async def __aenter__(self):
        return self

    async def __aexit__(self, *args):
        pass

    async def recv(self):
        await asyncio.Future()

    def __aiter__(self):
        return self

    async def __anext__(self):
        await self.recv()


class Feed:
    def __init__(self):
        self.loop = None
        self.disconnect = threading.Event()
        self.allow_reconnect = threading.Event()
        self.registrations = []
        self.depths = []
        self.connections = 0
        self.tasks = set()

    def open(self, **kwargs):
        self.loop = kwargs["loop"]
        self.connections += 1
        if self.connections > 1:
            # Test-only barrier: observe invalidation without depending on the
            # production recovery delay or the HTTP sampling interval.
            assert self.allow_reconnect.wait(10), "fixture reconnect barrier not released"
        return self

    def create_task(self, coro):
        task = self.loop.create_task(coro)
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)
        return task

    def wait_update(self, deadline):
        if self.disconnect.is_set():
            self.disconnect.clear()
            raise ConnectionError("fixture disconnect")
        self.loop.run_until_complete(asyncio.sleep(.001))

    def close(self):
        tasks = asyncio.all_tasks(self.loop)
        for task in tasks:
            task.cancel()
        self.loop.run_until_complete(self.drain(tasks))
        self.loop.run_until_complete(self.loop.shutdown_default_executor())
        self.loop.close()

    async def drain(self, tasks):
        await asyncio.gather(*tasks, return_exceptions=True)

    async def query_quotes(self, **kwargs):
        return SYMBOLS

    async def query_symbol_info(self, codes):
        return pd.DataFrame([dict(instrument_id=s, exchange_id="DCE", expired=False,
                                  delivery_year=2027, delivery_month=1) for s in codes])

    async def get_quote(self, symbol):
        return SimpleNamespace(underlying_symbol=SYMBOLS[0], datetime="2026-11-30 10:00:00",
                               delivery_year=2027, delivery_month=1, last_price=2000.)

    def get_kline_serial(self, symbol, duration_seconds, data_length):
        self.registrations.append((symbol, duration_seconds))
        self.depths.append(((symbol,duration_seconds),data_length))
        price = 2000 + SYMBOLS.index(symbol) * 10 + PERIODS.index(duration_seconds)
        return pd.DataFrame(dict(id=range(data_length), datetime=[
            (1600000000 + i * duration_seconds) * 10**9 for i in range(data_length)],
            open=price, high=price, low=price, close=price, volume=1))

    def is_serial_ready(self, serial):
        return True

    def register_update_notify(self, objects):
        return Notifications()


def test_100_switches_over_http(tmp_path, monkeypatch):
    sdk = Feed()
    monkeypatch.setattr(tqsdk, "TqApi", sdk.open)
    monkeypatch.setattr(tqsdk, "TqAuth", lambda *args: None)
    auth = tmp_path / "auth.json"
    auth.write_text(json.dumps(dict(username="offline", password="offline")))
    keys = [(s, p) for p in PERIODS for s in SYMBOLS]
    app = create_app(Config((keys[0],), ACCESS, auth, tmp_path/"source.db",
                            pilot_archive=tmp_path/"pilot.db"))
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
        web = uvicorn.Server(uvicorn.Config(app, log_level="error"))
        thread = threading.Thread(target=web.run, kwargs={"sockets": [sock]}, daemon=True)
        thread.start()
        try:
            deadline = time.monotonic() + 10
            while not web.started:
                assert thread.is_alive() and time.monotonic() < deadline
                time.sleep(.01)
            with httpx.Client(base_url=f"http://127.0.0.1:{port}", trust_env=False,
                              headers={"X-Qihui-Market-Access": ACCESS}) as client:
                while not client.get("/health").json()["catalog"]["contracts"]:
                    assert time.monotonic() < deadline
                    time.sleep(.01)
                def fetch(s, p):
                    response = client.get("/v1/klines", params=dict(symbol=s, period=p, count=200))
                    response.raise_for_status()
                    data = response.json()
                    assert (data["symbol"], data["period"]) == (s, p)
                    assert len(data["bars"]) == 200
                    assert data["bars"][-1]["close"] == 2000 + SYMBOLS.index(s)*10 + PERIODS.index(p)
                    return data["bars"][-1]
                deep=keys[-1]
                reply=client.get('/v1/klines',params=dict(symbol=deep[0],period=deep[1],count=1500))
                assert reply.status_code==200 and len(reply.json()['bars'])==1500
                tails = {key: fetch(*key) for key in keys}
                durations = []
                for i in range(100):
                    key = keys[(7*i) % len(keys)]
                    start = time.perf_counter()
                    assert fetch(*key) == tails[key]
                    durations.append((time.perf_counter()-start)*1000)
                health = client.get("/health").json()["kline_cache"]
                assert health["ready"] == len(keys)
                assert health["sdk_sessions"] == sdk.connections == 1
                assert sorted(sdk.registrations) == sorted(keys)
                expected_depths=sorted((key,1500 if key==deep else 200) for key in keys)
                assert sorted(sdk.depths)==expected_depths
                print(f"loopback fixture, 100 warm switches, p50={sorted(durations)[49]:.2f} "
                      f"p95={sorted(durations)[94]:.2f} max={max(durations):.2f} ms")
                sdk.disconnect.set()
                deadline = time.monotonic() + 12
                while True:
                    health = client.get("/health").json()["kline_cache"]
                    if health["ready"] == 0:
                        break
                    assert time.monotonic() < deadline
                    time.sleep(.01)
                sdk.allow_reconnect.set()
                while True:
                    health = client.get("/health").json()["kline_cache"]
                    if health["ready"] == len(keys) and health["sdk_sessions"] == 2:
                        break
                    assert time.monotonic() < deadline
                    time.sleep(.03)
                assert sorted(sdk.registrations) == sorted(keys * 2)
                assert sorted(sdk.depths)==sorted(expected_depths*2)
                assert all(fetch(*key) == tails[key] for key in keys)
        finally:
            sdk.allow_reconnect.set()
            web.should_exit = True
            thread.join(10)
            assert not thread.is_alive()


class QuietDayFeed(Feed):
    """SDK-shaped synchronous getter; ready changes without any notification."""
    def __init__(self):
        super().__init__()
        self.initializing = {}
        self.ready_frames = set()

    def get_kline_serial(self, symbol, duration_seconds, data_length):
        assert duration_seconds == 86400
        self.registrations.append((symbol, duration_seconds))
        self.depths.append(((symbol, duration_seconds), data_length))
        n = data_length
        frame = pd.DataFrame(dict(id=range(-n, 0), datetime=[0]*n,
            open=float("nan"), high=float("nan"), low=float("nan"),
            close=float("nan"), volume=0))
        self.initializing[id(frame)] = (frame, 2)
        return frame

    def wait_update(self, deadline):
        super().wait_update(deadline)
        for key, (frame, remaining) in list(self.initializing.items()):
            if remaining:
                self.initializing[key] = (frame, remaining-1)
                continue
            # Simulate SDK materializing 145 valid rows after wait_update.
            for i in range(145):
                row = len(frame)-145+i
                frame.loc[row] = [i, (1600000000+i*86400)*10**9,
                                  2000., 2000., 2000., 2000., 1]
            self.ready_frames.add(key)
            del self.initializing[key]
        return False

    def is_serial_ready(self, serial):
        return id(serial) in self.ready_frames


def test_quiet_day_200_to_1500_sse_returns_actual_145_bars(tmp_path, monkeypatch):
    sdk = QuietDayFeed()
    monkeypatch.setattr(tqsdk, "TqApi", sdk.open)
    monkeypatch.setattr(tqsdk, "TqAuth", lambda *args: None)
    auth = tmp_path/"auth.json"
    auth.write_text(json.dumps(dict(username="offline", password="offline")))
    symbol = SYMBOLS[1]
    key = (symbol, 86400)
    app = create_app(Config((key,), ACCESS, auth, tmp_path/"source.db",
                            pilot_archive=tmp_path/"pilot.db"),
                     sdk_authoritative=True)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
        web = uvicorn.Server(uvicorn.Config(app, log_level="error"))
        thread = threading.Thread(target=web.run, kwargs={"sockets":[sock]}, daemon=True)
        thread.start()
        try:
            deadline = time.monotonic()+10
            while not web.started:
                assert thread.is_alive() and time.monotonic()<deadline
                time.sleep(.01)
            with httpx.Client(base_url=f"http://127.0.0.1:{port}", trust_env=False,
                              timeout=10, headers={"X-Qihui-Market-Access":ACCESS,
                                                   "Accept-Encoding":"identity"}) as client:
                def first(count):
                    with client.stream("GET", "/v1/stream/klines", params=dict(
                            symbol=symbol,period=86400,count=count,delta="true")) as response:
                        response.raise_for_status()
                        for line in response.iter_lines():
                            if line.startswith("data:"):
                                return json.loads(line[5:])["bars"]
                    raise AssertionError("no initial frame")
                shallow = first(200)
                deep = first(1500)
                assert len(shallow) == len(deep) == 145
                assert deep == shallow
                assert [b["time"] for b in deep] == [1600000000+i*86400 for i in range(145)]
                assert sdk.depths == [(key,200),(key,1500)]
                assert sdk.connections == 1
        finally:
            web.should_exit = True
            thread.join(10)
            assert not thread.is_alive()
