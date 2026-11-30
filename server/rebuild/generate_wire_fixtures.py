"""Generate offline wire fixtures from actual FastAPI routes, never a live SDK session."""
import asyncio
from datetime import datetime, timezone, timedelta
from pathlib import Path
from types import SimpleNamespace
import sys

import httpx
import pandas as pd
from market import Config, create_app, convert, minute_averages
from catalog import exact_row
from options import option_row
from ops.accept_backtest import fixture, validate

async def generate(out):
    out.mkdir(parents=True, exist_ok=True)
    symbol = "CZCE.MA701"
    alias = "CZCE.MA2701"
    key = (symbol, 60)
    access = "x"*32
    app = create_app(Config((key,), access, out/"unused-auth", out/"unused-db"), start_feed=False)
    state = app.state
    tz = timezone(timedelta(hours=8))
    def ts(s):
        return int(datetime.fromisoformat(s).replace(tzinfo=tz).timestamp())
    times = [ts("2026-11-20T14:58"), ts("2026-11-20T14:59"),
             ts("2026-11-20T21:00"), ts("2026-11-20T21:01"),
             ts("2026-11-20T21:02"), ts("2026-11-20T21:03"),
             ts("2026-11-23T09:00"), ts("2026-11-23T09:01")]
    rows = convert(pd.DataFrame([dict(id=i, datetime=t*10**9, open=2500., high=2502.,
                low=2499., close=2501., volume=10+i, open_oi=100+i, close_oi=101+i)
                for i,t in enumerate(times)]))
    assert len(rows)==8
    state.snapshots.publish(key, rows)
    state.snapshots.publish_averages(key, minute_averages(pd.DataFrame(
        {"datetime": [times[2]*10**9, times[7]*10**9], "average":[2500.5,2501.5]})))
    state.catalog.replace({"CZCE.MA":dict(id="CZCE.MA",name="甲醇",exchange="CZCE")},
                          {symbol:dict(code=symbol,month="2701",priceTick=1.,volumeMultiple=10.)})
    q = SimpleNamespace(datetime="2026-11-23 09:01:00",delivery_year=2027,delivery_month=1,
                       last_price=2501.,price_tick=1.,volume_multiple=10.,expired=False,
                       bid_price1=float("nan"),open_interest=100.,pre_open_interest=90.,
                       margin=200.,ins_class="FUTURE",pre_settlement=2490.,open_min_limit_order_volume=2.)
    row = exact_row(symbol,q)
    assert row is not None
    assert row["interest"] == 100. and row["previousInterest"] == 90.
    assert row["referenceMargin"] == 200.
    assert "estimatedFunds" not in row and "estimatedFundFlow" not in row
    state.catalog.quote(symbol,row)
    state.quote_board.publish("CZCE.MA",row)
    opt = option_row(symbol+"P2500",symbol,SimpleNamespace(
        underlying_symbol=symbol,expired=False,option_class="PUT",strike_price=2500.,
        datetime=q.datetime,last_price=35.,price_tick=.5,volume_multiple=10.))
    assert opt is not None and state.option_book.begin(symbol)
    state.option_book.publish(symbol,[opt])
    async def wrapped(scope,receive,send):
        async def observe(message):
            await send(message)
            if message["type"]=="http.response.body" and b"data:" in message.get("body",b""):
                if scope["path"]=="/v1/stream/klines":
                    state.snapshots.invalidate(key)
        await app(scope,receive,observe)
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),
                                 base_url="http://fixture",
                                 headers={"X-Qihui-Market-Access":access}) as client:
        async def save(name,path,params=None):
            r=await asyncio.wait_for(client.get(path,params=params),timeout=10)
            assert r.status_code==200,(path,r.status_code,r.text)
            (out/name).write_bytes(r.content)
            return r
        await save("catalog.json","/v1/catalog")
        await save("contracts.json","/v1/contracts",{"product":"CZCE.MA"})
        await save("main.json","/v1/product-quotes",{"product":"CZCE.MA"})
        await save("quote.json","/v1/quote",{"symbol":alias})
        await save("options.json","/v1/options",{"symbol":symbol})
        await save("option.json","/v1/option-quote",{"symbol":alias+"P2500","underlying":alias})
        await save("live.json","/v1/klines",{"symbol":alias,"period":60,"count":8})
        await save("history.json","/v1/history",{"symbol":alias,"period":60,"count":5,"before":times[5]})
        r=await save("intraday.sse","/v1/stream/klines",
                     {"symbol":alias,"period":60,"count":8,"intraday":"true"})
        assert r.headers["content-type"].startswith("text/event-stream")
        r=await asyncio.wait_for(client.post("/v1/backtest/run",json=fixture()),timeout=30)
        assert r.status_code==200,r.text
        validate(r.json())
        (out/"backtest.json").write_bytes(r.content)
    print("SERVER_WIRE_FIXTURES_OK")

if __name__=="__main__":
    asyncio.run(generate(Path(sys.argv[1]).resolve()))
