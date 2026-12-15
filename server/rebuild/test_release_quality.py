"""Public market API regressions. Fixtures never create SDK sessions."""
import asyncio
from pathlib import Path
from types import SimpleNamespace

import httpx
import market
from catalog import Catalog, exact_row


def test_history_rechecks_delivery_after_async_page(tmp_path,monkeypatch):
    from fastapi.testclient import TestClient
    from test_serial_history import config, get, SYMBOL, MONTH, YEAR, HEADERS
    from serial_history import SerialHistory
    app=market.create_app(config(tmp_path,[900]),start_feed=False)
    catalog=app.state.catalog
    calls=[]
    async def page(self,symbol,period,month,before,count,depth):
        calls.append((symbol,month))
        catalog.replace({}, {SYMBOL:{"month":f"{(YEAR+10)%100:02d}01"}})
        return [dict(time=100,open=1.,high=2.,low=1.,close=2.,volume=1)],"page"
    monkeypatch.setattr(SerialHistory,"page",page)
    with TestClient(app) as client:
        client.portal.call(catalog.replace,{}, {SYMBOL:{"month":MONTH}})
        response=get(client,900,200,count=1)
        assert response.status_code==503
        assert response.json()["detail"]=="history_identity_unverified"
        assert calls==[(SYMBOL,MONTH)]
        # A conflicting four-digit alias is rejected even if there is a
        # complete live page with the requested boundary.
        client.portal.call(app.state.snapshots.publish,(SYMBOL,900),(
            dict(time=100,open=1.,high=2.,low=1.,close=2.,volume=1),
            dict(time=200,open=1.,high=2.,low=1.,close=2.,volume=1)))
        response=client.get("/v1/history",params=dict(symbol="CZCE.MA"+MONTH,period=900,before=200,count=1),headers=HEADERS)
        assert response.status_code==503
        assert response.json()["detail"]=="history_identity_unverified"
        assert calls==[(SYMBOL,MONTH)]


def test_sdk_candle_discrete_fields_not_coerced():
    class Frame:
        def __init__(self, rows):
            self.rows=rows
        def itertuples(self,index=False):
            return iter(self.rows)
    def row(i, ts):
        return SimpleNamespace(id=i,datetime=ts*1000000000,open=1.,high=2.,low=1.,close=2.,
                               volume=10,open_oi=12.,close_oi=13.)
    first=row(1,100)
    for field,value in (("id",True),("id","2"),("datetime",None),
                        ("datetime",200000000000.5),("volume",True),
                        ("volume","10"),("close",None),("close","2")):
        invalid=row(2,200)
        setattr(invalid,field,value)
        # Reject only the invalid row; keep the authentic preceding SDK bar.
        assert market.convert(Frame([first,invalid])) == market.convert(Frame([first]))
    for value in (True,12.5,"12",None,float("nan"),-1):
        current=row(2,200)
        current.open_oi=value
        bars=market.convert(Frame([first,current]))
        assert len(bars)==2 and "openInterest" not in bars[-1]
        assert bars[-1]["closeInterest"]==13
    assert not market.convert(Frame([row(-1,100)]))
    # NaN leading SDK padding and real session gaps remain supported.
    pad=row(-1,0)
    pad.open=float("nan")
    bars=market.convert(Frame([pad,first,row(2,90000)]))
    assert [b["time"] for b in bars]==[100,90000]


def test_invalidation_after_cold_wait(tmp_path, monkeypatch):
    async def run():
        key = ("DCE.m2701", 900)
        app = market.create_app(market.Config((key,), "x"*32, Path("unused"), tmp_path/"db"),
                                start_feed=False, live_wait=.5)
        store = app.state.snapshots
        original = market.until_disconnect

        async def invalidate_before_response(request, operation):
            asyncio.get_running_loop().call_later(.01, store.publish, key, (
                dict(time=100, open=1., high=2., low=1., close=2., volume=1),))
            result = await original(request, operation)
            store.invalidate(key)
            return result

        monkeypatch.setattr(market, "until_disconnect", invalidate_before_response)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://fixture") as client:
            reply = await client.get("/v1/klines", params=dict(symbol=key[0], period=key[1]),
                                     headers={"X-Qihui-Market-Access":"x"*32})
            assert reply.status_code == 503 and reply.json()["detail"] == "kline_not_ready"
    asyncio.run(run())


