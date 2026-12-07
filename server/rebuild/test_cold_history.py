import asyncio
import json
import threading
from pathlib import Path

import httpx
import pandas as pd
import tqsdk

from market import Config, create_app
from test_market import ACCESS, HEADERS, KEY


def test_missing_page_uses_separate_sdk_once_and_persists(tmp_path, monkeypatch):
    calls = []
    class SDK:
        def __init__(self, **kwargs):
            calls.append("open")
            self.owner = threading.get_ident()
        def get_kline_data_series(self, symbol, period, start, end):
            assert threading.get_ident() == self.owner and (symbol, period) == KEY
            calls.append("page")
            return pd.DataFrame(dict(id=range(12),datetime=[n*10**9 for n in range(100,112)],
                                     open=1,high=2,low=1,close=2,volume=3))
        def close(self):
            assert threading.get_ident() == self.owner
            calls.append("close")
    monkeypatch.setattr(tqsdk, "TqApi", SDK)
    monkeypatch.setattr(tqsdk, "TqAuth", lambda *a: None)
    auth = tmp_path/"history.json"
    auth.write_text(json.dumps({"username":"fixture","password":"fixture"}))
    cfg = Config((KEY,), ACCESS, Path("unused"), tmp_path/"absent", pilot_archive=tmp_path/"wal",
                 history_auth=auth)
    from history import Archive
    Archive(cfg.archive, cfg.pilot_archive).initialize()
    async def run():
        app = create_app(cfg, start_feed=False)
        app.state.catalog.replace({}, {KEY[0]: {}})
        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                                         base_url="http://test",headers=HEADERS) as c:
                url = "/v1/history?symbol=CZCE.MA2701&period=900&before=110&count=5"
                results = await asyncio.gather(c.get(url), c.get(url))
                assert all([b["time"] for b in r.json()["bars"]] == list(range(105,110)) for r in results)
                assert (await c.get(url)).status_code == 200
        assert calls == ["open", "page", "close"]
    asyncio.run(run())


def test_history_http_disconnect_cancels_page_waiter(tmp_path,monkeypatch):
    from cold_history import ColdHistory
    from history import Archive
    monkeypatch.setattr(Archive,"read",lambda *args:[])
    async def run():
        entered=asyncio.Event()
        cancelled=asyncio.Event()
        async def page(*args):
            entered.set()
            try:
                await asyncio.Future()
            finally:
                cancelled.set()
        monkeypatch.setattr(ColdHistory,"page",page)
        cfg=Config((KEY,),ACCESS,Path("unused"),tmp_path/"absent",
                   pilot_archive=tmp_path/"wal",history_auth=tmp_path/"unused")
        app=create_app(cfg,start_feed=False)
        app.state.catalog.replace({}, {KEY[0]: {}})
        async def wrapped(scope,receive,send):
            first=True
            async def disconnect_after_page():
                nonlocal first
                if first:
                    first=False
                    return await receive()
                await entered.wait()
                return {"type":"http.disconnect"}
            await app(scope,disconnect_after_page,send)
        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),
                                         base_url="http://test",headers=HEADERS) as c:
                r=await asyncio.wait_for(c.get("/v1/history?symbol=CZCE.MA2701&period=900&before=110&count=5"),2)
                assert r.status_code==499 and r.json()["detail"]=="client_disconnected"
                assert cancelled.is_set()
    asyncio.run(run())
