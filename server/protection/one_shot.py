"""One-shot position protection logic. No SDK, network or broker access here."""
from contextlib import closing
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation
from pathlib import Path
import os
import re
import sqlite3
from uuid import uuid4


MAX_QUOTE_AGE_NS = 5_000_000_000
CONTRACT = re.compile(r"(?:CFFEX|CZCE|DCE|GFEX|INE|SHFE)\.[A-Za-z]{1,4}[0-9]{3,4}\Z")
TERMINAL = {"filled", "cancelled", "rejected"}


def amount(value):
    try:
        if isinstance(value, bool):
            raise ValueError("invalid price")
        n = Decimal(str(value))
        if not n.is_finite() or n <= 0 or n > 100_000_000 or n.as_tuple().exponent < -8:
            raise ValueError("invalid price")
        return n
    except (InvalidOperation, TypeError) as exc:
        raise ValueError("invalid price") from exc


def limit(value, tick):
    n = amount(value)
    if n % tick:
        raise ValueError("price not aligned to contract tick")
    return n


def stop_limit_price(*, side, stop, tick, one_tick, lower=None, upper=None):
    """Calculate from the configured trigger, never the price after a gap."""
    if side not in ("long", "short") or type(one_tick) is not bool:
        raise ValueError("invalid stop limit settings")
    tick = amount(tick)
    stop = limit(stop, tick)
    if not one_tick:
        return stop
    low, high = limit(lower, tick), limit(upper, tick)
    if not low <= stop <= high:
        raise ValueError("stop outside current price limits")
    # At the venue limit there is no legal additional tick to concede.
    return max(low, stop - tick) if side == "long" else min(high, stop + tick)


def estimate_at_limit(*, side, open_cost, target_price, lots, multiplier, tick):
    """Price-only preview. It never claims a rule or assumes an actual fill."""
    if side not in ("long", "short") or type(lots) is not int or lots < 1:
        raise ValueError("invalid position")
    price = limit(target_price, amount(tick))
    difference = price - amount(open_cost)
    return difference * (1 if side == "long" else -1) * lots * amount(multiplier)


@dataclass(frozen=True)
class CloseIntent:
    rule_id: str
    symbol: str
    direction: str
    offset: str
    lots: int
    limit_price: Decimal
    reason: str


