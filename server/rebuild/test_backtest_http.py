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


def test_chunked_upload_matches_fixed_length_and_stays_bounded(monkeypatch):
    import json
    import backtest_http
    app=FastAPI()
    def authorize(x_qihui_market_access:str=Header(default="")):
        if x_qihui_market_access!="fixture": raise HTTPException(403)
    register_backtest(app,authorize)
    path="/v1/backtest/run"
    headers={"X-Qihui-Market-Access":"fixture","Content-Type":"application/json"}
    payload=json.dumps(fixture().model_dump()).encode()
    def pieces(data):
        yield data[:17]
        yield data[17:]
    with TestClient(app) as client:
        fixed=client.post(path,content=payload,headers=headers)
        streamed=client.post(path,content=pieces(payload),headers=headers)
        assert fixed.status_code==streamed.status_code==200,streamed.text
        assert fixed.json()==streamed.json()
        assert client.post(path,content=pieces(payload)).status_code==403
        monkeypatch.setattr(backtest_http,"MAX_BODY",len(payload)-1)
        assert client.post(path,content=pieces(payload),headers=headers).status_code==413
        assert client.post(path,content=payload,headers=headers).status_code==413

def test_independent_backtests_run_without_busy_gate():
    import asyncio
    import httpx
    app=FastAPI()
    def authorize(): pass
    register_backtest(app,authorize)
    async def run():
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),base_url="http://test") as client:
            payload=fixture().model_dump()
            a,b=await asyncio.gather(client.post("/v1/backtest/run",json=payload),
                                     client.post("/v1/backtest/run",json=payload))
            assert a.status_code==b.status_code==200,(a.text,b.text)
            assert a.json()==b.json()
    asyncio.run(run())
