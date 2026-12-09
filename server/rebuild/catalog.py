"""Official SDK contract discovery and exact quote adapter, pilot only.

Catalog metadata is read via documented asynchronous query APIs. The
configured exact quote set is fixed; HTTP reads do not create subscriptions.
No trading interface is exposed.
"""
import asyncio
import math
import re
from contextlib import contextmanager

from quotes import RecoveryBackoff, board_row, finite, product_for

EXCHANGES = ("CFFEX", "SHFE", "DCE", "CZCE", "INE", "GFEX")

def meta_row(item, allowed):
    code = getattr(item, "instrument_id", "")
    exchange = getattr(item, "exchange_id", "")
    if not isinstance(code, str) or not isinstance(exchange, str):
        return None
    if "." not in code:
        code = exchange + "." + code
    product = product_for(code)
    if code not in allowed or not product or exchange != product.split(".")[0]:
        return None
    if bool(getattr(item, "expired", True)):
        return None
    year, month = getattr(item,"delivery_year",0), getattr(item,"delivery_month",0)
    if not (finite(year) and finite(month) and 2000 <= year <= 2099
            and 1 <= month <= 12 and int(month) == month and int(year) == year):
        return None
    row = {"code": code, "month": f"{int(year)%100:02d}{int(month):02d}"}
    for field, name in (("price_tick","priceTick"),("volume_multiple","volumeMultiple")):
        value = getattr(item, field, None)
        if finite(value) and value > 0:
            row[name] = float(value)
    name = getattr(item,"instrument_name","")
    if not isinstance(name,str):
        name = ""
    name = re.sub(r"[0-9]{3,4}$","",name).strip()
    return product, row, name or product.split(".")[1]

def exact_row(symbol, quote):
    row = board_row(symbol, quote)
    if not row:
        return None
    for field,name in (("price_tick","priceTick"),("volume_multiple","volumeMultiple"),
                       ("upper_limit","upperLimit"),("lower_limit","lowerLimit"),
                       ("margin","referenceMargin"),("commission","referenceCommission")):
        value = getattr(quote,field,None)
        if finite(value) and value > 0:
            row[name] = float(value)
    for field,name in (("open_min_limit_order_volume","openMinLimitVolume"),
                       ("open_max_limit_order_volume","openMaxLimitVolume"),
                       ("min_limit_order_volume","minLimitVolume"),
                       ("max_limit_order_volume","maxLimitVolume"),
                       ("open_limit","dailyOpenLimit")):
        value = getattr(quote,field,None)
        if finite(value) and 0 < value <= 2147483647 and int(value) == value:
            row[name] = int(value)
    return row if row.get("priceTick") and row.get("volumeMultiple") else None

