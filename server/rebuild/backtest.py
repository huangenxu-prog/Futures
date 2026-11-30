"""Historical replay of explicit, confirmed-bar target positions.

TqBacktest advances time; TqSim and TargetPosTask own execution and accounting.
Not a clone of Qihui's OHLC risk-budget strategy, and not a production API.
No live account, no implicit signals or auto-generated trading advice.
"""
import argparse
import json
import math
import time
from datetime import date
from pathlib import Path

from pydantic import BaseModel, ConfigDict, Field, model_validator
from sim_execution import SYMBOL

class Signal(BaseModel):
    model_config=ConfigDict(strict=True,extra="forbid")
    bar_time: int=Field(gt=0)
    target: int=Field(ge=-1000,le=1000)

class Plan(BaseModel):
    model_config=ConfigDict(strict=True,extra="forbid",allow_inf_nan=False)
    symbol: str=Field(pattern=SYMBOL)
    period: int=Field(gt=0,le=86400)
    initial: float=Field(gt=0)
    signals: list[Signal]=Field(min_length=1,max_length=100000)

    @model_validator(mode="after")
    def ordered(self):
        stamps=[s.bar_time for s in self.signals]
        if any(b<=a for a,b in zip(stamps,stamps[1:])):
            raise ValueError("signals must have unique ascending completed bar timestamps")
        if self.signals[-1].target!=0:
            raise ValueError("explicit final flat target required")
        return self

class ConfirmedTargets:
    """Only adapts already computed strategy decisions, not strategy logic."""
    def __init__(self,plan):
        self.signals=iter(plan.signals)
        self.pending=next(self.signals,None)
        self.last=None
        self.applied=0
    def on_completed(self,stamp,task):
        if self.last is not None and stamp<self.last:
            raise RuntimeError("historical time moved backward")
        if self.last==stamp:
            return
        self.last=stamp
        if self.pending is None:
            return
        if self.pending.bar_time<stamp:
            raise RuntimeError("signal bar missed; no delayed execution")
        if self.pending.bar_time==stamp:
            task.set_target_volume(self.pending.target)
            self.applied+=1
            self.pending=next(self.signals,None)

def replay_updates(api,serial,task,controller,*,deadline):
    """Only act when the SDK starts a new candle; use the prior closed candle."""
    while time.monotonic()<deadline:
        if not api.wait_update(deadline=time.time()+1):
            continue
        if not api.is_serial_ready(serial) or len(serial)<2:
            continue
        if api.is_changing(serial.iloc[-1],"datetime"):
            ns=float(serial.iloc[-2]["datetime"])
            if math.isfinite(ns) and ns>0:
                controller.on_completed(int(ns)//1_000_000_000,task)
    raise TimeoutError("historical replay exceeded wall clock bound")

def run(plan,start,end,auth,*,max_seconds=180):
    from tqsdk import TqApi,TqAuth,TqSim,TqBacktest,BacktestFinished,TargetPosTask
    if start>end or end>=date.today() or (end-start).days>366:
        raise ValueError("bounded historical dates required")
    if not 1<=max_seconds<=600:
        raise ValueError("bounded replay timeout required")
    sim=TqSim(init_balance=plan.initial)
    api=None
    controller=ConfirmedTargets(plan)
    complete=False
    position=None
    try:
        api=TqApi(account=sim,backtest=TqBacktest(start_dt=start,end_dt=end),
                  auth=TqAuth(auth["username"],auth["password"]))
        serial=api.get_kline_serial(plan.symbol,plan.period,data_length=3)
        position=api.get_position(plan.symbol,account=sim)
        task=TargetPosTask(api,plan.symbol,account=sim)
        replay_updates(api,serial,task,controller,deadline=time.monotonic()+max_seconds)
    except BacktestFinished:
        complete=True
    finally:
        if api is not None:
            api.close()
    if not complete or controller.pending is not None or position is None:
        raise RuntimeError("replay ended before all confirmed signals were applied")
    if int(position.pos_long)!=0 or int(position.pos_short)!=0:
        raise RuntimeError("final flat target not achieved")
    # Report SDK native statistics rather than calculating a second ledger.
    def safe(value):
        if isinstance(value,(str,bool)) or value is None:
            return value
        try:
            x=float(value)
            return x if math.isfinite(x) else None
        except (TypeError,ValueError,OverflowError):
            return None
    if not sim.tqsdk_stat:
        raise RuntimeError("official statistics unavailable")
    return {"engine":"TqBacktest/TqSim","signals_applied":controller.applied,
            "statistics":{k:safe(v) for k,v in sim.tqsdk_stat.items()},
            "semantics":"confirmed-target historical replay; not native OHLC parity"}

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--plan",type=Path,required=True)
    p.add_argument("--auth",type=Path,required=True)
    p.add_argument("--start",type=date.fromisoformat,required=True)
    p.add_argument("--end",type=date.fromisoformat,required=True)
    p.add_argument("--confirm-isolated-replay",action="store_true",required=True)
    a=p.parse_args()
    plan=Plan.model_validate_json(a.plan.read_text())
    auth=json.loads(a.auth.read_text())
    try:
        result=run(plan,a.start,a.end,auth)
        print(json.dumps(result,ensure_ascii=False,allow_nan=False))
    except Exception as exc:
        print("REPLAY_FAILED",type(exc).__name__)
        raise SystemExit(1) from None

if __name__=="__main__":
    main()
