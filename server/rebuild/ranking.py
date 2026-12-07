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


class RankingService:
    """One bounded, on-demand SDK session; cache only successful data."""
    def __init__(self, auth, loader=None):
        self.auth = auth
        self.loader = loader or self._load
        self.cache = OrderedDict()
        self.pending = None
        self.pending_key = None

    def _load(self, symbol, kind, selected):
        from tqsdk import TqApi, TqAuth, TqSim
        credentials = json.loads(self.auth.read_text(encoding="utf-8"))
        api = TqApi(account=TqSim(), auth=TqAuth(credentials["username"], credentials["password"]))
        try:
            frame = api.query_symbol_ranking(symbol, ranking_type=kind, days=1, start_dt=selected)
            return ranking_payload(frame.to_dict("records"), symbol, kind, selected)
        finally:
            api.close()

    async def get(self, symbol, kind, selected=None):
        key = symbol, kind, selected
        cached = self.cache.get(key)
        if cached and time.monotonic() - cached[0] < (3600 if selected else 300):
            self.cache.move_to_end(key)
            return cached[1]
        if self.pending is not None and not self.pending.done():
            if key != self.pending_key:
                raise RuntimeError("ranking_busy")
        else:
            self.pending_key = key
            self.pending = asyncio.create_task(self._fetch(key))
            self.pending.add_done_callback(lambda task: None if task.cancelled() else task.exception())
        return await asyncio.shield(self.pending)

    async def _fetch(self, key):
        payload = await asyncio.to_thread(self.loader, *key)
        if payload["rows"]:
            self.cache[key] = (time.monotonic(), payload)
            self.cache.move_to_end(key)
            while len(self.cache) > 128:
                self.cache.popitem(last=False)
        return payload
