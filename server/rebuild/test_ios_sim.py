import importlib
import queue
import sys
import threading
from pathlib import Path

from fastapi.testclient import TestClient


def test_ios_simulation_protocol(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(Path(__file__).resolve().parents[2]))
    sim = importlib.import_module("server.rebuild.ios_sim")
    class Worker:
        def __init__(self, username, password):
            self.ready = threading.Event()
            self.ready.set()
            self.stop = threading.Event()
            self.inflight = 0
            self.commands = queue.Queue()
            self.worker = threading.Thread(target=self.run)
            self.worker.start()

        def run(self):
            while not self.stop.is_set():
                try:
                    action, payload, done, result = self.commands.get(timeout=.01)
                except queue.Empty:
                    continue
                with sim.protocol.LOCK:
                    result["status"] = 200
                    self.inflight -= 1
                    done.set()

        def read(self):
            return dict(trade_mode="simulation", simulation_orders=True,
                        order_submission_enabled=True, sdk_update_age_ms=10)

    key = "a" * 32
    app = sim.create_app(key, tmp_path/"intents.db", session_factory=Worker)
    with TestClient(app, headers={"X-Qihui-Access": key}) as client:
        base = "/v1/trade/"
        creds = dict(username="u", password="test-only", mode="simulation")
        assert client.post(base+"login", json=dict(creds, mode="live_readonly")).status_code == 400
        login = client.post(base+"login", json=creds).json()
        bearer = {"Authorization": "Bearer "+login["token"]}
        assert client.get(base+"snapshot").status_code == 401
        assert client.get(base+"snapshot", headers=bearer).json()["snapshot"] == login["snapshot"]
        req = dict(id="a"*32, symbol="DCE.m2701", direction="BUY", offset="OPEN", quantity=1, price=2000)
        assert client.post(base+"order", headers=bearer, json=dict(req, quantity=True)).status_code == 400
        assert client.post(base+"order", headers=bearer, json=req).json()["broker_acknowledged"] is False
        assert client.post(base+"cancel", headers=bearer, json={"id": req["id"]}).status_code == 200
        assert client.post(base+"logout", headers=bearer, json={}).status_code == 200
        assert client.get(base+"snapshot", headers=bearer).status_code == 401
