from datetime import date
import asyncio
import pytest
from ranking import ranking_payload, RankingService


def row(rank=1, day="20261207", symbol="CZCE.MA701", change=float("nan")):
    return {"symbol": symbol, "datetime": day, "broker": "Example", "long_ranking": rank,
            "long_oi": 100, "long_change": change}


def test_ranking_preserves_missing_and_sorts():
    result = ranking_payload([row(2, change=-3), row()], "CZCE.MA701", "LONG")
    assert result["date"] == "2026-12-07"
    assert [r["rank"] for r in result["rows"]] == [1, 2]
    assert result["rows"][0]["change"] is None
    assert result["rows"][1]["change"] == -3


def test_historical_no_silent_fallback():
    result = ranking_payload([row()], "CZCE.MA701", "LONG", date(2026, 12, 6))
    assert result["date"] is None and result["rows"] == []


def test_reject_wrong_symbol_duplicate_and_mixed_day():
    for rows in ([row(symbol="DCE.m2701")], [row(), row()],
                 [row(), row(2, day="20261208")]):
        with pytest.raises(ValueError):
            ranking_payload(rows, "CZCE.MA701", "LONG")


def test_inflight_coalesces_without_completed_cache():
    calls = []
    def loader(*key):
        calls.append(key)
        return ranking_payload([row()], "CZCE.MA701", "LONG")
    async def check():
        service = RankingService(None, loader)
        a, b = await asyncio.gather(service.get("CZCE.MA701", "LONG"), service.get("CZCE.MA701", "LONG"))
        assert a == b and len(calls) == 1
        assert await service.get("CZCE.MA701", "LONG") == a
        assert len(calls) == 2
    asyncio.run(check())


def test_summary_requires_full_same_day_lists():
    from ranking import summary_payload
    def rows(kind, count=20, day="20261207"):
        prefix = "long" if kind == "LONG" else "short"
        return [{"symbol": "CZCE.MA701", "datetime": day, "broker": str(i),
                 prefix+"_ranking": i, prefix+"_oi": 200 if kind == "LONG" else 100,
                 prefix+"_change": 0} for i in range(1, count+1)]
    a, b = rows("LONG"), rows("SHORT")
    result = summary_payload(a, b, "CZCE.MA701")
    assert result["trend"] == [{"date": "2026-12-07", "long": 4000, "short": 2000, "net": 2000}]
    assert summary_payload(a, b[:-1], "CZCE.MA701")["trend"] == []
    assert summary_payload(a, rows("SHORT", day="20261208"), "CZCE.MA701")["trend"] == []
    assert summary_payload(a, b, "CZCE.MA701", date(2026,12,8))["trend"] == []


def test_different_categories_are_serialized_not_rejected():
    from threading import Lock
    import time
    calls = []
    lock = Lock()
    def loader(symbol, kind, selected):
        assert lock.acquire(blocking=False)
        try:
            calls.append(kind)
            time.sleep(.02)
            return {"symbol":symbol, "kind":kind, "date":None, "rows":[]}
        finally:
            lock.release()
    async def check():
        service = RankingService(None, loader)
        a, b = await asyncio.gather(service.get("CZCE.MA701", "LONG"), service.get("CZCE.MA701", "SHORT"))
        assert a["kind"] == "LONG" and b["kind"] == "SHORT"
        assert calls == ["LONG", "SHORT"]
    asyncio.run(check())


def test_summary_sdk_unhashable_awaitable():
    from ranking import query_summary_lists
    class Frame:
        __hash__ = None
        def __init__(self, kind):
            self.kind = kind
        def __await__(self):
            async def resolve():
                return self.kind
            return resolve().__await__()
    class SDK:
        def query_symbol_ranking(self, symbol, kind, **kwargs):
            assert kwargs == {"days": 20, "start_dt": None}
            return Frame(kind)
    assert asyncio.run(query_summary_lists(SDK(), "CZCE.MA701", 20, None)) == ["LONG", "SHORT"]


