"""Public TqScenario futures reference. No private option protocol.

Option seller margin is unavailable; never synthesize it.
Futures retain the previously owner-approved public SDK estimate.
"""
from datetime import date
from importlib.metadata import version
from .client_v1 import positive, quote_is_option

class MarginPreview:
    def __init__(self, audit):
        self.audit = audit
        self.scenario_factory = None
        self.scenario_key = None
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
    @staticmethod
    def context(q, symbol):
        if q is None or getattr(q,"instrument_id",None) != symbol or getattr(q,"expired",True):
            return None
        cls = getattr(q,"ins_class",None)
        option = quote_is_option(q,symbol)
        if cls != "FUTURE" or option:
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
        if self.scenario_factory is None:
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
        direction = "SCENARIO"
        key = ctx,direction
        if key not in self.cache and self.scenario_key != key:
            self.wanted[key] = None
        return {direction:self.cache[key]} if key in self.cache else {}

    def run_scenario(self, api, account, quotes):
        """Owner's synchronous boundary only; never inside an SDK coroutine."""
        if self.scenario_key is not None or self.scenario_factory is None:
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
