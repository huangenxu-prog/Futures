import tempfile,unittest
from pathlib import Path
from engine import Desk,BRT,Error

class PaperTest(unittest.TestCase):
    def setUp(self):
        self.folder=tempfile.TemporaryDirectory();self.addCleanup(self.folder.cleanup)
        self.path=Path(self.folder.name)/"state.json";self.t=1797604200
        self.specs={"DCE.v2705":{"tick":1,"multiplier":5},"DCE.p2705":{"tick":2,"multiplier":10}}
        self.d=Desk(self.path,self.specs,lambda:self.t)
    def cfg(self,symbol="DCE.v2705",stop=4):
        return dict(symbol=symbol,period=60,strategy_id=BRT,strategy_name="BRT 转向",stop_ticks=stop,target_ticks=7,fee_per_side=2,lots=1,enabled=True)
    def event(self,opened,price,signal=1,symbol="DCE.v2705",volume=1):
        return self.d.observe(symbol,60,opened,opened-60,price,volume,signal)
    def arm(self):
        self.d.plan(self.cfg());self.d.action("start")
    def flat_then_open(self):
        self.arm();t=self.t;self.event(t,100);self.t+=20;self.event(t,101)
        self.t+=40;self.event(t+60,102);self.event(t+60,102)
        self.assertFalse(self.d.state()["positions"]);self.t+=1;self.event(t+60,103,volume=2)
        return t+60
    def test_wait_then_fill_once(self):
        t=self.flat_then_open()
        s=self.d.state();self.assertEqual(s["positions"][0]["entry_price"],103)
        self.event(t,103,volume=2);self.assertEqual(len(self.d.state()["fills"]),1)
        self.t+=1;self.event(t,112,volume=3);s=self.d.state()
        self.assertEqual((s["net_pnl"],s["fees"],s["wins"],s["closed"]),(41,4,1,1))
    def test_terminate_no_auto_close_manual_old_position(self):
        t=self.flat_then_open();s=self.d.action("terminate")
        self.assertTrue(s["positions"][0]["manual"]);self.assertEqual(s["status"],"stopped")
        self.t+=3;self.event(t,80,volume=3)
        self.assertEqual(len(self.d.state()["positions"]),1)
        with self.assertRaises(Error):self.d.action("start")
        self.assertEqual(self.d.close_manually("DCE.v2705")["positions"],[])
        self.d.action("start")
    def test_old_pending_cleared_and_restart_safe(self):
        self.arm();t=self.t;self.t+=30;self.event(t,100)
        self.t+=30;self.event(t+60,101);self.assertIn("DCE.v2705",self.d.data["pending"])
        second=Desk(self.path,self.specs,lambda:self.t)
        self.assertEqual(second.state()["status"],"paused");self.assertFalse(second.data["pending"]);self.assertFalse(second.state()["fills"])
    def test_pause_does_not_create_new_orders(self):
        self.arm();t=self.t;self.event(t,100);self.d.action("pause")
        self.t+=60;self.event(t+60,101);self.t+=1;self.event(t+60,102,volume=2)
        self.assertFalse(self.d.state()["fills"])
    def test_stale_repeat_or_missing_feed_cannot_start_catchup(self):
        self.arm();t=self.t;self.event(t,100);self.t+=55;self.event(t,100)
        self.assertEqual(self.d.state()["market_status"],"stale")
        self.t+=5;self.event(t+60,101)
        self.assertFalse(self.d.data["pending"])
    def test_two_contract_configs_use_one_strategy(self):
        self.d.plan(self.cfg());self.d.plan(self.cfg("DCE.p2705",10));s=self.d.state()
        self.assertEqual(s["active_strategy_id"],BRT);self.assertEqual([p["stop_ticks"] for p in s["plans"]],[4,10]);self.assertEqual(len(s["plans"]),2)
        with self.assertRaises(Error):self.d.plan(dict(self.cfg(),strategy_id="untrusted-pine"))
