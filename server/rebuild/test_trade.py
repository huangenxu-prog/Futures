from pathlib import Path
from types import SimpleNamespace as NS

import pytest
from fastapi.testclient import TestClient
from trade import Config,create_app,project,sdk_account

ACCESS="p"*32
HEADER={"X-Qihui-Trade-Pilot-Access":ACCESS}
def fixture():
    a=NS(balance=100000.,available=80000.,margin=20000.,risk_ratio=float("nan"))
    p=NS(pos_long=2,pos_short=0,volume_long_frozen=1,open_price_long=5000.)
    o=NS(exchange_id="SHFE",instrument_id="rb2701",direction="BUY",offset="OPEN",
        volume_orign=2,volume_left=1,limit_price=5000.,status="FINISHED",last_msg="",
        exchange_order_id="e1",is_dead=True,is_online=None,is_error=None)
    f=NS(exchange_id="SHFE",instrument_id="rb2701",direction="BUY",offset="OPEN",
        order_id="o1",volume=1,price=5000.,trade_date_time=123)
    return a,{"SHFE.rb2701":p},{"o1":o},{"f1":f}

def test_official_simulation_account_type():
    from tqsdk import TqSim
    assert isinstance(sdk_account(Config(ACCESS,Path("unused"))),TqSim)
    with pytest.raises(ValueError):
        Config(ACCESS,Path("unused"),"live")
    with pytest.raises(ValueError):
        Config(ACCESS,Path("unused"),"cloud_sim")

def test_projection_preserves_sdk_authority():
    data=project(*fixture()).model_dump()
    assert data["account"]["balance"]==100000.
    assert data["account"]["risk_ratio"] is None
    assert data["positions"][0]["long"]==2
    assert data["orders"][0]["remaining"]==1
    assert data["orders"][0]["status"]=="FINISHED"
    assert data["orders"][0]["is_error"] is None
    assert "display_state" not in data["orders"][0]
    assert data["fills"][0]["order_id"]=="o1"
    assert data["simulation_orders"] is False

def test_invalid_lots_fail_closed():
    a,p,o,f=fixture()
    o["o1"].volume_left=3
    with pytest.raises(ValueError):
        project(a,p,o,f)

def test_read_only_api_and_stale_snapshot():
    app=create_app(Config(ACCESS,Path("unused")),start_feed=False)
    with TestClient(app) as client:
        url="/v1/trade/snapshot"
        assert client.get(url).status_code==403
        assert client.get(url,headers=HEADER).status_code==503
        client.portal.call(app.state.account_state.publish,project(*fixture()))
        assert client.get(url,headers=HEADER).json()["account"]["available"]==80000.
        for path in ("order","cancel","login"):
            assert client.post("/v1/trade/"+path,headers=HEADER,json={}).status_code==404
        client.portal.call(app.state.account_state.fail,"connection_lost")
        assert client.get(url,headers=HEADER).status_code==503
