"""Automatic provisional P/L capture from already published live snapshots.

No SDK access, order operations, broker login or account credentials.
A calendar and current-session fill evidence are required; absent evidence
means no record, not a guessed zero or a guessed trading date.
"""
import json
import logging
import time
from datetime import datetime, time as clock, timedelta
from urllib.parse import urlencode
from urllib.request import urlopen
from zoneinfo import ZoneInfo

from .daily_profit import Ledger, net_cents

TZ = ZoneInfo("Asia/Shanghai")
LOG = logging.getLogger("qihui.profit")
CALENDAR = "http://127.0.0.1:8774/v1/calendar/holidays"

def session_day(when, statuses):
    local = when.astimezone(TZ)
    day, wall = local.date(), local.time()
    if clock(8,45) <= wall < clock(15,16):
        return day.isoformat() if statuses.get(day.isoformat()) == "trading" else None
    if wall >= clock(20,55):
        previous = day
    elif wall < clock(2,31):
        previous = day - timedelta(days=1)
    else:
        return None
    if statuses.get(previous.isoformat()) != "trading":
        return None
    for n in range(1, 15):
        candidate = previous + timedelta(days=n)
        status = statuses.get(candidate.isoformat())
        if status == "trading":
            return candidate.isoformat()
        if status not in ("holiday", "weekend"):
            return None
    return None

def candidate(snapshot, now, statuses):
    if not snapshot or snapshot.get("trade_mode") != "live" or snapshot.get("simulation_orders") is not False:
        return None
    if snapshot.get("maintenance"):
        return None
    age = snapshot.get("snapshot_age_ms")
    if type(age) is not int or not 0 <= age <= 120000:
        return None
    observed = now - age / 1000
    day = session_day(datetime.fromtimestamp(observed, TZ), statuses)
    if day is None:
        return None
    # Never relabel an old account snapshot after a reset or during a new
    # session. Only actual SDK fills in the same verified trading day qualify.
    fills = snapshot.get("fills")
    if not fills:
        return None
    fill_days = set()
    for fill in fills:
        ns = fill.get("time_ns")
        if type(ns) is not int or ns <= 0 or ns / 1e9 > observed + 2:
            return None
        fill_days.add(session_day(datetime.fromtimestamp(ns / 1e9, TZ), statuses))
    if fill_days != {day}:
        return None
    # Do not turn a missing holding P/L into zero unless the authoritative
    # snapshot has no positions, matching the existing account UI.
    account = snapshot.get("account") or {}
    holding = account.get("position_profit")
    if holding is None and snapshot.get("positions") == []:
        holding = 0
    cents = net_cents(account.get("close_profit"), holding, account.get("commission"))
    if not -1_000_000_000_000 <= cents <= 1_000_000_000_000:
        return None
    return day, cents, int(observed)

class TradingCalendar:
    def __init__(self):
        self.statuses = {}
        self.valid_until = 0
        self.reference = None

    def get(self, now):
        day = datetime.fromtimestamp(now, TZ).date()
        if self.reference == day and now < self.valid_until:
            return self.statuses
        start, end = (day-timedelta(days=7)).isoformat(), (day+timedelta(days=14)).isoformat()
        url = CALENDAR + "?" + urlencode({"start":start,"end":end})
        with urlopen(url, timeout=2) as response:
            raw = response.read(256*1024+1)
        if len(raw)>256*1024:
            raise ValueError("oversize calendar")
        result = json.loads(raw)
        if (result.get("version") != 1 or result.get("source") != "tqsdk"
                or result.get("scope") != "domestic_daytime_only"
                or result.get("coverage") != "fresh"
                or result.get("start") != start or result.get("end") != end):
            raise ValueError("calendar coverage unavailable")
        self.statuses = {row["date"]:row["status"] for row in result["days"]}
        self.reference = day
        self.valid_until = now + 300
        return self.statuses

def run_capture(stop, path, read_snapshot, *, calendar=None, interval=10):
    """Worker reads immutable snapshot copies supplied by the gateway.

    Errors are isolated from the SDK thread. A previous final settlement is
    never overwritten by a provisional snapshot. No raw fills are persisted.
    """
    from .close_calendar import CloseLedger, close_rows
    calendar = calendar or TradingCalendar()
    prior = None
    prior_session = None
    close_ledger = None
    ledger = None
    last = None
    last_error = None
    while not stop.is_set():
        try:
            item = read_snapshot()
            if item is not None:
                scope, snapshot = item[:2]
                session = item[2] if len(item) > 2 else scope
                now = time.time()
                age = (snapshot or {}).get("snapshot_age_ms")
                if (snapshot and snapshot.get("trade_mode") == "live"
                        and snapshot.get("simulation_orders") is False
                        and not snapshot.get("maintenance")
                        and type(age) is int and 0 <= age <= 120000):
                    if prior_session is not session:
                        prior = None
                    if snapshot.get("fills"):
                        rows = list(close_rows(prior, snapshot, calendar.get(now)))
                        if rows:
                            if close_ledger is None:
                                close_ledger = CloseLedger(path)
                            close_ledger.save(scope, rows)
                    prior, prior_session = snapshot, session
                else:
                    prior = prior_session = None
                if snapshot and snapshot.get("fills"):
                    record = candidate(snapshot, now, calendar.get(now))
                    if record is not None:
                        day, cents, observed = record
                        identity = (scope, day, cents, observed)
                        if identity != last:
                            if ledger is None:
                                ledger = Ledger(path)
                            ledger.put(scope,day,cents,observed,settled=False)
                            last = identity
            else:
                prior = prior_session = None
            last_error = None
        except Exception as exc:
            error = type(exc).__name__
            if error != last_error:
                LOG.warning("provisional profit capture unavailable: %s", error)
            last_error = error
        stop.wait(interval)
