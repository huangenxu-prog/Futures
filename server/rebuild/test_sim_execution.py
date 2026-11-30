from types import SimpleNamespace
import pytest
from tqsdk import TqSim
from sim_execution import Executor,IntentStore,OrderRequest,CancelRequest

OID="a"*32
CID="b"*32

def request(**overrides):
    return OrderRequest(**(dict(id=OID,symbol="SHFE.rb2701",direction="BUY",
              offset="OPEN",quantity=1,price=3000.)|overrides))

class SDK:
    def __init__(self):
        self.calls=[]
        self.orders={}
        self.failure=False
    def insert_order(self,**kwargs):
        self.calls.append(("insert",kwargs))
        if self.failure:
            raise RuntimeError("uncertain")
    def get_order(self,**kwargs):
        return self.orders
    def cancel_order(self,order,**kwargs):
        self.calls.append(("cancel",order,kwargs))

def test_official_dispatch_explicit_sim_and_durable_id(tmp_path):
    sim=TqSim()
    api=SDK()
    db=tmp_path/"intents.db"
    ex=Executor(api,sim,IntentStore(db))
    assert ex.submit(request())=="queued_not_confirmed"
    assert api.calls[0][1]["account"] is sim
    assert api.calls[0][1]["order_id"]==OID
    assert api.calls[0][1]["volume"]==1
    assert Executor(api,sim,IntentStore(db)).submit(request())=="duplicate_not_replayed"
    assert len(api.calls)==1
    with pytest.raises(ValueError,match="identity conflict"):
        ex.submit(request(quantity=2))
    with pytest.raises(ValueError,match="local TqSim"):
        Executor(api,object(),IntentStore(db))

def test_uncertain_dispatch_never_replayed(tmp_path):
    api=SDK()
    api.failure=True
    ex=Executor(api,TqSim(),IntentStore(tmp_path/"intents.db"))
    assert ex.submit(request())=="dispatch_uncertain"
    assert ex.submit(request())=="duplicate_not_replayed"
    assert len(api.calls)==1

def test_cancel_only_working_sdk_order(tmp_path):
    sim=TqSim()
    api=SDK()
    ex=Executor(api,sim,IntentStore(tmp_path/"intents.db"))
    cancel=CancelRequest(id=CID,order_id=OID)
    assert ex.cancel(cancel)=="not_working"
    order=SimpleNamespace(status="ALIVE",is_dead=False)
    api.orders[OID]=order
    assert ex.cancel(cancel)=="queued_not_confirmed"
    assert api.calls[0]==("cancel",order,{"account":sim})
    assert ex.cancel(cancel)=="duplicate_not_replayed"
    order.status="FINISHED"
    assert ex.cancel(cancel)=="not_working"
    assert len(api.calls)==1

@pytest.mark.parametrize("change",[{"quantity":True},{"quantity":1.5},{"quantity":11},
    {"price":float("nan")},{"price":0.},{"symbol":"bad"},{"offset":"CLOSETODAY","symbol":"DCE.m2701"}])
def test_invalid_requests(change):
    with pytest.raises(ValueError):
        request(**change)