@pytest.mark.parametrize("selected,returned,expected", [
    ("2026-12-07", "20261207", "2026-12-07"),
    ("2026-12-06", "20261207", None),
])
def test_historical_query_uses_authoritative_ranking_without_calendar(
        monkeypatch, tmp_path, selected, returned, expected):
    import sys
    from types import SimpleNamespace
    calls = []
    class Frame:
        def to_dict(self, mode):
            assert mode == "records"
            return [row(day=returned)]
    class SDK:
        def __init__(self, **kwargs):
            calls.append("open")
        def get_trading_calendar(self, *args):
            # Even a false calendar answer must not hide actual ranking data.
            calls.append("calendar")
            class Calendar:
                iloc = [{"trading": False}]
                def __len__(self):
                    return 1
            return Calendar()
        def query_symbol_ranking(self, symbol, ranking_type, days, start_dt):
            assert (symbol, ranking_type, days, start_dt) == (
                "CZCE.MA701", "LONG", 1, date.fromisoformat(selected))
            calls.append("ranking")
            return Frame()
        def close(self):
            calls.append("close")
    monkeypatch.setitem(sys.modules, "tqsdk", SimpleNamespace(
        TqApi=SDK, TqAuth=lambda *args: None, TqSim=lambda: None))
    auth = tmp_path / "auth.json"
    auth.write_text('{"username":"fixture","password":"fixture"}')
    result = RankingService(auth)._load("CZCE.MA701", "LONG", date.fromisoformat(selected))
    assert result["date"] == expected
    assert len(result["rows"]) == (1 if expected else 0)
    assert calls == ["open", "ranking", "close"]


def auxiliary_fixture(kind, loader):
    from option_greeks import OptionGreeksService
    if kind == "ranking":
        service = RankingService(None, loader)
        return service, lambda i: service.get(f"DCE.m{i}", "LONG")
    service = OptionGreeksService(None, asyncio.Lock(), loader)
    return service, lambda i: service.get(f"DCE.m{i}", "PUT", [f"DCE.m{i}P2000"])


@pytest.mark.parametrize("kind", ["ranking", "greeks"])
def test_auxiliary_queue_admits_live_readers_and_abandons_cancelled_work(kind):
    calls = []
    def loader(symbol, category, extra):
        calls.append(symbol)
        return {"symbol": symbol, "kind": category, "date": None, "rows": []} if kind == "ranking" else {}
    async def check():
        service, query = auxiliary_fixture(kind, loader)
        async with service.lock:
            readers = [asyncio.create_task(query(i)) for i in range(6)]
            shared = asyncio.create_task(query(0))
            await asyncio.sleep(0)
            assert len(service.pending) == 6
            readers[0].cancel()
            readers[1].cancel()
            await asyncio.gather(readers[0], readers[1], return_exceptions=True)
            assert len(service.pending) == 5
            assert not calls
            # A new reader may immediately request the previously abandoned key.
            replacement = asyncio.create_task(query(1))
            await asyncio.sleep(0)
            assert len(service.pending) == 6
            # Abandon another unique queued request permanently.
            readers[2].cancel()
            await asyncio.gather(readers[2], return_exceptions=True)
            assert len(service.pending) == 5
        await asyncio.gather(shared, replacement, *readers[3:])
        assert sorted(calls) == sorted(f"DCE.m{i}" for i in (0, 1, 3, 4, 5))
        assert not service.pending and not service.waiters and not service.running
    asyncio.run(check())


@pytest.mark.parametrize("kind", ["ranking", "greeks"])
def test_auxiliary_running_call_keeps_lock_after_last_reader_cancels(kind):
    from threading import Event
    release = Event()
    calls = []
    async def check():
        loop = asyncio.get_running_loop()
        started = asyncio.Event()
        def loader(symbol, category, extra):
            calls.append(symbol)
            if symbol == "DCE.m0":
                loop.call_soon_threadsafe(started.set)
                assert release.wait(5)
            return {"symbol": symbol, "kind": category, "date": None, "rows": []} if kind == "ranking" else {}
        service, query = auxiliary_fixture(kind, loader)
        first = asyncio.create_task(query(0))
        try:
            await asyncio.wait_for(started.wait(), 2)
            first.cancel()
            await asyncio.gather(first, return_exceptions=True)
            assert service.lock.locked() and len(service.running) == 1
            next_reader = asyncio.create_task(query(1))
            same_reader = asyncio.create_task(query(0))
            await asyncio.sleep(0)
            assert calls == ["DCE.m0"]
        finally:
            release.set()
        await asyncio.gather(next_reader, same_reader)
        assert calls == ["DCE.m0", "DCE.m1"]
        assert not service.pending and not service.waiters and not service.running
        assert not service.lock.locked()
    asyncio.run(check())


def test_ranking_inflight_separates_reused_delivery_identity():
    calls=[]
    def loader(*args):
        calls.append(args)
        return ranking_payload([row(change=len(calls))],"CZCE.MA701","LONG")
    async def check():
        service=RankingService(None,loader)
        first,second=await asyncio.gather(
            service.get("CZCE.MA701","LONG",delivery="2701"),
            service.get("CZCE.MA701","LONG",delivery="3701"))
        assert first!=second and len(calls)==2
        assert all(len(args)==3 for args in calls)
        assert await service.get("CZCE.MA701","LONG",delivery="2701")!=first
        assert await service.get("CZCE.MA701","LONG",delivery="3701")!=second
        assert len(calls)==4
    asyncio.run(check())
