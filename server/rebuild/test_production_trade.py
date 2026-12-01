import importlib
import os
from types import SimpleNamespace as NS
import queue
import threading
from pathlib import Path

from fastapi.testclient import TestClient


def test_production_transport_without_sdk(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(Path(__file__).resolve().parents[2]))
    mod = importlib.import_module("server.rebuild.production_trade")
    sdk = mod.sdk
    monkeypatch.setattr(sdk,"TRADE_MODE","simulation")
    monkeypatch.setattr(sdk,"SESSION",None)
    monkeypatch.setattr(sdk,"MAINTENANCE",threading.Event())

    class Worker:
        mode = "simulation"
        def __init__(self,username,password,keepalive=False):
            self.token = "test"
            self.credentials = (username,password)
            self.inflight = 0
            self.last_access = 0
            self.age = 5
            self.ready = threading.Event()
            self.stop = threading.Event()
            self.commands = queue.Queue()
            self.calls = []
            self.funding = NS(request=lambda symbol: {"symbol":symbol,"source":"otg_pre_margin","enabled":True,"buy_per_lot":None,"sell_per_lot":9888.0,"buy_age_ms":None,"sell_age_ms":10})
            self.worker = threading.Thread(target=self.run)
            self.worker.start()
            self.ready.set()
        def matches(self,username,password):
            return self.credentials==(username,password)
        def read(self):
            account=NS(balance=100000., available=80000., margin=20000.,
                       risk_ratio=float("nan"), commission=12., close_profit=125.5)
            position=NS(pos_long=3,pos_short=0,volume_long_frozen=1,volume_short_frozen=0,
                        pos_long_today=2,pos_long_his=1,volume_long_frozen_today=1,
                        volume_long_frozen_his=0,pos_short_today=0,pos_short_his=0,
                        volume_short_frozen_today=0,volume_short_frozen_his=0,
                        open_price_long=2500.)
            def order(status,remaining,**flags):
                return NS(exchange_id="SHFE",instrument_id="rb2701",direction="BUY",
                          offset="OPEN",limit_price=2500.,volume_orign=3,volume_left=remaining,
                          status=status,last_msg="SDK原始消息",insert_date_time=1796000000000000000,
                          **flags)
            orders={"working":order("ALIVE",3,is_online=True),
                    "partial":order("ALIVE",2,is_online=True),
                    "terminal":order("FINISHED",2,is_dead=True,is_error=False),
                    "filled":order("FINISHED",0,is_dead=True),
                    "rejected":order("FINISHED",3,is_dead=True,is_error=True)}
            fills={"fill1":NS(order_id="filled",exchange_id="SHFE",instrument_id="rb2701",
                               direction="SELL",offset="CLOSE",price=2500.,volume=3,
                               trade_date_time=1796000000000000000)}
            data=sdk.snapshot(account,{"SHFE.rb2701":position},orders,fills)
            return dict(data,trade_mode="simulation",simulation_orders=True,
                        order_submission_enabled=True,snapshot_age_ms=self.age,
                        sdk_update_age_ms=60_000)
        def run(self):
            while not self.stop.is_set():
                try:
                    action,payload,done,result=self.commands.get(timeout=.01)
                except queue.Empty:
                    continue
                with sdk.LOCK:
                    self.calls.append((action,payload))
                    result["started"]=True
                    result["status"]=200
                    self.inflight-=1
                    done.set()

    monkeypatch.setattr(sdk,"Session",Worker)
    key = "a"*32
    app=mod.create_app(key)
    base="/v1/trade/"
    with TestClient(app) as noauth:
        assert noauth.get(base+"health").status_code==403
    with TestClient(app,headers={"X-Qihui-Access":key}) as c:
        assert c.get(base+"health").json()["transport"]=="fastapi-uvicorn"
        assert c.get(base+"snapshot").status_code==401
        creds={"username":"u","password":"secret","mode":"simulation"}
        assert c.post(base+"login",json=dict(creds,mode="live_readonly")).status_code==400
        for invalid in (None, [], [1], 1, True, "login"):
            assert c.post(base+"login",json=invalid).status_code==400
        assert sdk.SESSION is None
        login=c.post(base+"login",json=creds)
        assert login.status_code==200
        bearer={"Authorization":"Bearer "+login.json()["token"]}
        snapshot_reply=c.get(base+"snapshot",headers=bearer)
        assert snapshot_reply.json()["snapshot"]==login.json()["snapshot"]
        assert snapshot_reply.json()["snapshot"]["account"]["close_profit"] == 125.5
        assert "calculated_close_profit" not in snapshot_reply.json()["snapshot"]["fills"][0]
        fixture_dir=os.environ.get("QIHUI_WIRE_FIXTURE_DIR")
        if fixture_dir:
            out=Path(fixture_dir)
            out.mkdir(parents=True,exist_ok=True)
            (out/"trade-login.json").write_bytes(login.content)
            (out/"trade-snapshot.json").write_bytes(snapshot_reply.content)
        assert c.post(base+"login",json=creds).status_code==429
        req=dict(id="b"*32,symbol="DCE.m2701",direction="BUY",offset="OPEN",quantity=1,price=2000)
        for action in ("order","cancel"):
            for invalid in (None, [], 1, False, "invalid"):
                assert c.post(base+action,headers=bearer,json=invalid).status_code==400
        assert c.post(base+"funding",json={"symbol":"DCE.p2701-C-8000"}).status_code==401
        assert c.post(base+"funding",headers=bearer,json={"symbol":"bad"}).status_code==400
        preview=c.post(base+"funding",headers=bearer,json={"symbol":"DCE.p2701-C-8000"})
        assert preview.status_code==200 and preview.json()["funding"]["sell_per_lot"]==9888.0
        assert sdk.SESSION.calls==[]
        assert c.post(base+"order",headers=bearer,json=dict(req,quantity=True)).status_code==400
        assert c.post(base+"order",headers=bearer,json=dict(req,price="2000")).status_code==400
        assert c.post(base+"order",headers=bearer,json=dict(req,offset="CLOSETODAY")).status_code==400
        assert c.post(base+"order",headers=bearer,json=req).json()["broker_acknowledged"] is False
        s=sdk.SESSION
        assert s.calls==[("order",("b"*32,"DCE.m2701","BUY","OPEN",1,2000.0))]
        s.age=5001
        assert c.post(base+"order",headers=bearer,json=req).status_code==503
        s.age=0
        sdk.MAINTENANCE.set()
        assert c.post(base+"cancel",headers=bearer,json={"id":req["id"]}).status_code==503
        sdk.MAINTENANCE.clear()
        assert c.post(base+"cancel",headers=bearer,json={"id":req["id"]}).status_code==200
        assert c.post(base+"logout",headers=bearer,json={}).status_code==200
        assert s.stop.is_set()
        assert c.get(base+"snapshot",headers=bearer).status_code==401
    assert not s.worker.is_alive()
    assert not (tmp_path/"intents.db").exists()

    # Configured startup is a single login, not a recovery loop.
    import time
    monkeypatch.setenv("QIHUI_TRADE_AUTO_LOGIN","1")
    monkeypatch.setenv("QIHUI_TQ_USERNAME","u")
    monkeypatch.setenv("QIHUI_TQ_PASSWORD","secret")
    created=[]
    def factory(*args,**kwargs):
        worker=Worker(*args,**kwargs)
        created.append(worker)
        return worker
    monkeypatch.setattr(sdk,"Session",factory)
    with TestClient(mod.create_app(key,auto_login=True),headers={"X-Qihui-Access":key}) as c:
        assert len(created)==1
        first=created[0]
        first.stop.set()
        first.worker.join(2)
        assert not first.worker.is_alive()
        time.sleep(.65)
        assert len(created)==1
        assert c.get(base+"health").json()["session_active"] is False
        assert c.get(base+"snapshot",headers={"Authorization":"Bearer "+first.token}).status_code==401
        assert c.post(base+"login",json=creds).status_code==200
        assert len(created)==2
        assert c.get(base+"health").json()["session_active"] is True
