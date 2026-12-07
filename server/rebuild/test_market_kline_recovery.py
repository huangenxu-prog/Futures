"""Exercise cold subscriptions with real ASGI requests and no external SDK session."""
import asyncio
from pathlib import Path
import httpx
from market import Config,create_app,LIVE_STARTUP_WAIT

def test_slow_first_subscription_and_shared_wait(tmp_path):
    async def run():
        key=("CZCE.MA701",900)
        slow=("CZCE.PX701",300)
        app=create_app(Config((key,),"x"*32,Path("unused"),tmp_path/"db"),start_feed=False,live_wait=5)
        store=app.state.snapshots
        app.state.catalog.replace({"CZCE.PX":{}},{slow[0]:{}})
        bar=dict(time=100,open=1.,high=2.,low=1.,close=2.,volume=10)
        store.publish(key,(bar,))
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),base_url="http://test",
                                     headers={"X-Qihui-Market-Access":"x"*32}) as client:
            route="/v1/klines?symbol=CZCE.PX701&period=300&count=5"
            jobs=[asyncio.create_task(client.get(route)) for _ in range(3)]
            await asyncio.sleep(.05)
            assert app.state.subscription_requests.get_nowait()==slow
            assert app.state.subscription_requests.empty()
            store.mark(slow,"await_serial")
            await asyncio.sleep(2.1)
            assert not any(j.done() for j in jobs)
            store.fail(slow,"TemporaryError")
            assert store.pending_detail()[0]["phase"]=="retry_wait"
            await asyncio.sleep(.05)
            assert not any(j.done() for j in jobs)
            store.mark(slow,"await_serial")
            store.publish(slow,(bar,))
            assert all(r.status_code==200 for r in await asyncio.gather(*jobs))
            assert key in store.rows and slow in store.rows
            health=(await client.get("/health")).json()["kline_cache"]
            assert health["errors"]==0 and health["pending"]==[]
    asyncio.run(run())

def test_timeout_is_not_fabricated_data(tmp_path):
    async def run():
        key=("CZCE.PR701",900)
        app=create_app(Config((key,),"x"*32,Path("unused"),tmp_path/"db"),start_feed=False,live_wait=.03)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),base_url="http://test",
                                     headers={"X-Qihui-Market-Access":"x"*32}) as client:
            r=await client.get("/v1/klines?symbol=CZCE.PR701&period=900&count=5")
            assert r.status_code==503 and r.json()["detail"]=="kline_not_ready"
            assert app.state.snapshots.pending_detail()[0]["symbol"]==key[0]
            assert 2 < LIVE_STARTUP_WAIT < 25
    asyncio.run(run())

def test_sdk_inbox_wakes_during_idle_wait():
    import threading
    from market import WakeQueue
    inbox = WakeQueue()
    loop = asyncio.new_event_loop()
    ready = threading.Event()
    consumed = threading.Event()
    values = []
    def drain():
        values.append(inbox.get_nowait())
        consumed.set()
    async def idle():
        inbox.bind(loop, drain)
        ready.set()
        await asyncio.sleep(1)
    def owner():
        try:
            loop.run_until_complete(idle())
        finally:
            inbox.unbind()
            loop.close()
    worker=threading.Thread(target=owner)
    worker.start()
    assert ready.wait(1)
    inbox.put("new-contract")
    assert consumed.wait(.5)
    assert worker.is_alive()
    assert values == ["new-contract"]
    worker.join(2)
    assert not worker.is_alive()
