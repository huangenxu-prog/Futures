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
                    state TEXT NOT NULL,
                    PRIMARY KEY(scope,id));
                CREATE UNIQUE INDEX IF NOT EXISTS active_protection_side
                    ON rules(scope,symbol,side) WHERE state IN ('armed','claimed');
            """)

    def connect(self):
        db = sqlite3.connect(self.path, timeout=5)
        db.row_factory = sqlite3.Row
        return db

    def arm(self, scope, symbol, side, lots, *, stop, target, tick, offset, now_ns):
        if (not scope or not isinstance(symbol, str) or not CONTRACT.fullmatch(symbol)
                or side not in ("long", "short") or type(lots) is not int or not 0 < lots <= 10_000
                or type(now_ns) is not int or now_ns <= 0):
            raise ValueError("invalid protection rule")
        split = symbol.split(".", 1)[0] in ("SHFE", "INE")
        if offset not in (("CLOSE","CLOSETODAY") if split else ("CLOSE",)):
            raise ValueError("an exact exchange close offset is required")
        tick = amount(tick)
        stop = limit(stop, tick) if stop is not None else None
        target = limit(target, tick) if target is not None else None
        if stop is target is None or (stop is not None and target is not None
                                        and (stop >= target if side == "long" else stop <= target)):
            raise ValueError("invalid stop/target pair")
        rid = uuid4().hex
        try:
            with closing(self.connect()) as db, db:
                db.execute("INSERT INTO rules VALUES (?,?,?,?,?,?,?,?,?,?,'armed')",
                           (scope,rid,symbol,side,lots,offset,
                            str(stop) if stop is not None else None,
                            str(target) if target is not None else None,str(tick),now_ns))
        except sqlite3.IntegrityError as exc:
            raise ValueError("position already has protection or an unresolved close") from exc
        return rid

    def read(self, scope, rule_id):
        with closing(self.connect()) as db:
            row = db.execute("SELECT * FROM rules WHERE scope=? AND id=?", (scope,rule_id)).fetchone()
            return dict(row) if row is not None else None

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
              trading, connection_ready, close_capacity, existing_close, current_tick):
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
            if not isinstance(close_capacity, dict):
                return None
            capacity = close_capacity.get(row["offset"])
            if type(capacity) is not int or capacity < row["lots"]:
                return None
            stop = Decimal(row["stop"]) if row["stop"] else None
            target = Decimal(row["target"]) if row["target"] else None
            long = row["side"] == "long"
            if stop is not None and (price <= stop if long else price >= stop):
                reason, chosen = "stop", stop
            elif target is not None and (price >= target if long else price <= target):
                reason, chosen = "target", target
            else:
                return None
            db.execute("UPDATE rules SET state='claimed' WHERE scope=? AND id=?", (scope,rule_id))
            return CloseIntent(rule_id,symbol,"SELL" if long else "BUY",row["offset"],
                               row["lots"],chosen,reason)
