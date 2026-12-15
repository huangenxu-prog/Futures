"""Regression tests for the opt-in quote stream and finite HTTP compression."""
import asyncio
import json
from pathlib import Path

from fastapi.testclient import TestClient
from market import Config, create_app

KEY = ("CZCE.MA701", 900)
OTHER = ("GFEX.lc2701", 900)
ACCESS = "x" * 32
HEADERS = {"X-Qihui-Market-Access": ACCESS}

def test_quote_delta_wire_and_legacy_reconnect(tmp_path):
    async def run():
        app = create_app(Config((KEY, OTHER), ACCESS, Path("unused"), tmp_path/"archive"), start_feed=False)
        board = app.state.quote_board
        ma, lc = "CZCE.MA", "GFEX.lc"
        a = dict(code=KEY[0], month="2701", time="2026-12-10 10:00:00", last=2500.)
        b = dict(code=OTHER[0], month="2701", time="2026-12-10 10:00:00", last=85000.)
        a1, a2 = dict(a, last=2501.), dict(a, last=2502.)
        b1 = dict(b, last=85001.)
        rolled = dict(a, code="CZCE.MA705", month="2705", last=2600.)
        board.publish(ma, a)
        board.publish(lc, b)

        async def collect(delta, actions, product=None):
            frames = []
            disconnect = asyncio.Event()
            received = False
            response_headers = {}
            async def receive():
                nonlocal received
                if not received:
                    received = True
                    return {"type":"http.request","body":b"","more_body":False}
                await disconnect.wait()
                return {"type":"http.disconnect"}
            async def send(message):
                if message["type"] == "http.response.start":
                    assert message["status"] == 200
                    response_headers.update(message["headers"])
                if message["type"] != "http.response.body":
                    return
                for line in message.get("body", b"").splitlines():
                    if line.startswith(b"data:"):
                        frames.append(json.loads(line[5:]))
                        if len(frames) <= len(actions):
                            actions[len(frames)-1]()
                        else:
                            disconnect.set()
            path = "/v1/stream/quotes"
            from urllib.parse import urlencode
            params = [("delta", "true")] if delta else []
            if product is not None:
                params.extend(("product", p) for p in product)
            scope = {"type":"http","asgi":{"version":"3.0","spec_version":"2.3"},
                     "http_version":"1.1","method":"GET","scheme":"http",
                     "path":path,"raw_path":path.encode(),"query_string":urlencode(params).encode(),
                     "headers":[(b"x-qihui-market-access",ACCESS.encode()),(b"accept-encoding",b"gzip")],
                     "client":("127.0.0.1",1),"server":("test",80),"root_path":""}
            await asyncio.wait_for(app(scope,receive,send), timeout=3)
            assert b"content-encoding" not in response_headers
            return frames

        def both():
            board.publish(ma, a2)
            board.publish(lc, b1)
        frames = await collect(True, [
            lambda: board.publish(ma, a1),
            both,
            lambda: board.publish(ma, None),
            board.reset,
            lambda: board.publish(ma, rolled),
        ])
        expected = [
            dict(snapshot=True, rows={ma:a, lc:b}, removed=[]),
            dict(snapshot=False, rows={ma:a1}, removed=[]),
            dict(snapshot=False, rows={ma:a2, lc:b1}, removed=[]),
            dict(snapshot=False, rows={}, removed=[ma]),
            dict(snapshot=False, rows={}, removed=[lc]),
            dict(snapshot=False, rows={ma:rolled}, removed=[]),
        ]
        assert frames == expected
        # New subscriptions always start with a complete current image.
        assert await collect(True, []) == [dict(snapshot=True, rows={ma:rolled}, removed=[])]
        # Old clients still receive a complete dictionary, including after removal.
        assert await collect(False, [lambda: board.publish(lc,b), lambda: board.configure({lc})]) == [
            {ma:rolled}, {ma:rolled,lc:b}, {lc:b}]
        assert set(board.revisions) == {lc}
        board.configure({ma,lc})
        board.publish(ma,a)
        def unrelated_then_selected():
            board.publish(lc,b1)
            # Let the event loop consume the unrelated update first.
            asyncio.get_running_loop().call_later(.02, board.publish, ma, a1)
        assert await collect(True, [unrelated_then_selected, lambda: board.publish(ma,None)], [ma]) == [
            dict(snapshot=True, rows={ma:a}, removed=[]),
            dict(snapshot=False, rows={ma:a1}, removed=[]),
            dict(snapshot=False, rows={}, removed=[ma])]
        assert await collect(True, [], [ma]) == [dict(snapshot=True, rows={}, removed=[])]
        assert await collect(True, [], [lc]) == [dict(snapshot=True, rows={lc:b1}, removed=[])]
        assert await collect(True, [], [lc,ma]) == [dict(snapshot=True, rows={lc:b1}, removed=[])]
    asyncio.run(run())

def test_finite_candle_pages_use_negotiated_gzip(tmp_path):
    app = create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"archive"),start_feed=False)
    bars = tuple(dict(time=n,open=1.,high=2.,low=1.,close=2.,volume=10) for n in range(1,201))
    with TestClient(app) as client:
        client.portal.call(app.state.snapshots.publish, KEY, bars)
        for path in (
            "/v1/klines?symbol=CZCE.MA701&period=900&count=200",
            "/v1/history?symbol=CZCE.MA701&period=900&before=180&count=100",
        ):
            raw = client.get(path,headers={**HEADERS,"Accept-Encoding":"identity"})
            compressed = client.get(path,headers={**HEADERS,"Accept-Encoding":"gzip"})
            assert raw.status_code == compressed.status_code == 200
            assert "content-encoding" not in raw.headers
            assert compressed.headers["content-encoding"] == "gzip"
            assert "accept-encoding" in compressed.headers["vary"].lower()
            assert compressed.json() == raw.json()
            assert int(compressed.headers["content-length"]) < len(raw.content)
            assert client.get(path,headers={"Accept-Encoding":"gzip"}).status_code == 403


def test_sdk_status_and_schedule_are_display_fields_only():
    from types import SimpleNamespace as NS
    from quotes import board_row, trading_status_ref
    quote=NS(delivery_year=2027,delivery_month=1,datetime="2026-12-15 15:00:00",last_price=3000.,
             trading_time=NS(day=[["09:00:00","10:15:00"],["10:30:00","11:30:00"]],night=[["21:00:00","26:30:00"]]))
    status=NS(trade_status="NOTRADING")
    first=board_row("SHFE.rb2701",quote,status=status)
    assert first["tradeStatus"]=="NOTRADING" and first["tradingTime"]["night"]==[["21:00:00","26:30:00"]]
    status.trade_status="CONTINOUS"
    second=board_row("SHFE.rb2701",quote,status=status)
    assert second["tradeStatus"]=="CONTINOUS" and second["last"]==first["last"]==3000.
    assert trading_status_ref(NS(get_trading_status=lambda s:status),"SHFE.rb2701") is status
    assert trading_status_ref(NS(),"SHFE.rb2701") is None
    assert "tradeStatus" not in board_row("SHFE.rb2701",quote)