class OneShotBook:
    def __init__(self, path):
        self.path = Path(path)
        fd = os.open(self.path, os.O_CREAT | os.O_NOFOLLOW | os.O_RDWR, 0o600)
        try:
            os.fchmod(fd, 0o600)
        finally:
            os.close(fd)
        with closing(self.connect()) as db, db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS rules (
                    scope TEXT NOT NULL, id TEXT NOT NULL, symbol TEXT NOT NULL,
                    side TEXT NOT NULL, lots INTEGER NOT NULL, offset TEXT NOT NULL,
                    stop TEXT, target TEXT, tick TEXT NOT NULL, armed_ns INTEGER NOT NULL,
                    state TEXT NOT NULL, stop_one_tick INTEGER NOT NULL DEFAULT 0,
                    PRIMARY KEY(scope,id));
                CREATE UNIQUE INDEX IF NOT EXISTS active_protection_side
                    ON rules(scope,symbol,side) WHERE state IN ('armed','claimed');
            """)
            columns = {row["name"] for row in db.execute("PRAGMA table_info(rules)")}
            if "stop_one_tick" not in columns:
                db.execute("ALTER TABLE rules ADD COLUMN stop_one_tick INTEGER NOT NULL DEFAULT 0")

    def connect(self):
        db = sqlite3.connect(self.path, timeout=5)
        db.row_factory = sqlite3.Row
        return db

    def arm(self, scope, symbol, side, lots, *, stop, target, tick, offset, now_ns, stop_one_tick=False):
        if (not scope or not isinstance(symbol, str) or not CONTRACT.fullmatch(symbol)
                or side not in ("long", "short") or type(lots) is not int or not 0 < lots <= 10_000
                or type(now_ns) is not int or now_ns <= 0 or type(stop_one_tick) is not bool):
            raise ValueError("invalid protection rule")
        split = symbol.split(".", 1)[0] in ("SHFE", "INE")
        if offset not in (("CLOSE","CLOSETODAY") if split else ("CLOSE",)):
            raise ValueError("an exact exchange close offset is required")
        tick = amount(tick)
        stop = limit(stop, tick) if stop is not None else None
        target = limit(target, tick) if target is not None else None
        if (stop_one_tick and stop is None) or stop is target is None or (stop is not None and target is not None
                                        and (stop >= target if side == "long" else stop <= target)):
            raise ValueError("invalid stop/target pair")
        rid = uuid4().hex
        try:
            with closing(self.connect()) as db, db:
                db.execute("""INSERT INTO rules
                    (scope,id,symbol,side,lots,offset,stop,target,tick,armed_ns,state,stop_one_tick)
                    VALUES (?,?,?,?,?,?,?,?,?,?,'armed',?)""",
                           (scope,rid,symbol,side,lots,offset,
                            str(stop) if stop is not None else None,
                            str(target) if target is not None else None,str(tick),now_ns,int(stop_one_tick)))
        except sqlite3.IntegrityError as exc:
            raise ValueError("position already has protection or an unresolved close") from exc
        return rid

    def read(self, scope, rule_id):
        with closing(self.connect()) as db:
            row = db.execute("SELECT * FROM rules WHERE scope=? AND id=?", (scope,rule_id)).fetchone()
            return dict(row) if row is not None else None

    def current(self, scope, symbol, side):
        with closing(self.connect()) as db:
            row = db.execute("""SELECT id FROM rules WHERE scope=? AND symbol=? AND side=?
                              ORDER BY CASE WHEN state IN ('armed','claimed') THEN 0 ELSE 1 END,
                                       armed_ns DESC,rowid DESC LIMIT 1""",(scope,symbol,side)).fetchone()
            return row["id"] if row is not None else None

    def disarm(self, scope, rule_id):
        with closing(self.connect()) as db, db:
            cur = db.execute("UPDATE rules SET state='disarmed' WHERE scope=? AND id=? AND state='armed'",
                             (scope,rule_id))
            return cur.rowcount == 1

    def confirm_terminal(self, scope, rule_id, state):
        # Caller must use authoritative final broker status, never a timeout or a partial fill.
        if state not in TERMINAL:
            return False
        with closing(self.connect()) as db, db:
            cur = db.execute("UPDATE rules SET state=? WHERE scope=? AND id=? AND state='claimed'",
                             (state,scope,rule_id))
            return cur.rowcount == 1

    def claim(self, scope, rule_id, *, symbol, last_price, quote_ns, now_ns,
              trading, connection_ready, position_can_close, existing_close, current_tick,
              lower_limit=None, upper_limit=None):
        """Evaluate a verified fresh quote and atomically reserve a single intent.
        Consume before the first dispatch; a restart/uncertain outcome must never replay it.
        """
        if (trading is not True or connection_ready is not True or existing_close is not False
                or type(now_ns) is not int or type(quote_ns) is not int
                or not 0 <= now_ns - quote_ns <= MAX_QUOTE_AGE_NS):
            return None
        try:
            price = amount(last_price)
            current_tick = amount(current_tick)
        except ValueError:
            return None
        with closing(self.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            row = db.execute("SELECT * FROM rules WHERE scope=? AND id=? AND state='armed'",
                             (scope,rule_id)).fetchone()
            if (row is None or row["symbol"] != symbol or quote_ns <= row["armed_ns"]
                    or current_tick != Decimal(row["tick"])):
                return None
            # The SDK owner is the sole source of close-eligibility for the
            # immutable rule quantity and exact exchange offset.
            if position_can_close is not True:
                return None
            stop = Decimal(row["stop"]) if row["stop"] else None
            target = Decimal(row["target"]) if row["target"] else None
            long = row["side"] == "long"
            if stop is not None and (price <= stop if long else price >= stop):
                reason = "stop"
                try:
                    chosen = stop_limit_price(side=row["side"],stop=stop,tick=current_tick,
                                              one_tick=bool(row["stop_one_tick"]),
                                              lower=lower_limit,upper=upper_limit)
                except ValueError:
                    # No invented limits and no claim until the quote supplies valid bounds.
                    return None
            elif target is not None and (price >= target if long else price <= target):
                reason, chosen = "target", target
            else:
                return None
            db.execute("UPDATE rules SET state='claimed' WHERE scope=? AND id=?", (scope,rule_id))
            return CloseIntent(rule_id,symbol,"SELL" if long else "BUY",row["offset"],
                               row["lots"],chosen,reason)
