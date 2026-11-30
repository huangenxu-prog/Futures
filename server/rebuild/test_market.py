import asyncio
import sqlite3
from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from market import Config, Snapshots, convert, create_app, normalize

KEY = ("CZCE.MA701", 900)
OTHER = ("GFEX.lc2701", 900)
ACCESS = "x" * 32
HEADERS = {"X-Qihui-Market-Access": ACCESS}

def bar(ts):
    return dict(time=ts, open=1., high=2., low=1., close=2., volume=10)

def test_symbol_normalization():
    assert normalize("CZCE.MA2701") == KEY[0]
    assert normalize("DCE.m2701") == "DCE.m2701"
    with pytest.raises(ValueError):
        normalize("unknown")

def test_sdk_validation():
    def row(i, ts):
        return SimpleNamespace(id=i, datetime=ts*1000000000, open=1., high=2.,
                               low=1., close=2., volume=10)
    class Frame:
        def __init__(self, rows):
            self.rows = rows
        def itertuples(self, index=False):
            return iter(self.rows)
    assert len(convert(Frame([row(1, 100), row(2, 200)]))) == 2
    assert not convert(Frame([row(1,100), row(3,200)]))
    assert not convert(Frame([row(1,100), row(2,100)]))

def test_snapshot_isolation():
    async def run():
        store = Snapshots((KEY, OTHER))
        old = store.events[KEY]
        store.publish(KEY, (bar(100),))
        assert old.is_set()
        store.fail(OTHER, "TestError")
        assert KEY in store.rows and OTHER not in store.rows
        store.publish(KEY, (bar(90),))
        assert KEY not in store.rows
        store.publish(KEY, (bar(100),))
        store.reset()
        assert not store.rows
    asyncio.run(run())

def test_api_and_archive(tmp_path):
    db = tmp_path/"history.db"
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE candles(symbol,period,ts,o,h,l,c,v,open_oi,close_oi)")
        conn.executemany("INSERT INTO candles VALUES(?,?,?,?,?,?,?,?,?,?)",
                         [(KEY[0],KEY[1],n,1,2,1,2,10,None,None) for n in range(1,21)])
    app = create_app(Config((KEY,OTHER),ACCESS,Path("unused"),db),start_feed=False)
    with TestClient(app) as client:
        assert client.get("/health").status_code == 403
        url = "/v1/klines?symbol=CZCE.MA2701&period=900&count=5"
        assert client.get(url,headers=HEADERS).status_code == 503
        local = client.get(url+"&local=1",headers=HEADERS)
        assert local.status_code == 200
        assert [x["time"] for x in local.json()["bars"]] == list(range(16,21))
        history = "/v1/history?symbol=CZCE.MA701&period=900&before=16&count=5"
        assert [x["time"] for x in client.get(history,headers=HEADERS).json()["bars"]] == list(range(11,16))
        assert client.get(history.replace("before=16","before=2"),headers=HEADERS).status_code == 503
        store = app.state.snapshots
        # Use the TestClient portal so all snapshot mutations occur on the ASGI loop.
        client.portal.call(store.publish, KEY, tuple(bar(n) for n in range(1,21)))
        for _ in range(100):
            assert client.get(url,headers=HEADERS).json()["bars"][-1]["time"] == 20
        status = client.get("/health",headers=HEADERS).json()["kline_cache"]
        assert status["ready"] == 1 and status["sdk_sessions"] == 0
        assert client.get("/v1/stream/klines?symbol=GFEX.lc2701&period=900",headers=HEADERS).status_code == 503
