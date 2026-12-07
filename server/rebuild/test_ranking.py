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
