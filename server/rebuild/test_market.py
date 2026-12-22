import asyncio
import sqlite3
import zlib
from pathlib import Path
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient

from market import Config, Snapshots, convert, create_app, normalize

KEY = ("CZCE.MA701", 900)
OTHER = ("GFEX.lc2701", 900)
ACCESS = "x" * 32
HEADERS = {"X-Qihui-Market-Access": ACCESS}


def candle_sse_body_reader():
    """Decode observed ASGI bodies without changing the actual response to HTTPX.

    HTTPX advertises gzip by default. The replay fixture must observe the
    decompressed SSE data to advance the simulated SDK and close the stream.
    One decoder per ASGI response preserves streaming compression state.
    """
    decoder = None

    def read(message):
        nonlocal decoder
        if message["type"] == "http.response.start":
            if dict(message.get("headers", ())).get(b"content-encoding") == b"gzip":
                decoder = zlib.decompressobj(31)
            return b""
        if message["type"] != "http.response.body":
            return b""
        body = message.get("body", b"")
        return decoder.decompress(body) if decoder is not None else body

    return read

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
    assert [b["time"] for b in convert(Frame([row(1,100), row(3,200)]))]==[100,200]
    assert [b["time"] for b in convert(Frame([row(1,100), row(2,100)]))]==[100]
    # Never coerce invalid discrete fields or repair inconsistent prices.
    for field, value in (("id", 2.5), ("volume", 10.5), ("volume", -1),
                         ("high", 1.5), ("low", 1.5)):
        broken = row(2, 200)
        setattr(broken, field, value)
        assert [b["time"] for b in convert(Frame([row(1,100), broken,row(3,300)]))]==[100,300]
    # A real trading-session gap is not a missing SDK row.
    actual = convert(Frame([row(1,100), row(2,90000)]))
    assert [b["time"] for b in actual] == [100,90000]
    assert actual[1]["volume"] == 10

def test_numpy_sdk_conversion_matches_scalar():
    import pandas as pd
    import numpy as np
    from market import _convert_scalar
    n = 1200
    base = pd.DataFrame(dict(
        datetime=np.arange(n,dtype=np.int64)*900_000_000_000+1_800_000_000_000_000_000,
        id=np.arange(n,dtype=np.int64),open=3000.,high=3002.,low=2999.,
        close=3001.,volume=10,open_oi=100.,close_oi=101.))
    assert convert(base) == _convert_scalar(base)
    as_float=base.astype({"datetime":"float64","id":"float64","volume":"float64"})
    assert convert(as_float) == _convert_scalar(as_float)
    for field,value in (("datetime",0),("id",12),("high",2998.),("low",3002.),
                        ("volume",10.5),("open",float("nan")),("close_oi",float("nan")),
                        ("open_oi",1.5),("volume",-1)):
        frame=base.copy()
        if field=="volume" and isinstance(value,float):
            frame[field]=frame[field].astype(float)
        frame.loc[600,field]=value
        assert convert(frame) == _convert_scalar(frame), field
    padded=base.copy()
    padded.loc[0,"datetime"]=0
    assert convert(padded) == _convert_scalar(padded) and len(convert(padded))==n-1
    unusual=base.copy()
    unusual["volume"]=unusual["volume"].astype(str)
    assert convert(unusual) == _convert_scalar(unusual)
    # Preserve integer nanoseconds around a second boundary.
    exact=base.iloc[:2].copy()
    exact["datetime"]=[1_800_000_000_999_999_999,1_800_000_001_000_000_001]
    assert convert(exact)==_convert_scalar(exact)
    assert [row["time"] for row in convert(exact)]==[1800000000,1800000001]


def test_live_wire_preserves_sdk_fields_without_business_filter():
    import pandas as pd
    from market import live_wire_bars
    frame=pd.DataFrame(dict(datetime=[0,1800000000000000000,1800000900000000000],
        id=[-1,1,7],open=[0.,3000.,3000.],high=[0.,2999.,3002.],
        low=[0.,3001.,2999.],close=[0.,3001.,3001.],volume=[0,10,20]))
    bars=live_wire_bars(frame)
    assert len(bars)==2 and bars[0]["high"]==2999. and bars[0]["low"]==3001.
    assert bars[0]["close"]==3001. and bars[1]["volume"]==20
    frame.loc[2,"close"]=3002.
    assert live_wire_bars(frame.iloc[-1:])[0]["close"]==3002.
    frame.loc[2,"close"]=float("nan")
    assert live_wire_bars(frame)==bars[:1]
    frame.loc[1,"high"]=float("inf")
    with pytest.raises(ValueError,match="unencodable_sdk_candle"):
        live_wire_bars(frame)


def test_sdk_tail_wire_transport_keeps_exact_values():
    store=Snapshots([KEY])
    old=(bar(100),bar(200))
    store.publish(KEY,old)
    update=dict(old[-1],close=8.5,high=7.0)
    store.publish_tail(KEY,update,0.0,0.0)
    assert store.rows[KEY]==(old[0],update)
    assert store.frames[KEY] == (2, True)
    # A full source reset is accepted even when its timestamp moves backwards.
    store.publish(KEY,(bar(90),))
    assert store.rows[KEY]==(bar(90),)
    assert store.frames[KEY] == (3, False)
    # An identical authoritative full frame is not filtered by an app comparison.
    store.publish(KEY,(bar(90),))
    assert store.frames[KEY] == (4, False)
    store.invalidate(KEY)
    assert store.frames[KEY] == (5, False)
    store.publish(KEY,(bar(90),))
    assert store.frames[KEY] == (6, False)


def test_locked_tqsdk_single_series_rewrites_forming_bar_and_rollover_only():
    from types import SimpleNamespace
    import numpy as np
    import pandas as pd
    from tqsdk import TqApi
    from market import live_wire_bars

    step = 900_000_000_000
    start = 1_800_000_000_000_000_000
    candles = {
        str(i): dict(datetime=start + i * step, open=3000., high=3002., low=2999.,
                     close=3001., volume=10, open_oi=100., close_oi=101.)
        for i in range(5)
    }
    root = {"last_id": 3, "data": candles}
    template = candles["0"].copy()
    columns = ["datetime", "id", *[key for key in template if key != "datetime"]]
    array = np.empty((4, len(columns)), dtype=np.float64)
    serial = dict(root=[root], array=array, width=4, init=False, default=template,
                  extra_array={}, adj_type=None,
                  chart={"ready": True, "ins_list": "CZCE.MA701", "duration": step})
    sdk = SimpleNamespace(_data=SimpleNamespace(quotes={}))
    frame = pd.DataFrame(array, columns=columns, copy=False)

    def advance():
        TqApi._update_serial_single(sdk, serial)
        return live_wire_bars(frame)

    original = advance()
    assert len(original) == 4
    candles["2"]["open_oi"] = 103.
    candles["3"]["close_oi"] = 105.
    changed = advance()
    assert serial["update_row"] == 3
    assert changed[2]["openInterest"] == 100 and changed[-1]["closeInterest"] == 105
    assert changed[0] == original[0]

    candles["3"]["close_oi"] = 107.
    root["last_id"] = 4
    rolled = advance()
    assert serial["update_row"] == 2
    assert rolled == convert(frame)
    assert rolled[-2]["closeInterest"] == 107
    assert rolled[1]["openInterest"] == 100

    # A newly created subscription can materialize corrections before its
    # rolling updates begin, and must therefore validate the whole window.
    serial["init"] = False
    restored = advance()
    assert restored[1]["openInterest"] == 103


def test_closed_archive_delta_preserves_new_and_corrected_candles():
    from market import closed_archive_delta
    a, b, c, d = (dict(time=n, close=float(n), volume=n) for n in range(1, 5))
    assert closed_archive_delta((), (a, b)) == (a, b)
    assert closed_archive_delta((a, b), (a, b)) == ()
    assert closed_archive_delta((a, b), (a, b, c)) == (c,)
    assert closed_archive_delta((a, b, c), (b, c, d)) == (d,)
    corrected = dict(b, close=20.)
    assert closed_archive_delta((a, b, c), (a, corrected, c)) == (corrected,)
    assert closed_archive_delta((a, b, c), (corrected, c, d)) == (corrected, d)
    assert closed_archive_delta((a, b, c), (b, c)) == ()
    # A failed write leaves the previous successful baseline unchanged.
    assert closed_archive_delta((a, b, c), (corrected, c, d)) == (corrected, d)


def test_archive_writer_retry_order_and_live_responsiveness():
    import asyncio
    import sqlite3
    import threading
    from market import ArchiveWriter

    async def scenario():
        started, release = threading.Event(), threading.Event()
        calls = []
        class SlowArchive:
            def save_many(self, batches):
                calls.extend(batches)
                if len(calls) == 1:
                    started.set()
                    assert release.wait(3)
                    raise sqlite3.OperationalError("busy")

        writer = ArchiveWriter(SlowArchive(), retry_delay=0.001)
        task = asyncio.create_task(writer.run())
        key = ("SHFE.ag2701", 60)
        first = ({"time": 100, "close": 1.0},)
        corrected = ({"time": 100, "close": 2.0},)
        writer.submit(key, first)
        try:
            assert await asyncio.to_thread(started.wait, 2)
            # While disk is blocked, publishing/enqueueing is immediate.
            writer.submit(key, corrected)
            assert writer.health()["pending_rows"] == 2
            assert writer.health()["queued_batches"] == 1
            assert len(calls) == 1
        finally:
            release.set()
            await writer.close(task, timeout=3)
        assert calls == [(key, first), (key, first), (key, corrected)]
        assert writer.health() == dict(queued_batches=0, pending_rows=0,
                                        failures=1, last_error=None)

    asyncio.run(scenario())


def test_archive_writer_reports_unsaved_rows_on_shutdown(caplog):
    import asyncio
    import sqlite3
    from market import ArchiveWriter

    async def scenario():
        class BrokenArchive:
            def save_many(self, batches):
                raise sqlite3.OperationalError("disk failure")

        writer = ArchiveWriter(BrokenArchive(), retry_delay=0.001)
        task = asyncio.create_task(writer.run())
        writer.submit(("SHFE.ag2701", 60), ({"time": 100},))
        await writer.close(task, timeout=0.1)
        assert writer.health()["pending_rows"] == 1
        assert writer.health()["failures"] >= 1
        assert writer.health()["last_error"] == "OperationalError"
        assert "archive_shutdown_pending rows=1" in caplog.text

    asyncio.run(scenario())


def test_archive_writer_batches_existing_work_without_delaying_first_batch(tmp_path):
    from history import Archive
    from market import ArchiveWriter

    async def scenario():
        archive=Archive(tmp_path/"legacy.db",tmp_path/"pilot.db")
        archive.initialize()
        transactions=[]
        class RecordingArchive:
            def save_many(self,batches):
                transactions.append(len(batches))
                archive.save_many(batches)

        writer=ArchiveWriter(RecordingArchive())
        # All available batches should be drained without a timer, but each
        # transaction remains bounded even after a burst of subscriptions.
        for i in range(130):
            writer.submit(KEY,(bar(i+1),))
        writer.submit(KEY,(dict(bar(1),close=1.5),))
        writer.submit(OTHER,(bar(1),))
        task=asyncio.create_task(writer.run())
        await asyncio.wait_for(writer.queue.join(),timeout=5)
        assert transactions==[64,64,4]
        assert writer.pending_rows==0
        rows=archive.read(KEY,200)
        assert len(rows)==130 and rows[0]["close"]==1.5
        assert len(archive.read(OTHER,10))==1
        # One pending item must commit without waiting for a full batch.
        writer.submit(KEY,(bar(131),))
        await asyncio.wait_for(writer.queue.join(),timeout=2)
        assert transactions[-1]==1
        await writer.close(task)
    asyncio.run(scenario())


def test_archive_save_many_rolls_back_all_on_failure(tmp_path):
    from history import Archive
    archive=Archive(tmp_path/"legacy.db",tmp_path/"pilot.db")
    archive.initialize()
    bad=dict(bar(2),close=None)
    with pytest.raises(sqlite3.IntegrityError):
        archive.save_many(((KEY,(bar(1),)),(OTHER,(bad,))))
    assert archive.read(KEY,10)==[]
    assert archive.read(OTHER,10)==[]


