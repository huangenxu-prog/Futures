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

def test_galaxy_live_api(monkeypatch,tmp_path):
    monkeypatch.setattr(sdk,"SESSION",None)
    monkeypatch.setattr(sdk,"MAINTENANCE",threading.Event())
    monkeypatch.setattr(sdk,"AUTO_RECOVERY_PAUSED",threading.Event())
    calls,orders,tasks=[],{},[]
    q = NS(ask_price1=2001.,bid_price1=1999.,last_price=2000.,price_tick=1.,
           datetime=datetime.now(client_v1.TZ).strftime("%Y-%m-%d %H:%M:%S"),
           pre_settlement=1980.,open=1990.,volume_multiple=10,expired=False)
    class API:
        def __init__(self,account,auth):
            assert account==("Y银河期货","fixture","fixture-pass")
            assert auth==("fixture-user","fixture-auth")
            self.owner=threading.get_ident()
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
            tasks.append(coro)
            return coro
        def wait_update(self,deadline):
            while tasks: asyncio.run(tasks.pop(0))
            time.sleep(.01)
            return True
        def insert_order(self,**kw):
            assert threading.get_ident()==self.owner
            calls.append(("insert",kw))
            exchange,instrument=kw["symbol"].split(".")
            orders[kw["order_id"]]=NS(exchange_id=exchange,instrument_id=instrument,
                direction=kw["direction"],offset=kw["offset"],limit_price=kw["limit_price"],
                volume_orign=kw["volume"],volume_left=kw["volume"],status="ALIVE",
                last_msg="",insert_date_time=1,exchange_order_id="fixture-exchange",is_online=True)
        def cancel_order(self,order):
            assert threading.get_ident()==self.owner
            calls.append(("cancel",))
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
        opt=dict(fields,symbol="DCE.m2701-C-2000")
        assert "权利金" in ticket(opt)["funding_text"]
        assert confirm(prepare(opt,"open_short")).status_code==200
        close=prepare(fields,"close_long")
        assert close["close_type"] is None and close["can_confirm"]
        assert confirm(close).status_code==200
        split=dict(fields,symbol="SHFE.rb2701",quantity="2")
        assert ticket(split)["close_sides"]==["long","short"]
        today=prepare(split,"close_long")
        assert today["close_type"]=="today" and "平今" in today["action_text"]
        his=prepare(split,"close_long","his")
        assert his["close_type"]=="his" and his["id"]!=today["id"]
        assert confirm(today).status_code==200
        sent=[x[1] for x in calls if x[0]=="insert"]
        assert len(sent)==4 and sent[-1]["offset"]=="CLOSETODAY"
        assert sent[-1]["direction"]=="SELL" and sent[-1]["volume"]==2
        expired=prepare(fields,"open_long")
        with sdk.LOCK:
            sdk.SESSION.drafts[expired["id"]]["expires"]=time.monotonic()-1
        assert confirm(expired).status_code==409
        assert len([x for x in calls if x[0]=="insert"])==4
        # Rotation of a session token invalidates its unconfirmed drafts.
        old_draft=prepare(fields,"open_long")
        monkeypatch.setattr(sdk,"LAST_LOGIN",0.)
        new=c.post(base+"login",headers=headers,json=creds)
        assert new.status_code==200,new.text
        newauth=dict(headers,Authorization="Bearer "+new.json()["token"])
        assert confirm(old_draft).status_code==401
        assert confirm(old_draft,newauth).status_code==409
        assert c.post(base+"logout",headers=newauth,json={}).status_code==200
        assert c.get(base+"snapshot",headers=newauth).status_code==401
    assert calls[-1]==("close",)
    assert len([x for x in calls if x[0]=="connect"])==1
    assert len([x for x in calls if x[0]=="insert"])==4

