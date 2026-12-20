"""Pure NautilusTrader portfolio backtest, 15m data from the user.
OHLC quote scenarios, not historical order book data.
A reversal first closes, then enters at a separate synthetic quote at the same next-bar open price."""
import json
from collections import Counter
from datetime import datetime
from decimal import Decimal
from zoneinfo import ZoneInfo

from nautilus_trader.backtest.engine import BacktestEngine
from nautilus_trader.backtest.models import FixedFeeModel, MakerTakerFeeModel
from nautilus_trader.config import BacktestEngineConfig, LoggingConfig
from nautilus_trader.model.currencies import CNY
from nautilus_trader.model.data import QuoteTick
from nautilus_trader.model.enums import AccountType, AssetClass, OmsType, OrderSide, TriggerType
from nautilus_trader.model.identifiers import InstrumentId, Symbol, Venue
from nautilus_trader.model.instruments import FuturesContract
from nautilus_trader.model.objects import Money, Price, Quantity
from nautilus_trader.trading.strategy import Strategy

def stamp(t):
    return datetime.fromtimestamp(t,ZoneInfo("Asia/Shanghai")).isoformat()

DIRECTIONS=("both","long","short")

EXIT_MODES=("fixed","exit_only","reverse")

def run(rows, signals, stop_ticks, target_ticks, fee_per_side, eligible_from, high_first=False, *, symbol='DCE.v2705', tick=1.0, multiplier=5, direction="both", exit_mode="reverse"):
    if direction not in DIRECTIONS:raise ValueError("交易方向必须是双向、只做多或只做空")
    if exit_mode not in EXIT_MODES:raise ValueError("退出模式无效。")
    def permits_opening(sign):
        return sign in (-1,1) and (direction=="both" or direction==("long" if sign==1 else "short"))
    venue = Venue("OFFLINE")
    iid = InstrumentId(Symbol(symbol.split(".")[-1]), venue)
    decimal_tick=Decimal(str(tick)).normalize()
    precision=max(0,-decimal_tick.as_tuple().exponent)
    def to_price(x):return Price(round(float(x),precision),precision)
    one = Quantity.from_int(1)
    liquidity = Quantity.from_int(100)
    instr = FuturesContract(iid,iid.symbol,AssetClass.COMMODITY,CNY,precision,to_price(tick),
                            Quantity.from_int(multiplier),one,symbol,0,2_000_000_000_000_000_000,0,0,
                            margin_init=Decimal(".10"),margin_maint=Decimal(".10"))
    data, lookup = [], {}
    for i,(t,o,h,l,c,_) in enumerate(rows):
        for stage,price in enumerate((o,h,l,c) if high_first else (o,l,h,c)):
            ts=(t+stage*300-(1 if stage==3 else 0))*10**9
            assert ts not in lookup
            lookup[ts]=(i,stage)
            p=Price(round(float(price),precision),precision)
            data.append(QuoteTick(iid,p,p,liquidity,liquidity,ts,ts))
            if stage==0:
                # No recorded next tick in OHLC: use a distinct event at the same opening price.
                lookup[ts+1]=(i,4)
                data.append(QuoteTick(iid,p,p,liquidity,liquidity,ts+1,ts+1))

    class HistoricalBRT(Strategy):
        def __init__(self):
            super().__init__()
            self.live=None
            self.handle={}
            self.protect={}
            self.decisions={}
            self.trades=[]
            self.closed_events=[]
            self.rejected=[]
            self.skipped=0
            self.reopen=None
            self.last_exit_stamp=None

        def on_start(self):
            self.subscribe_quote_ticks(iid)

        def send(self,kind,order,decision=None):
            k=order.client_order_id
            self.handle[k]=kind
            if decision is not None:
                self.decisions[k]=decision
            if kind in ("stop", "target"):
                self.protect[k]=order
            self.submit_order(order)

        def cancel_protection(self,except_id=None):
            for oid,order in list(self.protect.items()):
                if oid!=except_id and not order.is_closed:
                    self.cancel_order(order)
            self.protect.clear()

        def market_exit(self,kind,side):
            self.send(kind,self.order_factory.market(iid,side,one,reduce_only=True))

        def enter(self,sign,index):
            if not permits_opening(sign):return
            side=OrderSide.BUY if sign==1 else OrderSide.SELL
            self.send("entry",self.order_factory.market(iid,side,one),(index-1,sign))

        def on_quote_tick(self,tick):
            i,j=lookup[tick.ts_event]
            if j==4:
                if self.reopen and self.reopen[0]==i and self.live is None and i<len(rows)-1:
                    sign=self.reopen[1]
                    self.reopen=None
                    self.enter(sign,i)
                return
            if j==3 and i==len(rows)-1 and self.live is not None:
                side=OrderSide.SELL if self.live["sign"]==1 else OrderSide.BUY
                self.cancel_protection()
                self.market_exit("end",side)
                return
            if j!=0 or i==len(rows)-1:
                return
            sign=signals.get(i-1) if i-1>=eligible_from else None
            if sign not in (-1,1) or self.last_exit_stamp==tick.ts_event:
                return
            if self.live is None:
                self.enter(sign,i)
            elif sign!=self.live["sign"] and exit_mode!="fixed":
                side=OrderSide.SELL if self.live["sign"]==1 else OrderSide.BUY
                self.cancel_protection()
                self.reopen=(i,sign) if exit_mode=="reverse" and permits_opening(sign) else None
                self.market_exit("反向出字",side)

        def on_position_closed(self,event):
            self.closed_events.append(event)

        def on_order_rejected(self,event):
            self.rejected.append(str(event))

        def on_order_filled(self,event):
            k=event.client_order_id
            kind=self.handle[k]
            i,j=lookup[event.ts_event]
            px=float(event.last_px)
            fee=float(event.commission.as_decimal())
            if kind=="entry":
                signal_i,sign=self.decisions[k]
                assert self.live is None and i==signal_i+1 and j in (0,4) and px==rows[i][1]
                self.live=dict(signal_bar=signal_i,entry_bar=i,sign=sign,entry=px,entryFee=fee,
                               stop=round(px-sign*stop_ticks*tick,precision))
                close_side=OrderSide.SELL if sign==1 else OrderSide.BUY
                self.send("stop",self.order_factory.stop_market(iid,close_side,one,to_price(self.live["stop"]),trigger_type=TriggerType.BID_ASK,reduce_only=True))
                target=round(px+sign*target_ticks*tick,precision)
                self.send("target", self.order_factory.limit(iid,close_side,one,to_price(target),reduce_only=True))
            else:
                assert self.live is not None and i>=self.live["entry_bar"]
                self.last_exit_stamp=event.ts_event
                self.trades.append(dict(self.live,exit_bar=i,exit=px,exitFee=fee,reason=kind))
                self.live=None
                self.cancel_protection(k)

    engine = BacktestEngine(BacktestEngineConfig(logging=LoggingConfig(bypass_logging=True)))
    try:
        engine.add_venue(venue=venue,oms_type=OmsType.NETTING,account_type=AccountType.MARGIN,
                         starting_balances=[Money(100000,CNY)],base_currency=CNY,
                         fee_model=FixedFeeModel(Money(fee_per_side,CNY)) if fee_per_side else MakerTakerFeeModel())
        engine.add_instrument(instr)
        s=HistoricalBRT()
        engine.add_strategy(s)
        engine.add_data(data)
        engine.run()
        assert not s.rejected and s.live is None,(s.rejected,s.live)
        closed=s.closed_events
        assert len(closed)==len(s.trades),(len(closed),len(s.trades))
        for trade,pos in zip(s.trades,closed):
            net=float(pos.realized_pnl.as_decimal())
            assert round(net,2)==round((trade["exit"]-trade["entry"])*trade["sign"]*multiplier-trade["entryFee"]-trade["exitFee"],2)
            trade.update(net=net,signal_time=stamp(rows[trade["signal_bar"]][0]),
                         entry_time=stamp(rows[trade["entry_bar"]][0]),exit_time=stamp(rows[trade["exit_bar"]][0]))
        account=engine.cache.accounts()[0]
        final=float(account.balance_total(CNY).as_decimal())
        assert round(final,2)==round(100000+sum(t["net"] for t in s.trades),2),(final,s.trades)
        return {"exit_rule":"stop-target-or-reverse-v1","direction":direction,"exit_mode":exit_mode,"path":"O-H-L-C" if high_first else "O-L-H-C","stop_ticks":stop_ticks,"target_ticks":target_ticks,"closed":len(closed),
                "net_CNY":round(final-100000,2),"fees_CNY":sum(t["entryFee"]+t["exitFee"] for t in s.trades),
                "wins":sum(t["net"]>0 for t in s.trades),"losses":sum(t["net"]<0 for t in s.trades),
                "flat_pnl":sum(t["net"]==0 for t in s.trades),"skipped_signals_while_holding":s.skipped,
                "exits":dict(Counter(t["reason"] for t in s.trades)),"trades":s.trades}
    finally:
        engine.dispose()