def test_market_timings_bounded_and_multisymbol_replay():
    import time
    from market import MarketTimings

    async def run():
        keys = tuple(("SHFE.ag" + str(i), 60) for i in range(64))
        store = Snapshots(keys)
        expected = {}
        for key in keys:
            expected[key] = tuple(bar(i) for i in range(1, 201))
            store.publish(key, expected[key], 0.001, time.monotonic())
        for tick in range(100):
            for key in keys:
                prior = expected[key]
                changed = dict(prior[-1], close=1.0 + tick / 100)
                expected[key] = prior[:-1] + (changed,)
                event = store.events[key]
                store.publish(key, expected[key], 0.002, time.monotonic())
                assert event.is_set()
        assert store.rows == expected
        timing = store.timings.health()
        assert timing["sdk_convert"]["count"] == 6464
        assert timing["sdk_convert"]["sample_count"] == 2048
        assert timing["sdk_convert"]["p95_ms"] == 2.0
        assert timing["sdk_to_asgi"]["count"] == 6464
        assert timing["first_ready"]["count"] == 64
        assert timing["sse_prepare"]["p95_ms"] is None
        metrics = MarketTimings()
        for n in range(1, 101):
            metrics.observe("sse_prepare", n / 1000)
        assert metrics.health()["sse_prepare"]["p95_ms"] == 95.0

    asyncio.run(run())


def test_snapshot_isolation():
    async def run():
        store = Snapshots((KEY, OTHER))
        old = store.events[KEY]
        store.publish(KEY, (bar(100),))
        assert old.is_set()
        store.fail(OTHER, "TestError")
        assert KEY in store.rows and OTHER not in store.rows
        store.publish(KEY, (bar(90),))
        assert store.rows[KEY] == (bar(90),)
        store.reset()
        assert not store.rows
        store.publish(KEY, (bar(80),))
        assert store.rows[KEY] == (bar(80),)
        assert not hasattr(store, "last_time")
        assert not hasattr(store, "latest")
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
        assert local.status_code == 503
        assert client.get(url+"&local=1&ready_only=1",headers=HEADERS).status_code == 503
        assert app.state.subscription_requests.empty()
        history = "/v1/history?symbol=CZCE.MA701&period=900&before=16&count=5"
        assert [x["time"] for x in client.get(history,headers=HEADERS).json()["bars"]] == list(range(11,16))
        partial=client.get(history.replace("before=16","before=2"),headers=HEADERS)
        assert partial.status_code == 200 and partial.json()["history_status"] == "archive_partial"
        assert [x["time"] for x in partial.json()["bars"]] == [1]
        store = app.state.snapshots
        # Use the TestClient portal so all snapshot mutations occur on the ASGI loop.
        client.portal.call(store.publish, KEY, tuple(bar(n) for n in range(1,21)))
        for _ in range(100):
            assert client.get(url,headers=HEADERS).json()["bars"][-1]["time"] == 20
        client.portal.call(store.publish, KEY, tuple(bar(n) for n in range(2,22)))
        live=client.get(url,headers=HEADERS).json()
        assert live["source"] == "live"
        assert live["bars"][-1]["time"] == 21
        assert client.get(url+"&local=1",headers=HEADERS).json() == live
        assert client.get(url+"&local=1&ready_only=1",headers=HEADERS).json() == live
        client.portal.call(store.invalidate, KEY)
        assert client.get(url+"&local=1&ready_only=1",headers=HEADERS).status_code == 503
        assert client.get(url+"&local=1",headers=HEADERS).status_code == 503
        assert client.get(history,headers=HEADERS).status_code == 200
        client.portal.call(store.publish, KEY, tuple(bar(n) for n in range(2,22)))
        status = client.get("/health",headers=HEADERS).json()["kline_cache"]
        assert status["ready"] == 1 and status["sdk_sessions"] == 0
        assert client.get("/v1/stream/klines?symbol=GFEX.lc2701&period=900",headers=HEADERS).status_code == 503

def test_interactive_5000_paged_history(tmp_path):
    # The live SDK serial remains 1200; 16 bounded pages can reach 5000
    # using the existing archive. Neither startup nor API query caps change.
    db = tmp_path / "history.db"
    times = [1700000000 + i * 900 + (i // 20) * 3600 for i in range(5300)]
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE candles(symbol,period,ts,o,h,l,c,v,open_oi,close_oi)")
        conn.executemany("INSERT INTO candles VALUES(?,?,?,?,?,?,?,?,?,?)",
                         [(KEY[0], KEY[1], n, 1, 2, 1, 2, 10, None, None) for n in times])
    app = create_app(Config((KEY,), ACCESS, Path("unused"), db), start_feed=False)
    with TestClient(app) as client:
        client.portal.call(app.state.snapshots.publish, KEY, tuple(bar(t) for t in times[-1200:]))
        live = client.get("/v1/klines", params=dict(symbol=KEY[0], period=KEY[1], count=200), headers=HEADERS)
        assert live.status_code == 200
        actual = [b["time"] for b in live.json()["bars"]]
        assert actual == times[-200:]
        for target in range(500, 5001, 300):
            response = client.get("/v1/history", params=dict(symbol=KEY[0], period=KEY[1],
                before=actual[0], count=300, depth=max(500, target)), headers=HEADERS)
            assert response.status_code == 200, response.text
            body = response.json()
            assert body["symbol"] == KEY[0] and body["period"] == KEY[1]
            older = [b["time"] for b in body["bars"]]
            assert len(older) == 300 and older[-1] < actual[0]
            actual = older + actual
            assert actual == times[-target:]
        assert len(actual) == 5000 and len(set(actual)) == 5000
        wider=client.get("/v1/history", params=dict(symbol=KEY[0], period=KEY[1],
            before=actual[0], count=301, depth=10000), headers=HEADERS)
        assert wider.status_code == 200 and len(wider.json()["bars"]) == 300
        assert wider.json()["history_status"] == "archive_partial"
        assert client.get("/v1/history", params=dict(symbol=KEY[0], period=KEY[1],
            before=actual[0], count=10001, depth=10000), headers=HEADERS).status_code == 422


def test_native_sse_wire_format(tmp_path):
    import json
    import httpx
    async def run(delta):
        app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"unused"),
                         start_feed=False)
        store = app.state.snapshots
        store.publish(KEY, tuple(bar(n) for n in range(1, 21)))
        windows = [tuple(bar(n) for n in range(1, 21))]
        windows.append(windows[0][:-1] + (dict(windows[0][-1], close=3.),))
        windows.append(windows[1][1:] + (bar(21),))
        windows.append(windows[2][:-2] + (dict(windows[2][-2], close=4.), windows[2][-1]))
        windows.append(tuple(bar(n) for n in range(1, 11)))
        sent = 0
        async def wrapped(scope, receive, send):
            read_body = candle_sse_body_reader()
            async def observe(message):
                nonlocal sent
                await send(message)
                if b"data:" in read_body(message):
                    sent += 1
                    if sent < len(windows):
                        store.publish(KEY, windows[sent], tail_only=sent == 1)
                    else:
                        store.invalidate(KEY)
            await app(scope, receive, observe)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),
                                     base_url="http://test") as client:
            response = await asyncio.wait_for(client.get(
                "/v1/stream/klines?symbol=CZCE.MA701&period=900&count=5" + ("&delta=true" if delta else ""),
                headers=HEADERS), timeout=3)
            assert response.status_code == 200
            assert response.headers["content-type"].startswith("text/event-stream")
            frames = [json.loads(line[5:]) for line in response.text.splitlines() if line.startswith("data:")]
            expected = [dict(symbol=KEY[0],period=KEY[1],bars=list(w[-5:])) for w in windows]
            if delta:
                expected[1] = dict(symbol=KEY[0],period=KEY[1],bar=windows[1][-1])
            assert frames == expected
    asyncio.run(run(False))
    asyncio.run(run(True))

def test_sse_minute_metadata_and_average_updates(tmp_path):
    import httpx
    import json
    from datetime import datetime, timezone, timedelta
    from market import intraday_session

    async def run(intraday):
        key=(KEY[0],60)
        app=create_app(Config((key,),ACCESS,Path("unused"),tmp_path/"unused"),
                       start_feed=False)
        store=app.state.snapshots
        tz=timezone(timedelta(hours=8))
        stamps=[int(datetime.fromisoformat(s).replace(tzinfo=tz).timestamp()) for s in
                ("2026-11-20T14:59","2026-11-20T21:00","2026-11-20T21:01")]
        first=tuple(bar(ts) for ts in stamps)
        tail=first[:-1]+(dict(first[-1],close=1.5),)
        rolled=tail+(bar(stamps[-1]+60),)
        store.publish(key,first)
        store.publish_averages(key,{stamps[-1]:1.0})
        sent=0
        async def wrapped(scope,receive,send):
            read_body = candle_sse_body_reader()
            async def observe(message):
                nonlocal sent
                await send(message)
                if b"data:" in read_body(message):
                    sent+=1
                    if sent==1:
                        store.publish(key,tail,tail_only=True)
                    elif sent==2 and intraday:
                        store.publish_averages(key,{stamps[-1]:1.5})
                    elif sent==(3 if intraday else 2):
                        store.publish(key,rolled)
                    else:
                        store.invalidate(key)
            await app(scope,receive,observe)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),
                                     base_url="http://fixture") as client:
            response=await asyncio.wait_for(client.get(
                "/v1/stream/klines?symbol="+key[0]+"&period=60&count=3&delta=true"
                +("&intraday=true" if intraday else ""),headers=HEADERS),timeout=5)
        assert response.status_code==200
        frames=[json.loads(line[5:]) for line in response.text.splitlines() if line.startswith("data:")]
        assert len(frames)==(4 if intraday else 3)
        assert frames[0]["bars"]==list(first)
        assert frames[-1]["bars"]==list(rolled[-3:])
        for frame in frames[:-1]:
            assert all(frame[k]==v for k,v in intraday_session(first).items())
        assert all(frames[-1][k]==v for k,v in intraday_session(rolled[-3:]).items())
        if intraday:
            assert frames[1]["bars"]==list(tail)
            assert frames[2]["bars"]==list(tail)
            assert frames[2]["averages"]==[None,None,1.5]
        else:
            assert frames[1]["bar"]==tail[-1]
            assert "bars" not in frames[1]

    asyncio.run(run(False))
    asyncio.run(run(True))


def test_board_structure_events_do_not_follow_market_ticks():
    from quotes import QuoteBoard
    from catalog import Catalog

    async def run():
        board = QuoteBoard({"DCE.m", "SHFE.ag"})
        catalog = Catalog(on_replace=board.notify_structure)
        first = dict(code="DCE.m2701",month="2701",last=3000.,time="10:00:00")
        structural = board.structure_event
        board.publish("DCE.m",first)
        assert structural.is_set()
        structural = board.structure_event
        # Price/volume changes must notify quote consumers, not the warmer.
        for n in range(1,1001):
            tick = board.event
            board.publish("DCE.m",dict(first,last=3000.+n,volume=n))
            assert tick.is_set()
            assert board.structure_event is structural
            assert not structural.is_set()
        unchanged = board.event
        board.publish("DCE.m",dict(first,last=4000.,volume=1000))
        assert not unchanged.is_set()
        # An identical catalog product set changes neither board contents
        # nor subscriptions. No needless dictionary copies or SSE wakeup.
        rows, revisions = board.rows, board.revisions
        board.configure({"SHFE.ag", "DCE.m"})
        assert board.rows is rows and board.revisions is revisions
        assert board.event is unchanged and not unchanged.is_set()
        assert board.structure_event is structural and not structural.is_set()
        # Discovery arriving after quotes must wake the warmer too.
        catalog.replace({}, {"DCE.m2701":{"month":"2701"}})
        assert structural.is_set()
        structural = board.structure_event
        board.publish("DCE.m",dict(first,code="DCE.m2705",month="2705"))
        assert structural.is_set()
        structural = board.structure_event
        board.publish("DCE.m",None)
        assert structural.is_set()
        structural = board.structure_event
        board.configure({"SHFE.ag"})
        assert structural.is_set()
        structural = board.structure_event
        board.reset()
        assert structural.is_set()

    asyncio.run(run())


