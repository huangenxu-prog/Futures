"""Pre-open SDK lifecycle regression, all connections are offline test doubles."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, date
import sys
import threading
import time
from types import SimpleNamespace as NS

from fastapi.testclient import TestClient
from server.rebuild.live_cutover import production_trade as appmod, trade_gateway as sdk, client_v1


def at(h, m, *, day=28):
    return datetime(2026, 12, day, h, m, tzinfo=client_v1.TZ)


def test_preopen_calendar_windows():
    assert appmod._next_preopen_slot(at(8,29)) == at(8,30)
    assert appmod._next_preopen_slot(at(13,0)) == at(20,30)
    assert appmod._next_preopen_slot(at(21,0)) == at(8,30,day=29)
    assert appmod._preopen_calendar_dates(at(8,30)) == [date(2026,12,28)]
    assert appmod._preopen_calendar_dates(at(20,30,day=25)) == [date(2026,12,25),date(2026,12,28)]


def fixture(monkeypatch, tmp_path):
    monkeypatch.setattr(sdk,"SESSION",None)
    monkeypatch.setattr(sdk,"MAINTENANCE",threading.Event())
    now=[at(8,30)]; monkeypatch.setattr(appmod,"_preopen_now",lambda:now[0])
    scheduler={}; scheduler_ready=threading.Event()
    def capture(stop,callback):
        scheduler["callback"]=callback; scheduler_ready.set(); stop.wait()
    monkeypatch.setattr(appmod,"_run_preopen_schedule",capture)
    calls=[]; instances=[]; hold_close=threading.Event(); close_entered=threading.Event()
    calendar_allowed=[True]; fail_connect=[False]; login_count=[0]
    class API:
        def __init__(self,account,auth,loop):
            assert account==("Y银河期货","fixture-broker","fixture-private-broker-password")
            assert auth==("fixture-user","fixture-private-tq-password")
            login_count[0]+=1; calls.append("initialize")
            if fail_connect[0]: raise RuntimeError("offline failure")
            self.loop=loop; self.owner=threading.get_ident(); self.orders={}; instances.append(self)
            self.notices=[]
        def get_account(self): return NS(balance=10000.,available=6000.,margin=4000.,risk_ratio=.4)
        def get_position(self): return {"CZCE.SH703":NS(pos_long=0,pos_short=4, float_profit=0.,volume_short_frozen=0)}
        def get_order(self): return self.orders
        def get_trade(self): return {}
        def get_trading_calendar(self,start,end):
            import pandas as pd
            return pd.DataFrame({"date":pd.to_datetime([date(2026,12,28),date(2026,12,29)]),"trading":[calendar_allowed[0],calendar_allowed[0]]})
        async def get_quote(self,symbol):
            return NS(instrument_id=symbol,ins_class="FUTURE",ask_price1=1472,bid_price1=1471,last_price=1471,price_tick=1,volume_multiple=30)
        def create_task(self,coro):
            assert threading.get_ident()==self.owner
            return self.loop.create_task(coro)
        def wait_update(self,deadline):
            self.loop.run_until_complete(asyncio.sleep(.01)); return True
        def is_changing(self,obj,*args): return True
        def insert_order(self,**kw): calls.append("insert"); raise AssertionError("must not auto-submit")
        def cancel_order(self,*args): calls.append("cancel"); raise AssertionError("must not auto-cancel")
        def close(self):
            calls.append("close")
            if self is instances[0] and not hold_close.is_set():
                close_entered.set(); assert hold_close.wait(4)
    class Notify:
        def __init__(self,api): self.api=api
        def get_notifies(self):
            n=list(self.api.notices); self.api.notices.clear(); return n
    monkeypatch.setitem(sys.modules,"tqsdk",NS(TqApi=API,TqAccount=lambda *x:x,TqAuth=lambda *x:x,TqNotify=Notify))
    access="a"*48; audit_path=tmp_path/"audit.jsonl"
    app=appmod.create_app(access,tmp_path/"state.sqlite",audit_path=audit_path)
    base="/v1/trade/"; headers={"X-Qihui-Access":access}
    creds=dict(username="fixture-user",password="fixture-private-tq-password",broker_account="fixture-broker",broker_password="fixture-private-broker-password",mode="live")
    return NS(app=app,base=base,headers=headers,creds=creds,scheduler=scheduler,scheduler_ready=scheduler_ready,
              calls=calls,instances=instances,now=now,hold_close=hold_close,close_entered=close_entered,calendar_allowed=calendar_allowed,
              fail_connect=fail_connect,login_count=login_count,audit_path=audit_path)


def login(f,c):
    assert f.scheduler_ready.wait(2)
    r=c.post(f.base+"login",headers=f.headers,json=f.creds)
    assert r.status_code==200,r.text
    return dict(f.headers,Authorization="Bearer "+r.json()["token"])


def test_preopen_recreates_only_sdk_and_preserves_phone_token(monkeypatch,tmp_path):
    f=fixture(monkeypatch,tmp_path)
    with TestClient(f.app) as c:
        auth=login(f,c); old=sdk.SESSION
        assert old.preopen_credentials is not None
        with ThreadPoolExecutor(max_workers=1) as pool:
            run=pool.submit(f.scheduler["callback"],f.now[0])
            try:
                assert f.close_entered.wait(3)
                assert c.get(f.base+"snapshot",headers=auth).status_code==503
                r=c.post(f.base+"submit_close",headers=auth,json={"id":"a"*32,"symbol":"CZCE.SH703","direction":"BUY","offset":"CLOSE","quantity":"4","price":"1471"})
                assert r.status_code==503
            finally: f.hold_close.set()
            run.result(5)
        assert f.calls==["initialize","close","initialize"]
        assert not old.worker.is_alive() and old.preopen_credentials is None
        assert sdk.SESSION is not old
        data=c.get(f.base+"snapshot",headers=auth).json()["snapshot"]
        assert data["preopen_login"]=={"scheduled_at":"2026-12-28 08:30","state":"sdk_initialized"}
        assert data["sdk_initialized_at"] and data.get("broker_connection_verified") is False
        assert data["positions"][0]["short"]==4
        assert c.post(f.base+"logout",headers=auth).status_code==200
        assert sdk.SESSION.preopen_credentials is None
        f.now[0]=at(20,30); f.scheduler["callback"](f.now[0]); assert f.login_count[0]==2
    audit=f.audit_path.read_text(); assert "fixture-private-tq-password" not in audit and "fixture-private-broker-password" not in audit
    assert "insert" not in f.calls and "cancel" not in f.calls


def test_unconfirmed_order_preserved_and_early_calendar_skip(monkeypatch,tmp_path):
    f=fixture(monkeypatch,tmp_path); f.hold_close.set()
    with TestClient(f.app) as c:
        auth=login(f,c); original=sdk.SESSION
        f.instances[0].orders["fixture-pending"]=NS(exchange_id="CZCE",instrument_id="SH703",direction="BUY",offset="CLOSE",
            limit_price=float('nan'), volume_orign=4,volume_left=4,status="ALIVE",last_msg="",insert_date_time=1,
            exchange_order_id="",is_online=None,is_dead=None,is_error=None)
        f.scheduler["callback"](f.now[0]); assert sdk.SESSION is original and f.login_count[0]==1
        # The actual SDK owner projects the order on its next update.
        for _ in range(100):
            data=c.get(f.base+"snapshot",headers=auth).json()["snapshot"]
            if data["working_orders"]: break
            time.sleep(.01)
        assert data["preopen_login"]["state"]=="skipped_unfinished"
        assert data["working_orders"][0]["state_text"]=="待确认"
        assert original.preopen_credentials is not None and not original.preopen_relogin_pending
        f.instances[0].orders.clear(); f.calendar_allowed[0]=False; f.now[0]=at(20,30)
        f.scheduler["callback"](f.now[0]); assert f.login_count[0]==1
        assert "insert" not in f.calls and "cancel" not in f.calls


def test_failed_new_sdk_never_replays_and_clears_credentials(monkeypatch,tmp_path):
    f=fixture(monkeypatch,tmp_path); f.hold_close.set()
    with TestClient(f.app) as c:
        auth=login(f,c); old=sdk.SESSION
        f.fail_connect[0]=True
        f.scheduler["callback"](f.now[0]); assert f.login_count[0]==2
        assert old.preopen_credentials is None and sdk.SESSION.preopen_credentials is None
        assert sdk.SESSION.preopen_login["state"]=="failed"
        failure=c.get(f.base+"snapshot",headers=auth)
        assert failure.status_code==401 and failure.headers["X-Qihui-Session-Reason"]=="preopen_relogin_failed"
        assert "insert" not in f.calls and "cancel" not in f.calls


def test_native_front_notice_stays_original_and_status_is_not_inferred(monkeypatch,tmp_path):
    import json
    import httpx
    f=fixture(monkeypatch,tmp_path); f.hold_close.set()
    with TestClient(f.app) as c:
        auth=login(f,c); session=sdk.SESSION
        reject={"code":-20003,"content":"下单失败,下单连接未登录","level":"WARNING"}
        restored={"code":320,"content":"已经重新连接到交易前置","level":"INFO"}
        f.instances[0].notices.append(reject)
        async def exercise():
            frames=[]
            async def wrapped(scope,receive,send):
                async def observe(msg):
                    await send(msg)
                    if msg["type"]!="http.response.body": return
                    for line in msg.get("body",b"").splitlines():
                        if line.startswith(b"data:"):
                            frames.append(json.loads(line[5:]))
                    if len(frames)==1:
                        f.instances[0].notices.append(restored); session.notify_updates()
                    elif len(frames)>=2:
                        with sdk.LOCK: session.token="invalidated-fixture"
                        session.notify_updates()
                await f.app(scope,receive,observe)
            async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),base_url="http://test") as client:
                response=await asyncio.wait_for(client.get(f.base+"stream/snapshot",headers=auth),timeout=5)
                assert response.status_code==200
            assert frames[0]["sdk_notifications"]==[reject]
            assert frames[0]["snapshot"]["front_last_notice"]==reject["content"]
            assert frames[1]["sdk_notifications"]==[restored]
            assert frames[1]["snapshot"]["front_last_notice"]==restored["content"]
            assert all(x["snapshot"]["broker_connection_verified"] is False for x in frames)
        asyncio.run(exercise())
        assert not session.subscribers
