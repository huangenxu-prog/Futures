"""Official TqSdk option discovery and asynchronous quote adapter.

Demand-driven option subscriptions without production resource admission caps.
"""
import asyncio
import logging
import re
from contextlib import contextmanager

from quotes import finite

LOG = logging.getLogger("uvicorn.error")

def option_underlying(symbol):
    match = re.fullmatch(r"((?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+[0-9]{3,4})-?[CP]-?[0-9]+(?:\.[0-9]+)?",symbol)
    return match.group(1) if match else None

def option_row(code, underlying, q):
    side, strike = getattr(q,"option_class",None), getattr(q,"strike_price",None)
    if (getattr(q,"underlying_symbol",None)!=underlying or getattr(q,"expired",True)
            or side not in ("CALL","PUT") or not finite(strike) or strike<=0):
        return None
    result=dict(code=code,side=side,strike=float(strike))
    stamp=getattr(q,"datetime",None)
    if isinstance(stamp,str) and stamp:
        result["time"]=stamp
    fields={"last":"last_price","settlement":"pre_settlement","opening":"open",
            "bid":"bid_price1","ask":"ask_price1","volume":"volume",
            "interest":"open_interest","previousInterest":"pre_open_interest",
            "highest":"highest","lowest":"lowest","bidVolume":"bid_volume1",
            "askVolume":"ask_volume1","priceTick":"price_tick",
            "volumeMultiple":"volume_multiple","upperLimit":"upper_limit",
            "lowerLimit":"lower_limit","expireEpoch":"expire_datetime"}
    for key,field in fields.items():
        value=getattr(q,field,None)
        if finite(value):
            if key in ("priceTick","volumeMultiple","upperLimit","lowerLimit","expireEpoch") and value<=0:
                continue
            result[key]=float(value)/1e9 if key=="expireEpoch" and value>1e12 else float(value)
    for key,field in (("openMinLimitVolume","open_min_limit_order_volume"),
                      ("openMaxLimitVolume","open_max_limit_order_volume"),
                      ("minLimitVolume","min_limit_order_volume"),
                      ("maxLimitVolume","max_limit_order_volume"),
                      ("dailyOpenLimit","open_limit")):
        value=getattr(q,field,None)
        if finite(value) and 0<value<=2147483647 and int(value)==value:
            result[key]=int(value)
    return result

class OptionBook:
    # Only mutated on ASGI event loop.
    def __init__(self, capacity=None):
        # Explicit constructor bounds remain available for offline fixtures only.
        if capacity is not None and (not isinstance(capacity, int) or capacity < 1):
            raise ValueError("invalid option chain capacity")
        self.capacity=capacity
        self.pending=set()
        self.rows={}
        self.errors={}
        self.stream_events={}
        self.stream_readers={}

    @contextmanager
    def chain_stream(self, underlying):
        """Share one notification channel across HTTP and SSE readers."""
        self.stream_readers[underlying]=self.stream_readers.get(underlying,0)+1
        if underlying not in self.stream_events:
            self.stream_events[underlying]=asyncio.Event()
        try:
            yield
        finally:
            remaining=self.stream_readers[underlying]-1
            if remaining:
                self.stream_readers[underlying]=remaining
            else:
                self.stream_readers.pop(underlying)
                self.stream_events.pop(underlying,None)

    def notify_chain(self,underlying):
        old=self.stream_events.get(underlying)
        if old is not None:
            self.stream_events[underlying]=asyncio.Event()
            old.set()

    def begin(self,underlying):
        if underlying in self.pending:
            return True
        if self.capacity is not None and len(self.pending)>=self.capacity:
            LOG.warning("option_chain_capacity_reached count=%d capacity=%d",len(self.pending),self.capacity)
            return False
        self.pending.add(underlying)
        self.errors.pop(underlying,None)
        return True

    def publish(self,underlying,rows):
        if underlying not in self.pending:
            return
        if self.rows.get(underlying)!=rows:
            if underlying not in self.rows:
                LOG.info("option_chain_ready underlying=%s contracts=%d admitted=%d capacity=%s",underlying,len(rows),len(self.pending),self.capacity)
            self.rows[underlying]=rows
            self.errors.pop(underlying,None)
            self.notify_chain(underlying)

    def fail(self,underlying,reason,terminal=False):
        if terminal:
            self.pending.discard(underlying)
        self.rows.pop(underlying,None)
        self.errors[underlying]=reason
        self.notify_chain(underlying)

    def reset(self):
        self.rows.clear()
        self.pending.clear()
        self.errors.clear()
        for underlying in self.stream_events:
            self.notify_chain(underlying)

async def collect_chain(api,book,underlying,send):
    try:
        # [SDK原生] get_quote_list preserves the supplied symbol order.
        # https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L492-L536
        # Deduplicate service results, but sort only the final display rows.
        codes=list(dict.fromkeys(await api.query_options(underlying,expired=False)))
        # [用户取消 2026-12-15] 不再按本地正则拒绝 SDK 已发现的期权链。
        # option_row uses the SDK's underlying_symbol, option_class and strike_price.
        if not codes:
            send(book.publish,underlying,[])
            return
        quotes = await api.get_quote_list(codes)
        if len(quotes) != len(codes):
            raise RuntimeError("incomplete_quote_batch")
        async with api.register_update_notify(quotes) as changes:
            while True:
                # [用户取消] 单个无效记录不再阻断其他真实期权。
                rows=[row for code,q in zip(codes,quotes)
                      if (row:=option_row(code,underlying,q)) is not None]
                if rows:
                    send(book.publish,underlying,sorted(rows,key=lambda row:(row["strike"],row["side"],row["code"])))
                else:
                    send(book.fail,underlying,"incomplete_chain")
                await changes.recv()
    except Exception as exc:
        # The task has exited. The next explicit request can subscribe again.
        send(book.fail,underlying,type(exc).__name__,True)
