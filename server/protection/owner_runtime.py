"""Opt-in composition for the SDK owner's existing, serialized close path."""
from dataclasses import dataclass
from threading import RLock
import time

from server.rebuild.live_cutover.client_v1 import closable_capacity
from .dispatch import ProtectionDispatch
from .one_shot import OneShotBook, amount, limit, stop_limit_price
from .owner_bridge import Admission, process_owner_quote

CONTINUOUS = "CONTINOUS"  # TqSdk TradingStatus.trade_status documented spelling.
TERMINAL_BROKER = {
    "FILLED": "filled", "CANCELED": "cancelled", "PARTIAL_CANCELED": "cancelled",
    "REJECTED": "rejected", "ALIVE": "working", "PARTIAL": "working",
}


@dataclass(frozen=True)
class Holding:
    lots: int
    cost: object
    available: int


def holding_for(snapshot, symbol, side, offset):
    if side not in ("long","short") or not snapshot:
        return None
    rows = [r for r in snapshot.get("positions", ()) if r.get("symbol") == symbol]
    if len(rows) != 1:
        return None
    row = rows[0]
    capacity = closable_capacity(row,side)
    held = row.get(side)
    if type(held) is not int or type(capacity) is not int or held <= 0:
        return None
    if row.get("split_close_capacity_supported"):
        bucket = "today" if offset == "CLOSETODAY" else "his"
        capacity = row.get(f"close_{side}_{bucket}")
    elif offset != "CLOSE":
        return None
    if type(capacity) is not int:
        return None
    try:
        return Holding(held,amount(row.get("open_price_"+side)),capacity)
    except ValueError:
        return None