def test_quote_board_and_contract_rollover(tmp_path):
    from quotes import board_row, QuoteBoard
    q = SimpleNamespace(datetime="2026-11-30 10:00:00.000000", delivery_year=2027,
                        delivery_month=1,last_price=2500.,pre_settlement=2450.,
                        bid_price1=float("nan"),open_interest=100.,pre_open_interest=90.,margin=200.,
                        ins_class="FUTURE",expired=False)
    row = board_row("CZCE.MA701", q)
    assert row["month"] == "2701" and row["last"] == 2500.
    assert "bid" not in row and row["interest"] == 100. and row["previousInterest"] == 90.
    assert "estimatedFunds" not in row and "estimatedFundFlow" not in row
    app = create_app(Config((KEY,OTHER),ACCESS,Path("unused"),tmp_path/"unused"),
                     start_feed=False)
    with TestClient(app) as client:
        board = app.state.quote_board
        client.portal.call(board.publish,"CZCE.MA",row)
        assert client.get("/v1/main-contracts").status_code == 403
        response = client.get("/v1/main-contracts",headers=HEADERS)
        assert response.json()["CZCE.MA"]["code"] == "CZCE.MA701"
        assert client.get("/v1/product-quotes?product=CZCE.MA",headers=HEADERS).json() == response.json()
        # The SDK is authoritative even when its reported timestamp moves back.
        corrected = dict(row,time="2026-11-29 10:00:00",last=2499.)
        client.portal.call(board.publish,"CZCE.MA",corrected)
        assert client.get("/v1/main-contracts",headers=HEADERS).json()["CZCE.MA"] == corrected
        client.portal.call(board.publish,"CZCE.MA",None)
        assert client.get("/v1/main-contracts",headers=HEADERS).status_code == 503
        new = dict(row,code="CZCE.MA705",month="2705")
        client.portal.call(board.publish,"CZCE.MA",new)
        assert client.get("/v1/main-contracts",headers=HEADERS).json()["CZCE.MA"] == new

def test_preopen_main_identity_survives_quote_reset(tmp_path):
    from quotes import board_row
    from catalog import exact_row
    live = SimpleNamespace(datetime="2026-12-10 15:00:00", delivery_year=2027,
                           delivery_month=1, last_price=2500., expired=False,
                           price_tick=1., volume_multiple=10.)
    cleared = SimpleNamespace(**vars(live))
    cleared.last_price = float("nan")
    cleared.datetime = ""
    identity = dict(code="CZCE.MA701", month="2701", time=None)
    assert board_row("CZCE.MA701", cleared) is None
    assert exact_row("CZCE.MA701", cleared) is None
    assert board_row("CZCE.MA701", cleared, allow_identity_only=True) == identity
    no_last = SimpleNamespace(**vars(cleared))
    no_last.datetime = "2026-12-10 19:50:00"
    assert board_row("CZCE.MA701", no_last, allow_identity_only=True) == dict(identity, time=no_last.datetime)
    invalid = SimpleNamespace(**vars(cleared))
    invalid.delivery_month = 0
    assert board_row("CZCE.MA701", invalid, allow_identity_only=True) is None
    invalid.delivery_month = 1
    invalid.expired = True
    assert board_row("CZCE.MA701", invalid, allow_identity_only=True) is None
    app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"archive"), start_feed=False)
    with TestClient(app) as client:
        board = app.state.quote_board
        client.portal.call(board.publish, "CZCE.MA", board_row("CZCE.MA701", live))
        client.portal.call(board.publish, "CZCE.MA", identity)
        assert client.get("/v1/product-quotes?product=CZCE.MA", headers=HEADERS).json() == {"CZCE.MA": identity}
        recovered = SimpleNamespace(**vars(live))
        recovered.datetime = "2026-12-10 21:00:00"
        recovered.last_price = 2501.
        client.portal.call(board.publish, "CZCE.MA", board_row("CZCE.MA701", recovered, allow_identity_only=True))
        assert client.get("/v1/product-quotes?product=CZCE.MA", headers=HEADERS).json()["CZCE.MA"]["last"] == 2501.
        client.portal.call(board.publish, "CZCE.MA", None)
        assert client.get("/v1/product-quotes?product=CZCE.MA", headers=HEADERS).json() == {}

def test_quote_sse_wire_format(tmp_path):
    import json
    import httpx
    async def run():
        app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"unused"),
                         start_feed=False)
        board = app.state.quote_board
        row = dict(code=KEY[0],last=2500.,month="2701",time="2026-11-30 10:00:00")
        board.publish("CZCE.MA",row)
        sent = asyncio.Event()
        disconnect = asyncio.Event()
        received = False
        chunks = []
        async def receive():
            nonlocal received
            if not received:
                received = True
                return {"type":"http.request","body":b"","more_body":False}
            await disconnect.wait()
            return {"type":"http.disconnect"}
        async def send(message):
            if message["type"] == "http.response.body":
                chunks.append(message.get("body",b""))
                if b"data:" in message.get("body",b""):
                    disconnect.set()
        scope = {"type":"http","asgi":{"version":"3.0","spec_version":"2.3"},
                 "http_version":"1.1","method":"GET","scheme":"http",
                 "path":"/v1/stream/quotes","raw_path":b"/v1/stream/quotes",
                 "query_string":b"","headers":[(b"x-qihui-market-access",ACCESS.encode())],
                 "client":("127.0.0.1",1),"server":("test",80),"root_path":""}
        await asyncio.wait_for(app(scope,receive,send),timeout=3)
        data = next(line[5:] for line in b"".join(chunks).decode().splitlines() if line.startswith("data:"))
        assert json.loads(data) == {"CZCE.MA":row}
    asyncio.run(run())

def test_czce_alias_rejects_old_decade():
    with pytest.raises(ValueError):
        normalize("CZCE.MA1701")

def test_sdk_catalog_uses_async_metadata():
    from catalog import discover
    class Frame:
        def itertuples(self,index=False):
            return iter([SimpleNamespace(instrument_id="MA701",exchange_id="CZCE",
                instrument_name="甲醇701",expired=False,delivery_year=2027,delivery_month=1,
                price_tick=1.,volume_multiple=10.),
                SimpleNamespace(instrument_id="lc2701",exchange_id="GFEX",instrument_name="碳酸锂2701",
                expired=False,delivery_year=2027,delivery_month=1,price_tick=50.,volume_multiple=1.)])
    class SDK:
        async def query_quotes(self,**kwargs):
            assert kwargs["ins_class"] == "FUTURE" and kwargs["expired"] is False
            return [KEY[0],OTHER[0],"CZCE.MA705"]
        async def query_symbol_info(self,symbols):
            assert set(symbols)=={KEY[0],OTHER[0],"CZCE.MA705"}
            return Frame()
    products,contracts=asyncio.run(discover(SDK()))
    assert products["CZCE.MA"]["name"]=="甲醇"
    assert contracts[KEY[0]]["month"]=="2701"
    assert contracts[OTHER[0]]["priceTick"]==50.
    assert set(contracts) == {KEY[0],OTHER[0]}

def test_exact_stream_notifications_isolate_symbols_and_release_readers():
    from catalog import Catalog

    async def run():
        catalog = Catalog()
        assert not hasattr(catalog, "event")
        a, b = KEY[0], OTHER[0]
        ma = dict(code=a, month="2701", priceTick=1.)
        mb = dict(code=b, month="2701", priceTick=50.)
        catalog.replace({}, {a: ma, b: mb})
        with catalog.exact_stream(a), catalog.exact_stream(b):
            ea, eb = catalog.stream_events[a], catalog.stream_events[b]
            qa = dict(code=a, month="2701", time="10:00", last=2500.)
            qb = dict(code=b, month="2701", time="10:00", last=100000.)
            catalog.quote(b, qb)
            assert eb.is_set() and not ea.is_set()
            eb = catalog.stream_events[b]
            catalog.quote(b, qb)
            assert not eb.is_set()
            with catalog.exact_stream(a):
                assert catalog.stream_readers[a] == 2
                catalog.quote(a, qa)
                assert ea.is_set() and not eb.is_set()
            assert catalog.stream_readers[a] == 1
            ea = catalog.stream_events[a]
            # Metadata revisions must still reach the relevant reader.
            catalog.replace({}, {a: dict(ma, priceTick=2.), b: mb})
            assert ea.is_set() and not eb.is_set()
            ea = catalog.stream_events[a]
            # Rollover/removal wakes the reader so the stream can terminate.
            catalog.replace({}, {b: mb})
            assert ea.is_set() and not eb.is_set()
            catalog.reset_quotes()
            assert eb.is_set()
        assert not catalog.stream_events and not catalog.stream_readers

    asyncio.run(run())


def test_catalog_and_exact_quote_http(tmp_path):
    from catalog import exact_row
    app=create_app(Config((KEY,OTHER),ACCESS,Path("unused"),tmp_path/"unused"),start_feed=False)
    with TestClient(app) as client:
        catalog=app.state.catalog
        assert client.get("/v1/catalog",headers=HEADERS).status_code==503
        meta=dict(code=KEY[0],month="2701",priceTick=1.,volumeMultiple=10.)
        client.portal.call(catalog.replace,{"CZCE.MA":{"id":"CZCE.MA","name":"甲醇","exchange":"CZCE"}},
                          {KEY[0]:meta})
        assert client.get("/v1/catalog").status_code==403
        assert client.get("/v1/catalog",headers=HEADERS).json()[0]["name"]=="甲醇"
        assert client.get("/v1/contracts?product=CZCE.MA",headers=HEADERS).json()==[meta]
        url="/v1/quote?symbol=CZCE.MA2701"
        pending=client.get(url,headers=HEADERS)
        assert pending.status_code==200
        assert pending.json()==dict(meta,code="CZCE.MA2701",quoteAvailable=False)
        assert not {"last","bid","ask","time"}.intersection(pending.json())
        q=SimpleNamespace(datetime="2026-11-30 10:00:00",delivery_year=2027,delivery_month=1,
                          last_price=2500.,price_tick=1.,volume_multiple=10.,expired=False,
                          upper_limit=2700.,open_min_limit_order_volume=2.)
        row=exact_row(KEY[0],q)
        assert row["openMinLimitVolume"]==2
        client.portal.call(catalog.quote,KEY[0],row)
        assert client.get(url,headers=HEADERS).json()==dict(meta,**row,quoteAvailable=True) | {"code":"CZCE.MA2701"}
        assert client.get("/v1/quote?symbol=CZCE.MA705",headers=HEADERS).status_code==503
        assert client.get("/v1/contracts?product=CZCE.MA",headers=HEADERS).json()[0]["last"]==2500.
        # A current SDK snapshot can carry an earlier quote timestamp. Do
        # not substitute the previous price; preserve delivery identity.
        current=dict(row,time="2026-11-30 09:59:59",last=2499.)
        client.portal.call(catalog.quote,KEY[0],current)
        assert client.get(url,headers=HEADERS).json()==dict(meta,**current,quoteAvailable=True) | {"code":"CZCE.MA2701"}
        assert client.get("/v1/contracts?product=CZCE.MA",headers=HEADERS).json()[0]["last"]==2499.
        client.portal.call(catalog.quote,KEY[0],dict(current,month="2705",last=9999.))
        client.portal.call(catalog.quote,KEY[0],dict(current,code="CZCE.MA705",last=9999.))
        assert client.get(url,headers=HEADERS).json()["last"]==2499.
        client.portal.call(catalog.reset_quotes)
        assert client.get(url,headers=HEADERS).json()==dict(meta,code="CZCE.MA2701",quoteAvailable=False)

def test_missing_all_metadata_is_not_catalog():
    from catalog import discover
    class Frame:
        def itertuples(self,index=False):
            return iter([])
    class SDK:
        async def query_quotes(self,**kwargs):
            return [KEY[0]]
        async def query_symbol_info(self,symbols):
            return Frame()
    with pytest.raises(RuntimeError,match="incomplete"):
        asyncio.run(discover(SDK()))

def test_dynamic_subscription_never_restarts_or_evicts(tmp_path):
    import httpx
    import queue
    async def run():
        new=("CZCE.MA705",900)
        extra=("CZCE.MA709",900)
        app=create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"unused",capacity=2),
                       start_feed=False)
        store=app.state.snapshots
        cat=app.state.catalog
        cat.replace({"CZCE.MA":{"id":"CZCE.MA","name":"甲醇","exchange":"CZCE"}},
                    {s:{"code":s,"month":"2705"} for s in (KEY[0],new[0],extra[0])})
        store.session()
        store.publish(KEY,tuple(bar(n) for n in range(1,21)))
        requests=app.state.subscription_requests
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                                     base_url="http://test",headers=HEADERS) as client:
            url="/v1/klines?symbol=CZCE.MA705&period=900&count=5"
            tasks=[asyncio.create_task(client.get(url)) for _ in range(10)]
            for _ in range(100):
                if not requests.empty():
                    break
                await asyncio.sleep(.005)
            assert requests.get_nowait()==new
            with pytest.raises(queue.Empty):
                requests.get_nowait()
            assert KEY in store.rows and store.sessions==1
            store.publish(new,tuple(bar(n) for n in range(1,21)))
            assert all(x.status_code==200 for x in await asyncio.gather(*tasks))
            limited=await client.get("/v1/klines?symbol=CZCE.MA709&period=900")
            assert limited.status_code==503 and limited.json()["detail"]=="pilot_capacity_reached"
            assert KEY in store.rows and new in store.rows and store.sessions==1
            assert requests.empty() and extra not in store.keys
    asyncio.run(run())

