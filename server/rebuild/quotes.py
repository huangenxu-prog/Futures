"""TqSdk official async get_quote with a thin iOS board mapping.

No quote inference, no trading permission, no custom transport or SDK scheduler.
Only the configured pilot products are subscribed. Main contract changes are
resolved from the official underlying_symbol field.
"""
import asyncio
import math
import re

class RecoveryBackoff:
    """Immediate first recovery; pace only consecutive failures, never normal requests."""
    def __init__(self):
        self.failures = 0

    def reset(self):
        self.failures = 0

    def next_delay(self):
        self.failures += 1
        if self.failures == 1:
            return 0.0
        return min(8.0, 0.25 * 2 ** min(self.failures - 2, 5))


def product_for(symbol):
    match = re.fullmatch(r"((?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+)[0-9]{3,4}", symbol)
    return match.group(1) if match else None

def finite(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)

def trading_time_wire(quote):
    # [SDK原生/官方] Quote.trading_time.day/night from TqSdk 3.10.6.
    # The SDK uses hours >=24 for night intervals crossing midnight.
    schedule = getattr(quote,"trading_time",None)
    if schedule is None:
        return None
    day, night = getattr(schedule,"day",None),getattr(schedule,"night",None)
    if day is None or night is None:
        return None
    return {"day":[list(pair) for pair in day],"night":[list(pair) for pair in night]}


def trading_status_ref(api, symbol):
    # [SDK原生/官方] Public get_trading_status on the running SDK loop
    # returns an updating entity without blocking for the first status.
    # A missing entitlement never interferes with the existing quote feed.
    try:
        return api.get_trading_status(symbol)
    except Exception:
        return None


def board_row(code, quote, *, allow_identity_only=False, status=None):
    year, month = getattr(quote, "delivery_year", 0), getattr(quote, "delivery_month", 0)
    stamp = getattr(quote, "datetime", "")
    if not (finite(year) and finite(month)
            and 2000 <= year <= 2099 and 1 <= month <= 12
            and int(year) == year and int(month) == month
            and not getattr(quote, "expired", False)):
        return None
    has_stamp = isinstance(stamp, str) and bool(stamp)
    result = dict(code=code, month=f"{int(year)%100:02d}{int(month):02d}", time=stamp if has_stamp else None)
    schedule = trading_time_wire(quote)
    if schedule is not None:
        result["tradingTime"] = schedule
    state = getattr(status,"trade_status",None)
    if state:
        result["tradeStatus"] = state
    # Main identity routes historical charts even during SDK quote reset.
    # Exact quote callers retain strict validation; do not invent prices.
    if not has_stamp:
        return result if allow_identity_only else None
    fields = {"last":"last_price","settlement":"pre_settlement","opening":"open",
              "bid":"bid_price1","ask":"ask_price1","volume":"volume","interest":"open_interest",
              "previousInterest":"pre_open_interest","highest":"highest","lowest":"lowest",
              "bidVolume":"bid_volume1","askVolume":"ask_volume1"}
    for key, field in fields.items():
        value = getattr(quote, field, None)
        if finite(value):
            result[key] = float(value)
    if "last" not in result and not allow_identity_only:
        return None
    return result

class QuoteBoard:
    # All mutations occur on the ASGI loop.
    def __init__(self, products):
        self.products = frozenset(products)
        self.rows = {}
        self.revisions = {}
        self.revision = 0
        self.event = asyncio.Event()
        self.structure_event = asyncio.Event()

    def configure(self, products):
        products = frozenset(products)
        if products == self.products:
            return
        self.products = products
        self.rows = {p: row for p, row in self.rows.items() if p in self.products}
        self.revisions = {p: rev for p, rev in self.revisions.items() if p in self.products}
        self.notify()
        self.notify_structure()

    def publish(self, product, row):
        if product not in self.products:
            return
        old = self.rows.get(product)
        if row is None:
            if old is None:
                return
            self.rows.pop(product)
            self.revisions.pop(product, None)
        else:
            if product_for(row["code"]) != product or old == row:
                return
            # One SDK producer per product publishes in ASGI-loop arrival order.
            # Do not override the official current quote with a local time heuristic.
            self.rows[product] = row
            self.revision += 1
            self.revisions[product] = self.revision
        self.notify()
        # Price/volume changes still wake every board reader immediately.
        # Only identity changes can affect main-contract prewarming.
        if (old is None or row is None or
                (old["code"], old.get("month")) != (row["code"], row.get("month"))):
            self.notify_structure()

    def notify_structure(self):
        old = self.structure_event
        self.structure_event = asyncio.Event()
        old.set()

    def notify(self):
        old = self.event
        self.event = asyncio.Event()
        old.set()

    def reset(self):
        self.rows.clear()
        self.revisions.clear()
        self.notify()
        self.notify_structure()

async def watch_main(api, product, board, send, on_roll=None):
    """One SDK coroutine per product, independent of HTTP readers.

    A slow/failed new underlying cannot keep an old contract advertised as
    current. Never publish a quote after the official main symbol changes.
    """
    recovery = RecoveryBackoff()
    previous_code = None
    while True:
        try:
            main = await api.get_quote("KQ.m@" + product)
            async with api.register_update_notify(main) as main_events:
                while True:
                    code = main.underlying_symbol
                    if product_for(code or "") != product:
                        send(board.publish, product, None)
                        await main_events.recv()
                        continue
                    if previous_code is not None and code != previous_code and on_roll is not None:
                        on_roll()
                    previous_code = code
                    send(board.publish, product, None)
                    quote = await api.get_quote(code)
                    status = trading_status_ref(api,code)
                    objects = [main,quote] + ([status] if status is not None else [])
                    async with api.register_update_notify(objects) as changes:
                        while main.underlying_symbol == code:
                            send(board.publish, product, board_row(code, quote, allow_identity_only=True,status=status))
                            await changes.recv()
                            recovery.reset()
        except Exception:
            send(board.publish, product, None)
            # TqSdk keeps the other product tasks running.
            await asyncio.sleep(recovery.next_delay())
