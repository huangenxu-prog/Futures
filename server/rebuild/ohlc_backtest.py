"""Offline OHLC replay using Backtrader's broker, fills, commission and P&L.

No TqAuth, account connection, live orders or independent execution ledger.
This strategy adapter is invoked by the isolated Backtrader HTTP worker.
"""
import math
from pydantic import BaseModel, ConfigDict, Field, model_validator

class Model(BaseModel):
    model_config=ConfigDict(strict=True,extra="forbid",allow_inf_nan=False)

class Bar(Model):
    time:int=Field(gt=0)
    open:float=Field(gt=0)
    high:float=Field(gt=0)
    low:float=Field(gt=0)
    close:float=Field(gt=0)
    volume:float=Field(default=0,ge=0)

    @model_validator(mode="after")
    def ohlc(self):
        if self.high<max(self.open,self.close) or self.low>min(self.open,self.close):
            raise ValueError("invalid OHLC")
        return self

class Signal(Model):
    long:bool=False
    short:bool=False
    exit:bool=False
    exitLong:bool=False
    exitShort:bool=False
    stopPrice:float|None=None
    unavailableInput:str|None=None

class Parameters(Model):
    initial:float=Field(gt=0)
    multiplier:float=Field(gt=0)
    tick:float=Field(gt=0)
    marginRate:float=Field(gt=0,le=1)
    feePerSide:float=Field(ge=0)
    slippageTicks:int=Field(ge=0,le=100)
    lots:int=Field(ge=1,le=1000)
    stopRisk:float=Field(gt=0)
    targetR:float=Field(ge=0,le=100)
    breakEvenAfterProfit:bool=False
    ignoreMargin:bool=False
    reverseOnSignal:bool=False

class Request(Model):
    bars:list[Bar]=Field(min_length=2,max_length=20000)
    signals:list[Signal]=Field(min_length=2,max_length=20000)
    parameters:Parameters
    startIndex:int=Field(ge=0)

    @model_validator(mode="after")
    def check(self):
        if len(self.bars)!=len(self.signals) or self.startIndex>=len(self.bars)-1:
            raise ValueError("invalid history alignment")
        if any(a.time>=b.time for a,b in zip(self.bars,self.bars[1:])):
            raise ValueError("history must be strictly ascending")
        if any(s.unavailableInput is not None for s in self.signals[self.startIndex:-1]):
            raise ValueError("missing decision input")
        p=self.parameters
        if p.stopRisk<=2*p.feePerSide*p.lots+p.slippageTicks*p.tick*p.multiplier*p.lots:
            raise ValueError("risk cannot cover transaction costs")
        return self