def test_option_adapter():
    from options import option_row,option_underlying
    q=SimpleNamespace(underlying_symbol="CZCE.MA701",expired=False,option_class="PUT",
                      strike_price=2500.,datetime="2026-11-30 10:00:00",
                      last_price=35.,price_tick=.5,volume_multiple=10.,
                      expire_datetime=1799999999000000000)
    row=option_row("CZCE.MA701P2500","CZCE.MA701",q)
    assert row["side"]=="PUT" and row["last"]==35.
    assert row["expireEpoch"]==1799999999.
    assert option_underlying("CZCE.MA2701P2500")=="CZCE.MA2701"
    assert option_row("CZCE.MA701P2500","CZCE.MA705",q) is None

def test_shared_reader_does_not_allocate_unused_notification_events():
    from unittest.mock import patch
    from catalog import Catalog
    from options import OptionBook
    for book, subscribe in ((Catalog(), "exact_stream"), (OptionBook(), "chain_stream")):
        with getattr(book, subscribe)(KEY[0]):
            existing = book.stream_events[KEY[0]]
            # Only the new reader's reference count changes.
            with patch("asyncio.Event", wraps=asyncio.Event) as factory:
                with getattr(book, subscribe)(KEY[0]):
                    assert book.stream_events[KEY[0]] is existing
                    assert book.stream_readers[KEY[0]] == 2
                factory.assert_not_called()
            assert book.stream_readers[KEY[0]] == 1
        assert not book.stream_events and not book.stream_readers


def test_option_chain_stream_notification_isolation():
    from options import OptionBook

    async def run():
        book=OptionBook()
        a,b=KEY[0],OTHER[0]
        book.begin(a)
        book.begin(b)
        with book.chain_stream(a),book.chain_stream(b):
            ea,eb=book.stream_events[a],book.stream_events[b]
            qb=[dict(code=b+"P100",last=10.)]
            book.publish(b,qb)
            assert eb.is_set() and not ea.is_set()
            eb=book.stream_events[b]
            book.publish(b,qb)
            assert not eb.is_set()
            with book.chain_stream(a):
                assert book.stream_readers[a]==2
                book.publish(a,[dict(code=a+"P2500",last=35.)])
                assert ea.is_set() and not eb.is_set()
            assert book.stream_readers[a]==1
            ea=book.stream_events[a]
            book.fail(a,"fixture")
            assert ea.is_set() and not eb.is_set()
            ea=book.stream_events[a]
            book.reset()
            assert ea.is_set() and eb.is_set()
        assert not book.stream_events and not book.stream_readers

    asyncio.run(run())


def test_synthetic_live_replay_over_sse(tmp_path):
    """Exercise the actual wire encoder with deterministic synthetic data only."""
    import httpx
    import json

    async def run():
        app=create_app(Config((KEY,OTHER),ACCESS,Path("unused"),tmp_path/"unused"),
                       start_feed=False)
        store=app.state.snapshots
        window=tuple(bar(n) for n in range(1,201))
        windows=[(window,False)]
        for tick in range(1,41):
            prior=windows[-1][0]
            if tick%10==0:
                windows.append((prior[1:]+(bar(prior[-1]["time"]+1),),False))
            elif tick%7==0:
                rows=prior[:-2]+(dict(prior[-2],high=3.,close=3.),prior[-1])
                if rows!=prior:
                    windows.append((rows,False))
            else:
                windows.append((prior[:-1]+(dict(prior[-1],high=3.,close=1.+tick/100),),True))
        store.publish(KEY,window)
        store.publish(OTHER,window)
        sent=0
        async def wrapped(scope,receive,send):
            read_body = candle_sse_body_reader()
            async def observe(message):
                nonlocal sent
                await send(message)
                if b"data:" in read_body(message):
                    sent+=1
                    store.publish(OTHER,tuple(bar(n+sent) for n in range(1,201)))
                    if sent<len(windows):
                        rows, tail_only=windows[sent]
                        store.publish(KEY,rows,tail_only=tail_only)
                    else:
                        store.invalidate(KEY)
            await app(scope,receive,observe)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),
                                     base_url="http://fixture") as client:
            response=await asyncio.wait_for(client.get(
                "/v1/stream/klines?symbol=CZCE.MA701&period=900&count=200&delta=true",
                headers=HEADERS),timeout=5)
        assert response.status_code==200
        frames=[json.loads(line[5:]) for line in response.text.splitlines() if line.startswith("data:")]
        assert len(frames)==len(windows)
        current=[]
        for frame,(expected,tail_only) in zip(frames,windows):
            assert ("bar" in frame)==tail_only
            assert frame["symbol"]==KEY[0] and frame["period"]==KEY[1]
            if "bars" in frame:
                current=frame["bars"]
            else:
                assert current[-1]["time"]==frame["bar"]["time"]
                current=current[:-1]+[frame["bar"]]
            assert current==list(expected)
        assert any("bar" in f for f in frames)
        assert sum("bars" in f for f in frames)>=5

    asyncio.run(run())


def test_options_api(tmp_path):
    import httpx
    async def run():
        app=create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"unused"),start_feed=False)
        catalog=app.state.catalog
        catalog.replace({"CZCE.MA":{"id":"CZCE.MA","name":"甲醇","exchange":"CZCE"}},
                        {KEY[0]:{"code":KEY[0],"month":"2701"}})
        book=app.state.option_book
        request_queue=app.state.option_requests
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                                     base_url="http://test",headers=HEADERS) as client:
            task=asyncio.create_task(client.get("/v1/options?symbol=CZCE.MA701"))
            for _ in range(100):
                if not request_queue.empty():
                    break
                await asyncio.sleep(.005)
            assert request_queue.get_nowait()==KEY[0]
            row=dict(code="CZCE.MA701P2500",side="PUT",strike=2500.,time="2026-11-30 10:00:00")
            book.publish(KEY[0],[row])
            assert (await task).json()==[row]
            response=await client.get("/v1/option-quote?symbol=CZCE.MA2701P2500&underlying=CZCE.MA2701")
            assert response.json()==dict(row,code="CZCE.MA2701P2500")
            assert (await client.get("/v1/option-quote?symbol=CZCE.MA705P2500&underlying=CZCE.MA701")).status_code==400
            book.reset()
            assert not book.rows and not book.pending
    asyncio.run(run())

def test_production_option_discovery_without_catalog(tmp_path):
    import httpx
    async def run():
        app=create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"unused"),
                       start_feed=False,sdk_authoritative=True,live_wait=None)
        book=app.state.option_book
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                                      base_url="http://test",headers=HEADERS) as client:
            task=asyncio.create_task(client.get("/v1/options",params={"symbol":KEY[0]}))
            for _ in range(100):
                if not app.state.option_requests.empty(): break
                await asyncio.sleep(.005)
            assert app.state.option_requests.get_nowait()==KEY[0]
            row=dict(code=KEY[0]+"P2500_TEST",side="PUT",strike=2500.)
            book.publish(KEY[0],[row])
            assert (await task).json()==[row]
            response=await client.get("/v1/option-quote",params={"symbol":row["code"],"underlying":KEY[0]})
            assert response.status_code==200 and response.json()==row
    asyncio.run(run())


def test_production_option_admission_unbounded(monkeypatch):
    from options import OptionBook
    monkeypatch.setenv("QIHUI_MARKET_MAX_OPTION_CHAINS", "2")
    monkeypatch.setenv("QIHUI_MARKET_OPTION_MEMORY_RESERVE_MIB", "999999")
    book = OptionBook()
    assert book.capacity is None
    for i in range(5000):
        assert book.begin(f"chain-{i}")
    assert book.begin("chain-0")
    book.reset()
    assert book.begin("new")
    fixture = OptionBook(capacity=2)
    assert fixture.begin("a") and fixture.begin("b")
    assert not fixture.begin("c")


def test_option_chain_third_underlying_api(tmp_path, monkeypatch):
    import httpx
    async def run():
        app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"unused"), start_feed=False)
        roots = ("CZCE.MA701", "CZCE.MA705", "CZCE.MA709")
        app.state.catalog.replace(
            {"CZCE.MA":{"id":"CZCE.MA","name":"甲醇","exchange":"CZCE"}},
            {root:{"code":root,"month":"27"+root[-2:]} for root in roots})
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                                     base_url="http://test", headers=HEADERS) as client:
            for root in roots:
                task = asyncio.create_task(client.get("/v1/options", params={"symbol":root}))
                for _ in range(100):
                    if not app.state.option_requests.empty():
                        break
                    await asyncio.sleep(.005)
                assert app.state.option_requests.get_nowait() == root
                row = dict(code=root+"P2500", side="PUT", strike=2500.)
                app.state.option_book.publish(root, [row])
                response = await task
                assert response.status_code == 200
                assert response.json() == [row]
            assert len(app.state.option_book.pending) == 3
    asyncio.run(run())

def test_pending_option_http_requests_share_scoped_notifications(tmp_path):
    import httpx
    async def run():
        app = create_app(Config((KEY, OTHER), ACCESS, Path("unused"), tmp_path/"unused"),
                         start_feed=False)
        a,b=KEY[0],OTHER[0]
        app.state.catalog.replace({}, {a:{"code":a}, b:{"code":b}})
        book=app.state.option_book
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                                     base_url="http://test", headers=HEADERS) as client:
            tasks=[asyncio.create_task(client.get("/v1/options", params={"symbol":root}))
                   for root in (a,a,b)]
            try:
                for _ in range(100):
                    if book.stream_readers == {a:2,b:1}:
                        break
                    await asyncio.sleep(.005)
                assert book.stream_readers == {a:2,b:1}
                assert not hasattr(book, "event")
                ea,eb=book.stream_events[a],book.stream_events[b]
                row=dict(code=b+"P100",side="PUT",strike=100.)
                book.publish(b,[row])
                assert eb.is_set() and not ea.is_set()
                reply=await tasks[2]
                assert reply.status_code==200 and reply.json()==[row]
                assert book.stream_readers == {a:2}
                assert book.stream_events[a] is ea and not ea.is_set()
                assert not tasks[0].done() and not tasks[1].done()
                tasks[0].cancel()
                with pytest.raises(asyncio.CancelledError):
                    await tasks[0]
                assert book.stream_readers == {a:1}
                assert book.stream_events[a] is ea
                book.fail(a,"fixture",True)
                failed=await tasks[1]
                assert failed.status_code==503
                assert failed.json()["detail"]=="options_unavailable"
                assert not book.stream_readers and not book.stream_events
            finally:
                for task in tasks:
                    if not task.done():
                        task.cancel()
                await asyncio.gather(*tasks,return_exceptions=True)
    asyncio.run(run())


def test_option_sdk_discovery():
    from options import OptionBook,collect_chain
    class Changes:
        async def __aenter__(self):
            return self
        async def __aexit__(self,*args):
            return False
        async def recv(self):
            raise asyncio.CancelledError()
    class SDK:
        async def query_options(self,underlying,expired):
            assert underlying==KEY[0] and expired is False
            return ["CZCE.MA701P2500"]
        async def get_quote_list(self,codes):
            assert codes == ["CZCE.MA701P2500"]
            return [SimpleNamespace(underlying_symbol=KEY[0],expired=False,option_class="PUT",
                                    strike_price=2500.,last_price=30.)]
        def register_update_notify(self,quotes):
            return Changes()
    async def run():
        book=OptionBook()
        book.begin(KEY[0])
        with pytest.raises(asyncio.CancelledError):
            await collect_chain(SDK(),book,KEY[0],lambda fn,*args:fn(*args))
        assert book.rows[KEY[0]][0]["last"]==30.
    asyncio.run(run())

