"""Public market API regressions. Fixtures never create SDK sessions."""
import asyncio
from pathlib import Path
from types import SimpleNamespace

import httpx
import market
from catalog import Catalog, exact_row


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
