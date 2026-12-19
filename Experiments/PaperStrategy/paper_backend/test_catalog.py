import io,json,tempfile,threading,unittest
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import urlopen,Request
from engine import Desk, BRT, Error
from server import contract_spec,handle

DATA={"CZCE.SH":[{"code":"CZCE.SH703","month":"2703","priceTick":1,"volumeMultiple":30}],
      "DCE.v":[{"code":"DCE.v2705","month":"2705","priceTick":1,"volumeMultiple":5}],
      "SHFE.au":[{"code":"SHFE.au2704","month":"2704","priceTick":0.02,"volumeMultiple":1000}]}

def fake(key,path,params,accept,timeout):
    assert key=="test-key" and path=="/v1/contracts" and accept=="application/json"
    return io.BytesIO(json.dumps(DATA.get(params["product"],[])).encode())

def resolve(symbol):
    return contract_spec("test-key",symbol,fake)

def plan(code,**kw):
    return dict(dict(symbol=code,period=900,strategy_id=BRT,fee_per_side=2,stop_ticks=3,target_ticks=3,lots=1,enabled=True),**kw)

class CatalogTests(unittest.TestCase):
    def test_exact_delivery_month_and_spec(self):
        self.assertEqual(resolve("CZCE.SH2703"),{"tick":1,"multiplier":30})
        self.assertEqual(resolve("SHFE.au2704"),{"tick":0.02,"multiplier":1000})
        for invalid in ("CZCE.SH3703","CZCE.SH703","DCE.v2799","KQ.m@DCE.v","DCE.v2709"):
            with self.assertRaises(Error):resolve(invalid)

    def test_http_batch_and_durable_distinct_specs(self):
        with tempfile.TemporaryDirectory() as tmp:
            file=Path(tmp)/"state.json";desk=Desk(file,resolve=resolve)
            with handle(desk,0) as web:
                serving=threading.Thread(target=web.serve_forever,daemon=True);serving.start()
                root=f"http://127.0.0.1:{web.server_port}"
                def post(path,payload):
                    with urlopen(Request(root+path,json.dumps(payload).encode(),{"Content-Type":"application/json"}),timeout=3) as r:return json.load(r)
                try:
                    valid=[plan("CZCE.SH2703"),plan("SHFE.au2704")]
                    with self.assertRaises(HTTPError) as e:post("/api/plan-batch",{"plans":valid+[plan("CZCE.SH3703")]})
                    self.assertEqual(e.exception.code,422);self.assertEqual(desk.state()["plans"],[])
                    result=post("/api/plan-batch",{"plans":valid});self.assertEqual(len(result["plans"]),2);self.assertEqual(result["status"],"stopped")
                    self.assertEqual(result["fills"],[])
                    restarted=Desk(file,resolve=resolve)
                    self.assertEqual(restarted.specs["SHFE.au2704"]["tick"],0.02)
                    self.assertEqual(restarted.specs["CZCE.SH2703"]["multiplier"],30)
                    self.assertEqual(post("/api/start",{})["status"],"running")
                    stop=post("/api/terminate",{})
                    self.assertEqual(stop["positions"],[])
                    self.assertEqual(len(post("/api/plans",plan("CZCE.SH2703",enabled=False))["plans"]),1)
                finally:web.shutdown();serving.join()

    def test_one_hundred_plans_can_start_and_reject_101_atomically(self):
        with tempfile.TemporaryDirectory() as tmp:
            symbols=[f"DCE.v{n//12+27:02d}{n%12+1:02d}" for n in range(101)]
            def stub(symbol):
                return {"tick":0.1,"multiplier":10} if symbol in symbols else None
            desk=Desk(Path(tmp)/"state.json",resolve=stub)
            for symbol in symbols[:100]:desk.start_contract(plan(symbol))
            self.assertEqual(len(desk.state()["plans"]),100)
            with self.assertRaisesRegex(Error,"100 个"):desk.start_contract(plan(symbols[-1]))
            self.assertEqual(len(desk.state()["plans"]),100)
            self.assertEqual({p["symbol"] for p in desk.watch_plans()},set(symbols[:100]))
            self.assertNotIn(symbols[-1],desk.state()["started_contracts"])
            self.assertEqual(desk.state()["fills"],[])

    def test_fractional_tick_stop_uses_exchange_multiplier(self):
        with tempfile.TemporaryDirectory() as tmp:
            t=1_790_000_000
            desk=Desk(Path(tmp)/"state.json",resolve=resolve,clock=lambda:t)
            code="SHFE.au2704";desk.plan(plan(code));desk.action("start")
            desk.observe(code,900,t-20,t-940,710.11,1,0)
            desk.observe(code,900,t-10,t-910,710.12,2,1)
            desk.observe(code,900,t-10,t-910,710.13,3,0)
            desk.observe(code,900,t-10,t-910,710.07,4,0)
            state=desk.state();self.assertEqual(state["closed"],1);self.assertEqual(state["net_pnl"],-64)

class ClosedTradeTests(unittest.TestCase):
    def test_history_pages_by_contract_and_ignores_opening_fills(self):
        with tempfile.TemporaryDirectory() as tmp:
            d=Desk(Path(tmp)/"state.json",resolve=resolve,clock=lambda:1797604200)
            v,p="DCE.v2705","CZCE.SH2703"
            for i in range(245):
                code=v if i<115 else p
                d._fill(plan(code),"open",100)
                d._fill(plan(code),"stop" if i%2 else "target",100,i-100)
            with handle(d,0) as web:
                thread=threading.Thread(target=web.serve_forever,daemon=True);thread.start()
                base=f"http://127.0.0.1:{web.server_port}/api/closed-trades"
                def get(q=""):
                    with urlopen(base+q,timeout=3) as res:return json.load(res)
                try:
                    first=get();self.assertEqual(first["symbol"],p)
                    self.assertEqual(first["symbols"],[p,v])
                    self.assertEqual(len(first["trades"]),50)
                    d._fill(plan(p),"manual",100,1999)
                    next_row=get(f"?symbol={p}&before={first['next_before']}")
                    self.assertEqual(len(next_row["trades"]),50)
                    self.assertNotIn(1999,[f["pnl"] for f in next_row["trades"]])
                    self.assertTrue(all(f["symbol"]==p and f["pnl"] is not None for f in next_row["trades"]))
                    pulled=first["trades"]+next_row["trades"]
                    final=get(f"?symbol={p}&before={next_row['next_before']}")
                    pulled+=final["trades"]
                    self.assertEqual(len({f["id"] for f in pulled}),130)
                    self.assertIsNone(final["next_before"])
                    older=get(f"?symbol={v}")
                    self.assertEqual(len(older["trades"]),50)
                    self.assertTrue(all(f["symbol"]==v for f in older["trades"]))
                    with self.assertRaises(HTTPError) as exc:get("?before=40")
                    self.assertEqual(exc.exception.code,400)
                finally:web.shutdown();thread.join()