def test_option_sdk_discovery_does_not_require_local_symbol_pattern():
    from options import OptionBook, collect_chain, option_underlying
    # Synthetic SDK fixture: the identifier is opaque to our legacy parser.
    root = "CZCE.RM703"
    code = root + "C2200_TEST"
    assert option_underlying(code) is None
    class Changes:
        async def __aenter__(self): return self
        async def __aexit__(self,*args): return False
        async def recv(self): raise asyncio.CancelledError()
    class SDK:
        async def query_options(self,underlying,expired):
            assert underlying == root and expired is False
            return [code,root+"P2100"]
        async def get_quote_list(self,codes):
            assert codes == [code,root+"P2100"]
            return [SimpleNamespace(underlying_symbol=root,expired=False,
                        option_class="CALL",strike_price=2200.,last_price=20.),
                    SimpleNamespace(underlying_symbol="CZCE.RM705",expired=False,
                        option_class="PUT",strike_price=2100.)]
        def register_update_notify(self,quotes): return Changes()
    async def run():
        book=OptionBook()
        book.begin(root)
        with pytest.raises(asyncio.CancelledError):
            await collect_chain(SDK(),book,root,lambda fn,*args:fn(*args))
        assert len(book.rows[root]) == 1
        assert book.rows[root][0]["code"] == code
        assert book.rows[root][0]["strike"] == 2200.
        assert root not in book.errors
    asyncio.run(run())

def test_large_option_chain_not_truncated():
    from options import OptionBook, collect_chain
    class Changes:
        async def __aenter__(self): return self
        async def __aexit__(self,*args): return False
        async def recv(self): raise asyncio.CancelledError()
    class SDK:
        async def query_options(self,underlying,expired):
            return [f"{underlying}P{i}" for i in range(1000,1600)]
        async def get_quote_list(self,codes):
            return [SimpleNamespace(underlying_symbol=KEY[0],expired=False,
                        option_class="PUT",strike_price=float(c.split("P")[-1])) for c in codes]
        def register_update_notify(self,quotes): return Changes()
    async def run():
        book=OptionBook()
        assert book.begin(KEY[0])
        with pytest.raises(asyncio.CancelledError):
            await collect_chain(SDK(),book,KEY[0],lambda fn,*args:fn(*args))
        assert len(book.rows[KEY[0]])==600
    asyncio.run(run())

def test_archive_isolated_upsert_and_restart(tmp_path):
    from history import Archive
    source=tmp_path/"source.db"
    with sqlite3.connect(source) as conn:
        conn.execute("CREATE TABLE candles(symbol,period,ts,o,h,l,c,v,open_oi,close_oi)")
        conn.executemany("INSERT INTO candles VALUES(?,?,?,?,?,?,?,?,?,?)",
                         [(KEY[0],KEY[1],n,1,2,1,2,10,None,None) for n in range(1,11)])
    original=source.read_bytes()
    pilot=tmp_path/"pilot.db"
    archive=Archive(source,pilot)
    archive.initialize()
    archive.save(KEY,[bar(n) for n in range(8,16)])
    archive.save(KEY,[dict(bar(10),close=3.)])
    again=Archive(source,pilot)
    rows=again.read(KEY,12)
    assert [b["time"] for b in rows]==list(range(4,16))
    assert next(b for b in rows if b["time"]==10)["close"]==3.
    assert source.read_bytes()==original
    with pytest.raises(ValueError):
        Archive(source,source)

def test_history_prefers_complete_sdk_page_without_archive_merge(tmp_path):
    from history import Archive
    archive = Archive(tmp_path/"missing", tmp_path/"pilot")
    archive.initialize()
    archive.save(KEY, [dict(bar(n), close=99.) for n in range(1, 20)])
    app = create_app(Config((KEY,), ACCESS, Path("unused"), archive.source, pilot_archive=archive.pilot),
                     start_feed=False)
    with TestClient(app, headers=HEADERS) as client:
        client.portal.call(app.state.snapshots.publish, KEY, tuple(bar(n) for n in range(10, 21)))
        url = "/v1/history?symbol=CZCE.MA701&period=900&count=5"
        # A whole page with a known boundary comes straight from the SDK.
        direct = client.get(url+"&before=20")
        assert direct.json()["bars"] == [bar(n) for n in range(15,20)]
        # An incomplete SDK page cannot be stitched with archive rows.
        archived = client.get(url+"&before=12")
        assert [b["close"] for b in archived.json()["bars"]] == [99.]*5
        # Exact page-size boundary, absent timestamp inside the window,
        # and after-window requests must retain the original source policy.
        exact = client.get(url+"&before=15")
        assert exact.json()["bars"] == [bar(n) for n in range(10,15)]
        client.portal.call(app.state.snapshots.publish, KEY, tuple(bar(n) for n in range(10,21) if n != 18))
        for before in (18,21):
            fallback = client.get(url+f"&before={before}")
            assert fallback.status_code == 200
            assert [b["close"] for b in fallback.json()["bars"]] == [99.]*5
        assert client.get(url+"&before=19").json()["bars"] == [bar(n) for n in (13,14,15,16,17)]

def test_history_does_not_stitch_nonoverlapping_windows(tmp_path):
    from history import Archive
    source=tmp_path/"source.db"
    initial=Archive(tmp_path/"unused",source)
    initial.initialize()
    initial.save(KEY,[bar(1),bar(2)])
    archive=Archive(source,tmp_path/"pilot.db")
    archive.initialize()
    archive.save(KEY,[bar(10),bar(11)])
    assert [b["time"] for b in archive.read(KEY,5)]==[10,11]
    assert [b["time"] for b in archive.read(KEY,5,10)]==[1,2]
    initial.save(KEY,[bar(20),bar(21)])
    assert [b["time"] for b in archive.read(KEY,5)]==[1,2,20,21]
    # Neither archive may be modified by a read.
    before=source.read_bytes()
    archive.read(KEY,5)
    assert source.read_bytes()==before

def test_ios_favorite_warm_and_interactive_instruments(tmp_path):
    app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"db", capacity=7),
                     start_feed=False, live_wait=.05)
    store = app.state.snapshots
    with TestClient(app, headers=HEADERS) as client:
        client.portal.call(app.state.catalog.replace, {"CZCE.MA": {}}, {KEY[0]: {}})
        warm = "/v1/cache/warm?symbol=CZCE.MA2701&symbol=CZCE.MA701"
        assert client.get(warm + "&symbol=CZCE.MA705").status_code == 503
        assert store.keys == {KEY}
        assert client.get(warm).json() == {"accepted": 1, "pending": 5}
        assert client.get(warm).json()["accepted"] == 0
        book = app.state.option_book
        option = KEY[0] + "P2500"
        client.portal.call(book.begin, KEY[0])
        client.portal.call(book.publish, KEY[0], [{"code": option}])
        def candles(symbol):
            return client.get("/v1/klines", params={"symbol": symbol, "period": 300})
        assert candles(KEY[0] + "P9999").json()["detail"] == "option_not_verified"
        for label, sdk in [("CZCE.MA", "KQ.m@CZCE.MA"), ("CZCE.MA2701P2500", option)]:
            assert candles(label).json()["detail"] == "kline_not_ready"
            assert (sdk, 300) in store.keys
            client.portal.call(store.publish, (sdk, 300), (bar(100),))
            assert candles(label).json() == {"symbol": label, "period": 300, "bars": [bar(100)], "source": "live"}
        assert len(store.keys) == 7

def test_quote_only_demand_and_catalog_product_removal(tmp_path):
    app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"db", capacity=2),
                     start_feed=False)
    new = "CZCE.MA705"
    with TestClient(app, headers=HEADERS) as client:
        client.portal.call(app.state.catalog.replace, {"CZCE.MA": {}}, {KEY[0]: {"month":"2701"}, new: {"month":"2705"}})
        url = "/v1/quote?symbol=CZCE.MA2705"
        assert client.get(url).status_code == 503
        assert app.state.quote_requests.get_nowait() == new
        assert client.get(url).status_code == 503
        assert app.state.quote_requests.empty() and app.state.subscription_requests.empty()
        client.portal.call(app.state.catalog.quote, new, dict(code=new, month="2705", time="10:00:00", last=2500.))
        assert client.get(url).json()["code"] == "CZCE.MA2705"
        board = app.state.quote_board
        client.portal.call(board.configure, {"DCE.m", "CZCE.MA"})
        client.portal.call(board.publish, "DCE.m", dict(code="DCE.m2701", time="10:00:00"))
        assert "DCE.m" in client.get("/v1/product-quotes?product=DCE.m").json()
        client.portal.call(board.configure, {"CZCE.MA"})
        assert "DCE.m" not in board.rows

def test_fresh_install_can_page_independent_wal_without_source_copy(tmp_path):
    from history import Archive
    source = tmp_path / "absent.db"
    archive = Archive(source, tmp_path / "pilot.db")
    archive.initialize()
    archive.save(KEY, [bar(n) for n in range(100, 108)])
    assert [b["time"] for b in archive.read(KEY, 5, 106)] == list(range(101,106))
    assert not source.exists()

def test_first_exact_quote_request_waits_for_original_symbol(tmp_path):
    import httpx
    async def run():
        new = "DCE.m2705"
        app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"db"), start_feed=False)
        app.state.catalog.replace({}, {new: {"month":"2705"}})
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                                     base_url="http://fixture", headers=HEADERS) as client:
            pending = asyncio.create_task(client.get("/v1/quote", params={"symbol": new}))
            async with asyncio.timeout(1):
                while app.state.quote_requests.empty():
                    await asyncio.sleep(.001)
            app.state.catalog.quote(new, dict(code=new, month="2705", time="10:00:00", last=2000))
            assert (await pending).json()["last"] == 2000
    asyncio.run(run())


def test_minute_session_uses_sdk_trading_day():
    from datetime import datetime, timezone, timedelta
    from market import intraday_session
    tz = timezone(timedelta(hours=8))
    def ts(s):
        return int(datetime.fromisoformat(s).replace(tzinfo=tz).timestamp())
    friday = bar(ts("2026-11-20T14:59"))
    night = bar(ts("2026-11-20T21:00"))
    early = bar(ts("2026-11-21T00:01"))
    monday = bar(ts("2026-11-23T09:00"))
    result = intraday_session([friday, night, early, monday])
    assert result == dict(trading_day=ts("2026-11-23T00:00"),
                          session_start=night["time"], session_complete=True)
    assert intraday_session([night, early, monday])["session_complete"] is False
    next_night = bar(ts("2026-11-23T21:00"))
    assert intraday_session([monday, next_night])["session_start"] == next_night["time"]
    assert intraday_session([]) == {}
    assert intraday_session([monday]) == dict(
        trading_day=ts("2026-11-23T00:00"),
        session_start=monday["time"], session_complete=False)


def test_minute_session_boundary_uses_logarithmic_sdk_day_lookups(monkeypatch):
    from tqsdk import datetime as sdk_datetime
    from market import intraday_session
    from datetime import datetime, timezone, timedelta
    tz = timezone(timedelta(hours=8))
    start = int(datetime(2026,11,19,9,tzinfo=tz).timestamp())
    # Synthetic chronological fixture, not exchange session data. Covers
    # evening rollover and weekend mapping with a large same-day suffix.
    rows = [bar(start+i*60) for i in range(10000)]
    native = sdk_datetime._get_trading_day_from_timestamp
    last_day = native(rows[-1]["time"]*10**9)
    expected_start = next(i for i,r in enumerate(rows)
                          if native(r["time"]*10**9) == last_day)
    calls = []
    def counted(timestamp):
        calls.append(timestamp)
        return native(timestamp)
    monkeypatch.setattr(sdk_datetime, "_get_trading_day_from_timestamp", counted)
    assert intraday_session(rows) == dict(
        trading_day=last_day//10**9, session_start=rows[expected_start]["time"],
        session_complete=expected_start>0)
    assert len(calls) <= len(rows).bit_length()+1


def test_official_tick_averages_only():
    import pandas as pd
    from market import minute_averages
    ticks = pd.DataFrame({"datetime": [0, 60_000_000_000, 90_000_000_000,
                                          180_000_000_000, 181_000_000_000],
                          "average": [0., 100., 101., float("nan"), 103.]})
    assert minute_averages(ticks) == {60: 101., 180: 103.}
    assert 120 not in minute_averages(ticks)
    assert minute_averages(ticks.iloc[:0]) == {}


