"""Private daily P/L ledger. No SDK session, trade commands or network calls.

Amounts use the existing futures marked-to-market less commission basis.
The caller must provide a verified trade date and authenticated account scope.
"""
import re
import os
import hashlib
import sqlite3
from contextlib import closing
from datetime import date, datetime
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from pathlib import Path

BASIS = "futures_mtm_net_commission_v1"

def trade_date(value):
    if not isinstance(value, str) or not re.fullmatch(r"\d{8}|\d{4}-\d{2}-\d{2}", value):
        raise ValueError("missing or invalid trading day")
    return datetime.strptime(value, "%Y%m%d" if len(value)==8 else "%Y-%m-%d").date().isoformat()

def money(value):
    if value is None or isinstance(value, bool):
        raise ValueError("missing money value")
    try:
        number = Decimal(str(value).strip().replace(",", ""))
        if not number.is_finite():
            raise ValueError("invalid money value")
        return number
    except InvalidOperation as exc:
        raise ValueError("invalid money value") from exc

def net_cents(closed, holding, commission):
    result = (money(closed) + money(holding) - money(commission)).quantize(
        Decimal("0.01"), rounding=ROUND_HALF_UP)
    return int(result * 100)

def settlement_record(statement, expected_day, expected_account_id):
    """Consume an already parsed official settlement; persist no raw statement."""
    day = trade_date(statement.get("trading_day"))
    account = statement.get("account") or {}
    if day != trade_date(expected_day):
        raise ValueError("statement date mismatch")
    if not expected_account_id or account.get("account_id") != expected_account_id:
        raise ValueError("statement account mismatch")
    if str(account.get("currency", "")).upper() not in ("CNY", "RMB"):
        raise ValueError("unsupported settlement currency")
    return day, net_cents(account.get("realized_profit"), account.get("mtm_profit"),
                          account.get("commission"))

def galaxy_scope(account_id):
    if not isinstance(account_id, str) or not account_id or account_id != account_id.strip():
        raise ValueError("invalid account identity")
    return hashlib.sha256(("TqAccount:Y银河期货:" + account_id).encode("utf-8")).hexdigest()

class Ledger:
    def __init__(self, path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        # Match the private intent ledger's file permission policy.
        fd = os.open(self.path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
        try:
            os.fchmod(fd, 0o600)
        finally:
            os.close(fd)
        with closing(self.connect()) as db, db:
            db.execute("""CREATE TABLE IF NOT EXISTS daily_profit (
                account_scope TEXT NOT NULL, trading_day TEXT NOT NULL,
                net_cents INTEGER NOT NULL, observed_at INTEGER NOT NULL,
                settled INTEGER NOT NULL CHECK(settled IN (0,1)),
                PRIMARY KEY(account_scope,trading_day)
            )""")

    def connect(self):
        return sqlite3.connect(str(self.path), timeout=5)

    def put(self, scope, day, cents, observed_at, settled=False):
        if not isinstance(scope, str) or not scope.strip():
            raise ValueError("missing authenticated account scope")
        day = trade_date(day)
        if type(cents) is not int or type(observed_at) is not int or observed_at <= 0:
            raise ValueError("invalid daily record")
        # A late snapshot can never overwrite an official settlement.
        # Allow newer official corrections without accumulating duplicate rows.
        with closing(self.connect()) as db, db:
            db.execute("""INSERT INTO daily_profit VALUES (?,?,?,?,?)
                ON CONFLICT(account_scope,trading_day) DO UPDATE SET
                net_cents=excluded.net_cents, observed_at=excluded.observed_at,
                settled=excluded.settled
                WHERE excluded.settled > daily_profit.settled OR
                (excluded.settled = daily_profit.settled AND
                 excluded.observed_at >= daily_profit.observed_at)""",
                (scope, day, cents, observed_at, int(bool(settled))))

    def read(self, scope, start, end):
        if not isinstance(scope,str) or not scope.strip():
            raise ValueError("missing authenticated account scope")
        start, end = trade_date(start), trade_date(end)
        if end < start:
            raise ValueError("invalid range")
        with closing(self.connect()) as db:
            rows = db.execute("""SELECT trading_day,net_cents,observed_at,settled
                FROM daily_profit WHERE account_scope=? AND trading_day BETWEEN ? AND ?
                ORDER BY trading_day""",(scope,start,end)).fetchall()
        return [{"trading_day":d,"net_cents":n,"observed_at":t,"settled":bool(s)}
                for d,n,t,s in rows]

    def summary(self, scope, start, end):
        rows = self.read(scope,start,end)
        final = [r for r in rows if r["settled"]]
        return {"basis":BASIS,"net_cents":sum(r["net_cents"] for r in final),
                "winning_days":sum(r["net_cents"]>0 for r in final),
                "losing_days":sum(r["net_cents"]<0 for r in final),
                "zero_days":sum(r["net_cents"]==0 for r in final),
                "settled_days":len(final),"provisional_days":len(rows)-len(final)}
