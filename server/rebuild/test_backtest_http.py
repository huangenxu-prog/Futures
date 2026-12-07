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


def test_worker_and_http_accept_input_above_old_eight_mib_limit():
    import json
    from backtest_http import MAX_BODY
    from backtest_worker import MAX_BODY as WORKER_MAX
    assert MAX_BODY==WORKER_MAX==32*1024*1024
    app=FastAPI()
    register_backtest(app,lambda:None)
    payload=json.dumps(fixture().model_dump()).encode()+b" "*(8*1024*1024)
    with TestClient(app) as client:
        r=client.post("/v1/backtest/run",content=payload,headers={"Content-Type":"application/json"})
        assert r.status_code==200,r.text
        assert r.json()["final"]==10056


def test_oversize_and_cancelled_worker_is_killed_and_reaped():
    import asyncio
    import sys
    import pytest
    from backtest_http import bounded_exchange,reap_worker
    async def run():
        for oversize in (True,False):
            code=("import sys,time; sys.stdout.buffer.write(b'x'*200000); "
                  "sys.stdout.flush(); time.sleep(60)") if oversize else "import time; time.sleep(60)"
            proc=await asyncio.create_subprocess_exec(sys.executable,"-c",code,
                stdin=asyncio.subprocess.PIPE,stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL)
            operation=asyncio.create_task(bounded_exchange(proc,bytearray(b"fixture"),1024))
            try:
                if oversize:
                    with pytest.raises(HTTPException) as exc:
                        await asyncio.wait_for(asyncio.shield(operation),3)
                    assert exc.value.detail=="backtest_output_too_large"
                else:
                    await asyncio.sleep(0)
                    operation.cancel()
            finally:
                await asyncio.wait_for(reap_worker(proc,operation),3)
            assert proc.returncode is not None and operation.done()
    asyncio.run(run())


def test_http_disconnect_reaps_actual_backtest_worker(monkeypatch):
    import asyncio
    import sys
    import httpx
    import backtest_http
    async def run():
        app=FastAPI()
        register_backtest(app,lambda:None)
        started=asyncio.Event()
        workers=[]
        spawn=asyncio.create_subprocess_exec
        async def slow_worker(*args,**kwargs):
            proc=await spawn(sys.executable,"-c","import time; time.sleep(60)",**kwargs)
            workers.append(proc)
            started.set()
            return proc
        monkeypatch.setattr(backtest_http.asyncio,"create_subprocess_exec",slow_worker)
        async def wrapped(scope,receive,send):
            uploaded=False
            async def disconnect_after_upload():
                nonlocal uploaded
                if not uploaded:
                    message=await receive()
                    if message["type"]=="http.request" and not message.get("more_body",False):
                        uploaded=True
                    return message
                await started.wait()
                return {"type":"http.disconnect"}
            await app(scope,disconnect_after_upload,send)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),base_url="http://test") as c:
            r=await asyncio.wait_for(c.post("/v1/backtest/run",json={}),5)
            assert r.status_code==499 and r.json()["detail"]=="backtest_cancelled"
        assert len(workers)==1 and workers[0].returncode is not None
    asyncio.run(run())
