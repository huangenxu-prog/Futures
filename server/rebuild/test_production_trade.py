import importlib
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
    monkeypatch.setattr(sdk,"AUTO_RECOVERY_PAUSED",threading.Event())
    monkeypatch.setattr(sdk,"ORDER_LEDGER",None)

    class Worker:
        mode = "simulation"
        def __init__(self,username,password):
            self.token = "test"
            self.credentials = (username,password)
            self.inflight = 0
            self.last_access = 0
            self.age = 5
            self.ready = threading.Event()
            self.stop = threading.Event()
            self.commands = queue.Queue()
            self.calls = []
            self.worker = threading.Thread(target=self.run)
            self.worker.start()
            self.ready.set()
        def matches(self,username,password):
            return self.credentials==(username,password)
        def read(self):
            return dict(trade_mode="simulation",simulation_orders=True,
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
    app=mod.create_app(key,tmp_path/"intents.db")
    base="/v1/trade/"
    with TestClient(app) as noauth:
        assert noauth.get(base+"health").status_code==403
    with TestClient(app,headers={"X-Qihui-Access":key}) as c:
        assert c.get(base+"health").json()["transport"]=="fastapi-uvicorn"
        assert c.get(base+"snapshot").status_code==401
        creds={"username":"u","password":"secret","mode":"simulation"}
        assert c.post(base+"login",json=dict(creds,mode="live_readonly")).status_code==400
        assert c.post(base+"login",json=[]).status_code==400
        login=c.post(base+"login",json=creds)
        assert login.status_code==200
        bearer={"Authorization":"Bearer "+login.json()["token"]}
        assert c.get(base+"snapshot",headers=bearer).json()["snapshot"]==login.json()["snapshot"]
        assert c.post(base+"login",json=creds).status_code==429
        req=dict(id="b"*32,symbol="DCE.m2701",direction="BUY",offset="OPEN",quantity=1,price=2000)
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
        assert sdk.AUTO_RECOVERY_PAUSED.is_set()
        assert c.get(base+"snapshot",headers=bearer).status_code==401
    assert not s.worker.is_alive()
