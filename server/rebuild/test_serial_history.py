import asyncio
import json
import sqlite3
from datetime import datetime, timedelta

import pandas as pd
import pytest
import tqsdk
from fastapi.testclient import TestClient

from market import Config, convert, create_app
from serial_history import CHINA, VerifiedWindows, current_live_bars, identity_for, month_end_exclusive
from test_market import ACCESS, HEADERS

YEAR=datetime.now(CHINA).year+1
SYMBOL=f"CZCE.MA{YEAR%10}01"
MONTH=f"{YEAR%100:02d}01"
DELIVERY=(YEAR,1)
IDENTITY=f"{SYMBOL}@{YEAR}-01"

def frame(times, start_id=0):
    return pd.DataFrame([
        dict(id=start_id+i,datetime=int(ts)*10**9,open=3200.,high=3204.,
             low=3198.,close=3202.,volume=10)
        for i,ts in enumerate(times)
    ])

def tape(period, current_count, old_count=0):
    current_start=int(datetime(YEAR-1,1,19,tzinfo=CHINA).timestamp())
    old_start=int(datetime(YEAR-11,1,19,tzinfo=CHINA).timestamp())
    # These are synthetic SDK fixtures, not actual exchange sessions. The
    # counts reproduce the real 2026-12-06 observation; timestamps stay in
    # the proper decade and preserve ordering/identity.
    recent=[current_start+i*period for i in range(current_count)]
    old=[old_start+i*period for i in range(old_count)]
    return frame(old+recent),recent

def mock_sdk(monkeypatch, frames, *, wrong_year=False, fail=False):
    calls=[]
    class SDK:
        def __init__(self, **kwargs):
            calls.append(("open",))
        def query_symbol_info(self, symbol):
            return pd.DataFrame([dict(instrument_id=symbol,expired=False,
                delivery_year=YEAR-10 if wrong_year else YEAR,delivery_month=1,
                expire_datetime=month_end_exclusive(YEAR,1)-86400)])
        def get_kline_serial(self,symbol,duration_seconds,data_length):
            calls.append((symbol,duration_seconds,data_length))
            if fail:
                raise RuntimeError("fixture SDK unavailable")
            return frames[duration_seconds].tail(data_length)
        def is_serial_ready(self, frame):
            return True
        def close(self):
            calls.append(("close",))
    monkeypatch.setattr(tqsdk,"TqApi",SDK)
    monkeypatch.setattr(tqsdk,"TqAuth",lambda *args:None)
    return calls

def config(tmp_path, periods):
    auth=tmp_path/"auth.json"
    auth.write_text(json.dumps(dict(username="fixture",password="fixture")))
    return Config(tuple((SYMBOL,p) for p in periods),ACCESS,auth,tmp_path/"legacy.db",
                  pilot_archive=tmp_path/"pilot.db",serial_history=True)

def setup_client(app,client,frames):
    app.state.catalog.replace({}, {SYMBOL:{"month":MONTH}})
    for period,serial in frames.items():
        bars=current_live_bars(SYMBOL,serial.tail(1200),convert)
        client.portal.call(app.state.snapshots.publish,(SYMBOL,period),bars)

def get(client,period,before,count=300,depth=5000):
    return client.get("/v1/history",params=dict(symbol=SYMBOL,period=period,
        before=before,count=count,depth=depth),headers=HEADERS)

