"""Offline transport and SDK-call contract; no brokerage credentials/network."""
import sys
import threading
import time
from types import SimpleNamespace as NS
from fastapi.testclient import TestClient
from server.rebuild.live_cutover import trade_gateway as sdk
from server.rebuild.live_cutover.production_trade import create_app

def test_galaxy_live_api(monkeypatch,tmp_path):
    monkeypatch.setattr(sdk,"SESSION",None)
    monkeypatch.setattr(sdk,"MAINTENANCE",threading.Event())
    monkeypatch.setattr(sdk,"AUTO_RECOVERY_PAUSED",threading.Event())
    calls=[]
    orders={}
    class API:
        def __init__(self,account,auth):
            assert account==("Y银河期货","fixture","fixture-pass")
            assert auth==("fixture-user","fixture-auth")
            calls.append(("connect",))
        def get_account(self):
            return NS(balance=12345.,available=10000.,margin=2345.)
        def get_position(self):
            return {"DCE.m2701": NS(pos_long=2,pos_short=0,float_profit=20.)}
        def get_order(self):
            return orders
        def get_trade(self):
            return {}
        def wait_update(self,deadline):
            time.sleep(.01)
            return True
        def insert_order(self,**kw):
            calls.append(("insert",kw))
            exchange,instrument=kw["symbol"].split(".")
            orders[kw["order_id"]]=NS(exchange_id=exchange,instrument_id=instrument,
                direction=kw["direction"],offset=kw["offset"],limit_price=kw["limit_price"],
                volume_orign=kw["volume"],volume_left=kw["volume"],status="ALIVE",
                last_msg="",insert_date_time=1,exchange_order_id="fixture-exchange",
                is_online=True)
        def cancel_order(self,order):
            calls.append(("cancel",))
            order.status="FINISHED"
            order.last_msg="撤单成功"
        def close(self):
            calls.append(("close",))
    monkeypatch.setitem(sys.modules,"tqsdk",NS(TqApi=API,TqAccount=lambda *a:a,TqAuth=lambda *a:a))
    key="x"*48
    app=create_app(key,tmp_path/"live.sqlite3")
    base="/v1/trade/"
    headers={"X-Qihui-Access":key}
    creds={"username":"fixture-user","password":"fixture-auth","broker_account":"fixture","broker_password":"fixture-pass","mode":"live"}
    with TestClient(app) as c:
        assert c.get(base+"health").status_code==403
        assert c.get(base+"health",headers=headers).json()["mode"]=="live"
        for mode in ("simulation","live_readonly"):
            assert c.post(base+"login",headers=headers,json=dict(creds,mode=mode)).status_code==400
        assert c.post(base+"login",headers=headers,json={k:v for k,v in creds.items() if k!="broker_password"}).status_code==400
        assert not calls
        login=c.post(base+"login",headers=headers,json=creds)
        assert login.status_code==200, login.text
        data=login.json()["snapshot"]
        assert data["trade_mode"]=="live"
        assert data["simulation_orders"] is False
        assert data["order_submission_enabled"] is True
        assert data["account"]["balance"]==12345.
        assert data["positions"][0]["long"]==2
        auth=dict(headers,Authorization="Bearer "+login.json()["token"])
        assert sdk.SESSION.matches("fixture-user","fixture-auth","fixture","fixture-pass")
        assert not sdk.SESSION.matches("fixture-user","fixture-auth","other","fixture-pass")
        assert not sdk.SESSION.matches("fixture-user","fixture-auth","fixture","wrong")
        req=dict(id="a"*32,symbol="DCE.m2701",direction="BUY",offset="OPEN",quantity=1,price=2000.)
        assert c.post(base+"order",headers=headers,json=req).status_code==401
        assert c.post(base+"order",headers=auth,json=req).status_code==200
        assert c.post(base+"order",headers=auth,json=req).status_code==200
        assert len([x for x in calls if x[0]=="insert"])==1
        assert c.post(base+"order",headers=auth,json=dict(req,quantity=2)).status_code==409
        assert c.post(base+"cancel",headers=auth,json={"id":req["id"]}).status_code==200
        assert len([x for x in calls if x[0]=="cancel"])==1
        option=dict(req,id="b"*32,symbol="DCE.m2701-C-2000",direction="SELL")
        assert c.post(base+"order",headers=auth,json=option).status_code==200
        close=dict(req,id="c"*32,direction="SELL",offset="CLOSE")
        assert c.post(base+"order",headers=auth,json=close).status_code==200
        split=dict(req,id="d"*32,symbol="SHFE.rb2701",offset="CLOSETODAY")
        assert c.post(base+"order",headers=auth,json=split).status_code==200
        assert c.post(base+"funding",headers=auth,json={"symbol":req["symbol"]}).json()["funding"]["enabled"] is False
        assert c.post(base+"logout",headers=auth,json={}).status_code==200
        assert c.get(base+"snapshot",headers=auth).status_code==401
    assert calls[-1]==("close",)
    assert len([x for x in calls if x[0]=="connect"])==1
    assert len([x for x in calls if x[0]=="insert"])==4

def test_live_intent_survives_worker_restart(monkeypatch,tmp_path):
    # No SDK instance: exercise the existing durable replay guard directly.
    ledger=sdk.OrderIntentLedger(tmp_path/"live.sqlite3")
    monkeypatch.setattr(sdk,"ORDER_LEDGER",ledger)
    payload=("a"*32,"DCE.m2701","BUY","OPEN",1,2000.)
    def session():
        s=object.__new__(sdk.Session)
        s.mode="live";s.broker_account="fixture";s.seen={};s.submitted=set()
        return s
    first=session()
    sent=[]
    api=NS(insert_order=lambda **kw:sent.append(kw))
    assert first.submit_order(api,{},payload)==200
    assert session().submit_order(api,{},payload)==503
    assert len(sent)==1