def test_minute_averages_numpy_matches_reference():
    import numpy as np
    import pandas as pd
    from market import minute_averages, _minute_averages_grouped

    rng = np.random.default_rng(123)
    n = 10000
    for dtype in ("int64", "float64"):
        ticks = pd.DataFrame({
            "datetime": (1800000000000000000 +
                         np.arange(n, dtype=np.int64)*500000000).astype(dtype),
            "average": 3000 + rng.normal(size=n),
        })
        ticks.loc[0, "datetime"] = 0
        ticks.loc[100, "average"] = np.nan
        ticks.loc[119, "average"] = -1
        ticks.loc[240, "average"] = np.inf
        for frame in (ticks, ticks.iloc[:0], ticks.iloc[-1:],
                      ticks.iloc[1:], ticks.iloc[::-1], ticks.iloc[:100]):
            assert minute_averages(frame) == _minute_averages_grouped(frame)
        for seed in range(100):
            frame = ticks.sample(n=100, random_state=seed)
            assert minute_averages(frame) == _minute_averages_grouped(frame)
        corrected = ticks.copy()
        corrected.loc[n-2, "average"] = 3001.
        corrected.loc[n-1, "average"] = np.nan
        assert minute_averages(corrected) == _minute_averages_grouped(corrected)


def test_tick_average_subscription_only_for_intraday_view(tmp_path):
    import asyncio
    import httpx
    import json
    async def run():
        key = (KEY[0], 60)
        app = create_app(Config((key,), ACCESS, Path("unused"), tmp_path/"unused"), start_feed=False)
        store = app.state.snapshots
        rows = tuple(bar(n * 60) for n in range(1, 8))
        async def wrapped(scope, receive, send):
            read_body = candle_sse_body_reader()
            async def observe(message):
                await send(message)
                if b"data:" in read_body(message):
                    store.invalidate(key)
            await app(scope, receive, observe)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped), base_url="http://test") as client:
            base = "/v1/stream/klines?symbol="+key[0]+"&period=60&count=5"
            store.publish(key, rows)
            plain = await asyncio.wait_for(client.get(base, headers=HEADERS), timeout=3)
            assert plain.status_code == 200
            frame = json.loads(next(l[5:] for l in plain.text.splitlines() if l.startswith("data:")))
            assert "averages" not in frame
            assert app.state.average_requests.empty()
            store.publish(key, rows)
            store.publish_averages(key, {rows[-1]["time"]: 123.})
            intraday = await asyncio.wait_for(client.get(base+"&intraday=true", headers=HEADERS), timeout=3)
            assert intraday.status_code == 200
            frame = json.loads(next(l[5:] for l in intraday.text.splitlines() if l.startswith("data:")))
            assert frame["averages"] == [None, None, None, None, 123.]
            assert app.state.average_requests.get_nowait() == key
            assert app.state.average_requests.empty()
            bad = await client.get(base.replace("period=60","period=300")+"&intraday=true", headers=HEADERS)
            assert bad.status_code == 400
    asyncio.run(run())


def test_production_capacity_config_and_interactive_reserve(tmp_path, monkeypatch):
    import httpx
    for key, value in {
        "QIHUI_REBUILD_KEYS": '[["CZCE.MA701",900]]',
        "QIHUI_MARKET_ACCESS_KEY": ACCESS,
        "TQ_AUTH_FILE": str(tmp_path/"auth"),
        "QIHUI_REBUILD_ARCHIVE": str(tmp_path/"source"),
        "QIHUI_REBUILD_PILOT_ARCHIVE": str(tmp_path/"dest"),
        "QIHUI_MARKET_MAX_LIVE_SERIES": "640",
        "QIHUI_MARKET_WARM_LIMIT": "128",
        "QIHUI_REBUILD_HISTORY_AUTH_FILE": str(tmp_path/"legacy-paid-auth"),
        "QIHUI_REBUILD_SERIAL_HISTORY": "0",
    }.items():
        monkeypatch.setenv(key,value)
    cfg = Config.from_env()
    from market import OWNER_PREWARM_EXCLUDED_PRODUCTS
    assert cfg.prewarm_excluded_products == OWNER_PREWARM_EXCLUDED_PRODUCTS
    assert cfg.capacity is None and cfg.warm_limit is None
    assert not hasattr(cfg, "history_auth") and cfg.serial_history is True
    assert cfg.auth == tmp_path/"auth"
    monkeypatch.setenv("QIHUI_MARKET_MAX_LIVE_SERIES","1")
    assert Config.from_env().capacity is None
    async def run():
        # Exercise the former hard ceiling with distinct verified contracts.
        symbols = [f"DCE.m{2700+i:04d}" for i in range(1, 151)]
        keys = tuple((s,900) for s in symbols[:128])
        app = create_app(Config(keys, ACCESS, Path("unused"), tmp_path/"db",
                                capacity=640, warm_limit=128),start_feed=False)
        store = app.state.snapshots
        app.state.catalog.replace({"DCE.m": {}}, {s: {} for s in symbols})
        for k in keys:
            store.publish(k,(bar(100),))
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                                     base_url="http://fixture",headers=HEADERS) as client:
            warm = await client.get("/v1/cache/warm",params={"symbol":symbols[128]})
            assert warm.json()["accepted"] == 0 and len(store.keys) == 128
            for symbol in symbols[128:]:
                task = asyncio.create_task(client.get("/v1/klines",params={"symbol":symbol,"period":1800}))
                async with asyncio.timeout(1):
                    while app.state.subscription_requests.empty():
                        await asyncio.sleep(.001)
                k=app.state.subscription_requests.get_nowait()
                assert k==(symbol,1800)
                store.publish(k,(bar(200),))
                response=await task
                assert response.status_code==200 and response.json()["symbol"]==symbol
            h=(await client.get("/health")).json()["kline_cache"]
            assert h["tracked"]==150 and h["ready"]==150 and h["max_live_series"]==640 and h["warm_ceiling"]==128
    asyncio.run(run())


def test_all_main_warm_three_periods_and_capacity():
    from market import main_warm_batch, verified_main_codes, MAIN_WARM_PERIODS
    # 89 distinct product identifiers; no real SDK connection.
    codes = ["DCE."+chr(97+i//26)+chr(97+i%26)+"2701" for i in range(89)]
    products = {s[:-4]: {"code": s} for s in codes}
    board = SimpleNamespace(rows=products)
    catalog = SimpleNamespace(contracts={s:{} for s in codes})
    tracked = {(codes[0],p) for p in MAIN_WARM_PERIODS}
    tracked.add(("SHFE.rb2705",1800))
    admitted = set()
    added = []
    def register(k):
        assert k not in tracked
        tracked.add(k)
        added.append(k)
    verified = verified_main_codes(board, catalog)
    assert verified == frozenset(codes)
    assert MAIN_WARM_PERIODS == (1800, 900, 86400)
    assert main_warm_batch(verified,tracked,admitted,register,1024,534)==264
    assert all(p==1800 for _,p in added[:88])
    for _ in range(100):
        main_warm_batch(verified,tracked,admitted,register,1024,534)
    assert admitted == {(s,p) for s in codes for p in MAIN_WARM_PERIODS}
    assert len(tracked)==268
    assert len(added)==264
    assert main_warm_batch(verified,tracked,admitted,register,1024,534)==0
    assert len(tracked)<1024
    # Unverified quote must not create a subscription.
    board.rows["CZCE.fake"]={"code":"CZCE.FAKE701"}
    assert verified_main_codes(board, catalog) == verified
    assert main_warm_batch(verified_main_codes(board,catalog),tracked,set(),register,1024,534)==0
    assert ("CZCE.FAKE701",1800) not in tracked


def test_all_main_mode_reserves_warm_budget(tmp_path):
    app = create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"source",
                            capacity=1024,warm_limit=534,warm_all_main=True),start_feed=False)
    with TestClient(app,headers=HEADERS) as client:
        client.portal.call(app.state.catalog.replace,{"CZCE.MA":{}},{KEY[0]:{}})
        assert client.get("/v1/cache/warm",params={"symbol":KEY[0]}).json()["accepted"]==0
        assert app.state.snapshots.keys=={KEY}
        h=client.get("/health").json()["kline_cache"]
        assert h["max_live_series"]==1024 and h["warm_ceiling"]==534 and h["warm_all_main"] is True


def test_authoritative_gateway_accepts_more_than_legacy_client_batch_limits(tmp_path):
    # Production uses no fixed 16-symbol warmup or 48-product quote limit.
    from market import WARM_PERIODS
    products = ["DCE." + chr(97+i//26) + chr(97+i%26) for i in range(49)]
    symbols = [p + "2701" for p in products]
    app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"db"),
                     start_feed=False, live_wait=None, sdk_authoritative=True)
    with TestClient(app, headers=HEADERS) as client:
        board = app.state.quote_board
        client.portal.call(board.configure, products)
        for p, symbol in zip(products, symbols):
            client.portal.call(board.publish, p, dict(code=symbol, month="2701", time="10:00:00", last=2000.))
        quotes = client.get("/v1/product-quotes", params=[("product", p) for p in products])
        assert quotes.status_code == 200 and set(quotes.json()) == set(products)
        warm = [("symbol", s) for s in symbols]
        first = client.get("/v1/cache/warm", params=warm)
        assert first.status_code == 200 and first.json()["accepted"] == len(symbols)
        assert {(s, p) for s in symbols for p in WARM_PERIODS} <= app.state.snapshots.keys
        assert client.get("/v1/cache/warm", params=warm).json()["accepted"] == 0
        assert len(app.state.snapshots.keys) == 1 + len(symbols)*len(WARM_PERIODS)

def test_ranking_uses_official_date_range_not_one_year_limit(tmp_path, monkeypatch):
    from datetime import date
    from ranking import RankingService
    calls=[]
    async def get(self,symbol,kind,selected,*,delivery=None):
        assert delivery == "2701"
        calls.append((symbol,kind,selected))
        return {"symbol":symbol,"kind":kind,"date":None,"rows":[]}
    monkeypatch.setattr(RankingService,"get",get)
    app=create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"unused"),start_feed=False)
    with TestClient(app) as client:
        client.portal.call(app.state.catalog.replace,{}, {KEY[0]:{"month":"2701"}})
        for day in ("2020-07-20","2024-01-02"):
            response=client.get("/v1/ranking",params={"symbol":KEY[0],"kind":"LONG","day":day},headers=HEADERS)
            assert response.status_code==200
            assert response.json()["rows"]==[]
        assert calls==[(KEY[0],"LONG",date(2020,7,20)),(KEY[0],"LONG",date(2024,1,2))]
        for day in ("2020-07-19","2099-01-01"):
            response=client.get("/v1/ranking",params={"symbol":KEY[0],"kind":"LONG","day":day},headers=HEADERS)
            assert response.status_code==400
            assert response.json()["detail"]=="invalid_ranking_date"
        assert len(calls)==2


def test_pinned_sdk_batch_change_semantics():
    from tqsdk import TqApi
    account, positions, fills, quote = object(), object(), object(), object()
    calls = []
    diffs = []
    changed = set()
    def check(obj, *, diffs, key):
        calls.append(obj)
        assert key == []
        return obj in changed
    api = SimpleNamespace(_loop=SimpleNamespace(is_running=lambda: False), _sync_diffs=diffs,
             _is_obj_changing=check)
    batch = [account, positions, fills]
    for active in (set(), {account}, {positions}, {fills}):
        changed.clear()
        changed.update(active)
        calls.clear()
        assert TqApi.is_changing(api, batch) == bool(active)
        expected = batch if not active else batch[:batch.index(next(iter(active)))+1]
        assert calls == expected
    changed.clear()
    changed.add(quote)
    calls.clear()
    assert TqApi.is_changing(api, [quote])
    assert calls == [quote]
    calls.clear()
    assert not TqApi.is_changing(api, [])
    assert calls == []