def run(request:Request):
    import backtrader as bt
    import pandas as pd

    p=request.parameters
    bars=request.bars
    unit=p.multiplier*p.lots
    fee=p.feePerSide*p.lots
    slip=p.slippageTicks*p.tick
    last=len(bars)-1
    rows=[b.model_dump() for b in bars]
    frame=pd.DataFrame(rows)
    frame.index=pd.to_datetime(frame.pop("time"),unit="s",utc=True).dt.tz_localize(None)
    cerebro=bt.Cerebro(stdstats=False,cheat_on_open=True)
    cerebro.adddata(bt.feeds.PandasData(dataname=frame,openinterest=None))
    broker=cerebro.broker
    broker.setcash(p.initial)
    # The native futures commission class owns P&L and variation margin.
    # Research mode uses nominal margin, but does not permit unlimited negative cash.
    broker.setcommission(commission=p.feePerSide,mult=p.multiplier,
                         margin=1e-8 if p.ignoreMargin else 1.0,
                         automargin=False if p.ignoreMargin else p.multiplier*p.marginRate,
                         commtype=bt.CommInfoBase.COMM_FIXED,stocklike=False)
    broker.set_slippage_fixed(slip,slip_open=True,slip_limit=True,slip_match=True,slip_out=True)
    cerebro.addanalyzer(bt.analyzers.DrawDown,_name="drawdown")

    def rounded(price,up):
        n=price/p.tick
        return (math.ceil(n-1e-9) if up else math.floor(n+1e-9))*p.tick

    class Strategy(bt.Strategy):
        def __init__(self):
            self.active=None
            self.sequence=0
            self.records={}
            self.trades=[]
            self.equity=[]
            self.rejected=0
            self.ambiguous=0
            self.entryBarProtectionTouches=0
            self.marginCalls=0

        def index(self):
            return len(self.data)-1

        def close_orders(self,r):
            for order in r.get("protective",[]):
                if order.alive():
                    self.cancel(order)
                    if order.alive():
                        raise RuntimeError("protective cancellation not acknowledged")
            r["protective"]=[]

        def flatten(self,r,reason):
            self.close_orders(r)
            order=self.close(tradeid=r["id"])
            if order is None:
                raise RuntimeError("missing broker position")
            order.addinfo(role="exit",reason=reason)
            r["closing"]=True

        def enter(self,s,price):
            side=1 if s.long else -1
            estimate=price+side*slip
            intended=s.stopPrice if s.stopPrice is not None else estimate-side*((p.stopRisk-2*fee)/unit-slip)
            stop=rounded(intended,(side>0) if s.stopPrice is None else (side<0))
            risk=((estimate-stop)*side+slip)*unit+2*fee
            if (estimate-stop)*side<=0 or risk>p.stopRisk+1e-8 or stop<=0:
                self.rejected+=1
                return
            target=rounded(estimate+side*((risk*p.targetR+2*fee)/unit+slip),side>0) if p.targetR else None
            if target is not None and target<=0:
                self.rejected+=1
                return
            i=self.sequence
            self.sequence+=1
            r=dict(id=i,side=side,initialStop=stop,stop=stop,initialTarget=target,
                   plannedRisk=risk,protective=[],closing=False,armed=False)
            self.records[i]=r
            self.active=r
            fn=self.buy if side>0 else self.sell
            order=fn(size=p.lots,tradeid=i)
            order.addinfo(role="entry")

        def next_open(self):
            i=self.index()
            if i<=request.startIndex: return
            signal=request.signals[i-1]
            r=self.active
            if i==last:
                if r and self.position and not r["closing"]: self.flatten(r,"样本结束平仓")
                return
            if r and self.position:
                if r["closing"]: return
                opposite=signal.short if r["side"]>0 else signal.long
                structure=signal.exitLong if r["side"]>0 else signal.exitShort
                if signal.exit or opposite or structure:
                    self.flatten(r,"结构失效" if structure else "信号平仓")
                    # Submit a distinct new trade after the closing order.
                    # The native broker processes both orders in sequence.
                    if p.reverseOnSignal and opposite and not signal.exit and not structure and signal.long!=signal.short:
                        self.enter(signal,float(self.data.open[0]))
                elif r["initialTarget"] is not None and len(r["protective"])==2 and all(o.alive() for o in r["protective"]):
                    # Only active protection can create an unknown intrabar
                    # ordering. An opening gap already resolves which level
                    # is reached first; canceled protection cannot conflict.
                    low_level, high_level=sorted((r["stop"],r["initialTarget"]))
                    opening=float(self.data.open[0])
                    # The opening price is known before the native broker
                    # matches this candle. A marketable target must precede
                    # a later intrabar stop touch; the FIFO OCO queue would
                    # otherwise let its first (stop) order win incorrectly.
                    # Preserve both original orders, their OCO membership,
                    # native fills and slippage; only order their evaluation.
                    if (opening-r["initialTarget"])*r["side"]>=0:
                        stop,target=r["protective"]
                        pending=self.broker.pending
                        if pending.index(target)>pending.index(stop):
                            pending.remove(target)
                            pending.insert(pending.index(stop),target)
                    elif low_level<opening<high_level and float(self.data.low[0])<=low_level and float(self.data.high[0])>=high_level:
                        self.ambiguous+=1
                return
            if r is not None: return
            if signal.long and signal.short:
                self.rejected+=1
            elif not signal.exit and (signal.long or signal.short):
                self.enter(signal,float(self.data.open[0]))

        def protect(self,r):
            # Standard broker stop/limit OCO, active from the next bar.
            # No synthetic intrabar fill on the entry candle.
            if self.position.size != r["side"]*p.lots:
                raise RuntimeError("protective size differs from broker position")
            fn=self.sell if r["side"]>0 else self.buy
            # Backtrader 1.9.78 queues ordinary submissions before acceptance.
            # cancel() only removes accepted pending orders. These strictly
            # position-reducing OCO orders must be immediately cancellable,
            # including a break-even replacement on the entry candle.
            # Entries and explicit closing orders retain normal broker checks.
            stop=fn(size=p.lots,exectype=bt.Order.Stop,price=r["stop"],tradeid=r["id"],_checksubmit=False)
            stop.addinfo(role="exit",reason="盈利回撤归零" if r["armed"] else "止损")
            r["protective"]=[stop]
            if r["initialTarget"] is not None:
                target=fn(size=p.lots,exectype=bt.Order.Limit,price=r["initialTarget"],oco=stop,tradeid=r["id"],_checksubmit=False)
                target.addinfo(role="exit",reason="止盈")
                r["protective"].append(target)

        def notify_order(self,order):
            r=self.records.get(order.tradeid)
            if r is None: return
            role=order.info.get("role")
            if order.status==order.Completed:
                if role=="entry":
                    r.update(entry=float(order.executed.price),entryIndex=self.index())
                    self.protect(r)
                elif role=="exit":
                    r.update(exit=float(order.executed.price),exitIndex=self.index(),reason=order.info.get("reason","平仓"))
                    if self.active is r: self.active=None
            elif order.status in (order.Margin,order.Rejected,order.Expired):
                if role=="entry":
                    self.rejected+=1
                    if self.active is r: self.active=None
                else:
                    raise RuntimeError("protective or closing order rejected")

        def notify_trade(self,trade):
            if not trade.isclosed: return
            r=self.records[trade.tradeid]
            # Independently reconcile the reported trade against its actual
            # executed entry/exit prices and fixed per-side commission.
            net=float(trade.pnlcomm)
            fees=float(trade.commission)
            expected=(r["exit"]-r["entry"])*r["side"]*unit-2*fee
            if not (math.isfinite(net) and math.isfinite(fees)
                    and math.isclose(fees,2*fee,rel_tol=1e-9,abs_tol=1e-6)
                    and math.isclose(net,expected,rel_tol=1e-9,abs_tol=1e-6)):
                raise RuntimeError("trade P&L does not reconcile with actual broker fills")
            # Native broker supplies realized P&L, commission and actual fills.
            self.trades.append({k:r[k] for k in ("id","side","entryIndex","exitIndex","entry","exit","initialStop","initialTarget","plannedRisk","reason")} |
                               {"net":float(trade.pnlcomm),"fees":float(trade.commission)})

        def next(self):
            i=self.index()
            if i<request.startIndex:return
            self.equity.append(float(self.broker.getvalue()))
            r=self.active
            if r and self.position and not r["closing"] and "entry" in r and i<last:
                # Report entry-bar OHLC touches that cannot execute under the
                # current next-bar protection model. Diagnostic only.
                if i==r["entryIndex"]:
                    high,low=float(self.data.high[0]),float(self.data.low[0])
                    stop_hit=low<=r["initialStop"] if r["side"]>0 else high>=r["initialStop"]
                    target=r["initialTarget"]
                    target_hit=target is not None and (high>=target if r["side"]>0 else low<=target)
                    if stop_hit or target_hit:
                        self.entryBarProtectionTouches+=1
                # The strategy still decides when to liquidate; the official
                # commission model defines required margin for actual size.
                required=self.broker.getcommissioninfo(self.data).getvaluesize(
                    self.position.size,float(self.data.close[0]))
                if not p.ignoreMargin and self.broker.getvalue()<required:
                    self.marginCalls+=1
                    self.flatten(r,"模拟保证金不足")
                elif p.breakEvenAfterProfit and not r["armed"]:
                    be=rounded(r["entry"]+r["side"]*(2*fee/unit+slip),r["side"]>0)
                    if (float(self.data.close[0])-be)*r["side"]>0:
                        self.close_orders(r)
                        r["armed"]=True
                        r["stop"]=max(r["stop"],be) if r["side"]>0 else min(r["stop"],be)
                        self.protect(r)

    cerebro.addstrategy(Strategy)
    result=cerebro.run(runonce=False)[0]
    if result.position or result.active is not None:
        raise RuntimeError("backtest ended without flat broker position")
    final=float(broker.getvalue())
    if (not math.isfinite(final) or len(result.equity)!=len(bars)-request.startIndex
            or not all(math.isfinite(value) for value in result.equity)
            or not math.isclose(result.equity[-1],final,rel_tol=1e-9,abs_tol=1e-6)):
        raise RuntimeError("invalid broker result")
    if not math.isclose(final,p.initial+sum(t["net"] for t in result.trades),rel_tol=1e-9,abs_tol=1e-6):
        raise RuntimeError("realized P&L does not reconcile with broker")
    return dict(engine="Backtrader",initial=p.initial,final=final,
                trades=result.trades,equity=result.equity,
                maxDrawdown=float(result.analyzers.drawdown.get_analysis().max.drawdown)/100,
                rejected=result.rejected,ambiguous=result.ambiguous,marginCalls=result.marginCalls,
                entryBarProtectionTouches=result.entryBarProtectionTouches,
                note=("Backtrader broker: entry on next open; protective orders active on the next bar; "
                      "final exit at last open; research margin still subject to broker cash constraints. "
                      f"Entry bars touching inactive protection: {result.entryBarProtectionTouches}; "
                      f"ambiguous stop/target bars: {result.ambiguous}."))
