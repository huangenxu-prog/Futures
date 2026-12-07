from types import SimpleNamespace
import pytest
from backtest import Plan,Signal,ConfirmedTargets,replay_updates

def plan(**kwargs):
    return Plan(**(dict(symbol="SHFE.rb2701",period=900,initial=50000.,
                    signals=[Signal(bar_time=100,target=1),Signal(bar_time=200,target=0)])|kwargs))

class Target:
    def __init__(self):
        self.calls=[]
    def set_target_volume(self,n):
        self.calls.append(n)

def test_confirmed_decisions_no_replay_or_future():
    p=plan()
    c=ConfirmedTargets(p)
    t=Target()
    c.on_completed(90,t)
    assert t.calls==[]
    c.on_completed(100,t)
    c.on_completed(100,t)
    c.on_completed(150,t)
    assert t.calls==[1]
    c.on_completed(200,t)
    assert t.calls==[1,0] and c.pending is None and c.applied==2

def test_missed_signal_is_not_delayed():
    c=ConfirmedTargets(plan())
    t=Target()
    with pytest.raises(RuntimeError,match="missed"):
        c.on_completed(101,t)
    assert not t.calls

def test_invalid_schedule_rejected():
    with pytest.raises(ValueError): plan(signals=[Signal(bar_time=100,target=1)])
    with pytest.raises(ValueError): plan(signals=[Signal(bar_time=100,target=1),Signal(bar_time=100,target=0)])
    with pytest.raises(ValueError): Signal(bar_time=100,target=True)

def test_sdk_events_use_prior_closed_candle():
    class Finished(Exception):
        pass
    class Frame:
        iloc=[{"datetime":100*10**9},{"datetime":200*10**9}]
        def __len__(self): return 2
    class SDK:
        def __init__(self):
            self.n=0
        def wait_update(self,deadline):
            self.n+=1
            if self.n>2: raise Finished
            return True
        def is_serial_ready(self,serial): return True
        def is_changing(self,row,field):
            assert row["datetime"]==200*10**9 and field=="datetime"
            return self.n==2
    import time
    t=Target()
    c=ConfirmedTargets(plan())
    with pytest.raises(Finished):
        replay_updates(SDK(),Frame(),t,c,deadline=time.monotonic()+1)
    assert t.calls==[1] and c.pending.bar_time==200


def test_native_fill_audit_reports_realized_difference():
    from backtest import audit_futures_fills
    base = dict(exchange_id="SHFE", instrument_id="rb2701", volume=2, commission=3)
    fills = [dict(base, trade_date_time=100, offset="OPEN", direction="BUY", price=3000),
             dict(base, trade_date_time=200, offset="CLOSE", direction="SELL", price=3010)]
    log = {"2026-12-07":{"trades":fills,"account":{"balance":10194}}}
    result = audit_futures_fills(log, "SHFE.rb2701", 10, 10000)
    assert result["gross"] == 200 and result["fees"] == 6 and result["reconciled"]
    log["2026-12-07"]["account"]["balance"] = 10190
    assert not audit_futures_fills(log, "SHFE.rb2701", 10, 10000)["reconciled"]
    with pytest.raises(ValueError, match="not flat"):
        audit_futures_fills({"2026-12-07":{"trades":fills[:1],"account":{"balance":10000}}}, "SHFE.rb2701", 10, 10000)
