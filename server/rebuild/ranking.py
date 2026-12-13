"""Read-only official ranking query; no trading or live-feed dependencies."""
import asyncio
import json
import math
import time
from collections import OrderedDict
from datetime import date, datetime, timedelta, timezone

FIELDS = {"LONG": ("long_ranking", "long_oi", "long_change"),
          "SHORT": ("short_ranking", "short_oi", "short_change"),
          "VOLUME": ("volume_ranking", "volume", "volume_change")}
CHINA = timezone(timedelta(hours=8))


def number(value):
    try:
        n = float(value)
    except (ValueError, TypeError):
        return None
    return int(n) if math.isfinite(n) and n.is_integer() else None


def parse_day(value):
    s = str(value)
    if len(s) == 8 and s.isdecimal():
        return datetime.strptime(s, "%Y%m%d").date()
    return date.fromisoformat(s)


def ranking_payload(records, symbol, kind, selected=None):
    rank, quantity, change = FIELDS[kind]
    days = {}
    for record in records:
        if record["symbol"] != symbol:
            raise ValueError("ranking symbol mismatch")
        day = parse_day(record["datetime"])
        if selected is not None and day != selected:
            continue
        r = number(record[rank])
        q = number(record[quantity])
        broker = str(record["broker"]).strip()
        if r is None or not 1 <= r <= 20 or q is None or q < 0 or not broker:
            raise ValueError("invalid ranking row")
        days.setdefault(day, []).append(
            {"rank": r, "broker": broker, "quantity": q, "change": number(record[change])})
    if not days:
        return {"symbol": symbol, "kind": kind, "date": None, "rows": []}
    if len(days) != 1:
        raise ValueError("mixed ranking dates")
    day, rows = next(iter(days.items()))
    rows.sort(key=lambda row: row["rank"])
    if len({r["rank"] for r in rows}) != len(rows):
        raise ValueError("duplicate ranking")
    return {"symbol": symbol, "kind": kind, "date": day.isoformat(), "rows": rows}


def summary_payload(long_records, short_records, symbol, selected=None):
    """Only full, same-contract, same-day top-20 lists may be compared."""
    def by_day(records, kind):
        groups = {}
        for record in records:
            if record["symbol"] != symbol:
                raise ValueError("ranking symbol mismatch")
            day = parse_day(record["datetime"])
            if selected is None or day <= selected:
                groups.setdefault(day, []).append(record)
        return {day: ranking_payload(rows, symbol, kind, day)["rows"]
                for day, rows in groups.items()}
    longs, shorts = by_day(long_records, "LONG"), by_day(short_records, "SHORT")
    points = []
    for day in sorted(set(longs) & set(shorts)):
        a, b = longs[day], shorts[day]
        if [r["rank"] for r in a] != list(range(1, 21)) or [r["rank"] for r in b] != list(range(1, 21)):
            continue
        l, s = sum(r["quantity"] for r in a), sum(r["quantity"] for r in b)
        points.append({"date": day.isoformat(), "long": l, "short": s, "net": l-s})
    # Never present an older complete point as the selected or latest date.
    all_days = set(longs) | set(shorts)
    target = selected if selected is not None else max(all_days, default=None)
    if target is None or not points or points[-1]["date"] != target.isoformat():
        points = []
    return {"symbol": symbol, "kind": "SUMMARY", "date": points[-1]["date"] if points else None,
            "rows": [], "trend": points[-20:]}


async def query_summary_lists(api, symbol, days, start):
    # The SDK returns a pandas DataFrame subclass with __await__, not a
    # hashable coroutine. asyncio.gather keys its inputs by identity/hash.
    async def one(kind):
        return await api.query_symbol_ranking(symbol, kind, days=days, start_dt=start)
    return await asyncio.gather(one("LONG"), one("SHORT"))


class RankingService:
    """One on-demand SDK session at a time; cache only successful data."""
    def __init__(self, auth, loader=None):
        self.auth = auth
        self.loader = loader or self._load
        self.cache = OrderedDict()
        self.pending = {}
        self.waiters = {}
        self.running = set()
        self.lock = asyncio.Lock()

    def _load(self, symbol, kind, selected):
        from tqsdk import TqApi, TqAuth, TqSim
        credentials = json.loads(self.auth.read_text(encoding="utf-8"))
        api = TqApi(account=TqSim(), auth=TqAuth(credentials["username"], credentials["password"]))
        try:
            # Ranking data, not a separate calendar query, decides availability.
            # The payload builders enforce the exact requested trading day.
            if kind == "SUMMARY":
                start = selected - timedelta(days=35) if selected else None
                days = 35 if selected else 20
                # Both independent official lists are queried concurrently in the same SDK loop.
                task = api.create_task(query_summary_lists(api, symbol, days, start))
                deadline = time.time() + 30
                while not task.done():
                    if not api.wait_update(deadline=deadline):
                        if not task.done():
                            task.cancel()
                            raise TimeoutError("ranking summary timeout")
                a, b = task.result()
                return summary_payload(a.to_dict("records"), b.to_dict("records"), symbol, selected)
            frame = api.query_symbol_ranking(symbol, ranking_type=kind, days=1, start_dt=selected)
            return ranking_payload(frame.to_dict("records"), symbol, kind, selected)
        finally:
            api.close()

    async def get(self, symbol, kind, selected=None, *, delivery=None):
        # CZCE short codes recur. Cache and coalesce by the verified
        # directory delivery identity, without changing SDK query arguments.
        key = symbol, kind, selected, delivery
        cached = self.cache.get(key)
        # [待审计] 3600/300秒具体TTL未证实；有限缓存设计见docs/ops/ranking-integration.md。
        if cached and time.monotonic() - cached[0] < (3600 if selected else 300):
            self.cache.move_to_end(key)
            return cached[1]
        if key not in self.pending:
            # [用户取消] 无依据的固定排队数量限制已删除；仍由现有共享锁串行执行。
            task = asyncio.create_task(self._fetch(key))
            self.pending[key] = task
            def finished(done):
                if self.pending.get(key) is done:
                    self.pending.pop(key, None)
                if not done.cancelled():
                    done.exception()
            task.add_done_callback(finished)
        task = self.pending[key]
        self.waiters[task] = self.waiters.get(task, 0) + 1
        try:
            return await asyncio.shield(task)
        finally:
            self.waiters[task] -= 1
            if not self.waiters[task]:
                self.waiters.pop(task)
                # Only abandon queued work. Cancelling a running to_thread
                # would release the SDK session lock before its thread exits.
                if not task.done() and task not in self.running:
                    if self.pending.get(key) is task:
                        self.pending.pop(key)
                    task.cancel()

    async def _fetch(self, key):
        async with self.lock:
            task = asyncio.current_task()
            self.running.add(task)
            try:
                payload = await asyncio.to_thread(self.loader, *key[:3])
            finally:
                self.running.discard(task)
        if payload["rows"] or payload.get("trend"):
            self.cache[key] = (time.monotonic(), payload)
            self.cache.move_to_end(key)
            # [待审计] 128条缓存容量无具体数值证据，不冒称小Q或SDK上限。
            while len(self.cache) > 128:
                self.cache.popitem(last=False)
        return payload
