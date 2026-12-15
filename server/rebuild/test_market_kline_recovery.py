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
            # Runner scheduling is not a market-service timing guarantee.
            # Wait for observed registration, with a bounded failure deadline.
            async with asyncio.timeout(2):
                while app.state.subscription_requests.empty():
                    assert not any(j.done() for j in jobs)
                    await asyncio.sleep(.001)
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
            assert app.state.subscription_requests.empty()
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

def test_exact_and_option_quote_streams(tmp_path):
    import json
    async def run(kind):
        key=("CZCE.MA701",900)
        app=create_app(Config((key,),"x"*32,Path("unused"),tmp_path/"db"),start_feed=False)
        catalog=app.state.catalog
        book=app.state.option_book
        symbol=key[0]
        code=symbol+"C2500"
        catalog.replace({"CZCE.MA":{}},{symbol:{"month":"2701"}})
        def publish(price):
            if kind=="quote":
                catalog.quote(symbol,dict(code=symbol,month="2701",time="2026-12-07 10:00:00",last=price))
            else:
                book.publish(symbol,[dict(code=code,side="CALL",strike=2500.,time="2026-12-07 10:00:00",last=price)])
        book.begin(symbol)
        publish(2500.)
        frames=[]
        async def wrapped(scope,receive,send):
            async def observe(message):
                await send(message)
                if message["type"]=="http.response.body" and b"data:" in message.get("body",b""):
                    for line in message["body"].splitlines():
                        if line.startswith(b"data:"):
                            frames.append(json.loads(line[5:]))
                    if len(frames)==1:
                        publish(2501.)
                    elif len(frames)==2:
                        if kind=="quote":
                            catalog.reset_quotes()
                        else:
                            book.reset()
            await app(scope,receive,observe)
        url="/v1/stream/quote?symbol="+symbol if kind=="quote" else "/v1/stream/option-quote?symbol="+code+"&underlying="+symbol
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=wrapped),base_url="http://test") as client:
            r=await asyncio.wait_for(client.get(url,headers={"X-Qihui-Market-Access":"x"*32}),3)
            assert r.status_code==200
            assert [x["last"] for x in frames]==[2500.,2501.]
            assert all(x["code"]==(symbol if kind=="quote" else code) for x in frames)
    asyncio.run(run("quote"))
    asyncio.run(run("option"))

def test_production_kline_admission_is_not_a_local_catalog_gate(tmp_path):
    async def run():
        key=("CZCE.MA701",900)
        demanded=("CZCE.PX701",300)
        app=create_app(Config((key,),"x"*32,Path("unused"),tmp_path/"db"),
                       start_feed=False,live_wait=None,sdk_authoritative=True)
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                base_url="http://test",headers={"X-Qihui-Market-Access":"x"*32}) as client:
            pending=asyncio.create_task(client.get("/v1/klines",params=dict(symbol=demanded[0],period=demanded[1])))
            async with asyncio.timeout(2):
                while app.state.subscription_requests.empty():
                    await asyncio.sleep(.001)
            assert app.state.subscription_requests.get_nowait()==demanded
            assert not pending.done() and not app.state.catalog.contracts
            bar=dict(time=100,open=1.,high=2.,low=1.,close=2.,volume=10)
            app.state.snapshots.publish(demanded,(bar,))
            reply=await asyncio.wait_for(pending,1)
            assert reply.status_code==200 and reply.json()["bars"]==[bar]
            assert (await client.get("/health")).json()["kline_cache"]["startup_wait_seconds"] is None
    asyncio.run(run())


def test_quote_first_sdk_report_option_retry_and_disconnected_waiter():
    from catalog import Catalog
    from options import OptionBook
    from market import until_disconnect
    from fastapi import HTTPException
    from types import SimpleNamespace
    async def run():
        catalog=Catalog()
        symbol="CZCE.MA701"
        task=asyncio.create_task(catalog.await_quote(symbol,timeout=None))
        await asyncio.sleep(0)
        assert not task.done()
        catalog.quote(symbol,None)
        assert await asyncio.wait_for(task,1) is None
        book=OptionBook()
        assert book.begin(symbol)
        book.fail(symbol,"TemporaryError",True)
        assert symbol not in book.pending and symbol in book.errors
        assert book.begin(symbol)
        assert symbol not in book.errors
        closed=asyncio.Event()
        async def operation():
            try:
                await asyncio.Future()
            finally:
                closed.set()
        async def receive():
            await asyncio.sleep(0)
            return {"type":"http.disconnect"}
        try:
            await until_disconnect(SimpleNamespace(receive=receive),operation())
        except HTTPException as exc:
            assert exc.status_code==499
        else:
            raise AssertionError("disconnect not handled")
        assert closed.is_set()
    asyncio.run(run())


def test_recovery_backoff_immediate_then_paces_repeated_failures():
    from market import RecoveryBackoff
    retry = RecoveryBackoff()
    assert [retry.next_delay() for _ in range(9)] == [0., .25, .5, 1., 2., 4., 8., 8., 8.]
    retry.reset()
    assert retry.next_delay() == 0.
    # Independent subscriptions cannot delay one another.
    assert RecoveryBackoff().next_delay() == 0.


