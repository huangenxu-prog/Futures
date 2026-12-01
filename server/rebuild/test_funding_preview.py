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

def setup_quotes(p, symbol, side, strike, settle=8600., premium=50.):
    p.quotes[symbol]=NS(instrument_id=symbol,underlying_symbol="DCE.y2701",
        option_class=side,strike_price=strike,pre_settlement=premium,volume_multiple=10,expired=False)
    p.quotes["DCE.y2701"]=NS(instrument_id="DCE.y2701",ins_class="FUTURE",
        pre_settlement=settle,volume_multiple=10,expired=False)

def test_option_preview_and_switch(monkeypatch):
    clock=[100.]
    monkeypatch.setattr(sdk.time,"monotonic",lambda:clock[0])
    api=FakeAPI()
    p=sdk.FundingPreview()
    p.enabled=True
    symbol="DCE.y2701-C-8700"
    setup_quotes(p,symbol,"CALL",8700.)
    assert p.request(symbol)["sell_per_lot"] is None
    p.step(api,None)
    a=api.sent[-1]
    assert a["instrument_id"]=="y2701" and a["direction"]=="SELL" and a["volume"]==1
    api.respond(a,8000)
    p.step(api,None)
    assert api.sent[-1]["instrument_id"]==""
    assert p.request(symbol)["sell_per_lot"]==8000
    assert p.request(symbol)["source"]=="commodity_margin_estimate"
    second="DCE.y2701-C-8800"
    setup_quotes(p,second,"CALL",8800.)
    p.request(second)
    count=len(api.sent)
    p.step(api,None)
    assert len(api.sent)==count
    assert p.request(second)["sell_per_lot"]==7500
    put="DCE.y2701-P-8500"
    setup_quotes(p,put,"PUT",8500.)
    p.request(put)
    p.step(api,None)
    assert api.sent[-1]["instrument_id"]=="y2701" and api.sent[-1]["direction"]=="BUY"
    api.respond(api.sent[-1],8000)
    p.step(api,None)
    assert p.request(put)["sell_per_lot"]==8000
    clock[0]+=121
    p.request(second)
    p.step(api,None)
    assert len(api.sent)>count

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

def test_commodity_margin_formula():
    f=sdk.FundingPreview.option_margin
    assert f(50,8600,8700,10,8000,"C")==8000
    assert f(50,8600,8500,10,8000,"P")==8000
    assert f(50,8600,10000,10,8000,"C")==4500
    assert f(50,8600,8400,10,8000,"C")==8500
    assert f(50,8600,8700,10,0,"C") is None
    assert f(float("nan"),8600,8700,10,8000,"C") is None
    assert sdk.FundingPreview.option_parts("CFFEX.IO2612-C-4000") is None