@pytest.mark.parametrize("direction", ["BUY", "SELL"])
def test_pinned_sdk_scenario_uses_buy_margin_rate_for_both_directions(direction):
    """Real SDK scenario engine; quote and rate lookup fixtures, no broker session."""
    from tqsdk.scenario import TqScenario
    symbol = "DCE.m2701"
    account = object()
    quote = dict(instrument_id=symbol, exchange_id="DCE", product_id="m",
                 ins_class="FUTURE", datetime="2026-12-07 10:00:00.000000",
                 last_price=3000., pre_settlement=3000., ask_price1=3000.,
                 bid_price1=3000., price_tick=1., volume_multiple=10,
                 margin=2400., commission=2.)
    calls = []
    def get_quote(code):
        assert code == symbol
        return quote
    def rate(quote, direction, account):
        calls.append((direction, account))
        # Deliberately asymmetric broker-rate fixture, not live broker data.
        return .1 if direction == "BUY" else .12
    def forbidden(*args, **kwargs):
        raise AssertionError("scenario must not call live insert_order")
    api = SimpleNamespace(get_quote=get_quote, _get_margin_rate=rate,
                          insert_order=forbidden)
    with TqScenario(api, account=account, init_balance=100000.) as scenario:
        assert scenario.scenario_get_account().margin == 0.
        order = scenario.scenario_insert_order(symbol, direction, "OPEN", 1, 3000.)
        assert order.status == "FINISHED" and order.volume_left == 0
        assert scenario.scenario_get_account().margin == pytest.approx(3000.)
    assert calls == [("BUY", account)]


def test_option_chain_preserves_sdk_request_order_and_sorts_display_once():
    from options import OptionBook, collect_chain
    root=KEY[0]
    source=[root+"P3000",root+"C2500",root+"P2500",root+"P3000",root+"C2000"]
    unique=[source[0],source[1],source[2],source[4]]
    class Changes:
        async def __aenter__(self): return self
        async def __aexit__(self,*args): return False
        async def recv(self): raise asyncio.CancelledError()
    class SDK:
        async def query_options(self,underlying,expired):
            assert underlying==root and expired is False
            return source
        async def get_quote_list(self,codes):
            assert codes==unique
            return [SimpleNamespace(underlying_symbol=root,expired=False,
                       option_class="CALL" if code[len(root)]=="C" else "PUT",
                       strike_price=float(code[len(root)+1:]),last_price=float(i+1))
                    for i,code in enumerate(codes)]
        def register_update_notify(self,quotes):
            assert len(quotes)==4
            return Changes()
    async def run():
        book=OptionBook()
        book.begin(root)
        with pytest.raises(asyncio.CancelledError):
            await collect_chain(SDK(),book,root,lambda fn,*args:fn(*args))
        rows=book.rows[root]
        assert [(r["code"],r["last"]) for r in rows]==[
            (root+"C2000",4.),(root+"C2500",2.),(root+"P2500",3.),(root+"P3000",1.)]
    asyncio.run(run())


def test_catalog_replace_preserves_delivery_readiness_and_stream_events():
    from catalog import Catalog
    catalog=Catalog()
    match, mismatch, empty, removed, rolled = ("DCE.m2701", "CZCE.MA701", "SHFE.au2702", "INE.sc2701", "CZCE.SR701")
    def row(code, month):
        return dict(code=code, month=month, last=3000)
    # Quotes may be published before the directory becomes authoritative.
    catalog.quote(match, row(match,"2701"))
    catalog.quote(mismatch, row(mismatch,"1701"))
    catalog.quote(empty,None)
    catalog.quote(removed,row(removed,"2701"))
    catalog.quote(rolled,row(rolled,"1701"))
    first={code: row(code, month) for code,month in [
        (match,"2701"),(mismatch,"2701"),(empty,"2702"),(removed,"2701"),(rolled,"1701")
    ]}
    with catalog.exact_stream(mismatch), catalog.exact_stream(rolled):
        mismatch_event=catalog.stream_events[mismatch]
        catalog.replace({},first)
        assert mismatch_event.is_set()
        assert catalog.quote_seen=={match,empty,removed,rolled}
        assert set(catalog.quotes)=={match,removed,rolled}
        assert catalog.quotes[match]==row(match,"2701")
        # Preserve readiness for an unchanged SDK None quote; invalidate
        # readiness and wake original waiters on a removed/reused identity.
        removed_event=catalog.quote_events[removed]=asyncio.Event()
        rolled_event=catalog.quote_events[rolled]=asyncio.Event()
        stable_event=catalog.quote_events[match]=asyncio.Event()
        rolled_stream=catalog.stream_events[rolled]
        second={code:meta for code,meta in first.items() if code!=removed}
        second[rolled]=row(rolled,"2701")
        catalog.replace({},second)
        assert catalog.quote_seen=={match,empty}
        assert catalog.quotes=={match:row(match,"2701")}
        assert removed_event.is_set() and rolled_event.is_set()
        assert not stable_event.is_set()
        assert catalog.quote_events=={match:stable_event}
        assert rolled_stream.is_set()
    assert not catalog.stream_readers and not catalog.stream_events


@pytest.mark.parametrize("kind",["ranking","greeks"])
def test_auxiliary_http_disconnect_abandons_queued_sdk_query(tmp_path,monkeypatch,kind):
    import httpx
    from ranking import RankingService
    from option_greeks import OptionGreeksService

    async def exercise():
        entered=asyncio.Event()
        cancelled=asyncio.Event()
        calls=[]
        service_type=RankingService if kind=="ranking" else OptionGreeksService
        original=service_type.get
        def unexpected_load(*args):
            calls.append(args)
            raise AssertionError("Disconnected queued query entered SDK")
        async def blocked(self,*args,**kwargs):
            # Hold the existing shared auxiliary session lock, so the real
            # service's native queue/cancellation path is exercised.
            async with self.lock:
                task=asyncio.create_task(original(self,*args,**kwargs))
                try:
                    async with asyncio.timeout(2):
                        while not self.pending or not self.waiters:
                            await asyncio.sleep(.001)
                    entered.set()
                    return await task
                finally:
                    if not task.done():
                        task.cancel()
                    await asyncio.gather(task,return_exceptions=True)
                    assert not self.pending and not self.waiters and not self.running
                    cancelled.set()
        monkeypatch.setattr(service_type,"_load",unexpected_load)
        monkeypatch.setattr(service_type,"get",blocked)
        app=create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"unused"),start_feed=False)
        app.state.catalog.replace({}, {KEY[0]:{"month":"2701"}})
        app.state.option_book.begin(KEY[0])
        app.state.option_book.publish(KEY[0],[{"code":KEY[0]+"P2000","side":"PUT"}])
        async def wrapped(scope,receive,send):
            first=True
            async def disconnect_after_queue():
                nonlocal first
                if first:
                    first=False
                    return await receive()
                await entered.wait()
                return {"type":"http.disconnect"}
            await app(scope,disconnect_after_queue,send)
        async with app.router.lifespan_context(app):
            async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),
                                         base_url="http://test",headers=HEADERS) as client:
                path="/v1/ranking" if kind=="ranking" else "/v1/option-greeks"
                params={"symbol":KEY[0],"kind":"LONG"} if kind=="ranking" else {"symbol":KEY[0],"side":"PUT"}
                response=await asyncio.wait_for(client.get(path,params=params),5)
                assert response.status_code==499 and response.json()["detail"]=="client_disconnected"
                assert cancelled.is_set()
                assert not calls
    asyncio.run(exercise())


@pytest.mark.parametrize("kind",["ranking","greeks"])
@pytest.mark.parametrize("replacement",[{}, {KEY[0]:{"month":"3701"}}])
def test_auxiliary_rejects_directory_identity_changed_during_query(tmp_path,monkeypatch,kind,replacement):
    from ranking import RankingService
    from option_greeks import OptionGreeksService
    app=create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"unused"),start_feed=False)
    service=RankingService if kind=="ranking" else OptionGreeksService
    seen=[]
    async def query(self,*args,delivery=None):
        seen.append(delivery)
        app.state.catalog.replace({},replacement)
        return {"symbol":KEY[0],"rows":[] if kind=="ranking" else {}}
    monkeypatch.setattr(service,"get",query)
    with TestClient(app) as client:
        client.portal.call(app.state.catalog.replace,{}, {KEY[0]:{"month":"2701"}})
        client.portal.call(app.state.option_book.begin,KEY[0])
        client.portal.call(app.state.option_book.publish,KEY[0],[{"code":KEY[0]+"P2000","side":"PUT"}])
        path="/v1/ranking" if kind=="ranking" else "/v1/option-greeks"
        params={"symbol":KEY[0],"kind":"LONG"} if kind=="ranking" else {"symbol":KEY[0],"side":"PUT"}
        response=client.get(path,params=params,headers=HEADERS)
        assert seen==["2701"]
        assert response.status_code==503 and response.json()["detail"]=="contract_delivery_changed"

@pytest.mark.parametrize("warm", [True, False])
def test_sse_startup_waiter_only_for_cold_snapshot(tmp_path, monkeypatch, warm):
    import json
    import httpx
    import market

    async def run():
        app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"unused"),
                         start_feed=False)
        store = app.state.snapshots
        rows = tuple(bar(n) for n in range(1, 21))
        if warm:
            store.publish(KEY, rows)
        original = market.until_disconnect
        entered = asyncio.Event()
        calls = []
        async def traced(request, operation):
            calls.append(1)
            entered.set()
            return await original(request, operation)
        monkeypatch.setattr(market, "until_disconnect", traced)

        async def wrapped(scope, receive, send):
            read_body = candle_sse_body_reader()
            async def observe(message):
                await send(message)
                if b"data:" in read_body(message):
                    store.invalidate(KEY)
            await app(scope, receive, observe)

        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),
                                     base_url="http://fixture") as client:
            task = asyncio.create_task(client.get(
                "/v1/stream/klines", params=dict(symbol=KEY[0], period=KEY[1], count=5),
                headers=HEADERS))
            try:
                if not warm:
                    await asyncio.wait_for(entered.wait(), timeout=3)
                    store.publish(KEY, rows)
                response = await asyncio.wait_for(task, timeout=3)
            finally:
                if not task.done():
                    task.cancel()
                    await asyncio.gather(task, return_exceptions=True)
        assert response.status_code == 200
        assert response.headers["content-type"].startswith("text/event-stream")
        frames = [json.loads(line[5:]) for line in response.text.splitlines()
                  if line.startswith("data:")]
        assert frames == [dict(symbol=KEY[0], period=KEY[1], bars=list(rows[-5:]))]
        assert len(calls) == (0 if warm else 1)

    asyncio.run(run())

def test_offline_gateway_benchmark_contract(capsys):
    """Keep the standalone ASGI benchmark executable with the pinned gateway stack.

    Sample size and subprocess timeout belong only to this offline test.
    CI timing is informational, never a latency pass/fail threshold.
    """
    import json
    import math
    import subprocess
    import sys

    root = Path(__file__).resolve().parents[2]
    result = subprocess.run(
        [sys.executable, str(root/"benchmarks/kline_gateway.py"), "--samples", "20"],
        cwd=root, capture_output=True, text=True, timeout=90,
    )
    assert result.returncode == 0, result.stdout + result.stderr
    records = [json.loads(line) for line in result.stdout.splitlines()
               if line.startswith("{")]
    assert records[0]["scope"] == "offline_synthetic"
    measurements = records[1:]
    periods = (60,180,300,600,900,1800,3600,7200,86400,604800)
    expected = {(kind, period, None, None)
                for kind in ("warm_http", "live_history") for period in periods}
    expected |= {(kind, 900, count, delta)
                 for kind in ("sse_first_frame", "sse_tail_update")
                 for count in (200,1200) for delta in (False,True)}
    assert len(measurements) == len(expected)
    assert {(m["test"], m["period"], m.get("count"), m.get("delta"))
            for m in measurements} == expected
    for m in measurements:
        assert m["n"] == 20
        for key in ("p50_ms","p95_ms","cpu_ms","rss_kib","body_bytes"):
            assert math.isfinite(m[key]) and m[key] >= 0
        assert m["p95_ms"] >= m["p50_ms"]
        assert m["body_bytes"] > 0
    # Make the actual measured samples available in the existing CI log.
    # No extra workflow, SDK connection, proxy, or production service.
    with capsys.disabled():
        print("\nOFFLINE_GATEWAY_BENCHMARK_BEGIN\n"+result.stdout+
              "OFFLINE_GATEWAY_BENCHMARK_END", flush=True)