def test_quote_and_catalog_first_failure_retries_without_fixed_delay(monkeypatch):
    import catalog
    import quotes
    from types import SimpleNamespace

    async def run():
        waits = []
        async def sleep(delay):
            waits.append(delay)
            if len(waits) == 2:
                raise asyncio.CancelledError
        monkeypatch.setattr(asyncio, "sleep", sleep)
        class BrokenAPI:
            async def get_quote(self, symbol):
                raise OSError("fixture")
        def send(*args):
            pass
        async def failing_discover(api):
            raise OSError("fixture")
        monkeypatch.setattr(catalog, "discover", failing_discover)
        board = SimpleNamespace(publish=lambda *args: None)
        book = SimpleNamespace(quote=lambda *args: None,fail=lambda *args: None)
        for task in (
            lambda: quotes.watch_main(BrokenAPI(),"CZCE.MA",board,send),
            lambda: catalog.watch_exact(BrokenAPI(),book,"CZCE.MA701",send),
            lambda: catalog.refresh_catalog(BrokenAPI(),book,send),
        ):
            waits.clear()
            try:
                await task()
            except asyncio.CancelledError:
                pass
            else:
                raise AssertionError("expected cancellation")
            assert waits == [0., .25]
    asyncio.run(run())


def test_live_depth_configuration_respects_sdk_limit(tmp_path, monkeypatch):
    from market import Config
    from serial_history import MAX_DEPTH
    import pytest
    for k,v in {"QIHUI_REBUILD_KEYS": '[["CZCE.MA701",900]]',
                "QIHUI_MARKET_ACCESS_KEY": "x"*32,
                "TQ_AUTH_FILE": str(tmp_path/"auth"),
                "QIHUI_REBUILD_ARCHIVE": str(tmp_path/"source"),
                "QIHUI_REBUILD_PILOT_ARCHIVE": str(tmp_path/"pilot")}.items():
        monkeypatch.setenv(k,v)
    monkeypatch.setenv("QIHUI_MARKET_LIVE_DEPTH",str(MAX_DEPTH))
    cfg=Config.from_env()
    # Retired environment override no longer changes the 200-row startup request.
    assert cfg.live_depth==200
    monkeypatch.setenv("QIHUI_MARKET_LIVE_DEPTH",str(MAX_DEPTH+1))
    assert Config.from_env().live_depth==200
    from dataclasses import replace
    assert replace(cfg,live_depth=MAX_DEPTH).live_depth==MAX_DEPTH
    with pytest.raises(ValueError,match="live Kline depth"):
        replace(cfg,live_depth=MAX_DEPTH+1)


def test_catalog_refresh_wakes_on_main_roll(monkeypatch):
    import catalog
    from types import SimpleNamespace
    async def run():
        refresh=asyncio.Event()
        reports=asyncio.Queue()
        async def discover(api):
            return {"CZCE.MA":{}},{"CZCE.MA701":{}}
        monkeypatch.setattr(catalog,"discover",discover)
        book=SimpleNamespace(replace=lambda *args: None,fail=lambda *args: None)
        def send(fn,*args):
            reports.put_nowait(args)
        task=asyncio.create_task(catalog.refresh_catalog(None,book,send,refresh_event=refresh))
        try:
            await asyncio.wait_for(reports.get(),1)
            refresh.set()
            await asyncio.wait_for(reports.get(),1)
            assert reports.empty()
        finally:
            task.cancel()
            await asyncio.gather(task,return_exceptions=True)
    asyncio.run(run())


def test_explicit_new_subscription_depth_and_warm_isolation(tmp_path):
    async def run():
        warm=("CZCE.MA701",900)
        deep=("CZCE.PX701",300)
        app=create_app(Config((warm,),"x"*32,Path("unused"),tmp_path/"db"),
                       start_feed=False,live_wait=None,sdk_authoritative=True)
        store=app.state.snapshots
        bar=dict(time=100,open=1.,high=2.,low=1.,close=2.,volume=10)
        store.publish(warm,(bar,))
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app),
                base_url="http://test",headers={"X-Qihui-Market-Access":"x"*32}) as client:
            params=dict(symbol=deep[0],period=deep[1],count=7000)
            pending=asyncio.create_task(client.get("/v1/klines",params=params))
            async with asyncio.timeout(2):
                while app.state.subscription_requests.empty():
                    await asyncio.sleep(.001)
            assert app.state.subscription_requests.get_nowait()==(deep,7000)
            rows=tuple(dict(bar,time=i+100) for i in range(7000))
            store.publish(deep,rows)
            reply=await asyncio.wait_for(pending,2)
            assert reply.status_code==200 and len(reply.json()["bars"])==7000
            # Existing snapshots remain visible while the SDK worker grows
            # the same key's requested window. No prewarm eviction.
            assert (await client.get("/v1/klines",params=dict(symbol=warm[0],period=warm[1],count=10000))).json()["bars"]==[bar]
            deep_reply=await client.get("/v1/klines",params=dict(params,count=10000))
            assert deep_reply.status_code==200 and deep_reply.json()["bars"]==list(rows)
            assert app.state.subscription_requests.get_nowait()==(warm,10000)
            assert app.state.subscription_requests.get_nowait()==(deep,10000)
            assert app.state.subscription_requests.empty()
            assert store.rows[warm]==(bar,) and store.rows[deep]==rows
            expanded=tuple(dict(bar,time=i+100) for i in range(10000))
            store.publish(deep,expanded)
            assert (await client.get("/v1/klines",params=dict(params,count=10000))).json()["bars"]==list(expanded)
            assert app.state.subscription_requests.empty()
            assert (await client.get("/v1/klines",params=dict(params,count=10001))).status_code==422
    asyncio.run(run())
