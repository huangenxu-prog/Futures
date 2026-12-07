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

def test_history_rechecks_delivery_after_async_page(tmp_path,monkeypatch):
    from serial_history import SerialHistory
    app=create_app(config(tmp_path,[900]),start_feed=False)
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
        assert calls.count((SYMBOL,86400,5000))==1
        assert calls.count((SYMBOL,900,5000))==1
        assert calls.count(("open",))==calls.count(("close",))==2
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
    assert calls.count(("open",))==2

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
    assert calls.count((SYMBOL,300,5000))==1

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
    # An ID discontinuity at the decade boundary is irrelevant; one
    # within the current contract must never be silently repaired.
    serial.loc[:243,"id"]-=10000
    assert [b["time"] for b in current_live_bars(SYMBOL,serial,convert)]==times
    serial.loc[250,"id"]+=3
    assert not current_live_bars(SYMBOL,serial,convert)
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
    cache.save(key,[dict(time=1),dict(time=2),dict(time=3)],5000,True)
    assert cache.read(key,4,2,5000) is None
    assert cache.read(key,4,2,5000,fresh=True) is None
    assert cache.read(key,3,2,5000,fresh=True)==([dict(time=1),dict(time=2)],"page")


def test_large_page_requests_load_enough_completed_candles(tmp_path):
    from serial_history import SerialHistory,MAX_DEPTH
    async def exercise():
        history=SerialHistory(tmp_path/"unused",tmp_path/"windows",lambda x:x)
        history.cache.initialize()
        calls=[]
        def load(symbol,period,month,requested):
            calls.append(requested)
            key=(identity_for(symbol,month)[0],period)
            history.cache.save(key,[dict(time=i) for i in range(1,requested+1)],requested,False)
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
            if not kwargs.get("fresh"):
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
            assert calls==[5000]
        finally:
            release.set()
            await history.close()
    asyncio.run(exercise())


def test_cold_history_replaces_failed_sdk_session(tmp_path,monkeypatch):
    from cold_history import ColdHistory
    from types import SimpleNamespace
    auth=tmp_path/"auth.json"
    auth.write_text(json.dumps(dict(username="fixture",password="fixture")))
    calls=[]
    class SDK:
        def __init__(self,**kwargs):
            calls.append("open")
            self.first=calls.count("open")==1
        def get_kline_data_series(self,*args):
            if self.first:
                raise ConnectionError("fixture")
            return [dict(time=90),dict(time=100)]
        def close(self):
            calls.append("close")
    monkeypatch.setattr(tqsdk,"TqApi",SDK)
    monkeypatch.setattr(tqsdk,"TqAuth",lambda *args:None)
    archive=SimpleNamespace(read=lambda *args:[],save=lambda *args:None)
    async def exercise():
        history=ColdHistory(auth,archive,lambda x:x)
        try:
            with pytest.raises(ConnectionError):
                await history.page((SYMBOL,300),100,1,5000)
            assert await history.page((SYMBOL,300),100,1,5000)==[dict(time=90)]
            assert calls==["open","close","open"]
        finally:
            await history.close()
        assert calls==["open","close","open","close"]
    asyncio.run(exercise())


@pytest.mark.parametrize("kind",["serial","cold"])
def test_cancel_queued_history_only_after_last_reader(tmp_path,kind):
    import threading
    from concurrent.futures import ThreadPoolExecutor
    from serial_history import SerialHistory
    from cold_history import ColdHistory
    async def exercise():
        if kind=="serial":
            history=SerialHistory(tmp_path/"unused",tmp_path/"windows",lambda x:x)
            history.cache.initialize()
            args=(SYMBOL,300,MONTH,2,1,5000)
        else:
            history=ColdHistory(tmp_path/"unused",None,lambda x:x)
            args=((SYMBOL,300),2,1,5000)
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