def test_delivery_identity_survives_catalog_replacement():
    symbol = "CZCE.MA701"
    catalog = Catalog()
    def replace(month):
        catalog.replace({"CZCE.MA":{}}, {symbol:dict(code=symbol, month=month)})
    def publish(month):
        catalog.quote(symbol, dict(code=symbol, month=month, time="2026-12-07 10:00:00", last=2500.))
    replace("2701")
    publish("2701")
    assert catalog.quotes[symbol]["month"] == "2701"
    replace("3701")
    assert symbol not in catalog.quotes
    publish("2701")
    assert symbol not in catalog.quotes
    publish("3701")
    assert catalog.quotes[symbol]["month"] == "3701"


def test_exact_settlement_source_and_missing_values():
    quote = SimpleNamespace(datetime="2026-12-07 10:00:00", delivery_year=2027, delivery_month=1,
                            last_price=2500., pre_close=2488., open=2480., pre_settlement=2490.,
                            price_tick=1., volume_multiple=10.)
    for settlement in (2490., float("nan")):
        quote.pre_settlement = settlement
        row = exact_row("CZCE.MA701", quote)
        assert row["last"] == 2500. and row["opening"] == 2480.
        if settlement == 2490.:
            assert row["settlement"] == 2490.
        else:
            assert "settlement" not in row


def test_exact_quote_rejects_reused_delivery_identity(tmp_path, monkeypatch):
    async def run():
        # Use the same year window as normalize, without a fixed test date.
        year = market.time.gmtime(market.time.time() + 8 * 3600).tm_year + 1
        month = f"{year % 100:02d}01"
        reused = f"{(year + 10) % 100:02d}01"
        symbol = "CZCE.MA" + month[1:]
        alias = "CZCE.MA" + month
        app = market.create_app(market.Config(((symbol, 900),), "x"*32, Path("unused"), tmp_path/"db"),
                                start_feed=False)
        catalog = app.state.catalog
        def publish(delivery, price):
            catalog.replace({"CZCE.MA":{}}, {symbol:dict(code=symbol,month=delivery,priceTick=1.,volumeMultiple=10.)})
            catalog.quote(symbol,dict(code=symbol,month=delivery,time=f"{year}-01-01 10:00:00",last=price))
        publish(month,2500.)
        headers={"X-Qihui-Market-Access":"x"*32}
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),base_url="http://fixture",headers=headers) as client:
            reply=await client.get("/v1/quote",params={"symbol":alias})
            assert reply.status_code==200 and reply.json()["month"]==month and reply.json()["code"]==alias
            original=market.until_disconnect
            async def rollover(request,operation):
                result=await original(request,operation)
                publish(reused,2600.)
                return result
            with monkeypatch.context() as patch:
                patch.setattr(market,"until_disconnect",rollover)
                reply=await client.get("/v1/quote",params={"symbol":symbol})
                assert reply.status_code==503 and reply.json()["detail"]=="contract_delivery_changed"
            reply=await client.get("/v1/quote",params={"symbol":alias})
            assert reply.status_code==503 and reply.json()["detail"]=="contract_delivery_changed"
            reply=await client.get("/v1/quote",params={"symbol":symbol})
            assert reply.status_code==200 and reply.json()["month"]==reused
    asyncio.run(run())


def test_pending_exact_quote_wakes_on_delivery_rollover(tmp_path):
    async def run():
        symbol="CZCE.MA701"
        app=market.create_app(market.Config(((symbol,900),),"x"*32,Path("unused"),tmp_path/"db"),
                              start_feed=False,sdk_authoritative=True)
        catalog=app.state.catalog
        def replace(month):
            catalog.replace({"CZCE.MA":{}},{symbol:dict(code=symbol,month=month,priceTick=1.,volumeMultiple=10.)})
        replace("2701")
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),base_url="http://fixture",
                headers={"X-Qihui-Market-Access":"x"*32}) as client:
            pending=asyncio.create_task(client.get("/v1/quote",params={"symbol":symbol}))
            async with asyncio.timeout(2):
                while symbol not in catalog.quote_events:
                    assert not pending.done()
                    await asyncio.sleep(.001)
            old=catalog.quote_events[symbol]
            replace("3701")
            reply=await asyncio.wait_for(pending,2)
            assert reply.status_code==503 and reply.json()["detail"]=="contract_delivery_changed"
            assert old.is_set() and symbol not in catalog.quote_seen
            fresh=asyncio.create_task(client.get("/v1/quote",params={"symbol":symbol}))
            async with asyncio.timeout(2):
                while symbol not in catalog.quote_events:
                    assert not fresh.done()
                    await asyncio.sleep(.001)
            assert catalog.quote_events[symbol] is not old
            catalog.quote(symbol,dict(code=symbol,month="2701",time="2026-12-07 10:00:00",last=2500.))
            assert not catalog.quote_events[symbol].is_set()
            catalog.quote(symbol,dict(code=symbol,month="3701",time="2036-12-07 10:00:00",last=2600.))
            reply=await asyncio.wait_for(fresh,2)
            assert reply.status_code==200 and reply.json()["last"]==2600.
    asyncio.run(run())