class Catalog:
    # State is owned by ASGI loop; no SDK objects cross thread boundary.
    def __init__(self, on_replace=None):
        self.on_replace = on_replace
        self.products = {}
        self.contracts = {}
        self.catalog_initialized = False
        self.quotes = {}
        self.quote_events = {}
        self.quote_seen = set()
        self.stream_events = {}
        self.stream_readers = {}
        self.event = asyncio.Event()
        self.error = None

    def notify(self):
        old=self.event
        self.event=asyncio.Event()
        old.set()

    @contextmanager
    def exact_stream(self, symbol):
        """One notification channel per actively viewed exact contract."""
        self.stream_readers[symbol] = self.stream_readers.get(symbol, 0) + 1
        self.stream_events.setdefault(symbol, asyncio.Event())
        try:
            yield
        finally:
            remaining = self.stream_readers[symbol] - 1
            if remaining:
                self.stream_readers[symbol] = remaining
            else:
                self.stream_readers.pop(symbol)
                self.stream_events.pop(symbol, None)

    def notify_exact(self, symbol):
        old = self.stream_events.get(symbol)
        if old is not None:
            self.stream_events[symbol] = asyncio.Event()
            old.set()

    def replace(self, products, contracts):
        previous = {symbol: (self.contracts.get(symbol), self.quotes.get(symbol))
                    for symbol in self.stream_events}
        retained = {symbol for symbol, meta in contracts.items()
                    if symbol not in self.contracts or self.contracts[symbol].get("month") == meta.get("month")}
        # A quote can arrive before initial discovery. Do not carry its
        # readiness into a catalog with a different delivery identity.
        retained.difference_update(
            code for code, row in self.quotes.items()
            if code in contracts and row.get("month") != contracts[code].get("month")
        )
        # A pending first-quote request belongs to the old delivery identity.
        # Wake it on rollover as well as removal; the HTTP handler rechecks
        # identity before replying. A new request gets a fresh event.
        changed = {symbol for symbol, meta in self.contracts.items()
                   if symbol not in contracts or contracts[symbol].get("month") != meta.get("month")}
        self.quote_seen.intersection_update(retained)
        self.products = products
        self.contracts = contracts
        self.catalog_initialized = True
        self.quotes = {
            code: row for code, row in self.quotes.items()
            if code in contracts and row.get("month") == contracts[code].get("month")
        }
        for symbol in set(self.quote_events) & (changed | (self.quote_events.keys() - contracts.keys())):
            self.quote_events.pop(symbol).set()
        self.error = None
        for symbol, state in previous.items():
            if state != (self.contracts.get(symbol), self.quotes.get(symbol)):
                self.notify_exact(symbol)
        self.notify()
        if self.on_replace is not None:
            self.on_replace()

    def fail(self, name):
        self.error = name

    def quote(self, symbol, row):
        meta = self.contracts.get(symbol)
        # Initial SDK subscriptions may publish before discovery. Once the
        # directory is authoritative, reject callbacks for removed contracts.
        if self.catalog_initialized and meta is None:
            return
        if row is not None:
            if row.get("code") != symbol:
                return
            if meta is not None and row.get("month") != meta.get("month"):
                return
        previous=self.quotes.get(symbol)
        if row is None:
            self.quotes.pop(symbol,None)
        elif row["code"] == symbol:
            old = self.quotes.get(symbol)
            if not old or row["time"] >= old["time"]:
                self.quotes[symbol] = row

        if self.quotes.get(symbol)!=previous:
            self.notify_exact(symbol)
            self.notify()
        self.quote_seen.add(symbol)
        event = self.quote_events.pop(symbol, None)
        if event is not None:
            event.set()

    async def await_quote(self, symbol, timeout=2):
        if symbol not in self.quote_seen:
            event = self.quote_events.setdefault(symbol, asyncio.Event())
            try:
                await asyncio.wait_for(event.wait(), timeout)
            except asyncio.TimeoutError:
                pass
        return self.quotes.get(symbol)

    def reset_quotes(self):
        self.quotes.clear()
        self.quote_seen.clear()
        for event in self.quote_events.values():
            event.set()
        self.quote_events.clear()
        for symbol in self.stream_events:
            self.notify_exact(symbol)
        self.notify()

async def discover(api):
    codes = sorted(set(await api.query_quotes(ins_class="FUTURE",
                       exchange_id=list(EXCHANGES), expired=False)))
    allowed = {s for s in codes if product_for(s)}
    if not allowed:
        raise RuntimeError("empty SDK catalog")
    products, contracts = {}, {}
    ordered = sorted(allowed)
    frame = await api.query_symbol_info(ordered)
    for item in frame.itertuples(index=False):
        parsed = meta_row(item,allowed)
        if parsed:
            product, row, name = parsed
            contracts[row["code"]] = row
            products.setdefault(product, {"id":product,"name":name,"exchange":product.split(".")[0]})
    # No partial replacement of a previously complete catalog.
    if set(contracts) != allowed:
        raise RuntimeError("incomplete SDK contract metadata")
    return dict(sorted(products.items())),dict(sorted(contracts.items()))

async def refresh_catalog(api, catalog, send, on_products=None, refresh_event=None):
    recovery = RecoveryBackoff()
    while True:
        try:
            if refresh_event is not None:
                refresh_event.clear()
            products,contracts = await discover(api)
            send(catalog.replace,products,contracts)
            if on_products:
                on_products(products)
            recovery.reset()
            # A main-contract roll is an observed change, not a periodic poll.
            # Keep a reconciliation fallback for new listings with no prior main.
            if refresh_event is None:
                await asyncio.sleep(3600)
            else:
                try:
                    await asyncio.wait_for(refresh_event.wait(), timeout=3600)
                except asyncio.TimeoutError:
                    pass
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            send(catalog.fail,type(exc).__name__)
            await asyncio.sleep(recovery.next_delay())

async def watch_exact(api,catalog,symbol,send):
    recovery = RecoveryBackoff()
    while True:
        try:
            quote = await api.get_quote(symbol)
            async with api.register_update_notify(quote) as changes:
                while True:
                    send(catalog.quote,symbol,exact_row(symbol,quote))
                    await changes.recv()
                    recovery.reset()
        except asyncio.CancelledError:
            raise
        except Exception:
            send(catalog.quote,symbol,None)
            await asyncio.sleep(recovery.next_delay())