def test_reused_code_partial_daily_and_intraday_cache(tmp_path,monkeypatch):
    day,days=tape(86400,214,244)
    minute,minutes=tape(900,4859,141)
    cfg=config(tmp_path,[86400,900])
    calls=mock_sdk(monkeypatch,{86400:day,900:minute})
    # Contaminate the old archive intentionally; it must neither be trusted
    # nor rewritten by the new path.
    with sqlite3.connect(cfg.archive) as conn:
        conn.execute("CREATE TABLE candles(symbol,period,ts,o,h,l,c,v,open_oi,close_oi)")
        conn.executemany("INSERT INTO candles VALUES(?,?,?,?,?,?,?,?,?,?)",
            [(SYMBOL,86400,int(t)//10**9,1,2,1,2,10,None,None)
             for t in day["datetime"].iloc[:244]])
    app=create_app(cfg,start_feed=False)
    with TestClient(app) as client:
        setup_client(app,client,{86400:day,900:minute})
        first=client.get("/v1/klines",params=dict(symbol=SYMBOL,period=86400,count=200),
                         headers=HEADERS).json()
        assert [b["time"] for b in first["bars"]]==days[-200:]
        daily=get(client,86400,days[-200]).json()
        assert [b["time"] for b in daily["bars"]]==days[:14]
        assert daily["history_status"]=="source_window_start"
        end=get(client,86400,days[0]).json()
        assert end["bars"]==[] and end["history_status"]=="source_window_start"
        # Full 4859 bars including startup; successive 300 pages followed by
        # a 159-bar final page (200 + 15*300 + 159).
        actual=minutes[-200:]
        for _ in range(16):
            response=get(client,900,actual[0])
            assert response.status_code==200,response.text
            body=response.json()
            older=[b["time"] for b in body["bars"]]
            assert older and older[-1]<actual[0]
            actual=older+actual
        assert actual==minutes and body["history_status"]=="source_window_start"
        assert get(client,900,actual[0]).json()["bars"]==[]
        # The approved adaptive path requests only the actual first page
        # depth, then grows from exact verified boundaries to the explicit depth.
        assert [c[2] for c in calls if len(c)==3 and c[1]==86400]==[500]
        assert [c[2] for c in calls if len(c)==3 and c[1]==900]==list(range(1400,5001,300))
        assert calls.count(("open",))==calls.count(("close",))==14
    with sqlite3.connect(cfg.archive) as conn:
        assert conn.execute("SELECT count(*) FROM candles").fetchone()[0]==244
    with sqlite3.connect(str(cfg.pilot_archive)+".serial-v1.sqlite3") as conn:
        assert conn.execute("SELECT count(*) FROM serial_bars WHERE identity=? AND period=86400",
                            (IDENTITY,)).fetchone()[0]==213
        assert conn.execute("SELECT min(ts) FROM serial_bars WHERE identity=? AND period=86400",
                            (IDENTITY,)).fetchone()[0]==days[0]
    # New process reads the durable verified archive, without opening SDK.
    app=create_app(cfg,start_feed=False)
    with TestClient(app) as client:
        setup_client(app,client,{86400:day,900:minute})
        assert [b["time"] for b in get(client,86400,days[-200]).json()["bars"]]==days[:14]
    assert calls.count(("open",))==14

def test_full_5000_and_rolling_boundary(tmp_path,monkeypatch):
    serial,times=tape(300,5000)
    cfg=config(tmp_path,[300])
    calls=mock_sdk(monkeypatch,{300:serial})
    app=create_app(cfg,start_feed=False)
    with TestClient(app) as client:
        setup_client(app,client,{300:serial})
        actual=times[-200:]
        for _ in range(16):
            response=get(client,300,actual[0])
            assert response.status_code==200,response.text
            actual=[b["time"] for b in response.json()["bars"]]+actual
        assert actual==times
        end=get(client,300,times[0]).json()
        assert end["bars"]==[] and end["history_status"]=="rolling_window_limit"
    assert [c[2] for c in calls if len(c)==3]==list(range(1400,5001,300))

@pytest.mark.parametrize("wrong_year,fail",[(True,False),(False,True)])
def test_failure_is_not_end_or_unverified_archive(tmp_path,monkeypatch,wrong_year,fail):
    serial,times=tape(86400,214,244)
    cfg=config(tmp_path,[86400])
    calls=mock_sdk(monkeypatch,{86400:serial},wrong_year=wrong_year,fail=fail)
    app=create_app(cfg,start_feed=False)
    with TestClient(app) as client:
        setup_client(app,client,{86400:serial})
        response=get(client,86400,times[-200])
        assert response.status_code==503
        assert response.json()["detail"] in ("serial_history_unverified","serial_history_unavailable")
    assert calls.count(("open",))==calls.count(("close",))==1
    with sqlite3.connect(str(cfg.pilot_archive)+".serial-v1.sqlite3") as conn:
        assert conn.execute("SELECT count(*) FROM serial_bars").fetchone()[0]==0

def test_old_epoch_is_removed_before_sdk_validation():
    serial,times=tape(86400,214,244)
    # An ID discontinuity does not authorize fabricating or rejecting otherwise
    # authentic rows; the delivery epoch still excludes the older contract.
    serial.loc[:243,"id"]-=10000
    expected=current_live_bars(SYMBOL,serial,convert)
    assert [b["time"] for b in expected]==times
    serial.loc[250,"id"]+=3
    assert current_live_bars(SYMBOL,serial,convert)==expected
    assert identity_for(SYMBOL,MONTH)[0]==IDENTITY
    with pytest.raises(ValueError):
        identity_for(SYMBOL,f"{(YEAR-10)%100:02d}01")


@pytest.mark.parametrize("period,current_count,old_count",[
    (300,5000,0),(900,4859,141),(1800,2536,2464),
    (3600,1481,1931),(86400,214,244)
])
@pytest.mark.parametrize("product",["MA","SR"])
def test_observed_two_contract_decade_counts(period,current_count,old_count,product):
    serial,times=tape(period,current_count,old_count)
    symbol=f"CZCE.{product}{YEAR%10}01"
    result=current_live_bars(symbol,serial,convert)
    assert [b["time"] for b in result]==times

def test_serial_history_native_depth_and_concurrent_demands(tmp_path):
    import threading
    from serial_history import SerialHistory, MAX_DEPTH
    assert MAX_DEPTH == 10000
    async def exercise():
        history=SerialHistory(tmp_path/"unused",tmp_path/"windows",lambda x:x)
        history.cache.initialize()
        barrier=threading.Barrier(2)
        calls=[]
        def load(symbol,period,month,requested):
            calls.append((period,requested))
            barrier.wait(timeout=3)
            key=(identity_for(symbol,month)[0],period)
            history.cache.save(key,[dict(time=1),dict(time=2)],requested,True)
        history.load=load
        try:
            args=lambda period:(SYMBOL,period,MONTH,2,1,10000)
            result=await asyncio.gather(history.page(*args(300)),history.page(*args(900)),
                                        history.page(*args(300)))
            assert all(x==([dict(time=1)],"page") for x in result)
            assert sorted(calls)==[(300,10000),(900,10000)]
        finally:
            await history.close()
    asyncio.run(exercise())


def test_fresh_window_cannot_bridge_unverified_newer_boundary(tmp_path):
    cache=VerifiedWindows(tmp_path/"window.db")
    cache.initialize()
    key=(IDENTITY,300)
    assert cache.read(key,4,2,5000) is None
    cache.save(key,[dict(time=1),dict(time=2),dict(time=3)],5000,True)
    # A completed SDK load cannot make a newer unobserved boundary valid.
    assert cache.read(key,4,2,5000) is None
    assert cache.read(key,3,2,5000)==([dict(time=1),dict(time=2)],"page")


def test_large_page_requests_load_enough_completed_candles(tmp_path):
    from serial_history import SerialHistory,MAX_DEPTH
    async def exercise():
        history=SerialHistory(tmp_path/"unused",tmp_path/"windows",lambda x:x)
        history.cache.initialize()
        calls=[]
        def load(symbol,period,month,requested):
            calls.append(requested)
            key=(identity_for(symbol,month)[0],period)
            # A larger rolling subscription extends left, never invents a
            # newer timestamp to satisfy an unobserved boundary.
            newest=7001 if period==300 else MAX_DEPTH
            bars=[dict(time=i) for i in range(max(1,newest-requested+1),newest+1)]
            history.cache.save(key,bars,requested,len(bars)<requested)
        history.load=load
        try:
            bars,status=await history.page(SYMBOL,300,MONTH,7001,7000,5000)
            assert calls==[7001] and len(bars)==7000 and status=="page"
            assert bars[0]["time"]==1 and bars[-1]["time"]==7000
            bars,status=await history.page(SYMBOL,900,MONTH,MAX_DEPTH,MAX_DEPTH,5000)
            assert calls==[7001,MAX_DEPTH]
            assert len(bars)==MAX_DEPTH-1 and status=="rolling_window_limit"
            with pytest.raises(ValueError,match="history_boundary_outside_serial"):
                await history.page(SYMBOL,300,MONTH,7002,1,5000)
        finally:
            await history.close()
    asyncio.run(exercise())


def test_concurrent_same_depth_boundary_miss_is_loaded_once(tmp_path):
    import threading
    from serial_history import SerialHistory
    async def exercise():
        history=SerialHistory(tmp_path/"unused",tmp_path/"windows",lambda x:x)
        history.cache.initialize()
        release=threading.Event()
        entered=threading.Event()
        calls=[]
        def load(symbol,period,month,requested):
            calls.append(requested)
            entered.set()
            assert release.wait(5)
            history.cache.save((IDENTITY,period),[dict(time=1),dict(time=2)],requested,True)
        history.load=load
        # Both initial cache reads are allowed to complete while the SDK
        # load is held; neither request can see a completed window.
        reads=threading.Event()
        original=history.cache.read
        n=0
        lock=threading.Lock()
        def read(*args,**kwargs):
            nonlocal n
            result=original(*args,**kwargs)
            # The native load is held until both initial reads finish.
            # No post-load read can occur before the release event.
            with lock:
                n+=1
                if n==2:
                    reads.set()
            return result
        history.cache.read=read
        try:
            tasks=[asyncio.create_task(history.page(SYMBOL,300,MONTH,3,1,5000)) for _ in range(2)]
            assert await asyncio.to_thread(entered.wait,3)
            assert await asyncio.to_thread(reads.wait,3)
            # Both requests belong to the same active read wave, even if
            # one is still resuming from its initial database read.
            assert history.readers[(IDENTITY,300)]==2
            release.set()
            result=await asyncio.gather(*tasks,return_exceptions=True)
            assert all(isinstance(x,ValueError) and str(x)=="history_boundary_outside_serial" for x in result)
            # Both concurrent callers share each native request, including
            # the existing SDK maximum fallback for an unverified boundary.
            assert calls==[5000,10000]
        finally:
            release.set()
            await history.close()
    asyncio.run(exercise())


def test_cancel_queued_history_only_after_last_reader(tmp_path):
    import threading
    from concurrent.futures import ThreadPoolExecutor
    from serial_history import SerialHistory
    async def exercise():
        history=SerialHistory(tmp_path/"unused",tmp_path/"windows",lambda x:x)
        history.cache.initialize()
        args=(SYMBOL,300,MONTH,2,1,5000)
        history.pool.shutdown()
        history.pool=ThreadPoolExecutor(max_workers=1)
        release=threading.Event()
        entered=threading.Event()
        def occupy():
            entered.set()
            assert release.wait(5)
        occupied=history.pool.submit(occupy)
        calls=[]
        history.load=lambda *a:calls.append(a)
        tasks=[]
        try:
            assert await asyncio.to_thread(entered.wait,2)
            tasks=[asyncio.create_task(history.page(*args)) for _ in range(2)]
            async with asyncio.timeout(2):
                while not history.pending or list(history.readers.values())!=[2]:
                    await asyncio.sleep(.001)
            pending=next(iter(history.pending.values()))
            native=pending[-1]
            tasks[0].cancel()
            await asyncio.gather(tasks[0],return_exceptions=True)
            assert not native.cancelled()
            tasks[1].cancel()
            await asyncio.gather(tasks[1],return_exceptions=True)
            assert native.cancelled()
            assert not history.pending and not history.readers
        finally:
            release.set()
            await asyncio.gather(*tasks,return_exceptions=True)
            await asyncio.wrap_future(occupied)
            await history.close()
        assert not calls
    asyncio.run(exercise())


def test_free_history_http_disconnect_cancels_page_waiter(tmp_path,monkeypatch):
    import httpx
    from serial_history import SerialHistory
    async def exercise():
        entered=asyncio.Event()
        cancelled=asyncio.Event()
        async def page(*args):
            entered.set()
            try:
                await asyncio.Future()
            finally:
                cancelled.set()
        monkeypatch.setattr(SerialHistory,"page",page)
        cfg=config(tmp_path,[900])
        app=create_app(cfg,start_feed=False)
        app.state.catalog.replace({}, {SYMBOL:{"month":MONTH}})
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
                r=await asyncio.wait_for(c.get("/v1/history",params=dict(
                    symbol=SYMBOL,period=900,before=110,count=5)),2)
                assert r.status_code==499 and r.json()["detail"]=="client_disconnected"
                assert cancelled.is_set()
    asyncio.run(exercise())


def test_free_history_retries_failed_query_on_next_explicit_request(tmp_path,monkeypatch):
    serial,times=tape(900,1200)
    cfg=config(tmp_path,[900])
    failed=mock_sdk(monkeypatch,{900:serial},fail=True)
    app=create_app(cfg,start_feed=False)
    with TestClient(app) as client:
        setup_client(app,client,{900:serial})
        # No complete live predecessor at the first row; use official rolling history.
        assert get(client,900,times[10],count=20).status_code==503
        assert failed.count(("open",))==failed.count(("close",))==1
        recovered=mock_sdk(monkeypatch,{900:serial})
        r=get(client,900,times[10],count=20)
        assert r.status_code==200 and [b["time"] for b in r.json()["bars"]]==times[:10]
        assert recovered.count(("open",))==recovered.count(("close",))==1

def test_explicit_delivery_mismatch_rejected_before_live_or_serial_page(tmp_path, monkeypatch):
    serial, times = tape(900, 30)
    calls = mock_sdk(monkeypatch, {900: serial})
    app = create_app(config(tmp_path, [900]), start_feed=False)
    with TestClient(app) as client:
        setup_client(app, client, {900: serial})
        alias = "CZCE.MA" + MONTH
        params = dict(symbol=alias, period=900, count=5)
        valid = client.get("/v1/history", params=dict(params, before=times[-1]), headers=HEADERS)
        assert valid.status_code == 200
        assert [b["time"] for b in valid.json()["bars"]] == times[-6:-1]
        client.portal.call(app.state.catalog.replace, {}, {SYMBOL: {"month": MONTH[:2] + "02"}})
        for boundary in (times[-1], times[0]):
            rejected = client.get("/v1/history", params=dict(params, before=boundary), headers=HEADERS)
            assert rejected.status_code == 503
            assert rejected.json()["detail"] == "history_identity_unverified"
        assert calls == []

@pytest.mark.parametrize("lag", [0, 50])
@pytest.mark.parametrize("depth,full_depth", [(10000,10000),(1100,10000)])
def test_history_uses_actual_live_boundary_then_expands_if_needed(tmp_path, monkeypatch, lag, depth, full_depth):
    serial, times = tape(300, 10000)
    calls = mock_sdk(monkeypatch, {300: serial})
    app = create_app(config(tmp_path, [300]), start_feed=False)
    with TestClient(app) as client:
        live = serial if not lag else serial.iloc[:-lag]
        setup_client(app, client, {300: live})
        index = len(times) - lag - 1200
        before = times[index]
        response = get(client, 300, before, count=300, depth=depth)
        assert response.status_code == 200, response.text
        body = response.json()
        assert [b["time"] for b in body["bars"]] == times[index-300:index]
        assert body["history_status"] == "page"
        expected = [(SYMBOL, 300, 1500)]
        if lag:
            expected.append((SYMBOL, 300, full_depth))
        assert [c for c in calls if len(c) == 3] == expected
        # An older boundary is outside the live window. It remains reachable
        # under the original depth contract, not falsely reported as exhausted.
        older = get(client, 300, times[index-300], count=300, depth=depth)
        assert older.status_code == 200, older.text
        assert [b["time"] for b in older.json()["bars"]] == times[index-600:index-300]
        # With an exact verified shallow-cache boundary, the next SDK load
        # adds only the requested page. A lagged first load already fetched
        # the full window, so this second page needs no additional session.
        expected = [(SYMBOL, 300, 1500), (SYMBOL, 300, full_depth if lag else 1800)]
        assert [c for c in calls if len(c) == 3] == expected
        end = get(client, 300, times[-full_depth], count=300, depth=depth)
        assert end.json()["bars"] == []
        assert end.json()["history_status"] == "rolling_window_limit"
        if not lag:
            expected.append((SYMBOL,300,full_depth))
        assert [c for c in calls if len(c) == 3] == expected


@pytest.mark.parametrize("observed_end,requested,expected_status", [
    (False, 5000, None),
    (False, 1500, "rolling_window_limit"),
    (True, 5000, "source_window_start"),
])
def test_verified_window_only_decodes_rows_used_in_response(tmp_path,monkeypatch,observed_end,requested,expected_status):
    import serial_history
    cache=VerifiedWindows(tmp_path/"window.db")
    cache.initialize()
    key=IDENTITY,900
    bars=[dict(time=i) for i in range(1,1501)]
    cache.save(key,bars,1500,observed_end)
    original=json.loads
    decoded=[]
    def decode(body):
        row=original(body)
        decoded.append(row)
        return row
    monkeypatch.setattr(serial_history.json,"loads",decode)
    # The first 299 completed candles cannot fill the requested 300 rows.
    result=cache.read(key,300,300,requested)
    if expected_status is None:
        assert result is None and decoded==[]
    else:
        assert result==(bars[:299],expected_status)
        assert decoded==bars[:299]
    decoded.clear()
    assert cache.read(key,301,300,requested)==(bars[:300],"page")
    assert decoded==bars[:300]


def test_history_extension_hint_requires_exact_shallow_full_window(tmp_path):
    cache=VerifiedWindows(tmp_path/"window.db")
    key=IDENTITY,900
    assert cache.extension_depth(key,1,300,10000) is None
    cache.initialize()
    assert cache.extension_depth(key,1,300,10000) is None
    bars=[dict(time=i) for i in range(100,1600)]
    cache.save(key,bars,1500,False)
    assert cache.extension_depth(key,100,300,10000)==1800
    assert cache.extension_depth(key,100,300,1600)==1600
    assert cache.extension_depth(key,100,300,1500) is None
    assert cache.extension_depth(key,99,300,10000) is None
    assert cache.extension_depth(key,99,300,1100,adaptive=True)==10000
    assert cache.extension_depth(key,100,300,1100,adaptive=True)==1800
    assert cache.extension_depth(key,100,300,1500,adaptive=True) is None
    assert cache.extension_depth(key,101,300,10000) is None
    assert cache.extension_depth((IDENTITY,300),100,300,10000) is None
    cache.save(key,bars,5000,True)
    assert cache.extension_depth(key,100,300,10000) is None

def test_history_extension_reloads_full_window_when_sdk_advances(tmp_path,monkeypatch):
    serial,times=tape(300,10000)
    cfg=config(tmp_path,[300])
    frames={300:serial.iloc[:-50]}
    calls=mock_sdk(monkeypatch,frames)
    app=create_app(cfg,start_feed=False)
    with TestClient(app) as client:
        setup_client(app,client,frames)
        boundary=len(times)-50-1200
        first=get(client,300,times[boundary],depth=10000)
        assert first.status_code==200,first.text
        assert [b["time"] for b in first.json()["bars"]]==times[boundary-300:boundary]
        frames[300]=serial
        second=get(client,300,times[boundary-300],depth=10000)
        assert second.status_code==200,second.text
        assert [b["time"] for b in second.json()["bars"]]==times[boundary-600:boundary-300]
        assert second.json()["history_status"]=="page"
        assert [c for c in calls if len(c)==3]==[
            (SYMBOL,300,1500),(SYMBOL,300,1800),(SYMBOL,300,10000)]
        assert calls.count(("open",))==calls.count(("close",))==3
