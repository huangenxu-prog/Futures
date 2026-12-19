import tempfile,threading,time,unittest
from pathlib import Path
from engine import Desk,BRT
from server import Feed

class TrackingFeed(Feed):
    def __init__(self, desk):
        self.desk=desk
        self.live=set()
        self.lock=threading.Lock()
        self.done=threading.Event()
    def watch(self,symbol,period,stop):
        with self.lock:
            self.live.add(symbol)
            if len(self.live)==100:self.done.set()
        stop.wait(8)
        with self.lock:
            self.live.remove(symbol)

class FeedScaleTests(unittest.TestCase):
    def test_100_isolated_watchers_without_leaking_on_exit(self):
        with tempfile.TemporaryDirectory() as tmp:
            desk=Desk(Path(tmp)/"session.json",resolve=lambda s:{"tick":1,"multiplier":5})
            for i in range(100):
                desk.start_contract({"symbol":f"DCE.v{27+i//12:02d}{1+i%12:02d}","period":900,"strategy_id":BRT,"fee_per_side":5,"stop_ticks":20,"target_ticks":100,"lots":1,"enabled":True})
            feed=TrackingFeed(desk)
            end=threading.Event();worker=threading.Thread(target=feed.run,args=(end,.015),daemon=True)
            worker.start()
            try:
                self.assertTrue(feed.done.wait(5))
                with feed.lock:self.assertEqual(set(desk.state()["started_contracts"]),feed.live)
                self.assertFalse(desk.state()["fills"])
                self.assertEqual(desk.state()["market_status"],"offline")
            finally:
                end.set();worker.join(4)
            self.assertFalse(worker.is_alive());self.assertFalse(feed.live)
