"""TqSdk official async get_quote with a thin iOS board mapping.

No quote inference, no trading permission, no custom transport or SDK scheduler.
Only the configured pilot products are subscribed. Main contract changes are
resolved from the official underlying_symbol field.
"""
import asyncio
import math
import re

def product_for(symbol):
    match = re.fullmatch(r"((?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+)[0-9]{3,4}", symbol)
    return match.group(1) if match else None

def finite(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)

def board_row(code, quote):
    year, month = getattr(quote, "delivery_year", 0), getattr(quote, "delivery_month", 0)
    stamp = getattr(quote, "datetime", "")
    if not (isinstance(stamp, str) and stamp and finite(year) and finite(month)
            and 2000 <= year <= 2099 and 1 <= month <= 12
            and not getattr(quote, "expired", False)):
        return None
    result = dict(code=code, month=f"{int(year)%100:02d}{int(month):02d}", time=stamp)
    fields = {"last":"last_price","settlement":"pre_settlement","opening":"open",
              "bid":"bid_price1","ask":"ask_price1","volume":"volume","interest":"open_interest",
              "previousInterest":"pre_open_interest","highest":"highest","lowest":"lowest",
              "bidVolume":"bid_volume1","askVolume":"ask_volume1"}
    for key, field in fields.items():
        value = getattr(quote, field, None)
        if finite(value):
            result[key] = float(value)
    if "last" not in result:
        return None
    # These are display estimates, not broker account-specific margin.
    margin = getattr(quote, "margin", None)
    last, interest = result["last"], result.get("interest")
    previous, settlement = result.get("previousInterest"), result.get("settlement")
    if (getattr(quote, "ins_class", "") == "FUTURE" and finite(margin) and margin > 0
            and last > 0 and finite(interest) and interest >= 0):
        funds = interest * margin
        if finite(funds):
            result["estimatedFunds"] = funds
            if finite(previous) and previous >= 0 and finite(settlement) and settlement > 0:
                flow = funds - previous * margin * settlement / last
                if finite(flow):
                    result["estimatedFundFlow"] = flow
    return result

class QuoteBoard:
    # All mutations occur on the ASGI loop.
    def __init__(self, products):
        self.products = frozenset(products)
        self.rows = {}
        self.event = asyncio.Event()

    def configure(self, products):
        self.products = frozenset(products)
        self.rows = {p: row for p, row in self.rows.items() if p in self.products}
        self.notify()

    def publish(self, product, row):
        if product not in self.products:
            return
        old = self.rows.get(product)
        if row is None:
            if old is None:
                return
            self.rows.pop(product)
        else:
            if product_for(row["code"]) != product or old == row:
                return
            if old and old["code"] == row["code"] and row["time"] < old["time"]:
                return
            self.rows[product] = row
        self.notify()

    def notify(self):
        old = self.event
        self.event = asyncio.Event()
        old.set()

    def reset(self):
        self.rows.clear()
        self.notify()

async def watch_main(api, product, board, send):
    """One SDK coroutine per product, independent of HTTP readers.

    A slow/failed new underlying cannot keep an old contract advertised as
    current. Never publish a quote after the official main symbol changes.
    """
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
                    send(board.publish, product, None)
                    quote = await api.get_quote(code)
                    async with api.register_update_notify([main, quote]) as changes:
                        while main.underlying_symbol == code:
                            send(board.publish, product, board_row(code, quote))
                            await changes.recv()
        except asyncio.CancelledError:
            raise
        except Exception:
            send(board.publish, product, None)
            # TqSdk keeps the other product tasks running.
            await asyncio.sleep(3)