@pytest.mark.parametrize("encoding", ["identity", "gzip"])
@pytest.mark.parametrize("depth", [1500, 3000])
def test_fixed_window_first_frame_waits_for_sdk_depth_not_cached_row_count(tmp_path, depth, encoding):
    import json
    import httpx
    async def run():
        app=create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"unused"),
                       start_feed=False,sdk_authoritative=True)
        store=app.state.snapshots
        cached=tuple(bar(n) for n in range(1,201))
        # Complete native depth request, short actual contract history.
        complete=tuple(bar(n) for n in range(1,251))
        store.publish(KEY,cached,source_depth=200)
        emitted=[]
        async def wrapped(scope,receive,send):
            read_body = candle_sse_body_reader()
            async def observe(message):
                if b"data:" in read_body(message):
                    emitted.append(message["body"])
                    store.invalidate(KEY)
                await send(message)
            await app(scope,receive,observe)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),
                                     base_url="http://fixture") as client:
            task=asyncio.create_task(client.get(
                "/v1/stream/klines?symbol="+KEY[0]+"&period="+str(KEY[1])+"&count="+str(depth)+"&delta=true",
                headers={**HEADERS, "Accept-Encoding": encoding}))
            async with asyncio.timeout(2):
                while app.state.subscription_requests.empty():
                    await asyncio.sleep(.001)
            assert app.state.subscription_requests.get_nowait()==(KEY,depth)
            assert not emitted and not task.done()
            store.publish(KEY,cached,source_depth=200)
            await asyncio.sleep(.02)
            assert not emitted and not task.done()
            store.publish(KEY,complete,source_depth=depth)
            response=await asyncio.wait_for(task,3)
            assert response.status_code==200
            assert response.headers.get("content-encoding") == ("gzip" if encoding == "gzip" else None)
            frames=[json.loads(line[5:]) for line in response.text.splitlines() if line.startswith("data:")]
            assert len(frames)==1 and frames[0]["bars"]==list(complete)
    asyncio.run(run())


@pytest.mark.parametrize("encoding", ["identity", "gzip"])
@pytest.mark.parametrize("depth", [1500, 3000])
def test_fixed_window_stream_has_one_init_and_ordered_tail_and_rollover_events(tmp_path, depth, encoding):
    import json
    import httpx
    async def run():
        app=create_app(Config((KEY,),ACCESS,Path("unused"),tmp_path/"unused"),
                       start_feed=False,sdk_authoritative=True)
        store=app.state.snapshots
        initial=tuple(bar(n) for n in range(1,depth+1))
        tick=dict(initial[-1],close=1.5)
        confirmed=dict(tick,close=1.75)
        opened=bar(depth+1)
        rolled=initial[1:-1]+(confirmed,opened)
        store.publish(KEY,initial,source_depth=depth)
        sent=0
        async def wrapped(scope,receive,send):
            read_body = candle_sse_body_reader()
            async def observe(message):
                nonlocal sent
                await send(message)
                if b"data:" in read_body(message):
                    sent+=1
                    if sent==1:
                        store.publish_tail(KEY,tick,0.,0.)
                    elif sent==2:
                        store.publish(KEY,rolled,source_depth=depth)
                    elif sent==4:
                        store.invalidate(KEY)
            await app(scope,receive,observe)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),
                                     base_url="http://fixture") as client:
            response=await asyncio.wait_for(client.get(
                "/v1/stream/klines?symbol="+KEY[0]+"&period="+str(KEY[1])+"&count="+str(depth)+"&delta=true",
                headers={**HEADERS, "Accept-Encoding": encoding}),timeout=5)
        assert response.status_code==200
        assert response.headers.get("content-encoding") == ("gzip" if encoding == "gzip" else None)
        frames=[json.loads(line[5:]) for line in response.text.splitlines() if line.startswith("data:")]
        assert len(frames)==4
        assert frames[0]["bars"]==list(initial)
        assert all("bars" not in f for f in frames[1:])
        assert [f["bar"] for f in frames[1:]]==[tick,confirmed,opened]
        assert all(f["symbol"]==KEY[0] and f["period"]==KEY[1] for f in frames)
        # Apply the same protocol as the single existing client transport
        # snapshot; values must equal the actual SDK rolling window.
        actual=frames[0]["bars"]
        for f in frames[1:]:
            row=f["bar"]
            if row["time"]==actual[-1]["time"]:
                actual[-1]=row
            else:
                actual.append(row)
                actual=actual[-depth:]
        assert actual==list(rolled)
    asyncio.run(run())


@pytest.mark.parametrize("initially_ready", [True, False])
def test_sdk_kline_ready_without_candle_notification(initially_ready):
    """The owner loop observes ready even on a wait_update timeout."""
    from market import wait_kline_ready, resolve_kline_ready

    async def run():
        serial = object()
        ready = initially_ready
        pending = {}

        class SDK:
            def is_serial_ready(self, obj):
                assert obj is serial
                return ready

        api = SDK()
        task = asyncio.create_task(wait_kline_ready(api, serial, pending))
        await asyncio.sleep(0)
        try:
            if initially_ready:
                assert task.done() and not pending
            else:
                assert len(pending) == 1 and not task.done()
                resolve_kline_ready(api, pending)
                assert len(pending) == 1 and not task.done()
                # No notification at all; SDK state changes in its owner loop.
                ready = True
                resolve_kline_ready(api, pending)
            await asyncio.wait_for(task, 1)
            assert not pending
        finally:
            if not task.done():
                task.cancel()
                await asyncio.gather(task, return_exceptions=True)
    asyncio.run(run())


def test_sdk_kline_ready_wait_cancellation_closes_notification():
    from market import wait_kline_ready, resolve_kline_ready

    async def run():
        pending = {}

        class SDK:
            def is_serial_ready(self, obj):
                return False

        api = SDK()
        task = asyncio.create_task(wait_kline_ready(api, object(), pending))
        await asyncio.sleep(0)
        assert len(pending) == 1
        task.cancel()
        with pytest.raises(asyncio.CancelledError):
            await task
        resolve_kline_ready(api, pending)
        assert not pending

    asyncio.run(run())


def test_owner_market_prewarm_selection_matches_visibility_and_keeps_direct_request(tmp_path):
    import re
    from market import OWNER_PREWARM_EXCLUDED_PRODUCTS, MAIN_WARM_PERIODS, WARM_PERIODS, main_warm_batch
    from quotes import product_for
    # User's 89-product catalog, 18:42; 20 hidden + four indices display-only.
    product_codes = """CFFEX.IC CFFEX.IF CFFEX.IH CFFEX.IM CFFEX.T CFFEX.TF CFFEX.TL CFFEX.TS
    CZCE.AP CZCE.CF CZCE.CJ CZCE.CY CZCE.FG CZCE.JR CZCE.MA CZCE.OI CZCE.PF CZCE.PK CZCE.PL
    CZCE.PM CZCE.PR CZCE.PX CZCE.RI CZCE.RM CZCE.RS CZCE.SA CZCE.SF CZCE.SH CZCE.SM CZCE.SO
    CZCE.SR CZCE.TA CZCE.UR CZCE.WH CZCE.ZC
    DCE.a DCE.b DCE.bb DCE.bz DCE.c DCE.cs DCE.eb DCE.eg DCE.fb DCE.i DCE.j DCE.jd DCE.jm
    DCE.l DCE.lg DCE.lh DCE.m DCE.p DCE.pg DCE.pp DCE.rr DCE.v DCE.y
    GFEX.lc GFEX.li GFEX.pd GFEX.ps GFEX.pt GFEX.si
    INE.bc INE.ec INE.lu INE.nr INE.sc
    SHFE.ad SHFE.ag SHFE.al SHFE.ao SHFE.au SHFE.br SHFE.bu SHFE.cu SHFE.fu SHFE.hc SHFE.ni
    SHFE.op SHFE.pb SHFE.rb SHFE.ru SHFE.sn SHFE.sp SHFE.ss SHFE.wr SHFE.zn""".split()
    hidden = {
        "CFFEX.T", "CFFEX.TF", "CFFEX.TL", "CFFEX.TS",
        "CZCE.CY", "CZCE.JR", "CZCE.PF", "CZCE.PM", "CZCE.RI", "CZCE.WH", "CZCE.ZC",
        "DCE.bb", "DCE.fb", "DCE.lg", "DCE.rr",
        "GFEX.pd", "GFEX.pt", "SHFE.ad", "SHFE.op", "SHFE.wr",
    }
    display_only = {"CFFEX.IC", "CFFEX.IF", "CFFEX.IH", "CFFEX.IM"}
    assert len(set(product_codes)) == 89
    assert len(hidden) == 20 and len(set(product_codes) - hidden) == 69
    assert OWNER_PREWARM_EXCLUDED_PRODUCTS == hidden | display_only
    swift = (Path(__file__).resolve().parents[2]/"App/Models/FuturesInstrument.swift").read_text()
    actual_hidden = set(re.findall(r'"([A-Za-z]+\.[A-Za-z]+)"', swift.split("private static let hiddenMarketProducts: Set<String> = [",1)[1].split("]",1)[0]))
    actual_display_only = set(re.findall(r'"([A-Za-z]+\.[A-Za-z]+)"', swift.split("hiddenMarketProducts.union([",1)[1].split("]",1)[0]))
    assert actual_hidden == hidden and actual_display_only == display_only
    codes = [p + ("701" if p.startswith("CZCE.") else "2701") for p in product_codes]
    tracked, admitted = set(), set()
    assert main_warm_batch(codes, tracked, admitted, tracked.add, None, None, OWNER_PREWARM_EXCLUDED_PRODUCTS) == 195
    assert len(admitted) == 195 == len(tracked)
    assert {product_for(s) for s,p in tracked} == set(product_codes) - OWNER_PREWARM_EXCLUDED_PRODUCTS
    assert all({p for s,p in tracked if s==code} == set(MAIN_WARM_PERIODS) for code in codes if product_for(code) not in OWNER_PREWARM_EXCLUDED_PRODUCTS)
    assert main_warm_batch(codes, tracked, admitted, tracked.add, None, None, OWNER_PREWARM_EXCLUDED_PRODUCTS) == 0

    # The user-owned filter must never remove actual catalog records or
    # prevent explicitly requested K-lines, including non-prewarmed shares.
    app = create_app(Config((KEY,), ACCESS, Path("unused"), tmp_path/"db",
                        prewarm_excluded_products=OWNER_PREWARM_EXCLUDED_PRODUCTS),
                     start_feed=False, live_wait=.01, sdk_authoritative=True)
    with TestClient(app, headers=HEADERS) as client:
        rows = {p:{"id":p,"name":p,"exchange":p.split(".")[0]} for p in product_codes}
        client.portal.call(app.state.catalog.replace, rows, {s:{} for s in codes})
        assert len(client.get("/v1/catalog").json()) == 89
        for p in MAIN_WARM_PERIODS:
            app.state.snapshots.add(("DCE.m2701", p))
        prior = len(app.state.snapshots.keys)
        warm = client.get("/v1/cache/warm", params=[("symbol", "CFFEX.IF2701"),("symbol","CZCE.CY701"),("symbol","DCE.m2701")])
        assert warm.json()["accepted"] == 1
        assert len(app.state.snapshots.keys) == prior + 2
        assert client.get("/v1/cache/warm", params={"symbol":"DCE.m2701"}).json()["accepted"] == 0
        assert WARM_PERIODS == (1800, 300, 3600, 900, 86400)
        assert {(s,p) for s,p in app.state.snapshots.keys if s=="DCE.m2701"} == {("DCE.m2701",p) for p in WARM_PERIODS}
        # Fixed-delivery favorites receive all five original periods: no main-only filter.
        fixed = client.get("/v1/cache/warm", params={"symbol":"DCE.v2705"})
        assert fixed.json()["accepted"] == 1
        assert {(s,p) for s,p in app.state.snapshots.keys if s=="DCE.v2705"} == {("DCE.v2705",p) for p in WARM_PERIODS}
        # Non-favorite main with only base periods can still explicitly request 5m.
        app.state.snapshots.add(("DCE.p2701", 900))
        direct = client.get("/v1/klines", params={"symbol":"DCE.p2701","period":300,"count":200})
        assert direct.json()["detail"] == "kline_not_ready"
        assert ("DCE.p2701",300) in app.state.snapshots.keys
        client.portal.call(app.state.snapshots.publish,("DCE.p2701",300),(bar(200),))
        assert client.get("/v1/klines", params={"symbol":"DCE.p2701","period":300,"count":200}).status_code == 200
        for code in ["CFFEX.IF2701","CZCE.CY701"]:
            assert not any(s==code for s,p in app.state.snapshots.keys)
            url="/v1/klines"
            params={"symbol":code,"period":900,"count":200}
            assert client.get(url,params=params).json()["detail"] == "kline_not_ready"
            assert (code,900) in app.state.snapshots.keys
            client.portal.call(app.state.snapshots.publish,(code,900),(bar(200),))
            assert client.get(url,params=params).status_code == 200
