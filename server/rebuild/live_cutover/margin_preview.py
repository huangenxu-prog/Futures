"""Official TqScenario futures reference; existing option-only OTG preview.

Futures use the SDK's public scenario engine on the existing owner thread.
SDK fallback to simulated margin and BUY-rate reuse are accepted estimates.
The pre-existing option SELL reference is unchanged; no real order is sent.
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
        self.enabled = False  # existing option-only preview capability
        self.scenario_factory = None
        self.scenario_key = None
        self.pending = None
        self.cache = {}
        self.wanted = {}
        self.contexts = {}

    def configure(self, api, account):
        # [用户授权] §103: public TqScenario estimates, including SDK fallback.
        # https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/scenario/tqscenario.py#L17-L58
        try:
            from tqsdk.scenario import TqScenario
            self.scenario_factory = TqScenario if version("tqsdk") == "3.10.6" and type(account).__name__ == "TqAccount" else None
        except Exception:
            self.scenario_factory = None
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

    def request(self, symbol, q):
        ctx = self.context(q,symbol)
        if ctx is not None and not (self.enabled if ctx[1] else self.scenario_factory is not None):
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
        direction = "SELL" if ctx[1] else "SCENARIO"
        key = ctx,direction
        if key not in self.cache and self.scenario_key != key and (self.pending is None or self.pending[:2] != key):
            self.wanted[key] = None
        return {direction:self.cache[key]} if key in self.cache else {}

    def run_scenario(self, api, account, quotes):
        """Owner's synchronous boundary only; never inside an SDK coroutine."""
        if self.pending is not None or self.scenario_key is not None or self.scenario_factory is None:
            return False
        key = next(iter(self.wanted), None)
        if key is None or key[1] != "SCENARIO":
            return False
        ctx, _ = key
        symbol = ctx[0]
        self.wanted.pop(key)
        if self.context(quotes.get(symbol), symbol) != ctx:
            return False
        self.scenario_key = key
        try:
            # [SDK原生] Empty scenario, one lot at settlement reference.
            # Both quote directions use the official BUY-rate estimate;
            # the public API does not report whether simulated fallback occurred.
            # https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/scenario/tqscenario.py#L373-L379
            with self.scenario_factory(api, account=account) as trial:
                order = trial.scenario_insert_order(symbol, "BUY", "OPEN", 1, ctx[2])
                amount = positive(trial.scenario_get_account().margin) if order.status == "FINISHED" and order.volume_left == 0 else None
            if amount is not None and self.contexts.get(symbol) == ctx and self.context(quotes.get(symbol), symbol) == ctx:
                self.cache[key] = amount
            self.audit("scenario_margin_result", symbol=symbol, source="sdk_scenario_estimate",
                       status="returned" if key in self.cache else "unavailable")
        except Exception as exc:
            self.audit("scenario_margin_error", symbol=symbol, error_type=type(exc).__name__)
        finally:
            self.scenario_key = None
        # SDK synchronous calls can consume update diffs. Refresh live state
        # after this boundary even if the estimate was unavailable.
        return True

    @staticmethod
    def row(api, pack):
        return (api._data.get("trade",{}).get(pack["account_key"],{})
                .get("pre_insert_orders",{}).get(pack["order_id"],{}))

    @staticmethod
    def match(row, pack):
        return bool(row) and all(row.get(k)==pack[k] for k in
                    ("exchange_id","instrument_id","direction"))

    def finish(self, api, amount):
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
            self.cache[(ctx,direction)] = amount
        self.audit("margin_preview_result",symbol=ctx[0],direction=direction,
                   source="otg_pre_margin",status="returned" if amount is not None else "unavailable",
                   per_lot=amount,option=ctx[1])

    def step(self, api, account, *, updated=False, stopping=False, now=None):
        now = time.monotonic() if now is None else now
        # TqScenario may pump SDK tasks while waiting; do not issue the
        # existing option preview on the same account request ID meanwhile.
        if self.scenario_key is not None:
            return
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
                        amount = positive(row.get("pre_margin"))
            # Drain the previous native request before reusing its stable ID,
            # even when its settlement context has been invalidated.
            if stopping or amount is not None or now >= deadline:
                self.finish(api,amount)
            else:
                return
        if stopping:
            return
        if not self.enabled:
            # A failed legacy option preview must not strand the independent
            # public futures scenario behind work that can no longer run.
            for key in list(self.wanted):
                if key[0][1]:
                    self.wanted.pop(key)
            return
        # Native protocol uses one account request ID; clean up then issue
        # the next missing direction immediately. No timer or cooldown.
        if not self.wanted:
            return
        ctx,direction = next(iter(self.wanted))
        if not ctx[1] or direction != "SELL":
            return  # futures are handled solely by run_scenario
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
                self.finish(api,None)