def test_live_intent_survives_worker_restart(monkeypatch,tmp_path):
    ledger=sdk.OrderIntentLedger(tmp_path/"live.sqlite3")
    monkeypatch.setattr(sdk,"ORDER_LEDGER",ledger)
    payload=("a"*32,"DCE.m2701","BUY","OPEN",1,2000.)
    def session(account="fixture"):
        s=object.__new__(sdk.Session)
        s.mode="live";s.broker_account=account;s.seen={};s.submitted=set()
        return s
    sent=[]
    api=NS(insert_order=lambda **kw:sent.append(kw))
    assert session().submit_order(api,{},payload)==200
    assert session().submit_order(api,{},payload)==503
    assert session("another").ledger_namespace()!=session().ledger_namespace()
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


def test_margin_preview_is_read_only_and_directional():
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    events,packets=[],[]
    p=MarginPreview(lambda event,**kw:events.append((event,kw)))
    p.enabled=True
    q=NS(instrument_id="DCE.m2701",ins_class="FUTURE",expired=False,pre_settlement=2000.,volume_multiple=10)
    response={}
    api=NS(_account=NS(_get_account_key=lambda a:"account-key",_get_account_id=lambda a:"user"),
           _data={"trade":{"account-key":{"pre_insert_orders":{"account-key_user":response}}}},
           _send_pack=lambda pack:packets.append(pack.copy()),is_changing=lambda *args:False)
    account=object()
    assert p.request("DCE.m2701",q,now=0)=={}
    p.step(api,account,now=0)
    assert packets[0]["aid"]=="pre_insert_order"
    assert packets[0]["direction"]=="BUY" and packets[0]["volume"]==1 and packets[0]["limit_price"]==0
    response.update(exchange_id="DCE",instrument_id="wrong",direction="BUY",pre_margin=3000)
    p.step(api,account,updated=True,now=.5)
    assert p.request("DCE.m2701",q,now=.5)=={}
    response.update(instrument_id="m2701",pre_margin=2370.9)
    p.step(api,account,updated=True,now=1)
    assert packets[-1]["instrument_id"]==""
    assert p.request("DCE.m2701",q,now=1)=={"BUY":2370.9}
    p.step(api,account,now=1.5)
    assert len(packets)==2
    p.step(api,account,now=2.2)
    assert packets[-1]["direction"]=="SELL"
    p.step(api,account,updated=True,now=2.5)
    assert p.request("DCE.m2701",q,now=2.5)=={"BUY":2370.9}
    response.update(direction="SELL",pre_margin=2500.)
    p.step(api,account,updated=True,now=3)
    assert p.request("DCE.m2701",q,now=3)=={"BUY":2370.9,"SELL":2500.}
    # Expired cached results and stale matching replies are never accepted.
    p.request("DCE.m2701",q,now=125)
    p.step(api,account,now=125)
    p.step(api,account,now=130.1,updated=False)
    p.request("DCE.m2701",q,now=131)
    p.step(api,account,now=131.3)
    p.step(api,account,updated=True,now=131.5)
    assert p.request("DCE.m2701",q,now=131.5)=={}
    p.step(api,account,stopping=True,now=132)
    assert all(x["aid"]=="pre_insert_order" for x in packets)
    assert packets[-1]["instrument_id"]==""
    # No actual SDK insert_order method exists on this fixture.
    assert not hasattr(api,"insert_order")

