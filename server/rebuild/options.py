"""Official TqSdk option discovery and asynchronous quote adapter.

Demand-driven option subscriptions with generous session capacity.
Protect existing work on measured memory pressure; no order operations.
"""
import asyncio
import logging
import os
import re
from pathlib import Path

from quotes import finite

DEFAULT_OPTION_CHAIN_CAPACITY = 1024
MAX_OPTION_CHAIN_CAPACITY = 4096
DEFAULT_MEMORY_RESERVE_MIB = 512
OPTION_MEMORY_ENV = "QIHUI_MARKET_OPTION_MEMORY_RESERVE_MIB"
LOG = logging.getLogger("uvicorn.error")
OPTION_CAPACITY_ENV = "QIHUI_MARKET_MAX_OPTION_CHAINS"

def available_memory_kib():
    try:
        for line in Path("/proc/meminfo").read_text().splitlines():
            if line.startswith("MemAvailable:"):
                return int(line.split()[1])
    except (OSError, ValueError, IndexError):
        pass
    return None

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
        if capacity is None:
            capacity = int(os.environ.get(OPTION_CAPACITY_ENV, str(DEFAULT_OPTION_CHAIN_CAPACITY)))
        if not isinstance(capacity, int) or not 1 <= capacity <= MAX_OPTION_CHAIN_CAPACITY:
            raise ValueError("invalid option chain capacity")
        self.capacity=capacity
        self.reserve_mib = int(os.environ.get(OPTION_MEMORY_ENV, str(DEFAULT_MEMORY_RESERVE_MIB)))
        if self.reserve_mib < 0:
            raise ValueError("invalid option memory reserve")
        self.pending=set()
        self.rows={}
        self.errors={}
        self.event=asyncio.Event()

    def notify(self):
        old=self.event
        self.event=asyncio.Event()
        old.set()

    def begin(self,underlying):
        if underlying in self.pending:
            return True
        if len(self.pending)>=self.capacity:
            LOG.warning("option_chain_capacity_reached count=%d capacity=%d",len(self.pending),self.capacity)
            return False
        available = available_memory_kib()
        if available is not None and available < self.reserve_mib * 1024:
            LOG.warning("option_chain_memory_pressure available_MiB=%d reserve_MiB=%d",available//1024,self.reserve_mib)
            return False
        self.pending.add(underlying)
        self.errors.pop(underlying,None)
        return True

    def publish(self,underlying,rows):
        if underlying not in self.pending:
            return
        if self.rows.get(underlying)!=rows:
            if underlying not in self.rows:
                LOG.info("option_chain_ready underlying=%s contracts=%d admitted=%d capacity=%d",underlying,len(rows),len(self.pending),self.capacity)
            self.rows[underlying]=rows
            self.errors.pop(underlying,None)
            self.notify()

    def fail(self,underlying,reason):
        self.rows.pop(underlying,None)
        self.errors[underlying]=reason
        self.notify()

    def reset(self):
        self.rows.clear()
        self.pending.clear()
        self.errors.clear()
        self.notify()

async def collect_chain(api,book,underlying,send):
    try:
        codes=sorted(set(await api.query_options(underlying,expired=False)))
        if any(option_underlying(s)!=underlying for s in codes):
            raise RuntimeError("unsupported_chain")
        if not codes:
            send(book.publish,underlying,[])
            return
        quotes = await api.get_quote_list(codes)
        if len(quotes) != len(codes):
            raise RuntimeError("incomplete_quote_batch")
        async with api.register_update_notify(quotes) as changes:
            while True:
                rows=[option_row(code,underlying,q) for code,q in zip(codes,quotes)]
                if any(row is None for row in rows):
                    send(book.fail,underlying,"incomplete_chain")
                else:
                    send(book.publish,underlying,sorted(rows,key=lambda row:(row["strike"],row["side"],row["code"])))
                await changes.recv()
    except asyncio.CancelledError:
        raise
    except Exception as exc:
        send(book.fail,underlying,type(exc).__name__)
