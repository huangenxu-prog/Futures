"""Authenticated protection API and owner dispatch exercised without a broker."""
import threading
from pathlib import Path
from types import SimpleNamespace as NS

from fastapi.testclient import TestClient

from server.protection.dispatch import ProtectionDispatch
from server.protection.one_shot import OneShotBook
from server.protection.owner_bridge import Admission, process_owner_quote, timestamp_ns
from server.rebuild.live_cutover import trade_gateway as sdk
from server.rebuild.live_cutover.production_trade import create_app

SYMBOL="DCE.p2703"
STAMP="2026-12-21 10:01:00.000000"
NOW=timestamp_ns(STAMP)+1
KEY="x"*48
HEADERS={"X-Qihui-Access":KEY,"Authorization":"Bearer demo"}
PREFIX="/v1/trade/protection"
DRAFT=dict(symbol=SYMBOL,side="long",lots=2,offset="CLOSE",stop="7900",target="8100",
           stop_one_tick=True,confirmed=True)


class FakeOwner:
    def __init__(self,book):
        self.book=book
        self.dispatch=ProtectionDispatch(book)
        self.submitted=[]

    def ready(self,s):
        return s.token=="demo"

    def arm_from_owner(self,s,draft):
        rid=self.book.arm(s.account_scope(),now_ns=NOW-2,tick=1,**draft)
        return self.dispatch.status(s.account_scope(),rid)

    def current(self,s,symbol,side):
        rid=self.book.current(s.account_scope(),symbol,side)
        return self.read(s,rid) if rid else None

    def read(self,s,rid):
        return self.dispatch.status(s.account_scope(),rid)

    def disarm_from_owner(self,s,rid):
        return self.book.disarm(s.account_scope(),rid)

    def submit(self,payload):
        self.submitted.append(payload)
        return 200

    def quote(self,s,rid,**change):
        q=NS(instrument_id=SYMBOL,last_price=7800,price_tick=1,lower_limit=7600,upper_limit=8500,datetime=STAMP)
        args=dict(scope=s.account_scope(),rule_id=rid,quote=q,now_ns=NOW,
                  admission=Admission(True,True,True,False),still_current=lambda:True,existing_submit=self.submit)
        args.update(change)
        return process_owner_quote(self.dispatch,**args)


def session(scope="fake-a"):
    return NS(token="demo",stop=threading.Event(),closing=False,account_scope=lambda:scope)


def test_default_gateway_reports_not_enabled(tmp_path,monkeypatch):
    monkeypatch.setattr(sdk,"SESSION",None)
    with TestClient(create_app(KEY,tmp_path/"intent.db")) as c:
        assert c.get(PREFIX+"/capability").status_code==403
        assert c.get(PREFIX+"/capability",headers=HEADERS).status_code==401
        active=session()
        monkeypatch.setattr(sdk,"SESSION",active)
        try:
            assert c.get(PREFIX+"/capability",headers=HEADERS).json()["available"] is False
            assert c.post(PREFIX+"/arm",headers=HEADERS,json=DRAFT).status_code==503
        finally:
            monkeypatch.setattr(sdk,"SESSION",None)


def test_explicit_confirmation_then_one_existing_close_dispatch(tmp_path,monkeypatch):
    monkeypatch.setattr(sdk,"SESSION",None)
    owner=FakeOwner(OneShotBook(tmp_path/"protection.db"))
    with TestClient(create_app(KEY,tmp_path/"intent.db",protection_adapter=owner)) as c:
        a=session()
        monkeypatch.setattr(sdk,"SESSION",a)
        try:
            assert c.get(PREFIX+"/capability",headers=HEADERS).json()["available"] is True
            assert c.post(PREFIX+"/arm",headers=HEADERS,json=dict(DRAFT,confirmed=False)).status_code==409
            assert c.post(PREFIX+"/arm",headers=HEADERS,json=dict(DRAFT,tick=99)).status_code==400
            assert c.post(PREFIX+"/arm",headers=HEADERS,json=dict(DRAFT,lots=True)).status_code==400
            r=c.post(PREFIX+"/arm",headers=HEADERS,json=DRAFT)
            assert r.status_code==200 and r.json()["state"]=="armed"
            rid=r.json()["id"]
            current=PREFIX+"/current?symbol="+SYMBOL+"&side=long"
            assert c.get(current,headers=HEADERS).json()["rule"]["id"]==rid
            assert owner.quote(a,rid,admission=Admission(True,False,True,False)) is None
            assert owner.quote(a,rid,admission=Admission(True,True,False,False)) is None
            assert owner.quote(a,rid,admission=Admission(True,True,True,None)) is None
            assert owner.quote(a,rid,now_ns=NOW+6_000_000_000) is None
            assert owner.quote(a,rid)=="awaiting_broker"
            assert owner.submitted==[(rid,SYMBOL,"SELL","CLOSE",2,7899.0)]
            assert owner.quote(a,rid) is None
            assert c.get(PREFIX+"/"+rid,headers=HEADERS).json()["state"]=="awaiting_broker"
            assert c.post(PREFIX+"/"+rid+"/disarm",headers=HEADERS).status_code==409
            monkeypatch.setattr(sdk,"SESSION",session("fake-b"))
            assert c.get(PREFIX+"/"+rid,headers=HEADERS).status_code==404
            assert c.get(current,headers=HEADERS).json()["rule"] is None
        finally:
            monkeypatch.setattr(sdk,"SESSION",None)
