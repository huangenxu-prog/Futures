"""Realized calendar, separate from marked-to-market/settlement records."""
import json
from collections import defaultdict
from contextlib import closing
from decimal import Decimal, ROUND_HALF_UP
from datetime import datetime
from .daily_profit import Ledger, money
from .snapshot_capture import session_day, TZ

BASIS = "futures_close_fill_open_cost_v1"
CLOSE = {"CLOSE", "CLOSETODAY", "CLOSEYESTERDAY"}


def position_map(snapshot):
    result = {}
    for row in snapshot["positions"]:
        for side in ("long", "short"):
            if row[side]:
                result[row["symbol"], side] = (row[side], row.get("open_price_" + side))
    return result


def qty(f):
    n = f.get("quantity")
    if type(n) is not int or n < 1:
        raise ValueError("invalid quantity")
    return n


def cents(value):
    return int((value * 100).quantize(Decimal(1), rounding=ROUND_HALF_UP))


def close_rows(before, after, statuses):
    """Compare consecutive verified snapshots from the same SDK session.
    Rows with uncertain cost carry NULL, never a guessed zero P/L.
    """
    old = {f["id"] for f in before["fills"]} if before is not None else set()
    new = {f["id"]: f for f in after["fills"]}
    previous = position_map(before) if before is not None else {}
    current = position_map(after)
    items = defaultdict(list)
    for fid in new.keys() - old:
        f = new[fid]
        if f["direction"] not in ("BUY", "SELL"):
            continue
        offset = f["offset"]
        if offset not in CLOSE and offset != "OPEN":
            continue
        side = "long" if (f["direction"] == "BUY") == (offset == "OPEN") else "short"
        items[f["symbol"], side].append(f)
    for (symbol, side), fills in items.items():
        group = sorted(fills, key=lambda f: f["time_ns"])
        initial_q, initial_avg = previous.get((symbol, side), (0, None))
        end_q, end_avg = current.get((symbol, side), (0, None))
        unambiguous = (before is not None and old <= new.keys()
                       and len({f["time_ns"] for f in group}) == len(group))
        values = {}
        try:
            q = initial_q
            average = money(initial_avg) if q else Decimal(0)
            mult = money(after.get("instrument_metadata", {}).get(symbol, {}).get("volume_multiple"))
            if mult <= 0:
                raise ValueError("missing multiplier")
            for f in group:
                n, px = qty(f), money(f.get("price"))
                if f["offset"] == "OPEN":
                    average = (average * q + px * n) / (q + n)
                    q += n
                else:
                    if n > q:
                        raise ValueError("unreconciled inventory")
                    gross = (px - average) * n * mult * (1 if side == "long" else -1)
                    raw_fee = f.get("commission")
                    fee = money(raw_fee) if raw_fee is not None else None
                    if fee is not None and fee < 0:
                        fee = None
                    values[f["id"]] = (cents(gross - (fee or 0)), fee is None, str(average), cents(gross), cents(fee) if fee is not None else None)
                    q -= n
            if q != end_q or (q and abs(average - money(end_avg)) > Decimal("0.0001")):
                unambiguous = False
        except (ValueError, ArithmeticError):
            unambiguous = False
        for f in group:
            if f["offset"] not in CLOSE:
                continue
            when = datetime.fromtimestamp(f["time_ns"] / 1e9, TZ)
            day = session_day(when, statuses)
            if day is not None:
                unknown = (None, True, None, None, None)
                result, fee_missing, cost, gross, fee = values.get(f["id"], unknown) if unambiguous else unknown
                detail = dict(symbol=symbol, side=side, quantity=qty(f), open_cost=cost,
                              close_price=f.get("price"), gross_cents=gross, fee_cents=fee)
                yield day, f["id"], result, fee_missing, f["time_ns"] // 1_000_000_000, detail


class CloseLedger(Ledger):
    def __init__(self, path):
        super().__init__(path)
        with closing(self.connect()) as db, db:
            db.execute("""CREATE TABLE IF NOT EXISTS closed_fills (
                account_scope TEXT NOT NULL, trading_day TEXT NOT NULL,
                fill_id TEXT NOT NULL, net_cents INTEGER, fee_missing INTEGER NOT NULL,
                observed_at INTEGER NOT NULL, detail_json TEXT,
                PRIMARY KEY(account_scope,trading_day,fill_id))""")

    def save(self, scope, rows):
        with closing(self.connect()) as db, db:
            db.executemany("""INSERT INTO closed_fills VALUES (?,?,?,?,?,?,?)
                ON CONFLICT(account_scope,trading_day,fill_id) DO UPDATE SET
                net_cents=excluded.net_cents,fee_missing=excluded.fee_missing,detail_json=excluded.detail_json
                WHERE closed_fills.net_cents IS NULL AND excluded.net_cents IS NOT NULL""",
                ((scope, *row[:5], json.dumps(row[5], allow_nan=False) if len(row) > 5 else None)
                 for row in rows))

    def details(self, scope, day):
        with closing(self.connect()) as db:
            rows = db.execute("""SELECT fill_id,net_cents,observed_at,detail_json FROM closed_fills
                WHERE account_scope=? AND trading_day=? AND detail_json IS NOT NULL
                ORDER BY observed_at DESC,fill_id DESC LIMIT 501""", (scope,day)).fetchall()
        return [dict(id=i,net_cents=p,time=t,**json.loads(d)) for i,p,t,d in rows[:500]], len(rows) > 500

    def calendar(self, scope, start, end):
        with closing(self.connect()) as db:
            rows = db.execute("""SELECT trading_day,COALESCE(SUM(net_cents),0),
                MAX(observed_at),COUNT(net_cents),COUNT(*)-COUNT(net_cents),
                SUM(CASE WHEN net_cents IS NOT NULL THEN fee_missing ELSE 0 END)
                FROM closed_fills WHERE account_scope=? AND trading_day BETWEEN ? AND ?
                GROUP BY trading_day ORDER BY trading_day""", (scope, start, end)).fetchall()
        return [dict(trading_day=d,net_cents=p,observed_at=t,settled=True,
                     known_count=k,missing_count=m,fee_missing_count=f)
                for d,p,t,k,m,f in rows]