def test_exact_stream_stops_on_delivery_rollover(tmp_path):
    import json
    async def run():
        symbol="CZCE.MA701"
        app=market.create_app(market.Config(((symbol,900),),"x"*32,Path("unused"),tmp_path/"db"),start_feed=False)
        catalog=app.state.catalog
        def publish(month,price):
            catalog.replace({"CZCE.MA":{}},{symbol:dict(code=symbol,month=month)})
            catalog.quote(symbol,dict(code=symbol,month=month,time="2026-12-07 10:00:00",last=price))
        publish("2701",2500.)
        frames=[]
        async def wrapped(scope,receive,send):
            async def observe(message):
                await send(message)
                if message["type"]=="http.response.body":
                    for line in message.get("body",b"").splitlines():
                        if line.startswith(b"data:"):
                            frames.append(json.loads(line[5:]))
                            if len(frames)==1:
                                publish("3701",2600.)
            await app(scope,receive,observe)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),base_url="http://fixture",
                headers={"X-Qihui-Market-Access":"x"*32}) as client:
            reply=await asyncio.wait_for(client.get("/v1/stream/quote",params={"symbol":symbol}),3)
            assert reply.status_code==200
            assert [(r["month"],r["last"]) for r in frames]==[("2701",2500.)]
    asyncio.run(run())


def test_fractional_delivery_identity_is_not_rounded():
    q=SimpleNamespace(datetime="2026-12-07 10:00:00",delivery_year=2027.5,delivery_month=1,
                      last_price=2500.,price_tick=1.,volume_multiple=10.)
    assert exact_row("CZCE.MA701",q) is None
    q.delivery_year=2027
    q.delivery_month=1.5
    assert exact_row("CZCE.MA701",q) is None


def test_removed_contract_cannot_reenter_cache_from_late_callback():
    symbol = "CZCE.MA701"
    catalog = Catalog()
    meta = dict(code=symbol, month="2701")
    row = dict(meta, time="2026-12-07 10:00:00", last=2500.)
    catalog.replace({}, {symbol: meta})
    catalog.quote(symbol, row)
    catalog.replace({}, {})
    catalog.quote(symbol, row)
    assert symbol not in catalog.quotes
    assert symbol not in catalog.quote_seen
    catalog.replace({}, {symbol: meta})
    assert symbol not in catalog.quotes
    assert symbol not in catalog.quote_seen
    catalog.quote(symbol, row)
    assert catalog.quotes[symbol] == row


def test_initial_quote_readiness_requires_matching_delivery_identity():
    symbol = "CZCE.MA701"
    catalog = Catalog()
    old = dict(code=symbol, month="2701", time="2026-12-07 10:00:00", last=2500.)
    catalog.quote(symbol, old)
    assert symbol in catalog.quote_seen
    catalog.replace({}, {symbol: dict(code=symbol, month="3701")})
    assert symbol not in catalog.quotes
    assert symbol not in catalog.quote_seen
    catalog.quote(symbol, dict(code=symbol, time="2036-12-07 10:00:00", last=2600.))
    assert symbol not in catalog.quotes
    assert symbol not in catalog.quote_seen
    catalog.quote(symbol, dict(old, code="CZCE.MA705", month="3701"))
    assert symbol not in catalog.quote_seen
    fresh = dict(old, month="3701", time="2036-12-07 10:00:00", last=2600.)
    catalog.quote(symbol, fresh)
    assert catalog.quotes[symbol] == fresh
    assert symbol in catalog.quote_seen
