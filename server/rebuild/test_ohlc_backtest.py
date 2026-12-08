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


@pytest.mark.parametrize("side,entry,exit_price,net",[(1,104.,108.,36.),(-1,102.,110.,-84.)])
def test_actual_slipped_prices_and_fees_reconcile(side,entry,exit_price,net):
    req=fixture(signals=[Signal(long=i==1 and side==1,short=i==1 and side==-1) for i in range(7)])
    # Keep protection out of the fixture price range to test final-open slippage.
    req.parameters=req.parameters.model_copy(update={"slippageTicks":1,"stopRisk":200.})
    result=run(req)
    trade=result["trades"][0]
    assert trade["entry"]==pytest.approx(entry)
    assert trade["exit"]==pytest.approx(exit_price)
    assert trade["fees"]==pytest.approx(4.)
    assert trade["net"]==pytest.approx(net)
    assert result["final"]==pytest.approx(req.parameters.initial+net)
    assert result["equity"][-1]==pytest.approx(result["final"])


@pytest.mark.parametrize("side",[1,-1])
def test_entry_bar_touch_reported_without_inventing_intrabar_fill(side):
    req=fixture(signals=[Signal(long=i==1 and side==1,short=i==1 and side==-1) for i in range(7)])
    req.bars[2]=Bar(time=req.bars[2].time,open=103.,high=120.,low=85.,close=103.)
    req.parameters=req.parameters.model_copy(update={"targetR":0.})
    result=run(req)
    assert result["entryBarProtectionTouches"]==1
    trade=result["trades"][0]
    assert trade["entryIndex"]==2
    assert trade["exitIndex"]>2
    assert "Entry bars touching inactive protection: 1" in result["note"]


def test_gap_stop_can_exceed_planned_risk():
    req=fixture()
    req.bars[3]=Bar(time=req.bars[3].time,open=85.,high=90.,low=80.,close=87.)
    result=run(req)
    trade=result["trades"][0]
    assert trade["exit"]==pytest.approx(85.)
    assert trade["reason"]=="止损"
    assert -trade["net"]>trade["plannedRisk"]
    assert trade["net"]==pytest.approx((85.-103.)*10-4)


@pytest.mark.parametrize("side",[1,-1])
@pytest.mark.parametrize("reverse",[False,True])
def test_reverse_next_open_and_reconcile_two_trades(side,reverse):
    req=fixture(signals=[Signal() for _ in range(7)])
    req.signals[1]=Signal(long=side==1,short=side==-1)
    req.signals[2]=Signal(long=side==-1,short=side==1)
    req.parameters=req.parameters.model_copy(update={"stopRisk":200.,"reverseOnSignal":reverse})
    result=run(req)
    assert len(result["trades"])==(2 if reverse else 1)
    first=result["trades"][0]
    assert first["side"]==side
    assert (first["entryIndex"],first["exitIndex"])==(2,3)
    assert (first["entry"],first["exit"])==(103.,106.)
    assert first["net"]==pytest.approx(30*side-4)
    if reverse:
        second=result["trades"][1]
        assert second["id"]!=first["id"] and second["side"]==-side
        assert (second["entryIndex"],second["exitIndex"])==(3,6)
        assert (second["entry"],second["exit"])==(106.,109.)
        assert second["net"]==pytest.approx(-30*side-4)
        assert second["fees"]==pytest.approx(4)
    assert first["fees"]==pytest.approx(4)
    assert result["final"]==pytest.approx(10000+sum(t["net"] for t in result["trades"]))


