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
