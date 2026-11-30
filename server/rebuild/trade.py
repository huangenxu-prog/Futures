"""Isolated read-only trading proof using official SDK account objects.

No login endpoint, no real-account class, no order or cancellation endpoints.
TqSim is the default; TqKq requires explicit isolated-session consent.
Not a drop-in replacement for the production trade gateway.
"""
import asyncio
import hmac
import json
import math
import os
import threading
import time
from contextlib import asynccontextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

from fastapi import Depends, FastAPI, Header, HTTPException
from pydantic import BaseModel, ConfigDict, Field

class Model(BaseModel):
    model_config = ConfigDict(allow_inf_nan=False, extra="forbid")

class Account(Model):
    balance: float
    available: float
    margin: float | None = None
    float_profit: float | None = None
    close_profit: float | None = None
    commission: float | None = None
    market_value: float | None = None
    risk_ratio: float | None = None
    frozen_margin: float | None = None
    frozen_commission: float | None = None
    premium: float | None = None

class Position(Model):
    symbol: str
    long: int = Field(ge=0)
    short: int = Field(ge=0)
    float_profit: float | None = None
    open_price_long: float | None = None
    open_price_short: float | None = None
    float_profit_long: float | None = None
    float_profit_short: float | None = None
    margin_long: float | None = None
    margin_short: float | None = None
    market_value_long: float | None = None
    market_value_short: float | None = None
    frozen_long: int | None = Field(default=None,ge=0)
    frozen_short: int | None = Field(default=None,ge=0)

class Order(Model):
    id: str
    symbol: str
    direction: str
    offset: str
    price: float | None
    quantity: int = Field(gt=0)
    remaining: int = Field(ge=0)
    status: str
    trade_price: float | None = None
    message: str
    time_ns: int
    exchange_order_id: str
    is_error: bool | None = None
    is_dead: bool | None = None
    is_online: bool | None = None

class Fill(Model):
    id: str
    order_id: str
    symbol: str
    direction: str
    offset: str
    price: float | None
    quantity: int = Field(gt=0)
    time_ns: int
    commission: float | None = Field(default=None,ge=0)

class Snapshot(Model):
    account: Account
    positions: list[Position]
    orders: list[Order]
    fills: list[Fill]
    # False prevents this pilot from advertising order capabilities.
    simulation_orders: Literal[False] = False

def number(value):
    if isinstance(value,bool):
        return None
    try:
        result=float(value)
        return result if math.isfinite(result) else None
    except (TypeError,ValueError,OverflowError):
        return None

def lots(value):
    n=number(value)
    return int(n) if n is not None and n>=0 and n.is_integer() else None

def flag(value):
    return value if isinstance(value,bool) else None

def fields(obj,names):
    return {n:number(getattr(obj,n,None)) for n in names}

def symbol(obj):
    return str(obj.exchange_id)+"."+str(obj.instrument_id)

def project(account,positions,orders,fills):
    # Only a serialization adapter, not a second account/OMS ledger.
    a=Account(**fields(account,Account.model_fields))
    pos=[]
    for code,p in positions.items():
        long,short=lots(p.pos_long),lots(p.pos_short)
        if long is None or short is None:
            raise ValueError("invalid SDK positions")
        if not long and not short:
            continue
        optional=fields(p,set(Position.model_fields)-{"symbol","long","short","frozen_long","frozen_short"})
        pos.append(Position(symbol=code,long=long,short=short,
                     frozen_long=lots(getattr(p,"volume_long_frozen",None)),
                     frozen_short=lots(getattr(p,"volume_short_frozen",None)),**optional))
    os=[]
    for oid,o in orders.items():
        if not o.instrument_id:
            continue
        quantity,remaining=lots(o.volume_orign),lots(o.volume_left)
        if quantity is None or remaining is None or quantity<=0 or remaining>quantity:
            raise ValueError("invalid SDK order volume")
        os.append(Order(id=oid,symbol=symbol(o),direction=str(o.direction),offset=str(o.offset),
            price=number(o.limit_price),quantity=quantity,remaining=remaining,status=str(o.status),
            trade_price=number(getattr(o,"trade_price",None)),message=str(o.last_msg or "")[:200],
            time_ns=int(getattr(o,"insert_date_time",0) or 0),
            exchange_order_id=str(getattr(o,"exchange_order_id","") or ""),
            is_error=flag(getattr(o,"is_error",None)),is_dead=flag(getattr(o,"is_dead",None)),
            is_online=flag(getattr(o,"is_online",None))))
    fs=[]
    for tid,f in fills.items():
        if not f.instrument_id:
            continue
        fee=number(getattr(f,"commission",None))
        fs.append(Fill(id=tid,order_id=str(f.order_id),symbol=symbol(f),direction=str(f.direction),
            offset=str(f.offset),price=number(f.price),quantity=lots(f.volume),
            time_ns=int(f.trade_date_time),commission=fee if fee is not None and fee>=0 else None))
    return Snapshot(account=a,positions=sorted(pos,key=lambda p:p.symbol),
                    orders=sorted(os,key=lambda o:(o.time_ns,o.id),reverse=True),fills=fs)