def test_margin_projection_preserves_client_contract():
    data={"account":{"available":4000},"positions":[],"order_submission_enabled":True}
    q=NS(instrument_id="DCE.m2701",ins_class="FUTURE",expired=False,
         ask_price1=2001.,bid_price1=1999.,last_price=2000.,pre_settlement=2000.,
         volume_multiple=10,price_tick=1)
    f=dict(symbol="DCE.m2701",price_mode="opponent",limit_price="",quantity="2",holding_side="",change_basis="settlement")
    t=client_v1.ticket(data,q,f,{"BUY":2000.,"SELL":3000.})
    assert t["funding_text"]=="约多4002.00/空5997.00"
    assert t["buy_capacity_text"]=="约1" and t["sell_capacity_text"]=="约1"
    # Estimates do not gate order admission.
    assert t["buy"]["enabled"] and t["sell"]["enabled"]
    t=client_v1.ticket(data,q,dict(f,price_mode="limit",limit_price="1800",quantity="1"),{"BUY":2000.,"SELL":3000.})
    assert t["funding_text"]=="约多1800.00/空2700.00"
    assert t["buy_capacity_text"]=="约2"
    t=client_v1.ticket(data,q,f)
    assert t["funding_text"]=="--" and t["buy_capacity_text"]=="—"
    option=NS(instrument_id="DCE.m2701-C-2000",ins_class="FUTURE_OPTION",expired=False,
              ask_price1=25.,bid_price1=24.,last_price=25.,pre_settlement=20.,volume_multiple=10,price_tick=.5)
    opt=dict(f,symbol=option.instrument_id)
    t=client_v1.ticket(data,option,opt,{"SELL":1200.})
    assert t["funding_text"]=="权利金 500.00 / 卖参考 2400.00"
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


def test_czce_option_margin_rule_uses_underlying_account_and_settlement():
    from server.rebuild.live_cutover.margin_preview import MarginPreview
    p=MarginPreview(lambda *a,**k:None)
    p.enabled=True
    future=NS(instrument_id="CZCE.FG701",ins_class="FUTURE",expired=False,pre_settlement=879.,volume_multiple=20.)
    q=NS(instrument_id="CZCE.FG701C850",ins_class="OPTION",expired=False,underlying_symbol="CZCE.FG701",
         option_class="CALL",strike_price=850.,pre_settlement=27.,volume_multiple=20.,
         ask_price1=15.5,bid_price1=14.5,last_price=15.,price_tick=.5)
    ctx=p.context(future,future.instrument_id)
    p.cache[(ctx,"BUY")]=(2812.8,1.)
    assert p.request(q.instrument_id,q,now=2,underlying_quote=future)=={}
    assert p.current==ctx
    p.cache[(ctx,"SELL")]=(2812.8,1.)
    margins=p.request(q.instrument_id,q,now=2,underlying_quote=future)
    assert abs(margins["OPTION_ESTIMATE"]-3352.8)<1e-6
    f=dict(symbol=q.instrument_id,price_mode="opponent",limit_price="",quantity="1",holding_side="",change_basis="settlement")
    data={"account":{"available":1010.},"positions":[],"order_submission_enabled":True}
    t=client_v1.ticket(data,q,f,margins)
    assert t["funding_text"]=="权利金 310.00 / 卖估 3352.80"
    assert t["buy_capacity_text"]=="约3" and t["sell_capacity_text"]=="约0"
    t=client_v1.ticket(data,q,dict(f,quantity="2",price_mode="limit",limit_price="16"),margins)
    assert t["funding_text"]=="权利金 640.00 / 卖估 6705.60"
    assert p.request(q.instrument_id,q,now=122,underlying_quote=future)=={}
    # Put OTM and floor use previous settlement, not current bid.
    put=NS(**dict(vars(q),instrument_id="CZCE.FG701P700",option_class="PUT",strike_price=700.))
    assert abs(p.option_estimate(put.instrument_id,put,future,{"BUY":2812.8,"SELL":2812.8})-1946.4)<1e-6
    assert p.option_estimate(q.instrument_id,q,future,{"BUY":2812.8}) is None
    wrong=NS(**dict(vars(future),instrument_id="CZCE.FG705"))
    assert p.option_estimate(q.instrument_id,q,wrong,{"BUY":2812.8,"SELL":2812.8}) is None
    assert p.option_underlying("DCE.m2701-C-2000",q) is None
    mismatch=NS(**dict(vars(q),underlying_symbol="CZCE.FG705"))
    assert p.option_underlying(q.instrument_id,mismatch) is None
