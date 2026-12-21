"""Dependency-injected one-shot dispatch. No SDK import or production registration.

Call only on the single broker owner loop. The frame and the session check
must come from that same owner; HTTP callers must never supply either.
"""
from contextlib import closing
from decimal import Decimal
from .one_shot import amount


class ProtectionDispatch:
    def __init__(self, book):
        self.book = book
        with closing(book.connect()) as db, db:
            db.execute("""CREATE TABLE IF NOT EXISTS protection_dispatch (
                scope TEXT NOT NULL, id TEXT NOT NULL, symbol TEXT NOT NULL,
                direction TEXT NOT NULL, offset TEXT NOT NULL, quantity INTEGER NOT NULL,
                price TEXT NOT NULL, reason TEXT NOT NULL, state TEXT NOT NULL,
                filled INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY(scope,id))""")

    def on_quote(self, scope, rule_id, frame, *, still_current, submit_close):
        if still_current() is not True:
            return None
        intent = self.book.claim(scope, rule_id, **frame)
        if intent is None:
            return None
        with closing(self.book.connect()) as db, db:
            db.execute("""INSERT INTO protection_dispatch
                          (scope,id,symbol,direction,offset,quantity,price,reason,state)
                          VALUES (?,?,?,?,?,?,?,?,'awaiting_broker')""",
                       (scope,rule_id,intent.symbol,intent.direction,intent.offset,intent.lots,
                        str(intent.limit_price),intent.reason))
        if still_current() is not True:
            # Proven no submission in this path; don't silently re-arm.
            self._local_state(scope,rule_id,"not_sent_session_changed")
            return "not_sent_session_changed"
        try:
            # A return from the gateway is not a broker acknowledgement.
            submit_close(dict(id=intent.rule_id,symbol=intent.symbol,direction=intent.direction,
                              offset=intent.offset,quantity=intent.lots,price=float(intent.limit_price)))
        except Exception:
            # Ambiguous: may have reached the broker. Do not re-arm even on restart.
            self._local_state(scope,rule_id,"needs_broker_check")
            return "needs_broker_check"
        return "awaiting_broker"

    def _local_state(self, scope, rule_id, state):
        with closing(self.book.connect()) as db, db:
            db.execute("""UPDATE protection_dispatch SET state=? WHERE scope=? AND id=?
                          AND state='awaiting_broker'""",(state,scope,rule_id))

    def status(self, scope, rule_id):
        rule = self.book.read(scope,rule_id)
        if rule is None:
            return None
        with closing(self.book.connect()) as db:
            row=db.execute("""SELECT id,symbol,direction,offset,quantity,price,reason,state,filled
                               FROM protection_dispatch WHERE scope=? AND id=?""",
                           (scope,rule_id)).fetchone()
        if row is not None:
            return dict(row)
        # A crash between claim and journal cannot mean it is safe to submit again.
        return {"id":rule_id,"state":"needs_broker_check" if rule["state"]=="claimed" else rule["state"]}

    def observe(self, scope, rule_id, event, *, authoritative):
        """Only reconcile an exact broker order; never send another instruction."""
        if authoritative is not True or event.get("id") != rule_id:
            return False
        fields = ("symbol","direction","offset","quantity")
        n = event.get("filled")
        state = event.get("state")
        if type(n) is not int or type(event.get("quantity")) is not int:
            return False
        terminal = state in ("filled","cancelled","rejected")
        with closing(self.book.connect()) as db, db:
            db.execute("BEGIN IMMEDIATE")
            row = db.execute("SELECT * FROM protection_dispatch WHERE scope=? AND id=?",
                             (scope,rule_id)).fetchone()
            if (row is None or row["state"] in ("filled","cancelled","rejected","not_sent_session_changed")
                    or any(event.get(k)!=row[k] for k in fields)
                    or not row["filled"] <= n <= row["quantity"]):
                return False
            try:
                if amount(event.get("price")) != Decimal(row["price"]):
                    return False
            except ValueError:
                return False
            if state == "filled" and n == row["quantity"]:
                label = state
            elif state == "cancelled" and n < row["quantity"]:
                label = state
            elif state == "rejected" and n == 0:
                label = state
            elif state == "working" and n < row["quantity"]:
                label = "partially_filled" if n else "working"
            else:
                return False
            db.execute("UPDATE protection_dispatch SET state=?,filled=? WHERE scope=? AND id=?",
                       (label,n,scope,rule_id))
            if terminal:
                db.execute("UPDATE rules SET state=? WHERE scope=? AND id=? AND state='claimed'",
                           (label,scope,rule_id))
        return True
