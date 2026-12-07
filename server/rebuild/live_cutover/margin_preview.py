"""Nonblocking OTG pre-margin reads on the existing SDK owner thread.

Protocol copied from installed TqSdk 3.10.6 _get_margin_rate.
No insert_order, no second login, no fallback to Quote.margin.
Only the documented futures rate conversion is used for price-dependent estimates.
CZCE options: reviewed settlement-based gross estimate from account-specific
underlying futures OTG margin. Other option exchanges retain direct preview.
"""
import time
import re
from importlib.metadata import version
from .client_v1 import positive, quote_is_option

class MarginPreview:
    TTL = 120.0
    RETRY = 12.0
    TIMEOUT = 5.0
    INTEREST = 6.0
    INTERVAL = 1.1

    def __init__(self, audit):
        self.audit = audit
        self.enabled = False
        self.current = None
        self.wanted_at = 0.0
        self.pending = None
        self.next_at = 0.0
        self.cache = {}
        self.last_attempt = {}

    def configure(self, api, account):
        try:
            self.enabled = (version("tqsdk") == "3.10.6"
                            and type(account).__name__ == "TqAccount"
                            and callable(getattr(api, "_send_pack", None))
                            and callable(getattr(api, "is_changing", None)))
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
        return (symbol,option,settle,mult)

    @staticmethod
    def option_underlying(symbol,q):
        # CZCE rules effective 2026-05-07, announcement 68.
        # Only ordinary futures options; reject ambiguous/series identifiers.
        m=re.fullmatch(r"(CZCE\\.[A-Za-z]+[0-9]{3,4})([CP])([0-9]+(?:\\.[0-9]+)?)",symbol)
        if m is None or q is None or getattr(q,"instrument_id",None)!=symbol:
            return None
        underlying,side,strike=m.groups()
        if (getattr(q,"ins_class",None) not in ("OPTION","FUTURE_OPTION")
                or getattr(q,"expired",True)
                or getattr(q,"underlying_symbol",None)!=underlying
                or getattr(q,"option_class",None)!=("CALL" if side=="C" else "PUT")
                or positive(getattr(q,"strike_price",None))!=float(strike)):
            return None
        return underlying

    @staticmethod
    def option_estimate(symbol,q,future,underlying_margins):
        underlying=MarginPreview.option_underlying(symbol,q)
        if underlying is None or future is None or getattr(future,"instrument_id",None)!=underlying:
            return None
        if getattr(future,"ins_class",None)!="FUTURE" or getattr(future,"expired",True):
            return None
        premium=positive(getattr(q,"pre_settlement",None))
        settle=positive(getattr(future,"pre_settlement",None))
        mult=positive(getattr(q,"volume_multiple",None))
        fmult=positive(getattr(future,"volume_multiple",None))
        strike=positive(getattr(q,"strike_price",None))
        buy=positive(underlying_margins.get("BUY"))
        sell=positive(underlying_margins.get("SELL"))
        if any(v is None for v in (premium,settle,mult,fmult,strike,buy,sell)) or mult!=fmult:
            return None
        # Require both account-specific sides; use the larger as a conservative
        # gross reference when directions differ. Not an account/broker promise.
        margin=max(buy,sell)
        otm=max(0.,strike-settle if q.option_class=="CALL" else settle-strike)*mult
        return positive(premium*mult+max(margin-otm/2,margin/2))

    def request(self, symbol, q, now=None, *, underlying_quote=None):
        now = time.monotonic() if now is None else now
        underlying=self.option_underlying(symbol,q)
        # For reviewed CZCE contracts prefer the exchange-rule estimate: direct
        # option preview repeatedly timed out on this Galaxy gateway.
        self.current = self.context(underlying_quote,underlying) if underlying else self.context(q,symbol)
        self.wanted_at = now
        ctx = self.current
        if not self.enabled or ctx is None:
            return {}
        directions = ("SELL",) if ctx[1] else ("BUY","SELL")
        raw={d: self.cache[(ctx,d)][0] for d in directions
             if (ctx,d) in self.cache and 0 <= now-self.cache[(ctx,d)][1] < self.TTL}
        if underlying:
            amount=self.option_estimate(symbol,q,underlying_quote,raw)
            return {"OPTION_ESTIMATE":amount} if amount is not None else {}
        return raw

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
        if amount is not None:
            self.cache[(ctx,direction)] = (amount,now)
        self.last_attempt[(ctx,direction)] = now
        self.next_at = now + self.INTERVAL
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
            if stopping or amount is not None or now >= deadline:
                self.finish(api,amount,now)
            return
        if stopping or not self.enabled or now < self.next_at:
            return
        ctx = self.current
        if ctx is None or now-self.wanted_at >= self.INTEREST:
            return
        self.cache = {k:v for k,v in self.cache.items() if 0<=now-v[1]<self.TTL}
        self.last_attempt = {k:v for k,v in self.last_attempt.items() if 0<=now-v<self.RETRY}
        directions = ("SELL",) if ctx[1] else ("BUY","SELL")
        direction = next((d for d in directions if (ctx,d) not in self.cache and (ctx,d) not in self.last_attempt),None)
        if direction is None:
            return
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
            else:
                self.last_attempt[(ctx,direction)] = now
                self.next_at = now+self.INTERVAL
