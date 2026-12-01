from types import SimpleNamespace as NS
from server import trade_gateway as sdk

class FakeAPI:
    def __init__(self):
        self._account = NS(_get_account_key=lambda a:"key",_get_account_id=lambda a:"user")
        self._data={"trade":{"key":{"pre_insert_orders":{}}}}
        self.sent=[]
    def _send_pack(self,pack):
        assert pack["aid"]=="pre_insert_order"
        self.sent.append(pack)
    def respond(self,pack,margin):
        self._data["trade"]["key"]["pre_insert_orders"][pack["order_id"]]=dict(
            exchange_id=pack["exchange_id"],instrument_id=pack["instrument_id"],
            direction=pack["direction"],pre_margin=margin)

def test_option_preview_and_switch(monkeypatch):
    clock=[100.]
    monkeypatch.setattr(sdk.time,"monotonic",lambda:clock[0])
    api=FakeAPI()
    p=sdk.FundingPreview()
    p.enabled=True
    assert p.request("DCE.p2701-C-8000")["sell_per_lot"] is None
    p.step(api,None)
    a=api.sent[-1]
    assert a["direction"]=="SELL" and a["volume"]==1 and a["offset"]=="OPEN"
    api.respond(a,9888)
    p.step(api,None)
    assert api.sent[-1]["instrument_id"]==""
    assert p.request("DCE.p2701-C-8000")["sell_per_lot"]==9888
    assert p.request("DCE.p2701-P-8000")["sell_per_lot"] is None
    p.step(api,None)
    b=api.sent[-1]
    assert b["order_id"]!=a["order_id"]
    clock[0]+=6
    p.step(api,None)
    assert p.request("DCE.p2701-P-8000")["sell_per_lot"] is None

def test_future_directions_and_age(monkeypatch):
    clock=[100.]
    monkeypatch.setattr(sdk.time,"monotonic",lambda:clock[0])
    api=FakeAPI()
    p=sdk.FundingPreview()
    p.enabled=True
    p.request("CZCE.MA701")
    p.step(api,None)
    a=api.sent[-1]
    assert a["direction"]=="BUY"
    api.respond(a,3000)
    p.step(api,None)
    p.step(api,None)
    b=api.sent[-1]
    assert b["direction"]=="SELL"
    api.respond(b,3500)
    p.step(api,None)
    r=p.request("CZCE.MA701")
    assert r["buy_per_lot"]==3000 and r["sell_per_lot"]==3500
    clock[0]+=20
    r=p.request("CZCE.MA701")
    assert r["buy_per_lot"] is None and r["sell_per_lot"] is None

def test_missing_and_mismatched_reply():
    api=FakeAPI()
    pack={"account_key":"key","order_id":"preview","exchange_id":"DCE",
          "instrument_id":"p2701-C-8000","direction":"SELL"}
    for value in (None,0,-1,float("nan"),True,"invalid"):
        api.respond(pack,value)
        assert sdk.FundingPreview.response(api,pack) is None
    api.respond(pack,9888)
    api._data["trade"]["key"]["pre_insert_orders"]["preview"]["instrument_id"]="p2701-P-8000"
    assert sdk.FundingPreview.response(api,pack) is None

def test_option_preview_uses_live_bid_and_retries_zero(monkeypatch):
    clock=[100.]
    monkeypatch.setattr(sdk.time,"monotonic",lambda:clock[0])
    monkeypatch.setattr(sdk.time,"time",lambda:1796130000.)
    from datetime import datetime, timezone, timedelta
    stamp=datetime.fromtimestamp(1796130000.,timezone(timedelta(hours=8))).strftime("%Y-%m-%d %H:%M:%S")
    api=FakeAPI()
    p=sdk.FundingPreview()
    p.enabled=True
    symbol="DCE.y2701-P-8500"
    p.option_quotes[symbol]=NS(datetime=stamp,bid_price1=49.5)
    p.request(symbol)
    p.step(api,None)
    assert api.sent[-1]["limit_price"]==49.5
    assert api.sent[-1]["aid"]=="pre_insert_order"
    clock[0]+=6
    p.step(api,None)
    clock[0]+=21
    p.request(symbol)
    p.step(api,None)
    assert api.sent[-1]["limit_price"]==0
    api.respond(api.sent[-1],9888)
    p.step(api,None)
    assert p.request(symbol)["sell_per_lot"]==9888

def test_stale_option_bid_is_not_used(monkeypatch):
    monkeypatch.setattr(sdk.time,"time",lambda:1796130000.)
    p=sdk.FundingPreview()
    p.option_quotes["DCE.y2701-P-8500"]=NS(datetime="2020-01-01 15:00:00",bid_price1=50)
    assert p.option_bid("DCE.y2701-P-8500") is None