class OptInProtectionOwner:
    """No OS/env default enables it. Inject only into an explicitly approved isolated app."""
    def __init__(self, path, call_owner, *, now=time.time_ns):
        self.book = OneShotBook(path)
        self.dispatch = ProtectionDispatch(self.book)
        self.call_owner = call_owner
        self.now = now
        self.bound = {}
        self.lock = RLock()

    def ready(self, s):
        return (getattr(s,"protection_owner",None) is self and s.mode == "live"
                and s.ready.is_set() and not s.stop.is_set() and not s.closing)

    def arm_from_owner(self,s,draft):
        return self.call_owner(s,"protection_arm",draft)

    def disarm_from_owner(self,s,rid):
        return self.call_owner(s,"protection_disarm",rid) is True

    def read(self,s,rid):
        status = self.dispatch.status(s.account_scope(),rid)
        if status is not None and status.get("state") == "armed":
            with self.lock:
                binding = self.bound.get(rid)
            if binding is None or binding[0] is not s:
                status = dict(status,state="paused_session_changed")
        return status

    def current(self,s,symbol,side):
        rid = self.book.current(s.account_scope(),symbol,side)
        return self.read(s,rid) if rid else None

    @staticmethod
    def position_fills(snapshot,symbol,side):
        if not snapshot or not isinstance(snapshot.get("fills"),list):
            return None
        opening = "BUY" if side=="long" else "SELL"
        closing = "SELL" if side=="long" else "BUY"
        rows = [f for f in snapshot["fills"] if f["symbol"]==symbol and
                ((f["direction"]==opening and f["offset"]=="OPEN") or
                 (f["direction"]==closing and f["offset"] in ("CLOSE","CLOSETODAY","CLOSEYESTERDAY")))]
        return frozenset(f["id"] for f in rows)

    def owner_arm(self,s,draft,*,quote,snapshot,still_current,orders):
        if not self.ready(s) or still_current() is not True:
            raise ValueError("unverified session")
        symbol,side,offset = (draft[k] for k in ("symbol","side","offset"))
        hold = holding_for(snapshot,symbol,side,offset)
        seen = self.position_fills(snapshot,symbol,side)
        if (hold is None or seen is None or hold.available < draft["lots"] or
                getattr(quote,"instrument_id",None)!=symbol or getattr(quote,"ins_class",None)!="FUTURE"):
            raise ValueError("unverified future position")
        if self.has_working(orders,symbol,side) is not False:
            raise ValueError("working close is present or unknown")
        tick = amount(getattr(quote,"price_tick",None))
        lower = limit(getattr(quote,"lower_limit",None),tick)
        upper = limit(getattr(quote,"upper_limit",None),tick)
        for price in (draft["stop"],draft["target"]):
            if price is not None and not lower <= limit(price,tick) <= upper:
                raise ValueError("trigger outside venue bounds")
        if draft["stop_one_tick"]:
            stop_limit_price(side=side,stop=draft["stop"],tick=tick,one_tick=True,lower=lower,upper=upper)
        with self.lock:
            if sum(b[0] is s for b in self.bound.values()) >= 16:
                raise ValueError("too many active rules")
            rid = self.book.arm(s.account_scope(),now_ns=self.now(),tick=tick,**draft)
            self.bound[rid]=(s,hold,seen)
        return self.read(s,rid)

    def owner_disarm(self,s,rid):
        ok = self.book.disarm(s.account_scope(),rid)
        if ok:
            with self.lock:
                self.bound.pop(rid,None)
        return ok

    def release_session(self,s):
        # No automatic carry of armed orders into a replacement broker session.
        with self.lock:
            for rid,binding in list(self.bound.items()):
                if binding[0] is s:
                    self.bound.pop(rid,None)

    @staticmethod
    def has_working(orders,symbol,side):
        if orders is None:
            return None
        direction = "SELL" if side=="long" else "BUY"
        for row in orders:
            if row.get("symbol")==symbol and row.get("direction")==direction and row.get("offset") in ("CLOSE","CLOSETODAY"):
                if row.get("display_state") not in ("FILLED","CANCELED","PARTIAL_CANCELED","REJECTED","FINISHED"):
                    return True
        return False

    def owner_tick(self,s,*,watch_quote,trade_status,changed,orders,snapshot,still_current,existing_submit):
        if not self.ready(s) or still_current() is not True:
            return
        with self.lock:
            attached = [(rid,h,seen) for rid,(owner,h,seen) in self.bound.items() if owner is s]
        scope = s.account_scope()
        by_id = {o["id"]:o for o in orders or ()}
        for rid,start,seen in attached:
            rule = self.book.read(scope,rid)
            if rule is None:
                continue
            if rule["state"] == "claimed":
                o = by_id.get(rid)
                event_state = TERMINAL_BROKER.get(o.get("display_state")) if o else None
                if event_state is not None:
                    remaining, qty = o.get("remaining"),o.get("quantity")
                    if type(remaining) is not int or type(qty) is not int:
                        continue
                    if self.dispatch.observe(scope,rid,dict(o,filled=qty-remaining,state=event_state),
                                             authoritative=True) and event_state != "working":
                        with self.lock:
                            self.bound.pop(rid,None)
                continue
            if rule["state"] != "armed":
                continue
            symbol,side,offset = (rule[k] for k in ("symbol","side","offset"))
            fills = self.position_fills(snapshot,symbol,side)
            if fills is None:
                continue
            if fills != seen:
                # An external close or reopen can leave the same size/average;
                # observed SDK fill identities still reveal it.
                self.owner_disarm(s,rid)
                continue
            holding = holding_for(snapshot,symbol,side,offset)
            if holding is None:
                if not any(r.get("symbol")==symbol and (r.get(side) or 0)>0
                           for r in snapshot.get("positions",())):
                    self.owner_disarm(s,rid)
                continue
            if (holding.cost,holding.lots) != (start.cost,start.lots):
                # A manual reduction or new position requires a new explicit condition.
                self.owner_disarm(s,rid)
                continue
            q = watch_quote(symbol)
            if q is None or not changed(q):
                continue
            a = Admission(True, trade_status(symbol)==CONTINUOUS,
                          holding.available>=rule["lots"],self.has_working(orders,symbol,side))
            # Fresh trigger and current venue price limits come from this exact quote.
            process_owner_quote(self.dispatch,scope=scope,rule_id=rid,quote=q,now_ns=self.now(),
                                admission=a,still_current=still_current,existing_submit=existing_submit)