@pytest.mark.parametrize("side",[1,-1])
@pytest.mark.parametrize("scenario",["active","signal_exit","last_open","opening_gap"])
def test_ambiguity_only_counts_active_unordered_protection(side,scenario):
    req=fixture(signals=[Signal(long=i==1 and side==1,short=i==1 and side==-1) for i in range(7)])
    req.parameters=req.parameters.model_copy(update={"targetR":1.})
    index=6 if scenario=="last_open" else 3
    # Keep the position open until the final sample, including for a short.
    for i in range(2,len(req.bars)):
        req.bars[i]=Bar(time=req.bars[i].time,open=103.,high=104.,low=102.,close=103.)
    opening=85. if scenario=="opening_gap" else 103.
    req.bars[index]=Bar(time=req.bars[index].time,open=opening,high=125.,low=80.,close=103.)
    if scenario=="signal_exit":
        req.signals[2]=Signal(exit=True)
    result=run(req)
    assert len(result["trades"])==1
    assert result["ambiguous"]==(1 if scenario=="active" else 0)
    if scenario=="signal_exit":
        assert result["trades"][0]["reason"]=="信号平仓"
    if scenario=="last_open":
        assert result["trades"][0]["reason"]=="样本结束平仓"


def test_short_stop_with_slippage_before_final_open():
    req=fixture(signals=[Signal(short=i==1) for i in range(7)])
    req.parameters=req.parameters.model_copy(update={"slippageTicks":1})
    result=run(req)
    trade=result["trades"][0]
    assert trade["entry"]==pytest.approx(102.)
    assert trade["exit"]==pytest.approx(111.)
    assert trade["reason"]=="止损"
    assert trade["exitIndex"]<len(req.bars)-1
    assert trade["net"]==pytest.approx(-94.)


@pytest.mark.parametrize("side",[1,-1])
@pytest.mark.parametrize("slippage",[0,1])
@pytest.mark.parametrize("gap",["target","stop","inside"])
def test_oco_opening_priority_and_native_fill(side,slippage,gap):
    # Both protective prices are touched. Only a gap outside the two
    # levels determines the first executable order from the OHLC alone.
    req=fixture(signals=[Signal(long=i==1 and side==1,short=i==1 and side==-1) for i in range(7)])
    req.parameters=req.parameters.model_copy(update={"targetR":1.,"slippageTicks":slippage})
    opening=(120. if side==1 else 85.) if gap=="target" else (
        (85. if side==1 else 120.) if gap=="stop" else 103.)
    req.bars[3]=Bar(time=req.bars[3].time,open=opening,high=125.,low=80.,close=103.)
    result=run(req)
    assert len(result["trades"])==1
    trade=result["trades"][0]
    assert (trade["entryIndex"],trade["exitIndex"])==(2,3)
    assert result["ambiguous"]==(1 if gap=="inside" else 0)
    assert trade["reason"]==("止盈" if gap=="target" else "止损")
    if gap=="target":
        assert trade["exit"]==pytest.approx(opening-side*slippage)
    elif gap=="stop":
        assert trade["exit"]==pytest.approx(opening-side*slippage)
    else:
        # When opening is strictly between both levels, the existing
        # stop-first convention remains; the intrabar sequence is unknown.
        assert trade["exit"]==pytest.approx(trade["initialStop"]-side*slippage)
    assert trade["fees"]==pytest.approx(4.)
    assert trade["net"]==pytest.approx((trade["exit"]-trade["entry"])*side*10-4)
    assert result["final"]==pytest.approx(req.parameters.initial+trade["net"])


@pytest.mark.parametrize("side,target",[(1,113.),(-1,93.)])
def test_oco_open_exactly_at_target(side,target):
    req=fixture(signals=[Signal(long=i==1 and side==1,short=i==1 and side==-1) for i in range(7)])
    req.parameters=req.parameters.model_copy(update={"targetR":1.})
    req.bars[3]=Bar(time=req.bars[3].time,open=target,high=125.,low=80.,close=103.)
    result=run(req)
    trade=result["trades"][0]
    assert trade["initialTarget"]==pytest.approx(target)
    assert trade["reason"]=="止盈" and trade["exitIndex"]==3
    assert trade["exit"]==pytest.approx(target)
    assert result["ambiguous"]==0
