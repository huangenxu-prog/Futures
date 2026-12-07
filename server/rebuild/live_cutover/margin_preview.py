"""Nonblocking OTG pre-margin reads on the existing SDK owner thread.

Protocol copied from installed TqSdk 3.10.6 _get_margin_rate.
No insert_order, no second login, no fallback to Quote.margin.
Only the documented futures rate conversion is used for price-dependent estimates.
Option SELL preview is a raw settlement-based reference, not a validated rate.
"""
import time
from datetime import date
from importlib.metadata import version
from .client_v1 import positive, quote_is_option

class MarginPreview:
    # Match native TqSdk 3.10.6 _get_margin_rate deadline.
    TIMEOUT = 5.0

    def __init__(self, audit):
        self.audit = audit
        self.enabled = False
        self.pending = None
        self.cache = {}
        self.wanted = {}
        self.contexts = {}

    def configure(self, api, account):
        try:
            self.enabled = (version("tqsdk") == "3.10.6"
                            and type(account).__name__ == "TqAccount"
                            and callable(getattr(api, "_send_pack", None))
                            and callable(getattr(api, "is_changing", None))
                            and callable(getattr(getattr(api, "_data", None), "get", None))
                            and callable(getattr(getattr(api, "_account", None), "_get_account_key", None))
                            and callable(getattr(getattr(api, "_account", None), "_get_account_id", None)))
        except Exception:
            self.enabled = False
        self.audit("margin_preview_config", enabled=self.enabled)

    @staticmethod
    def context(q, symbol):
        if q is None or getattr(q,"instrument_id",None) != symbol or getattr(q,"expired",True):
            return None
        cls = getattr(q,"ins_class",None)
        option = quote_is_option(q,symbol)
        if cls != "FUTURE" and not (option and cls in ("OPTION","FUTURE_OPTION")):
            return None
        settle, mult = positive(getattr(q,"pre_settlement",None)),positive(getattr(q,"volume_multiple",None))
        if settle is None or mult is None:
            return None
        # A reused exchange code or a new quote date can carry a new broker
        # margin schedule even when settlement and multiplier are unchanged.
        # Use only SDK-reported identity/date; no guessed trading-day calendar.
        year = getattr(q,"delivery_year",None)
        month = getattr(q,"delivery_month",None)
        delivery = None
        if (positive(year) is not None and positive(month) is not None
                and float(year).is_integer() and float(month).is_integer()
                and 2000 <= float(year) <= 2099 and 1 <= float(month) <= 12):
            delivery = (int(float(year)),int(float(month)))
        stamp = getattr(q,"datetime",None)
        quote_date = None
        if isinstance(stamp,str):
            try:
                quote_date = date.fromisoformat(stamp[:10]).isoformat()
            except ValueError:
                pass
        return (symbol,option,settle,mult,delivery,quote_date)

    def request(self, symbol, q, now=None):
        ctx = self.context(q,symbol)
        if not self.enabled:
            return {}
        self.contexts[symbol] = ctx
        # Session cache, invalidated on reported delivery/date or price context changes.
        for key in list(self.cache):
            if key[0][0] == symbol and key[0] != ctx:
                self.cache.pop(key)
        for key in list(self.wanted):
            if key[0][0] == symbol and key[0] != ctx:
                self.wanted.pop(key)
        if ctx is None:
            return {}
        directions = ("SELL",) if ctx[1] else ("BUY","SELL")
        for direction in directions:
            key = ctx,direction
            if key not in self.cache and (self.pending is None or self.pending[:2] != key):
                self.wanted[key] = None
        return {d:self.cache[(ctx,d)][0] for d in directions if (ctx,d) in self.cache}

    @staticmethod
    def row(api, pack):
        return (api._data.get("trade",{}).get(pack["account_key"],{})
                .get("pre_insert_orders",{}).get(pack["order_id"],{}))

    @staticmethod
    def match(row, pack):
        return bool(row) and all(row.get(k)==pack[k] for k in
                    ("exchange_id","instrument_id","direction"))

    def finish(self, api, amount, now):
        if self.pending is None:
            return
        ctx,direction,pack,_,_ = self.pending
        self.pending = None
        try:
            # SDK's official cleanup is also pre_insert_order, not cancel_order.
            api._send_pack(dict(pack,instrument_id=""))
        except Exception as exc:
            self.enabled = False
            self.audit("margin_preview_cleanup_failed",error_type=type(exc).__name__)
        # A late reply must not repopulate a context invalidated by a newer quote.
        if self.contexts.get(ctx[0]) != ctx:
            amount = None
        if amount is not None and self.enabled:
            self.cache[(ctx,direction)] = (amount,now)
        self.audit("margin_preview_result",symbol=ctx[0],direction=direction,
                   source="otg_pre_margin",status="returned" if amount is not None else "unavailable",
                   per_lot=amount,option=ctx[1])

    def step(self, api, account, *, updated=False, stopping=False, now=None):
        now = time.monotonic() if now is None else now
        if self.pending is not None:
            ctx,direction,pack,deadline,stale = self.pending
            amount = None
            if not stopping and now < deadline and updated:
                row = self.row(api,pack)
                if self.match(row,pack):
                    # The official request id is stable within an account.
                    # A previous positive value is not a new response. Require
                    # a changed pre_margin if that matching value existed before send.
                    if not stale or api.is_changing(row, "pre_margin"):
                        raw = row.get("pre_margin")
                        if not isinstance(raw,bool):
                            amount = positive(raw)
            # Drain the previous native request before reusing its stable ID,
            # even when its settlement context has been invalidated.
            if stopping or amount is not None or now >= deadline:
                self.finish(api,amount,now)
            else:
                return
        if stopping or not self.enabled:
            return
        # Native protocol uses one account request ID; clean up then issue
        # the next missing direction immediately. No timer or cooldown.
        if not self.wanted:
            return
        ctx,direction = next(iter(self.wanted))
        self.wanted.pop((ctx,direction))
        symbol = ctx[0]
        try:
            key = api._account._get_account_key(account)
            user = api._account._get_account_id(account)
            exchange,instrument = symbol.split(".",1)
            # Exactly the installed SDK's read-only OTG query pack.
            pack = {"aid":"pre_insert_order","account_key":key,"user_id":user,
                    "order_id":key+"_"+user,"exchange_id":exchange,"instrument_id":instrument,
                    "direction":direction,"offset":"OPEN","limit_price":0.0,"volume":1,
                    "price_type":"LIMIT","volume_condition":"ANY","time_condition":"GFD",
                    "hedge_flag":"SPECULATION","contingent_condition":"IMMEDIATELY"}
            row = self.row(api,pack)
            stale = self.match(row,pack) and positive(row.get("pre_margin")) is not None
            self.pending = (ctx,direction,pack,now+self.TIMEOUT,stale)
            api._send_pack(pack.copy())
            self.audit("margin_preview_requested",symbol=symbol,direction=direction,option=ctx[1])
        except Exception as exc:
            self.audit("margin_preview_query_failed",symbol=symbol,direction=direction,error_type=type(exc).__name__)
            if self.pending is not None:
                self.finish(api,None,now)

