from fastapi import FastAPI, Header, HTTPException
from fastapi.testclient import TestClient
from backtest_http import register_backtest
from test_ohlc_backtest import fixture

def test_actual_worker_and_authentication():
    app=FastAPI()
    def authorize(x_qihui_market_access:str=Header(default="")):
        if x_qihui_market_access!="fixture": raise HTTPException(403)
    register_backtest(app,authorize)
    with TestClient(app) as client:
        path="/v1/backtest/run"
        body=fixture().model_dump()
        assert client.post(path,json=body).status_code==403
        headers={"X-Qihui-Market-Access":"fixture"}
        r=client.post(path,json=body,headers=headers)
        assert r.status_code==200,r.text
        result=r.json()
        assert result["engine"]=="Backtrader" and result["final"]==10056
        assert client.post(path,json={},headers=headers).status_code==422
