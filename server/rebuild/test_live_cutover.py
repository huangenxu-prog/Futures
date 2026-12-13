"""527 client wire contract against an isolated fake SDK. Never logs in to a broker."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
import sys
import threading
import time
from types import SimpleNamespace as NS

from fastapi.testclient import TestClient
from server.rebuild.live_cutover import client_v1, trade_gateway as sdk
from server.rebuild.live_cutover.production_trade import create_app

def test_mutations_precede_display_commands_without_reordering_mutations():
    from queue import Queue
    q = Queue()
    names = ["ticket", "prepare", "order", "price_step", "cancel", "order", "ticket"]
    commands = [(name, i, None, {}) for i, name in enumerate(names)]
    for command in commands:
        q.put_nowait(command)
    assert sdk.command_batch(q) == [commands[i] for i in (2,4,5,0,1,3,6)]
    assert q.empty()


def test_galaxy_live_api(monkeypatch,tmp_path):
    monkeypatch.setattr(sdk,"SESSION",None)
    monkeypatch.setattr(sdk,"MAINTENANCE",threading.Event())
    calls,orders,tasks=[],{},[]
    q = NS(ask_price1=2001.,bid_price1=1999.,last_price=2000.,price_tick=1.,
           datetime=datetime.now(client_v1.TZ).strftime("%Y-%m-%d %H:%M:%S"),
           pre_settlement=1980.,open=1990.,volume_multiple=10,expired=False)
    class API:
        def __init__(self,account,auth,loop):
            self.loop=loop
            assert account in (("Y银河期货","fixture","fixture-pass"),("Y银河期货","fixture-2","fixture-pass-2"))
            assert auth==("fixture-user","fixture-auth")
            self.owner=threading.get_ident()
            self.order_change_checks=0
            def account_key(a):
                assert threading.get_ident()==self.owner
                return a[1]
            self._account=NS(_get_account_key=account_key)
            self._data={"trade":{account[1]:{"banks":{"private-id":{"name":"private-name"}},
                                             "transfers":{"private-ref":{"amount":100}}}}}
            calls.append(("connect",))
        def get_account(self):
            return NS(balance=12345.,available=10000.,margin=2345.,risk_ratio=.25)
        def get_position(self):
            return {
                "DCE.m2701":NS(pos_long=2,pos_short=0,float_profit=20.,volume_long_frozen=0),
                "SHFE.rb2701":NS(pos_long=4,pos_short=1,pos_long_his=1,pos_long_today=3,
                    pos_short_his=1,pos_short_today=0,volume_long_frozen=1,volume_long_frozen_his=1,
                    volume_long_frozen_today=0,volume_short_frozen=0,volume_short_frozen_his=0,
                    volume_short_frozen_today=0,float_profit_long=10.,float_profit_short=-2.)
            }
        def get_order(self): return orders
        def get_trade(self): return {}
        async def get_quote(self,symbol):
            assert threading.get_ident()==self.owner
            return q
        def create_task(self,coro):
            assert threading.get_ident()==self.owner
            return self.loop.create_task(coro)
        def wait_update(self,deadline):
            self.loop.run_until_complete(asyncio.sleep(.01))
            self.order_change_checks=0
            return True
        def is_changing(self,obj,*args):
            if obj is orders:
                self.order_change_checks+=1
                assert self.order_change_checks==1, "one SDK order-change check per update"
                return True
            # Match the official SDK list contract, without rechecking orders.
            if isinstance(obj, list):
                assert all(item is not orders for item in obj)
                return any(item is q for item in obj)
            return obj is q
        def insert_order(self,**kw):
            assert threading.get_ident()==self.owner
            calls.append(("insert",kw))
            exchange,instrument=kw["symbol"].split(".")
            orders[kw["order_id"]]=NS(exchange_id=exchange,instrument_id=instrument,
                direction=kw["direction"],offset=kw["offset"],limit_price=kw["limit_price"],
                volume_orign=kw["volume"],volume_left=kw["volume"],status="ALIVE",
                last_msg="",insert_date_time=1,exchange_order_id="fixture-exchange",is_online=True)
        def cancel_order(self,order_id):
            assert threading.get_ident()==self.owner
            calls.append(("cancel",))
            # Fake broker behavior; no gateway pre-classification of the order.
            order=orders[order_id]
            order.status="FINISHED";order.last_msg="撤单成功"
        def close(self): calls.append(("close",))
    monkeypatch.setitem(sys.modules,"tqsdk",NS(TqApi=API,TqAccount=lambda *a:a,TqAuth=lambda *a:a))
    key="x"*48
    app=create_app(key,tmp_path/"live.sqlite3")
    base="/v1/trade/"
    headers={"X-Qihui-Access":key}
    creds={"username":"fixture-user","password":"fixture-auth","broker_account":"fixture","broker_password":"fixture-pass","mode":"live"}
    fields=dict(symbol="DCE.m2701",price_mode="opponent",limit_price="",quantity="1",holding_side="",change_basis="settlement")
    with TestClient(app) as c:
        assert c.get(base+"health").status_code==403
        h=c.get(base+"health",headers=headers).json()
        assert h["mode"]=="live" and h["protocol_version"]==1 and h["session_active"] is False
        for mode in ("simulation","live_readonly"):
            assert c.post(base+"login",headers=headers,json=dict(creds,mode=mode)).status_code==400
        missing={k:v for k,v in creds.items() if k!="broker_password"}
        assert c.post(base+"login",headers=headers,json=missing).status_code==400
        assert not calls
        login=c.post(base+"login",headers=headers,json=creds)
        assert login.status_code==200,login.text
        data=login.json()["snapshot"]
        assert data["protocol_version"]==1 and data["snapshot_ready"]
        assert data["trade_mode"]=="live" and data["simulation_orders"] is False
        assert data["order_submission_enabled"] is True and data["account"]["balance"]==12345.
        assert data["account"]["risk_text"]=="25.00%"
        assert data["position_totals"]==dict(lots=7,closable=6,profit=28.)
        assert data["held_symbols"]==["DCE.m2701","SHFE.rb2701"]
        h=c.get(base+"health",headers=headers).json()
        assert h["session_active"] and h["snapshot_ready"] and h["positions"]==2
        assert "balance" in h["account_fields_available"] and "balance" not in h
        assert h["broker_connection_verified"] is False
        assert data["working_orders"]==[] and data["fill_total"]==0
        auth=dict(headers,Authorization="Bearer "+login.json()["token"])
        route=base+"bank-transfer/capability"
        assert c.get(route).status_code==403
        assert c.get(route,headers=headers).status_code==401
        probe=c.get(route,headers=auth)
        assert probe.status_code==200
        assert probe.json()==dict(transfer_enabled=False,status="read_path_observed",
                                  banks_present=True,transfers_present=True,
                                  bank_count=1,transfer_count=1)
        assert "private" not in probe.text
        assert c.post(base+"bank-transfer",headers=auth,json={}).status_code==404
        assert sdk.SESSION.matches("fixture-user","fixture-auth","fixture","fixture-pass")
        assert not sdk.SESSION.matches("fixture-user","fixture-auth","other","fixture-pass")
        assert not sdk.SESSION.matches("fixture-user","fixture-auth","fixture","wrong")
        assert c.post(base+"ticket",headers=headers,json=fields).status_code==401
        assert c.post(base+"order",headers=auth,json={}).status_code==404
        assert c.post(base+"funding",headers=auth,json={}).status_code==404
        assert c.post(base+"ticket",headers=auth,json=dict(fields,symbol="invalid")).status_code==400
        assert c.post(base+"ticket",headers=auth,json=dict(fields,quantity=1)).status_code==400

        def ticket(f):
            # An async SDK quote subscription may not be ready on the first read.
            for _ in range(30):
                r=c.post(base+"ticket",headers=auth,json=f)
                assert r.status_code==200,r.text
                t=r.json()["ticket"]
                if t["buy"]["price"] is not None: return t
                time.sleep(.02)
            raise AssertionError("quote not ready")
        def prepare(f,action,close_type=""):
            r=c.post(base+"prepare",headers=auth,json=dict(f,action=action,close_type=close_type))
            assert r.status_code==200,r.text
            return r.json()["draft"]
        def confirm(d,h=None):
            return c.post(base+"confirm",headers=h or auth,json={"confirmation_id":d["id"]})
        t=ticket(fields)
        assert t["buy"]["price"]==2001 and t["sell"]["price"]==1999
        assert t["buy"]["title"]=="加多" and t["sell"]["title"]=="锁仓"
        assert t["close_sides"]==["long"] and t["preferred_close_side"]=="long"
        assert t["funding_text"]=="--" and t["buy_capacity_text"]=="—"
        assert ticket(dict(fields,price_mode="queued"))["buy"]["price"]==1999
        assert ticket(dict(fields,price_mode="latest"))["sell"]["price"]==2000
        assert ticket(dict(fields,price_mode="limit",limit_price="1950"))["buy"]["price"]==1950
        assert not ticket(dict(fields,quantity="1.2"))["buy"]["enabled"]
        # The high-frequency ticket and price-step routes do not need any
        # full account/order/fill display projection on the SDK owner.
        def no_projection(_):
            raise AssertionError("unnecessary full snapshot projection")
        with monkeypatch.context() as patch:
            patch.setattr(client_v1, "project_snapshot", no_projection)
            assert ticket(fields) == t
            step = c.post(base+"price_step", headers=auth, json=dict(fields,delta="1"))
            assert step.status_code == 200 and float(step.json()["limit_price"]) == 2001.
        # The owner sees an invalidated snapshot between its first read and
        # the authoritative post-quote read. No stale ticket or draft escapes.
        original_read=sdk.Session.read
        for action,body in (("ticket",fields),("prepare",dict(fields,action="open_long",close_type=""))):
            owner_reads=[]
            def invalidate_after_first_read(self):
                if threading.get_ident()==self.worker.ident:
                    owner_reads.append(1)
                    if len(owner_reads)==2:
                        return None
                return original_read(self)
            with monkeypatch.context() as patch:
                patch.setattr(sdk.Session,"read",invalidate_after_first_read)
                response=c.post(base+action,headers=auth,json=body)
                assert response.status_code==503,response.text
                assert len(owner_reads)==2
        assert not sdk.SESSION.drafts
        assert not [x for x in calls if x[0]=="insert"]
        # Invalidation after HTTP admission but before SDK execution must
        # not transmit an order.
        invalidated = prepare(fields,"open_long")
        with monkeypatch.context() as patch:
            def invalid_owner_snapshot(self):
                return None if threading.get_ident()==self.worker.ident else original_read(self)
            patch.setattr(sdk.Session,"read",invalid_owner_snapshot)
            assert confirm(invalidated).status_code==503
        assert not [x for x in calls if x[0]=="insert"]
        assert invalidated["order_id"] not in orders
        assert confirm(invalidated).status_code==503
        step=c.post(base+"price_step",headers=auth,json=dict(fields,delta="1"))
        assert float(step.json()["limit_price"])==2001
        d=prepare(fields,"open_long")
        assert d["can_confirm"] and d["action_text"]=="买入开仓，1手"
        assert not [x for x in calls if x[0]=="insert"]
        assert confirm(d,headers).status_code==401
        assert c.post(base+"confirm",headers=auth,json={"confirmation_id":d["id"],"price":1}).status_code==400
        # Confirmation preserves exactly the price and quantity that were shown.
        q.ask_price1=2010.
        with ThreadPoolExecutor(max_workers=4) as pool:
            result=list(pool.map(lambda _:confirm(d).status_code,range(4)))
        assert result==[200]*4,result
        sent=[x[1] for x in calls if x[0]=="insert"]
        assert len(sent)==1 and sent[0]["limit_price"]==2001. and sent[0]["volume"]==1
        assert sent[0]["order_id"]==d["order_id"]
        assert confirm(d).status_code==200
        # Broker data, not HTTP success, drives display state.
        for _ in range(30):
            snapshot=c.get(base+"snapshot",headers=auth).json()["snapshot"]
            if snapshot["working_orders"]: break
            time.sleep(.02)
        row=snapshot["working_orders"][0]
        assert row["state_text"]=="未成" and row["filled_quantity"]==0 and row["potentiallyOpen"]
        assert c.post(base+"cancel",headers=auth,json={"id":d["order_id"]}).status_code==200
        assert len([x for x in calls if x[0]=="cancel"])==1
        for _ in range(30):
            snapshot=c.get(base+"snapshot",headers=auth).json()["snapshot"]
            if not snapshot["working_orders"]: break
            time.sleep(.02)
        assert snapshot["orders"][0]["state_text"]=="已撤"
        assert snapshot["orders"][0]["canceled_quantity"]==1
        assert c.post(base+"cancel",headers=auth,json={"id":d["order_id"]}).status_code==200
        # Both explicit requests reach the SDK. The fake SDK rejects an absent ID.
        assert c.post(base+"cancel",headers=auth,json={"id":"unknown-order"}).status_code==503
        assert len([x for x in calls if x[0]=="cancel"])==3
        opt=dict(fields,symbol="DCE.m2701-C-2000")
        assert "权利金" in ticket(opt)["funding_text"]
        assert confirm(prepare(opt,"open_short")).status_code==200
        with monkeypatch.context() as patch:
            patch.setattr(client_v1, "project_snapshot", no_projection)
            close=prepare(fields,"close_long")
            excess=prepare(dict(fields,quantity="3"),"close_long")
            assert excess["can_confirm"]
            assert "可平2手，以柜台校验为准" in excess["notices"]
        assert close["close_type"] is None and close["can_confirm"]
        assert confirm(close).status_code==200
        split=dict(fields,symbol="SHFE.rb2701",quantity="2")
        assert ticket(split)["close_sides"]==["long","short"]
        with monkeypatch.context() as patch:
            patch.setattr(client_v1, "project_snapshot", no_projection)
            today=prepare(split,"close_long")
        assert today["close_type"]=="today" and "平今" in today["action_text"]
        his=prepare(split,"close_long","his")
        assert his["close_type"]=="his" and his["id"]!=today["id"]
        assert confirm(today).status_code==200
        sent=[x[1] for x in calls if x[0]=="insert"]
        assert len(sent)==4 and sent[-1]["offset"]=="CLOSETODAY"
        assert sent[-1]["direction"]=="SELL" and sent[-1]["volume"]==2
        persistent=prepare(fields,"open_long")
        with sdk.LOCK:
            assert "expires" not in sdk.SESSION.drafts[persistent["id"]]
        assert len([x for x in calls if x[0]=="insert"])==4
        # Rotation of a session token invalidates its unconfirmed drafts.
        old_draft=prepare(fields,"open_long")
        # Hold an admitted command while re-login is waiting; token rotation
        # may not precede its completion or release the admission lock in between.
        session=sdk.SESSION
        entered=threading.Event()
        original_wait=sdk.IDLE.wait_for
        def observed_wait(predicate,timeout=None):
            entered.set()
            return original_wait(predicate,timeout)
        with monkeypatch.context() as patch:
            patch.setattr(sdk.IDLE,"wait_for",observed_wait)
            with sdk.IDLE:
                session.inflight+=1
            with ThreadPoolExecutor(max_workers=1) as pool:
                login_task=pool.submit(c.post,base+"login",headers=headers,json=creds)
                try:
                    assert entered.wait(3)
                    with sdk.IDLE:
                        assert not login_task.done()
                        assert session.token==auth["Authorization"].split(" ",1)[1]
                finally:
                    with sdk.IDLE:
                        session.inflight-=1
                        sdk.IDLE.notify_all()
                new=login_task.result(timeout=5)
        assert new.status_code==200,new.text
        newauth=dict(headers,Authorization="Bearer "+new.json()["token"])
        assert confirm(old_draft).status_code==401
        old_response=c.get(base+"snapshot",headers=auth)
        assert old_response.status_code==401
        assert old_response.headers["X-Qihui-Session-Reason"]=="session_replaced"
        assert old_response.json()["detail"]=="session_replaced"
        assert c.get(base+"stream/snapshot",headers=auth).headers["X-Qihui-Session-Reason"]=="session_replaced"
        assert c.post(base+"logout",headers=auth,json={}).status_code==401
        assert c.get(base+"snapshot",headers=newauth).status_code==200
        unknown=c.get(base+"snapshot",headers=dict(headers,Authorization="Bearer unknown"))
        assert unknown.status_code==401 and "X-Qihui-Session-Reason" not in unknown.headers
        assert confirm(old_draft,newauth).status_code==409
        switched=c.post(base+"login",headers=headers,json=dict(creds,broker_account="fixture-2",broker_password="fixture-pass-2"))
        assert switched.status_code==200,switched.text
        different=c.get(base+"snapshot",headers=newauth)
        assert different.status_code==401 and "X-Qihui-Session-Reason" not in different.headers
        assert c.get(route,headers=newauth).status_code==401
        secondauth=dict(headers,Authorization="Bearer "+switched.json()["token"])
        assert c.get(base+"snapshot",headers=secondauth).status_code==200
        assert sdk.SESSION.broker_account=="fixture-2"
        # Direct confirmed opening bypasses ticket/prepare and preserves exact intent.
        assert c.get(base+"snapshot",headers=secondauth).json()["snapshot"]["direct_open_supported"] is True
        direct=dict(id="c"*32,symbol="DCE.m2701",direction="BUY",quantity="2",price="2126")
        assert c.post(base+"submit_open",headers=newauth,json=direct).status_code==401
        for invalid in (dict(direct,quantity="0"),dict(direct,price="nan"),dict(direct,id="bad")):
            assert c.post(base+"submit_open",headers=secondauth,json=invalid).status_code==400
        with ThreadPoolExecutor(max_workers=4) as pool:
            statuses=list(pool.map(lambda _:c.post(base+"submit_open",headers=secondauth,json=direct).status_code,range(4)))
        assert statuses==[200]*4
        assert c.post(base+"submit_open",headers=secondauth,json=dict(direct,price="2127")).status_code==409
        direct_calls=[x[1] for x in calls if x[0]=="insert" and x[1]["order_id"]==direct["id"]]
        assert len(direct_calls)==1 and direct_calls[0]["limit_price"]==2126 and direct_calls[0]["volume"]==2
        assert c.get(base+"snapshot",headers=secondauth).json()["snapshot"]["direct_close_supported"] is True
        close=dict(id="d"*32,symbol="SHFE.rb2701",direction="SELL",quantity="1",price="2500",offset="CLOSETODAY")
        assert c.post(base+"submit_close",headers=secondauth,json=dict(close,offset="OPEN")).status_code==400
        assert c.post(base+"submit_close",headers=secondauth,json=dict(close,symbol="DCE.m2701")).status_code==400
        assert c.post(base+"submit_close",headers=secondauth,json=close).status_code==200
        assert c.post(base+"submit_close",headers=secondauth,json=close).status_code==200
        close_calls=[x[1] for x in calls if x[0]=="insert" and x[1]["order_id"]==close["id"]]
        assert len(close_calls)==1 and close_calls[0]["offset"]=="CLOSETODAY" and close_calls[0]["direction"]=="SELL"
        assert c.post(base+"logout",headers=secondauth,json={}).status_code==200
        assert c.get(base+"snapshot",headers=secondauth).status_code==401
    assert not (tmp_path/"live.sqlite3").exists(), "No local order-intent DB"
    assert calls[-1]==("close",)
    assert len([x for x in calls if x[0]=="connect"])==2
    assert len([x for x in calls if x[0]=="insert"])==6

def test_live_order_uses_only_sdk_collection():
    payload = ("a"*32,"DCE.m2701","BUY","OPEN",1,2000.)
    def session(account="fixture"):
        s = object.__new__(sdk.Session)
        s.mode = "live"
        s.broker_account = account
        return s
    sent, orders = [], {}
    def insert_order(**kw):
        sent.append(kw)
        orders[kw["order_id"]] = NS(exchange_id="DCE", instrument_id="m2701",
            direction="BUY", offset="OPEN", limit_price=2000., volume_orign=1,
            volume_left=1, status="ALIVE", last_msg="", insert_date_time=1)
    api = NS(insert_order=insert_order)
    assert session().submit_order(api,orders,payload)==200
    # New worker with broker-visible order: no duplicate call, no local ledger.
    assert session().submit_order(api,orders,payload)==200
    assert session().submit_order(api,orders,(*payload[:-1],2001.))==409
    orders[payload[0]].limit_price=float("nan")
    assert session().submit_order(api,orders,payload)==503
    assert session("another").account_scope()!=session().account_scope()
    assert len(sent)==1


def test_missing_fields_do_not_become_fake_values():
    d=dict(account=dict(risk_ratio=None),positions=[dict(symbol="DCE.m2701",long=1,short=1)],
           orders=[],fills=[],snapshot_age_ms=100)
    r=client_v1.project_snapshot(d)
    assert r["account"]["risk_text"]=="--"
    assert r["position_totals"]==dict(lots=2,closable=None,profit=None)
    assert r["positions"][0]["closable_long"] is None
    row=dict(id="pending",symbol="DCE.m2701",direction="BUY",offset="OPEN",quantity=2,
             remaining=2,status="ALIVE",display_state="ALIVE",message="",is_online=None)
    out=client_v1.project_order(row)
    assert out["state_text"]=="待确认" and out["potentiallyOpen"] and not out["feedback_notice"]
    row.update(status="FINISHED",display_state="FINISHED")
    assert client_v1.project_order(row)["canceled_quantity"] is None


def test_live_order_state_contradictions_and_exchange_close_labels():
    def project(status, left, error=None, dead=None, online=True):
        state = sdk.order_state(status, 3, left, "", error, is_dead=dead)
        return client_v1.project_order(dict(id="o", symbol="SHFE.rb2701", direction="SELL",
            offset="CLOSE", quantity=3, remaining=left, status=status,
            display_state=state, message="", is_error=error, is_dead=dead,
            is_online=online))
    rejected = project("ALIVE", 3, error=True)
    assert rejected["state_text"] == "废单" and rejected["terminal"]
    assert not rejected["potentiallyOpen"] and not rejected["feedback_notice"]
    unresolved = project("ALIVE", 0)
    assert unresolved["state_text"] == "待确认" and not unresolved["feedback_notice"]
    partial = project("ALIVE", 1)
    assert partial["state_text"] == "部分成交" and partial["filled_quantity"] == 2
    assert partial["potentiallyOpen"] and partial["action_text"] == "卖平昨"
    contradictory = project("ALIVE", 1, error=True)
    assert contradictory["state_text"] == "待确认" and not contradictory["feedback_notice"]
    filled = project("FINISHED", 0, dead=True)
    assert filled["state_text"] == "已成" and not filled["potentiallyOpen"]
    assert client_v1.action_text("BUY", "CLOSETODAY", "INE.sc2701") == "买平今"
    assert client_v1.action_text("BUY", "CLOSE", "INE.sc2701") == "买平昨"
    assert client_v1.action_text("BUY", "CLOSE", "DCE.m2701") == "买平"
    assert client_v1.action_text("SELL", "OPEN", "SHFE.rb2701") == "卖开"
    assert client_v1.action_text("UNKNOWN", "OPEN", "SHFE.rb2701") == "--"
    assert client_v1.action_text("SELL", "UNKNOWN", "SHFE.rb2701") == "--"
    fills = [dict(id="f", order_id="o", symbol="SHFE.rb2701", direction="SELL",
                  offset="CLOSE", quantity=2, time_ns=1)]
    snapshot = client_v1.project_snapshot(dict(account={}, positions=[], fills=fills))
    assert snapshot["fills"][0]["action_text"] == "卖平昨"


def test_snapshot_rejects_malformed_trade_records_without_fabricating_totals():
    account = NS(balance=10000., available=5000., commission=12.5, close_profit=-20.)
    stamp = 1796000000000000123
    order = NS(exchange_id="DCE",instrument_id="m2701",direction="BUY",
               offset="OPEN",limit_price=2000.,volume_orign=3,volume_left=2,
               status="ALIVE",last_msg="",insert_date_time=stamp)
    fill = NS(exchange_id="DCE",instrument_id="m2701",direction="BUY",
              offset="OPEN",order_id="o",price=2000.,volume=1,
              trade_date_time=stamp,commission=2.5)
    def read():
        return sdk.snapshot(account,{},{"o":order},{"f":fill})
    valid = client_v1.project_snapshot(read())
    assert valid["fill_total"]==1
    assert valid["orders"][0]["time_ns"]==stamp and valid["fills"][0]["time_ns"]==stamp
    assert valid["account"]["commission"]==12.5 and valid["account"]["close_profit"]==-20.
    for field,value in (("volume",1.5),("volume",True),("volume",float("nan")),
                        ("trade_date_time",float(stamp)),("trade_date_time",None),
                        ("trade_date_time",-1)):
        old=getattr(fill,field)
        setattr(fill,field,value)
        assert read() is None
        setattr(fill,field,old)
        assert read() is not None
    for field,value in (("volume_orign",3.5),("volume_left",True),
                        ("volume_left",1.5),("insert_date_time",float("nan"))):
        old=getattr(order,field)
        setattr(order,field,value)
        assert read() is None
        setattr(order,field,old)
        assert read() is not None
    for fee in (None,True,float("nan"),-1.):
        fill.commission=fee
        assert read()["fills"][0]["commission"] is None
    fill.commission=0.
    assert read()["fills"][0]["commission"]==0.
    account.commission=True
    assert read()["account"]["commission"] is None
    assert client_v1.project_snapshot(read())["fill_total"]==1


def test_snapshot_reuses_invalid_and_valid_sdk_order_projection(monkeypatch):
    account = NS(balance=10000., available=5000.)
    orders = {"o": NS(instrument_id="m2701", volume_orign=1.5)}
    calls = []
    original = sdk.order_records
    def project(records):
        calls.append(records)
        return original(records)
    monkeypatch.setattr(sdk, "order_records", project)
    # Default callers still project orders and reject malformed data.
    assert sdk.snapshot(account, {}, orders) is None
    assert len(calls) == 1
    # The owner thread already attempted the projection in this SDK update.
    assert sdk.snapshot(account, {}, orders, cached_orders=None) is None
    assert len(calls) == 1
    # A valid empty list is authoritative, not a missing projection.
    assert sdk.snapshot(account, {}, {}, cached_orders=[])["orders"] == []
    assert len(calls) == 1
    assert sdk.snapshot(account, {}, {})["orders"] == []
    assert len(calls) == 2


def test_close_capacity_inconsistent_counts_are_unknown():
    symbol = "SHFE.rb2701"
    p = NS(pos_long=4,pos_short=0,volume_long_frozen=1,volume_short_frozen=0,
           pos_long_today=3,pos_long_his=1,volume_long_frozen_today=0,
           volume_long_frozen_his=1,pos_short_today=0,pos_short_his=0,
           volume_short_frozen_today=0,volume_short_frozen_his=0)
    positions = {symbol:p}
    assert sdk.close_capacity(positions,symbol,"SELL","CLOSETODAY")==3
    assert sdk.close_capacity(positions,symbol,"SELL","CLOSE")==0
    account = NS(balance=10000.,available=5000.)
    def projected():
        return client_v1.project_snapshot(sdk.snapshot(account,positions))["positions"][0]
    assert projected()["closable_long"]==3
    p.volume_long_frozen=5
    assert sdk.close_capacity(positions,symbol,"SELL","CLOSE") is None
    assert projected()["closable_long"] is None
    p.volume_long_frozen=1
    p.pos_long_his=2
    assert sdk.close_capacity(positions,symbol,"SELL","CLOSETODAY") is None
    assert projected()["closable_long"] is None
    p.pos_long_his=1
    p.volume_long_frozen_today=1
    assert sdk.close_capacity(positions,symbol,"SELL","CLOSE") is None
    assert projected()["closable_long"] is None
    p.volume_long_frozen_today=0
    assert projected()["closable_long"]==3
    raw = dict(account={},positions=[dict(symbol="DCE.m2701",long=2,short=0,frozen_long=3)])
    assert client_v1.project_snapshot(raw)["position_totals"]["closable"] is None


def test_futures_margin_preview_uses_public_scenario_and_never_private_packets():
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    events, calls = [], []
    p = MarginPreview(lambda event, **kw: events.append((event, kw)))
    p.enabled = True  # even when the existing option preview is available
    q = NS(instrument_id="DCE.m2701", ins_class="FUTURE", expired=False,
           pre_settlement=2000., volume_multiple=10)
    quotes = {q.instrument_id: q}
    account, api = object(), object()
    class Trial:
        def __init__(self, actual_api, *, account):
            assert actual_api is api
            calls.append(("account", account))
        def __enter__(self):
            return self
        def __exit__(self, *args):
            calls.append(("close",))
        def scenario_insert_order(self, symbol, direction, offset, volume, price):
            calls.append((symbol, direction, offset, volume, price))
            # A nested SDK callback can read the ticket but cannot queue or
            # send a second preview for this same running context.
            assert p.request(symbol, q) == {}
            assert not p.wanted
            p.step(api, account, updated=True)
            return NS(status="FINISHED", volume_left=0)
        def scenario_get_account(self):
            return NS(margin=2370.)
    p.scenario_factory = Trial
    assert p.request(q.instrument_id, q) == {}
    p.step(api, account, now=0)  # no synchronous trial inside a coroutine
    assert not calls and p.pending is None
    assert p.run_scenario(api, account, quotes)
    assert calls == [("account", account), (q.instrument_id, "BUY", "OPEN", 1, 2000.), ("close",)]
    assert p.request(q.instrument_id, q) == {"SCENARIO": 2370.}
    assert not p.run_scenario(api, account, quotes)
    assert events[-1][1]["source"] == "sdk_scenario_estimate"
    q.pre_settlement = 2001.
    assert p.request(q.instrument_id, q) == {}
    assert p.run_scenario(api, account, quotes)
    assert calls[-2] == (q.instrument_id, "BUY", "OPEN", 1, 2001.)
    assert not hasattr(api, "insert_order") and not hasattr(api, "_send_pack")


def test_option_margin_preview_retains_read_only_sell_protocol():
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    packets = []
    p = MarginPreview(lambda *args, **kw: None)
    p.enabled = True
    q = NS(instrument_id="DCE.m2701-C-2000", ins_class="OPTION", expired=False,
           pre_settlement=20., volume_multiple=10)
    response = {}
    api = NS(_account=NS(_get_account_key=lambda a:"key", _get_account_id=lambda a:"user"),
             _data={"trade":{"key":{"pre_insert_orders":{"key_user":response}}}},
             _send_pack=lambda pack: packets.append(pack.copy()), is_changing=lambda *args:False)
    account = object()
    assert p.request(q.instrument_id, q) == {}
    p.step(api, account, now=0)
    assert packets[0]["aid"] == "pre_insert_order"
    assert packets[0]["direction"] == "SELL" and packets[0]["volume"] == 1 and packets[0]["limit_price"] == 0
    response.update(exchange_id="DCE", instrument_id="wrong", direction="SELL", pre_margin=3000)
    p.step(api, account, updated=True, now=.5)
    assert p.request(q.instrument_id, q) == {}
    response.update(instrument_id="m2701-C-2000", pre_margin=2370.9)
    p.step(api, account, updated=True, now=1)
    assert packets[-1]["instrument_id"] == ""
    assert p.request(q.instrument_id, q) == {"SELL":2370.9}
    assert len(packets) == 2
    q.pre_settlement=21.
    assert p.request(q.instrument_id,q)=={}
    p.step(api,account,now=1000)
    p.step(api,account,now=1005.1)
    assert packets[-1]["instrument_id"]==""
    p.step(api,account,stopping=True,now=1006)
    assert all(x["aid"]=="pre_insert_order" and x["direction"]=="SELL" for x in packets)
    assert not hasattr(api,"insert_order")


def test_margin_projection_preserves_client_contract():
    data={"account":{"available":4000},"positions":[],"order_submission_enabled":True}
    q=NS(instrument_id="DCE.m2701",ins_class="FUTURE",expired=False,
         ask_price1=2001.,bid_price1=1999.,last_price=2000.,pre_settlement=2000.,
         volume_multiple=10,price_tick=1)
    f=dict(symbol="DCE.m2701",price_mode="opponent",limit_price="",quantity="2",holding_side="",change_basis="settlement")
    t=client_v1.ticket(data,q,f,{"SCENARIO":2000.})
    assert t["funding_text"]=="约多4002.00/空3998.00"
    assert t["futures_funding"] is not None and t["futures_funding"]["total"]=="4002.00"
    assert t["futures_funding"]["capacity"]==t["buy_capacity_text"]
    assert t["buy_capacity_text"]=="约1" and t["sell_capacity_text"]=="约2"
    # Estimates do not gate order admission.
    assert t["buy"]["enabled"] and t["sell"]["enabled"]
    t=client_v1.ticket(data,q,dict(f,price_mode="limit",limit_price="1800",quantity="1"),{"SCENARIO":2000.})
    assert t["funding_text"]=="约1800.00元"
    assert t["buy_capacity_text"]=="约2"
    t=client_v1.ticket(data,q,f)
    assert t["funding_text"]=="--" and t["buy_capacity_text"]=="—"
    option=NS(instrument_id="DCE.m2701-C-2000",ins_class="FUTURE_OPTION",expired=False,
              ask_price1=25.,bid_price1=24.,last_price=25.,pre_settlement=20.,volume_multiple=10,price_tick=.5)
    opt=dict(f,symbol=option.instrument_id)
    t=client_v1.ticket(data,option,opt,{"SELL":1200.})
    assert t["funding_text"]=="权利金 500.00 / 卖参考 2400.00"
    assert t["option_funding"]=={"premium":"500.00","sellReference":"2400.00"}
    assert t["futures_funding"] is None
    assert t["buy_capacity_text"]=="约16" and t["sell_capacity_text"]=="—"


def test_margin_deployer_health_under_existing_lock(monkeypatch,tmp_path):
    import fcntl
    import io
    from server.rebuild.ops import deploy_live_margin_v1_20261207 as deploy
    env=tmp_path/"environ"
    env.write_bytes(b"QIHUI_TRADE_ACCESS_KEY="+b"x"*48+b"\\0OTHER=secret\\0".replace(b"\\0",b"\0"))
    monkeypatch.setattr(deploy,"prop",lambda unit,key:"123")
    monkeypatch.setattr(deploy,"Path",lambda path:env)
    def fake_open(req,timeout):
        assert req.full_url=="http://127.0.0.1:8766/v1/trade/health"
        assert req.get_header("X-qihui-access")=="x"*48
        return io.BytesIO(b'{"mode":"live","protocol_version":1,"session_active":false}')
    monkeypatch.setattr(deploy.urllib.request,"build_opener",lambda *args:NS(open=fake_open))
    monkeypatch.setattr(deploy,"run",lambda *args,**kw: (_ for _ in ()).throw(AssertionError("nested deploy CLI")))
    with (tmp_path/"deploy.lock").open("w") as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        assert deploy.status()["session_active"] is False


def test_czce_option_margin_is_broker_reference_only():
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    p=MarginPreview(lambda *a,**k:None)
    p.enabled=True
    q=NS(instrument_id="CZCE.FG701C850",ins_class="OPTION",expired=False,
         pre_settlement=27.,volume_multiple=20.,ask_price1=15.5,bid_price1=14.5,
         last_price=15.,price_tick=.5)
    assert p.request(q.instrument_id,q)=={}
    assert list(p.wanted)==[(p.context(q,q.instrument_id),"SELL")]
    fields=dict(symbol=q.instrument_id,price_mode="opponent",limit_price="",quantity="1",
                holding_side="",change_basis="settlement")
    data={"account":{"available":1010.},"positions":[],"order_submission_enabled":True}
    result=client_v1.ticket(data,q,fields,{})
    assert result["funding_text"]=="权利金 310.00"
    assert result["sell_capacity_text"]=="—"
    assert result["buy"]["enabled"] and result["sell"]["enabled"]

def test_sdk_event_subscription_and_limit_without_quote():
    async def exercise():
        s=object.__new__(sdk.Session)
        s.data_lock=threading.Lock()
        s.subscribers=set()
        loop=asyncio.get_running_loop()
        a,b=asyncio.Event(),asyncio.Event()
        s.subscribe_updates(loop,a)
        s.subscribe_updates(loop,b)
        await asyncio.to_thread(s.notify_updates)
        await asyncio.wait_for(asyncio.gather(a.wait(),b.wait()),1)
        s.unsubscribe_updates(loop,a)
        a.clear()
        b.clear()
        await asyncio.to_thread(s.notify_updates)
        await asyncio.wait_for(b.wait(),1)
        assert not a.is_set()
        s.unsubscribe_updates(loop,b)
        assert not s.subscribers
    asyncio.run(exercise())
    fields=dict(symbol="DCE.m2701",price_mode="limit",limit_price="1950",quantity="1",
                holding_side="",change_basis="settlement")
    data=dict(account={"available":1000.},positions=[],order_submission_enabled=True)
    result=client_v1.ticket(data,None,fields)
    assert result["buy"]["enabled"] and result["buy"]["price"]==1950
    assert result["funding_text"]=="--"

def test_native_trade_sse_wire_and_update_delivery(monkeypatch,tmp_path):
    import json
    import httpx
    s=object.__new__(sdk.Session)
    s.data_lock=threading.Lock()
    s.subscribers=set()
    s.token="fixture-token"
    s.stop=threading.Event()
    s.inflight=0
    s.commands=__import__("queue").Queue()
    s.last_access=0
    data={"account":{"balance":1234.,"available":1234.},"positions":[],"orders":[],"fills":[],
          "trade_mode":"live","simulation_orders":False,"order_submission_enabled":True,"snapshot_age_ms":0}
    q=NS(ask_price1=2001.,bid_price1=1999.,last_price=2000.,price_tick=1.,expired=False)
    s.read=lambda:dict(data,account=dict(data["account"]))
    feedback=[]
    s.read_order_feedback=lambda:list(feedback)
    def wake():
        action,fields,done,result=s.commands.get_nowait()
        assert action=="ticket"
        result.update(status=200,reply={"ticket":client_v1.ticket(data,q,fields)})
        s.inflight-=1
        done.set()
    s.wake_commands=wake
    monkeypatch.setattr(sdk,"SESSION",s)
    monkeypatch.setattr(sdk,"MAINTENANCE",threading.Event())
    access="x"*48
    app=create_app(access,tmp_path/"unused.sqlite3")
    headers={"X-Qihui-Access":access,"Authorization":"Bearer fixture-token"}
    async def exercise(kind):
        frames=[]
        s.token="fixture-token"
        async def wrapped(scope,receive,send):
            async def observe(message):
                await send(message)
                if message["type"]=="http.response.body" and b"data:" in message.get("body",b""):
                    for line in message["body"].splitlines():
                        if line.startswith(b"data:"):
                            frames.append(json.loads(line[5:]))
                    if len(frames)==1:
                        if kind=="snapshot":
                            data["account"]["balance"]=5678.
                        elif kind=="orders":
                            feedback.append({"id":"fixture-order","feedback_text":"柜台回报"})
                        else:
                            q.ask_price1=2002.
                        s.notify_updates()
                    elif len(frames)==2:
                        s.token="invalidated"
                        s.notify_updates()
            await app(scope,receive,observe)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),base_url="http://test") as client:
            path="/v1/trade/stream/"+kind
            fields=dict(symbol="DCE.m2701",price_mode="opponent",limit_price="",quantity="1",
                        holding_side="",change_basis="settlement")
            if kind in ("snapshot","orders"):
                call=client.get(path,headers=headers)
            else:
                call=client.post(path,headers=headers,json=fields)
            reply=await asyncio.wait_for(call,timeout=3)
            assert reply.status_code==200 and reply.headers["content-type"].startswith("text/event-stream")
            assert len(frames)==2 and not s.subscribers
            if kind=="snapshot":
                assert [x["snapshot"]["account"]["balance"] for x in frames]==[1234.,5678.]
            elif kind=="orders":
                assert frames == [{"order_feedback":[]},{"order_feedback":[{"id":"fixture-order","feedback_text":"柜台回报"}]}]
            else:
                assert [x["ticket"]["buy"]["price"] for x in frames]==[2001.,2002.]
    asyncio.run(exercise("snapshot"))
    asyncio.run(exercise("ticket"))
    asyncio.run(exercise("orders"))

    async def invalidate_during_read(kind, reason):
        s.token="fixture-token"
        s.closing=False
        original=asyncio.to_thread
        observed=[]
        async def rotate_after_read(fn,*args,**kwargs):
            payload=await original(fn,*args,**kwargs)
            if isinstance(payload,dict) and ("order_feedback" if kind=="orders" else kind) in payload:
                observed.append(kind)
                with sdk.LOCK:
                    if reason=="rotation":
                        s.token="replacement-token"
                    else:
                        s.closing=True
                s.notify_updates()
            return payload
        try:
            with monkeypatch.context() as patch:
                patch.setattr(asyncio,"to_thread",rotate_after_read)
                async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),base_url="http://test") as client:
                    path="/v1/trade/stream/"+kind
                    fields=dict(symbol="DCE.m2701",price_mode="opponent",limit_price="",quantity="1",
                                holding_side="",change_basis="settlement")
                    call=client.get(path,headers=headers) if kind in ("snapshot","orders") else client.post(path,headers=headers,json=fields)
                    reply=await asyncio.wait_for(call,timeout=3)
                    assert reply.status_code==200
                    assert observed==[kind]
                    assert not any(line.startswith("data:") for line in reply.text.splitlines())
                    assert not s.subscribers
        finally:
            s.closing=False
            s.token="fixture-token"
    for kind in ("snapshot","ticket","orders"):
        for reason in ("rotation","logout"):
            asyncio.run(invalidate_during_read(kind,reason))

    # A genuine login rotation must send the typed terminal event to every
    # already-open old stream, rather than just closing it like a network loss.
    s.worker=NS(is_alive=lambda:True)
    s.matches=lambda *args:True
    s.ready=threading.Event(); s.ready.set()
    s.drafts={}
    async def replaced_stream(kind):
        s.token="fixture-token-"+kind
        old_headers=dict(headers,Authorization="Bearer "+s.token)
        frames=[]
        rotated=False
        async def wrapped(scope,receive,send):
            async def observe(message):
                nonlocal rotated
                await send(message)
                if message["type"]=="http.response.body":
                    for line in message.get("body",b"").splitlines():
                        if line.startswith(b"data:"):
                            frames.append(json.loads(line[5:]))
                    if frames and not rotated:
                        rotated=True
                        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),base_url="http://test") as login_client:
                            result=await login_client.post("/v1/trade/login",headers=headers,json={
                                "username":"fixture","password":"fixture","broker_account":"fixture","broker_password":"fixture","mode":"live"})
                            assert result.status_code==200,result.text
                            assert result.json()["token"] != old_headers["Authorization"].split(" ",1)[1]
            await app(scope,receive,observe)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),base_url="http://test") as client:
            path="/v1/trade/stream/"+kind
            fields=dict(symbol="DCE.m2701",price_mode="opponent",limit_price="",quantity="1",
                        holding_side="",change_basis="settlement")
            call=client.post(path,headers=old_headers,json=fields) if kind=="ticket" else client.get(path,headers=old_headers)
            response=await asyncio.wait_for(call,timeout=5)
            assert response.status_code==200
            assert len(frames)==2 and frames[-1]=={"session_error":"session_replaced"}
            assert not s.subscribers
    for kind in ("snapshot","orders","ticket"):
        asyncio.run(replaced_stream(kind))


def test_audit_queue_flushes_on_close(tmp_path):
    import json
    path=tmp_path/"audit.jsonl"
    sdk.configure_audit(str(path))
    try:
        sdk.audit("fixture_event",symbol="DCE.m2701")
    finally:
        sdk.close_audit()
    assert json.loads(path.read_text())["event"]=="fixture_event"
    assert path.stat().st_mode & 0o777 == 0o600

def test_logout_drain_is_event_driven():
    from types import SimpleNamespace
    stopped=threading.Event()
    notices=[]
    s=SimpleNamespace(inflight=1,closing=False,stop=stopped,
                      notify_updates=lambda:notices.append(True),
                      worker=SimpleNamespace(join=lambda timeout:None,is_alive=lambda:False))
    closed=threading.Event()
    def finish():
        assert sdk.close_session(s)
        closed.set()
    thread=threading.Thread(target=finish)
    thread.start()
    try:
        with sdk.IDLE:
            assert sdk.IDLE.wait_for(lambda:s.closing,timeout=1)
            assert not stopped.is_set() and not closed.is_set()
            s.inflight=0
            sdk.IDLE.notify_all()
        assert closed.wait(1)
        assert stopped.is_set() and notices
    finally:
        with sdk.IDLE:
            s.inflight=0
            sdk.IDLE.notify_all()
        thread.join(1)


def test_bank_probe_missing_and_empty_are_distinct_and_account_scoped():
    api=NS(_account=NS(_get_account_key=lambda a:"selected"),
           _data={"trade":{"other":{"banks":{"private":{}}, "transfers":{"secret":{}}},
                           "selected":{"banks":{}, "transfers":{}}}})
    result=sdk.bank_transfer_capability(api,object())
    assert result["transfer_enabled"] is False
    assert result["banks_present"] and result["bank_count"]==0
    assert result["transfers_present"] and result["transfer_count"]==0
    api._data["trade"]["selected"]={}
    result=sdk.bank_transfer_capability(api,object())
    assert result["status"]=="bank_data_not_observed"
    assert result["bank_count"] is None and result["transfer_count"] is None
    assert sdk.bank_transfer_capability(NS(),object())["status"]=="sdk_account_data_unavailable"


def test_margin_preview_requires_verified_private_dependencies(monkeypatch):
    from server.rebuild.live_cutover import margin_preview
    monkeypatch.setattr(margin_preview, "version", lambda _: "3.10.6")
    account=type("TqAccount",(),{})()
    api=NS(_send_pack=lambda p:None,is_changing=lambda *a:False,_data={},
           _account=NS(_get_account_key=lambda a:"key",_get_account_id=lambda a:"user"))
    preview=margin_preview.MarginPreview(lambda *a,**k:None)
    preview.configure(api,account)
    assert preview.enabled
    del api._account._get_account_id
    preview.configure(api,account)
    assert not preview.enabled


def test_margin_reply_for_invalidated_settlement_is_not_cached():
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    packets=[]
    preview=MarginPreview(lambda *a,**kw:None)
    preview.enabled=True
    q=NS(instrument_id="DCE.m2701-C-2000",ins_class="OPTION",expired=False,
         pre_settlement=2000.,volume_multiple=10)
    row={}
    api=NS(_account=NS(_get_account_key=lambda a:"key",_get_account_id=lambda a:"user"),
           _data={"trade":{"key":{"pre_insert_orders":{"key_user":row}}}},
           _send_pack=lambda pack:packets.append(pack.copy()),
           is_changing=lambda *a:False)
    account=object()
    preview.request(q.instrument_id,q)
    previous=preview.context(q,q.instrument_id)
    preview.step(api,account,now=0.)
    q.pre_settlement=2100.
    assert preview.request(q.instrument_id,q)=={}
    preview.step(api,account,now=.1)
    # Do not reuse the native request ID before the previous request drains.
    assert len(packets)==1 and preview.pending[0]==previous
    row.update(exchange_id="DCE",instrument_id="m2701-C-2000",direction="SELL",pre_margin=2000.)
    preview.step(api,account,updated=True,now=.2)
    assert (previous,"SELL") not in preview.cache
    assert len(packets)==3 and packets[1]["instrument_id"]==""
    assert preview.pending[0]==preview.context(q,q.instrument_id)
    assert preview.request(q.instrument_id,q)=={}
    # An invalid/expired quote also invalidates cached estimates.
    q.expired=True
    assert preview.request(q.instrument_id,q)=={}
    assert not preview.wanted and not preview.cache


def test_margin_cache_invalidates_same_price_on_delivery_and_quote_date():
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    p = MarginPreview(lambda *a,**kw:None)
    p.scenario_factory = object()
    q = NS(instrument_id="CZCE.MA701",ins_class="FUTURE",expired=False,
           pre_settlement=2500.,volume_multiple=10,delivery_year=2027,
           delivery_month=1,datetime="2026-12-07 21:00:00")
    first = p.context(q,q.instrument_id)
    p.cache[(first,"SCENARIO")] = 2500.
    assert p.request(q.instrument_id,q)=={"SCENARIO":2500.}
    q.datetime = "2026-12-07 21:01:00"
    assert p.request(q.instrument_id,q)=={"SCENARIO":2500.}
    q.datetime = "2026-12-08 09:00:00"
    assert p.request(q.instrument_id,q)=={}
    assert (first,"SCENARIO") not in p.cache
    second = p.context(q,q.instrument_id)
    p.cache[(second,"SCENARIO")] = 2600.
    assert p.request(q.instrument_id,q)=={"SCENARIO":2600.}
    q.delivery_year=2037
    assert p.request(q.instrument_id,q)=={}
    assert (second,"SCENARIO") not in p.cache


def test_trade_quote_identity_mismatch_never_drives_price_or_funding():
    data=dict(account={"available":10000.},positions=[],order_submission_enabled=True)
    fields=dict(symbol="DCE.m2701",price_mode="opponent",limit_price="",quantity="1",
                holding_side="",change_basis="settlement")
    wrong=NS(instrument_id="DCE.m2705",ins_class="FUTURE",ask_price1=2100.,
             bid_price1=2099.,last_price=2100.,price_tick=1.,
             pre_settlement=2000.,volume_multiple=10,expired=False)
    t=client_v1.ticket(data,wrong,fields,{"SCENARIO":3000.})
    assert not t["buy"]["enabled"] and not t["sell"]["enabled"]
    assert t["buy"]["price"] is None and t["funding_text"]=="--"
    assert client_v1.step(wrong,dict(fields,delta="1")) is None
    draft,payload=client_v1.prepare(data,wrong,dict(fields,action="open_long",close_type=""))
    assert not draft["can_confirm"] and payload is None
    manual=dict(fields,price_mode="limit",limit_price="1900")
    t=client_v1.ticket(data,wrong,manual,{"SCENARIO":3000.})
    assert t["buy"]["enabled"] and t["buy"]["price"]==1900.
    assert t["funding_text"]=="--" and t["quote_warning"]=="行情暂不可用"


def test_expired_quote_is_notice_not_local_limit_order_veto():
    data=dict(account={"available":1000.},positions=[],order_submission_enabled=True)
    fields=dict(symbol="DCE.m2701",price_mode="limit",limit_price="1950",quantity="1",
                holding_side="",change_basis="settlement")
    quote=NS(expired=True,price_tick=1.,last_price=2000.)
    t=client_v1.ticket(data,quote,fields)
    assert t["quote_warning"]=="合约已到期"
    assert t["buy"]["enabled"] and t["buy"]["price"]==1950.
    draft,payload=client_v1.prepare(data,quote,dict(fields,action="open_long",close_type=""))
    assert draft["can_confirm"] and "合约已到期" in draft["notices"]
    assert payload[1:]==("DCE.m2701","BUY","OPEN",1,1950.)


def test_quote_notice_distinguishes_scheduled_closure_from_staleness(monkeypatch):
    from datetime import datetime, timezone, timedelta
    tz=timezone(timedelta(hours=8))
    day=[["09:00:00","10:15:00"],["10:30:00","11:30:00"],["13:30:00","15:00:00"]]
    q=NS(instrument_id="CZCE.MA701",expired=False,datetime="2026-12-07 23:00:00",
         trading_time=NS(day=day,night=[["21:00:00","23:00:00"]]),
         ask_price1=3426.,bid_price1=3425.,last_price=3426.,price_tick=1.)
    def now(h,m,s=0):
        return datetime(2026,12,7,h,m,s,tzinfo=tz)
    for h,m in [(23,58),(0,30),(10,20),(12,0),(16,0)]:
        assert client_v1.quote_notices(q,now(h,m))==["当前非交易时间"]
    assert client_v1.quote_notices(q,now(23,0))==["当前非交易时间"]
    assert client_v1.quote_notices(q,now(22,0))==["报价非实时，请核对价格"]
    q.datetime="2026-12-07 21:30:00"
    assert client_v1.quote_notices(q,now(21,30,30))==[]
    assert client_v1.quote_notices(q,now(20,58))==["报价非实时，请核对价格"]
    q.trading_time={"day":day,"night":[["21:00:00","26:30:00"]]}
    assert client_v1.quote_notices(q,now(1,0))==["报价非实时，请核对价格"]
    assert client_v1.quote_notices(q,now(2,30))==["当前非交易时间"]
    for schedule in (None,{},{"day":day,"night":[["bad","23:00:00"]]}, {"day":[],"night":[]}):
        q.trading_time=schedule
        assert client_v1.quote_notices(q,now(23,58))==["报价非实时，请核对价格"]
    q.trading_time=NS(day=day,night=[["21:00:00","23:00:00"]])
    original=client_v1.quote_notices
    monkeypatch.setattr(client_v1,"quote_notices",lambda quote:original(quote,now(23,58)))
    fields=dict(symbol="CZCE.MA701",price_mode="opponent",limit_price="",quantity="1",
                holding_side="",change_basis="settlement")
    data=dict(account={"available":1010.},positions=[],order_submission_enabled=True)
    ticket=client_v1.ticket(data,q,fields)
    draft,payload=client_v1.prepare(data,q,dict(fields,action="open_long",close_type=""))
    assert ticket["quote_warning"]=="当前非交易时间" and draft["notices"]==["当前非交易时间"]
    assert ticket["buy"]["enabled"] and draft["can_confirm"] and payload[5]==3426.


def test_scenario_does_not_cache_invalidated_or_failed_trial():
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    p=MarginPreview(lambda *a,**k:None)
    q=NS(instrument_id="DCE.m2701",ins_class="FUTURE",expired=False,
         pre_settlement=2000.,volume_multiple=10)
    quotes={q.instrument_id:q}
    class Trial:
        def __init__(self,*args,**kwargs): pass
        def __enter__(self): return self
        def __exit__(self,*args): pass
        def scenario_insert_order(self,*args):
            q.pre_settlement=2100.
            p.request(q.instrument_id,q)
            return NS(status="FINISHED",volume_left=0)
        def scenario_get_account(self): return NS(margin=2000.)
    p.scenario_factory=Trial
    p.request(q.instrument_id,q)
    assert p.run_scenario(object(),object(),quotes)
    assert not p.cache and p.scenario_key is None
    class Failed(Trial):
        def scenario_insert_order(self,*args):
            return NS(status="FINISHED",volume_left=1)
        def scenario_get_account(self):
            raise AssertionError("failed trial must not publish margin")
    p.scenario_factory=Failed
    assert p.run_scenario(object(),object(),quotes)
    assert not p.cache and p.scenario_key is None


def test_disabled_option_preview_does_not_block_public_futures_scenario():
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    p = MarginPreview(lambda *a, **kw: None)
    p.enabled = True
    future = NS(instrument_id="DCE.m2701", ins_class="FUTURE", expired=False,
                pre_settlement=2000., volume_multiple=10)
    option = NS(instrument_id="DCE.m2701-C-2000", ins_class="OPTION", expired=False,
                pre_settlement=20., volume_multiple=10)
    calls = []
    class Trial:
        def __init__(self, *a, **kw): pass
        def __enter__(self): return self
        def __exit__(self, *a): pass
        def scenario_insert_order(self, *args):
            calls.append(args)
            return NS(status="FINISHED", volume_left=0)
        def scenario_get_account(self): return NS(margin=2000.)
    p.scenario_factory = Trial
    p.request(option.instrument_id, option)
    p.request(future.instrument_id, future)
    assert len(p.wanted) == 2
    # Legacy option capability may be disabled by its existing error path.
    p.enabled = False
    api, account = object(), object()
    p.step(api, account)
    assert p.run_scenario(api, account, {future.instrument_id:future})
    assert calls == [(future.instrument_id,"BUY","OPEN",1,2000.)]
    assert not p.wanted and p.request(option.instrument_id,option) == {}
    assert p.request(future.instrument_id,future) == {"SCENARIO":2000.}


def test_owner_reprojects_live_sdk_data_after_synchronous_scenario(monkeypatch,tmp_path):
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    monkeypatch.setattr(sdk,"SESSION",None)
    monkeypatch.setattr(sdk,"MAINTENANCE",threading.Event())
    symbol="DCE.m2701"
    q=NS(instrument_id=symbol,ins_class="FUTURE",expired=False,
         datetime=datetime.now(client_v1.TZ).strftime("%Y-%m-%d %H:%M:%S"),
         ask_price1=2001.,bid_price1=1999.,last_price=2000.,
         pre_settlement=2000.,volume_multiple=10,price_tick=1.)
    account=NS(balance=10000.,available=8000.,margin=2000.)
    orders={}
    calls=[]
    class API:
        def __init__(self, sdk_account, auth, loop):
            self.loop=loop
            self.owner=threading.get_ident()
            calls.append("connect")
        def get_account(self): return account
        def get_position(self): return {}
        def get_order(self): return orders
        def get_trade(self): return {}
        async def get_quote(self, code):
            assert code==symbol
            return q
        def create_task(self, coro): return self.loop.create_task(coro)
        def wait_update(self, deadline):
            self.loop.run_until_complete(asyncio.sleep(.005))
            return False  # No further outer SDK diff can trigger refresh.
        def is_changing(self,*args): return False
        def close(self): calls.append("close")
    class Trial:
        def __init__(self, api, *, account):
            assert threading.get_ident()==api.owner
            assert not api.loop.is_running()
            self.api=api
        def __enter__(self): return self
        def __exit__(self,*args): pass
        def scenario_insert_order(self, code,direction,offset,volume,price):
            assert (code,direction,offset,volume,price)==(symbol,"BUY","OPEN",1,2000.)
            calls.append("scenario")
            # Simulate live SDK state merged by the synchronous SDK query.
            account.balance=10500.
            orders["existing"]=NS(exchange_id="DCE",instrument_id="m2701",
                direction="BUY",offset="OPEN",limit_price=2000.,volume_orign=1,
                volume_left=0,status="FINISHED",last_msg="全部成交",
                insert_date_time=1,exchange_order_id="fixture")
            return NS(status="FINISHED",volume_left=0)
        def scenario_get_account(self): return NS(margin=2000.)
    def configure(self,api,account):
        self.scenario_factory=Trial
        self.enabled=False
    monkeypatch.setattr(MarginPreview,"configure",configure)
    monkeypatch.setitem(sys.modules,"tqsdk",NS(TqApi=API,TqAccount=lambda *a:a,TqAuth=lambda *a:a))
    key="x"*48
    app=create_app(key,tmp_path/"live.sqlite3")
    base="/v1/trade/"
    headers={"X-Qihui-Access":key}
    creds=dict(username="fixture-user",password="fixture-auth",broker_account="fixture",
               broker_password="fixture-pass",mode="live")
    fields=dict(symbol=symbol,price_mode="opponent",limit_price="",quantity="1",
                holding_side="",change_basis="settlement")
    with TestClient(app) as c:
        login=c.post(base+"login",headers=headers,json=creds)
        assert login.status_code==200,login.text
        auth=dict(headers,Authorization="Bearer "+login.json()["token"])
        assert login.json()["snapshot"]["account"]["balance"]==10000.
        first=c.post(base+"ticket",headers=auth,json=fields)
        assert first.status_code==200,first.text
        deadline=time.monotonic()+3
        while time.monotonic()<deadline:
            response=c.get(base+"snapshot",headers=auth)
            assert response.status_code==200,response.text
            snap=response.json()["snapshot"]
            if snap["account"]["balance"]==10500.:
                break
            time.sleep(.005)
        else:
            raise AssertionError("SDK state consumed by scenario was not reprojected")
        assert snap["orders"][0]["id"]=="existing"
        assert sdk.SESSION.read_order_feedback()[0]["id"]=="existing"
        ticket=c.post(base+"ticket",headers=auth,json=fields).json()["ticket"]
        assert ticket["futures_funding"]["margin"]=="2001.00"
        assert calls==["connect","scenario"]
    assert calls==["connect","scenario","close"]
