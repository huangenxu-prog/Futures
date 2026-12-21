"""Read-only profit calendar API tests, no real SDK or brokerage session."""
import os
from queue import Queue
import threading
from datetime import datetime
from types import SimpleNamespace as NS

from fastapi.testclient import TestClient
from server.profit.daily_profit import Ledger, galaxy_scope
from server.profit.close_calendar import CloseLedger, BASIS
from server.rebuild.live_cutover import trade_gateway as sdk, client_v1
from server.rebuild.live_cutover.production_trade import create_app

def test_profit_calendar_account_isolation(tmp_path, monkeypatch):
    monkeypatch.setattr(sdk, "SESSION", None)
    key = "x" * 48
    app = create_app(key, tmp_path/"intent.sqlite3")
    year = datetime.now(client_v1.TZ).year
    db = Ledger(tmp_path/"daily-profit.sqlite3")
    day = f"{year}-01-05"
    db.put(galaxy_scope("fixture-a"), day, 100, 10, settled=True)
    db.put(galaxy_scope("fixture-b"), day, -200, 11, settled=True)
    assert os.stat(db.path).st_mode & 0o777 == 0o600
    close_db = CloseLedger(db.path)
    close_db.save(galaxy_scope("fixture-a"), [(day,"real-1",100000,True,12,dict(symbol="DCE.p2703",side="long",quantity=1,open_cost="8000",close_price=8100,gross_cents=100000,fee_cents=None))])
    close_db.save(galaxy_scope("fixture-b"), [(day,"real-2",None,True,13)])
    endpoint = f"/v1/trade/profit-calendar?year={year}"
    headers = {"X-Qihui-Access":key, "Authorization":"Bearer fixture-token"}
    with TestClient(app) as c:
        assert c.get(endpoint).status_code == 403
        assert c.get(endpoint,headers=headers).status_code == 401
        try:
            session = NS(token="fixture-token",stop=threading.Event(),closing=False,
                         account_scope=lambda:galaxy_scope("fixture-a"),commands=Queue(),inflight=0)
            def wake():
                action,payload,done,result=session.commands.get_nowait()
                assert action=="trading_calendar" and payload==year
                result.update(status=200,reply={"trading_days":[{"date":day,"trading":True}]})
                session.inflight-=1
                done.set()
            session.wake_commands=wake
            monkeypatch.setattr(sdk,"SESSION",session)
            response = c.get(endpoint,headers=headers)
            assert response.status_code == 200
            assert response.json()["records"] == [{"trading_day":day,"net_cents":100,"observed_at":10,"settled":True}]
            assert response.json()["trading_days"] == [{"date":day,"trading":True}]
            assert response.headers["Cache-Control"] == "no-store"
            assert c.get("/v1/trade/profit-calendar?year=1900",headers=headers).status_code == 400
            realized = c.get(endpoint + "&basis=" + BASIS, headers=headers).json()
            assert realized["basis"] == BASIS
            assert realized["records"] == [{"trading_day":day,"net_cents":100000,"observed_at":12,
                                              "settled":True,"known_count":1,"missing_count":0,"fee_missing_count":1}]
            detail = c.get(endpoint + "&basis=" + BASIS + "&day=" + day, headers=headers)
            assert detail.status_code == 200 and detail.json()["detail_day"] == day
            assert detail.json()["details"][0]["open_cost"] == "8000"
            assert c.get(endpoint + "&basis=" + BASIS + "&day=not-a-day", headers=headers).status_code == 400
            assert c.get(endpoint + "&basis=unknown", headers=headers).status_code == 400
            session.account_scope = lambda:galaxy_scope("fixture-b")
            assert c.get(endpoint + "&basis=" + BASIS, headers=headers).json()["records"][0]["missing_count"] == 1
            assert c.get(endpoint,headers=headers).json()["records"][0]["net_cents"] == -200
        finally:
            monkeypatch.setattr(sdk,"SESSION",None)