@dataclass(frozen=True)
class Config:
    access: str
    auth: Path
    mode: Literal["local_sim","cloud_sim"]="local_sim"
    allow_cloud: bool=False

    def __post_init__(self):
        if len(self.access)<32 or not self.access.isascii():
            raise ValueError("invalid access key")
        if self.mode not in ("local_sim","cloud_sim"):
            raise ValueError("simulation only")
        if self.mode=="cloud_sim" and not self.allow_cloud:
            raise ValueError("explicit isolated cloud simulation consent required")

    @classmethod
    def from_env(cls):
        return cls(os.environ["QIHUI_TRADE_PILOT_KEY"],Path(os.environ["TQ_AUTH_FILE"]),
                   os.environ.get("QIHUI_TRADE_PILOT_MODE","local_sim"),
                   os.environ.get("QIHUI_TRADE_PILOT_ALLOW_CLOUD")=="1")

def sdk_account(config):
    from tqsdk import TqSim,TqKq
    return TqKq() if config.mode=="cloud_sim" else TqSim()

class State:
    def __init__(self):
        self.snapshot=None
        self.updated=0.
        self.error=None

    def publish(self,snapshot):
        self.snapshot=snapshot
        self.updated=time.monotonic()
        self.error=None

    def fail(self,error):
        self.snapshot=None
        self.updated=0.
        self.error=error

def collect(config,state,loop,stop):
    from tqsdk import TqApi,TqAuth
    def send(fn,*args):
        if not stop.is_set():
            loop.call_soon_threadsafe(fn,*args)
    api=None
    try:
        auth=json.loads(config.auth.read_text(encoding="utf-8"))
        api=TqApi(account=sdk_account(config),auth=TqAuth(auth["username"],auth["password"]))
        account=api.get_account()
        positions=api.get_position()
        orders=api.get_order()
        fills=api.get_trade()
        # SDK owns all account state. No independent matching or accounting.
        while not stop.is_set():
            updated=api.wait_update(deadline=time.time()+.5)
            if updated:
                try:
                    send(state.publish,project(account,positions,orders,fills))
                except (ValueError,TypeError,OverflowError):
                    send(state.fail,"invalid_sdk_snapshot")
    except Exception as exc:
        send(state.fail,type(exc).__name__)
    finally:
        if api is not None:
            try:
                api.close()
            except Exception:
                pass

def create_app(config,*,start_feed=True):
    state=State()
    @asynccontextmanager
    async def lifespan(app):
        stop=threading.Event()
        thread=None
        if start_feed:
            thread=threading.Thread(target=collect,
                args=(config,state,asyncio.get_running_loop(),stop),daemon=True)
            thread.start()
        try:
            yield
        finally:
            stop.set()
            if thread:
                await asyncio.to_thread(thread.join,5)
    app=FastAPI(lifespan=lifespan,docs_url=None,redoc_url=None,openapi_url=None)
    app.state.account_state=state

    def authorize(x_qihui_trade_pilot_access: str=Header(default="")):
        if not hmac.compare_digest(x_qihui_trade_pilot_access.encode(),config.access.encode()):
            raise HTTPException(403,"forbidden")

    @app.get("/health",dependencies=[Depends(authorize)])
    async def health():
        return {"mode":config.mode,"read_only":True,
                "snapshot_received":state.snapshot is not None,
                "snapshot_age_seconds":round(time.monotonic()-state.updated,2) if state.updated else None,
                "error":state.error}

    @app.get("/v1/trade/snapshot",dependencies=[Depends(authorize)],response_model=Snapshot)
    async def snapshot():
        # No stale state offered as a current account; deliberately conservative.
        if state.snapshot is None or time.monotonic()-state.updated>5:
            raise HTTPException(503,"account_snapshot_unavailable")
        return state.snapshot
    return app

def app_factory():
    return create_app(Config.from_env())
