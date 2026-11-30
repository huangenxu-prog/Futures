"""Isolated TqSim execution adapter; no live or cloud account execution.

SDK handles matching, positions, fees and order state. SQLite only records
request identity before SDK submission; an uncertain intent is never replayed.
This module deliberately has no HTTP write endpoints.
"""
import json
import os
import sqlite3
from contextlib import closing
from pathlib import Path
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

SYMBOL = r"^(CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+[0-9]{3,4}(-?[CP]-?[0-9]+(?:\.[0-9]+)?)?$"
IDENTITY = r"^[a-f0-9]{32}$"

class Command(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)
    id: str = Field(pattern=IDENTITY)

class OrderRequest(Command):
    symbol: str = Field(pattern=SYMBOL)
    direction: Literal["BUY","SELL"]
    offset: Literal["OPEN","CLOSE","CLOSETODAY"]
    quantity: int = Field(ge=1,le=10)
    price: float = Field(gt=0)

    @model_validator(mode="after")
    def validate_close_today(self):
        if self.offset=="CLOSETODAY" and self.symbol.split(".")[0] not in ("SHFE","INE"):
            raise ValueError("invalid close today")
        return self

class CancelRequest(Command):
    order_id: str = Field(pattern=IDENTITY)

class IntentStore:
    def __init__(self,path):
        self.path=Path(path)
        fd=os.open(self.path,os.O_CREAT|os.O_RDWR|os.O_NOFOLLOW,0o600)
        try:
            os.fchmod(fd,0o600)
        finally:
            os.close(fd)
        with closing(sqlite3.connect(self.path,timeout=2)) as db,db:
            db.execute("CREATE TABLE IF NOT EXISTS intents (id TEXT PRIMARY KEY, kind TEXT NOT NULL,payload TEXT NOT NULL)")

    def reserve(self,kind,command):
        payload=json.dumps(command.model_dump(),sort_keys=True,separators=(",",":"),allow_nan=False)
        with closing(sqlite3.connect(self.path,timeout=2)) as db,db:
            db.execute("PRAGMA synchronous=FULL")
            cur=db.execute("INSERT OR IGNORE INTO intents VALUES(?,?,?)",(command.id,kind,payload))
            if cur.rowcount==1:
                return True
            old=db.execute("SELECT kind,payload FROM intents WHERE id=?",(command.id,)).fetchone()
            if old!=(kind,payload):
                raise ValueError("request identity conflict")
            return False

class Executor:
    """Call only on the TqApi owner thread with an explicit local TqSim.

    Return values describe dispatch only, never confirmed exchange status.
    A caller must drive wait_update and inspect official order/trade objects.
    """
    def __init__(self,api,account,intents):
        from tqsdk import TqSim
        if type(account) is not TqSim:
            raise ValueError("local TqSim only")
        self.api,self.account,self.intents=api,account,intents

    def submit(self,request):
        if not self.intents.reserve("order",request):
            return "duplicate_not_replayed"
        try:
            self.api.insert_order(symbol=request.symbol,direction=request.direction,
                offset=request.offset,volume=request.quantity,limit_price=request.price,
                order_id=request.id,account=self.account)
        except Exception:
            return "dispatch_uncertain"
        return "queued_not_confirmed"

    def cancel(self,request):
        # Use the official current order object, not a local imitation.
        orders=self.api.get_order(account=self.account)
        order=orders.get(request.order_id)
        if order is None or order.status!="ALIVE" or getattr(order,"is_dead",False) is True:
            return "not_working"
        if not self.intents.reserve("cancel",request):
            return "duplicate_not_replayed"
        try:
            self.api.cancel_order(order,account=self.account)
        except Exception:
            return "dispatch_uncertain"
        return "queued_not_confirmed"
