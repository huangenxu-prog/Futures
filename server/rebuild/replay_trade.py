"""Explicit historical TqBacktest + TqSim smoke test. No real orders.

Requires authorized historical data access and an isolated session. Run
manually with a user-selected historical contract/date/limit prices.
The output is the official SDK order state, not inferred execution success.
"""
import argparse
import json
import time
import uuid
from datetime import date
from pathlib import Path

from sim_execution import Executor,IntentStore,OrderRequest,CancelRequest

def main():
    from tqsdk import TqApi,TqAuth,TqSim,TqBacktest,BacktestFinished
    p=argparse.ArgumentParser()
    p.add_argument("--auth",required=True,type=Path)
    p.add_argument("--ledger",required=True,type=Path)
    p.add_argument("--symbol",required=True)
    p.add_argument("--date",required=True,type=date.fromisoformat)
    p.add_argument("--limit",required=True,type=float)
    p.add_argument("--confirm-isolated-replay",required=True,action="store_true")
    a=p.parse_args()
    if a.date>=date.today() or a.ledger.exists():
        p.error("past date and new isolated intent database required")
    request=OrderRequest(id=uuid.uuid4().hex,symbol=a.symbol,direction="BUY",
                         offset="OPEN",quantity=1,price=a.limit)
    auth=json.loads(a.auth.read_text(encoding="utf-8"))
    sim=TqSim()
    api=TqApi(account=sim,backtest=TqBacktest(start_dt=a.date,end_dt=a.date),
              auth=TqAuth(auth["username"],auth["password"]))
    try:
        api.get_quote(a.symbol)
        ex=Executor(api,sim,IntentStore(a.ledger))
        print("SUBMISSION",ex.submit(request),flush=True)
        print("DUPLICATE",ex.submit(request),flush=True)
        cancel=CancelRequest(id=uuid.uuid4().hex,order_id=request.id)
        orders=api.get_order(account=sim)
        requested_cancel=False
        deadline=time.monotonic()+30
        while time.monotonic()<deadline:
            api.wait_update(deadline=time.time()+1)
            order=orders.get(request.id)
            if order is None:
                continue
            print("SDK_STATE",order.status,order.volume_orign,order.volume_left,flush=True)
            if order.status=="FINISHED":
                break
            if order.status=="ALIVE" and not requested_cancel:
                print("CANCEL",ex.cancel(cancel),flush=True)
                requested_cancel=True
        order=orders.get(request.id)
        if order is None or order.status!="FINISHED":
            raise RuntimeError("terminal state not observed")
        print("REPLAY_TERMINAL",order.status,order.volume_orign-order.volume_left,flush=True)
    except BacktestFinished:
        # Replay end alone is not a successful order lifecycle acceptance.
        print("REPLAY_ENDED_BEFORE_ACCEPTANCE",flush=True)
        raise SystemExit(2) from None
    finally:
        api.close()

if __name__=="__main__":
    main()
