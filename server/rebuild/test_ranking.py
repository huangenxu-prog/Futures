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


def test_cache_reuses_success():
    calls = []
    def loader(*key):
        calls.append(key)
        return ranking_payload([row()], "CZCE.MA701", "LONG")
    async def check():
        service = RankingService(None, loader)
        a, b = await asyncio.gather(service.get("CZCE.MA701", "LONG"), service.get("CZCE.MA701", "LONG"))
        assert a == b
        assert await service.get("CZCE.MA701", "LONG") == a
        assert len(calls) == 1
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
