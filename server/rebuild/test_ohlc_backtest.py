import pytest
from ohlc_backtest import Bar,Signal,Parameters,Request,run

def fixture(**kwargs):
    closes=[100,100,103,106,110,109,109]
    bars=[Bar(time=1700000000+i*60,open=float(c),high=float(c+1),low=float(c-1),close=float(c),volume=10) for i,c in enumerate(closes)]
    signals=[Signal(long=i==1) for i in range(len(bars))]
    p=Parameters(initial=10000.,multiplier=10.,tick=1.,marginRate=.1,feePerSide=2.,
                 slippageTicks=0,lots=1,stopRisk=100.,targetR=0.,ignoreMargin=True)
    return Request(**(dict(bars=bars,signals=signals,parameters=p,startIndex=1)|kwargs))

def test_native_broker_realized_profit_and_alignment():
    r=run(fixture())
    assert r["engine"]=="Backtrader"
    assert len(r["trades"])==1 and len(r["equity"])==6
    t=r["trades"][0]
    assert t["entryIndex"]==2 and t["exitIndex"]==6
    assert t["entry"]==103 and t["exit"]==109
    assert t["net"]==pytest.approx(56) and t["fees"]==pytest.approx(4)
    assert r["final"]==pytest.approx(10056)

def test_native_stop_executes_after_entry_bar():
    req=fixture()
    req.bars[3]=Bar(time=req.bars[3].time,open=96.,high=97.,low=90.,close=95.)
    r=run(req)
    assert len(r["trades"])==1
    t=r["trades"][0]
    assert t["reason"]=="止损" and t["exitIndex"]==3
    assert t["exit"]<=t["initialStop"]

def test_no_decisions_or_invalid_input():
    req=fixture(signals=[Signal() for _ in range(7)])
    r=run(req)
    assert r["trades"]==[] and r["final"]==10000.
    with pytest.raises(ValueError): fixture(signals=[Signal(unavailableInput="C") for _ in range(7)])


def test_short_native_pnl_and_commissions():
    req=fixture(signals=[Signal(short=i==1) for i in range(7)])
    r=run(req)
    assert len(r["trades"])==1
    trade=r["trades"][0]
    assert trade["side"]==-1 and trade["entry"]==103 and trade["exit"]==109
    assert trade["net"]==pytest.approx(-64)
    assert trade["fees"]==pytest.approx(4)
    assert r["final"]==pytest.approx(9936)
    assert r["final"]==pytest.approx(r["initial"]+sum(t["net"] for t in r["trades"]))

def test_native_broker_rejects_unaffordable_margin():
    req=fixture()
    req.parameters=req.parameters.model_copy(update={"initial":20.,"ignoreMargin":False})
    r=run(req)
    assert r["rejected"]==1 and r["trades"]==[]
    assert r["final"]==pytest.approx(20)

def test_native_margin_and_flat_account_conservation():
    req=fixture()
    req.parameters=req.parameters.model_copy(update={"ignoreMargin":False,"lots":2,"stopRisk":200.})
    r=run(req)
    assert len(r["trades"])==1 and r["rejected"]==0
    assert r["trades"][0]["net"]==pytest.approx(112)
    assert r["trades"][0]["fees"]==pytest.approx(8)
    assert r["final"]==pytest.approx(r["initial"]+sum(t["net"] for t in r["trades"]))
    assert r["equity"][-1]==pytest.approx(r["final"])


@pytest.mark.parametrize("side",[1,-1])
@pytest.mark.parametrize("break_even",[False,True])
def test_cancel_protection_before_next_broker_cycle(side,break_even):
    # A signal closes the position immediately after entry, before the first
    # protection can execute. Entry-bar profit may also replace the stop.
    prices=[100,100,103,103,103,103,103]
    bars=[Bar(time=1700000000+i*900,open=float(c),high=float(c+1),low=float(c-1),close=float(c),volume=10) for i,c in enumerate(prices)]
    bars[2]=Bar(time=bars[2].time,open=103.,high=106.,low=100.,close=103.+side*2,volume=10)
    bars[3]=Bar(time=bars[3].time,open=103.,high=120.,low=85.,close=103.,volume=10)
    sig=[Signal() for _ in bars]
    sig[1]=Signal(long=side==1,short=side==-1)
    sig[2]=Signal(exit=True)
    req=fixture(bars=bars,signals=sig)
    req.parameters=req.parameters.model_copy(update={"targetR":1.5,"breakEvenAfterProfit":break_even,"feePerSide":0.})
    r=run(req)
    assert len(r["trades"])==1
    assert r["trades"][0]["exitIndex"]==3
    assert r["trades"][0]["reason"]=="信号平仓"
    assert r["final"]==pytest.approx(r["initial"]+sum(t["net"] for t in r["trades"]))
