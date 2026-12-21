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
    def arm(self, target=7):
        self.d.plan(dict(self.cfg(),target_ticks=target));self.d.action("start")
    def flat_then_open(self,target=7):
        self.arm(target);t=self.t;self.event(t,100);self.t+=20;self.event(t,101)
        self.t+=40;self.event(t+60,102);self.event(t+60,102)
        self.assertFalse(self.d.state()["positions"]);self.t+=1;self.event(t+60,103,volume=2)
        return t+60
    def test_wait_then_fill_once(self):
        t=self.flat_then_open(target=100)
        s=self.d.state();self.assertEqual(s["positions"][0]["entry_price"],103)
        self.event(t,103,volume=2);self.assertEqual(len(self.d.state()["fills"]),1)
        self.t+=1;self.event(t,112,volume=3)
        self.assertEqual(self.d.state()["closed"],0)
        self.t=t+30;self.event(t,112,signal=0,volume=8)
        self.t=t+60;self.event(t+60,112,signal=-1,volume=4);s=self.d.state()
        self.assertEqual((s["net_pnl"],s["fees"],s["wins"],s["closed"]),(41,4,1,1))
        self.assertEqual(s["fills"][0]["kind"],"反向出字")
        self.assertEqual(s["positions"],[])
        self.event(t+60,112,signal=-1,volume=4)
        self.assertEqual(self.d.state()["positions"],[])
        self.t+=1;self.event(t+60,111,signal=0,volume=5)
        self.assertEqual(self.d.state()["positions"][0]["side"],"short")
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
    def test_terminate_one_keeps_other_pending_and_its_strategy_running(self):
        v,p="DCE.v2705","DCE.p2705"
        self.d.plan_batch([self.cfg(v),self.cfg(p)])
        self.d.action("start")
        t=self.t
        for code in (v,p):self.event(t,100,symbol=code)
        self.t+=30
        for code in (v,p):self.event(t,101,symbol=code)
        self.t+=30
        for code in (v,p):self.event(t+60,102,symbol=code)
        self.assertEqual(set(self.d.data["pending"]),{v,p})
        state=self.d.terminate_contract(v)
        self.assertEqual((state["status"],state["active_strategy_id"]),("running",BRT))
        self.assertEqual(set(self.d.data["pending"]),{p})
        self.t+=1
        for code in (v,p):self.event(t+60,103,symbol=code,volume=2)
        self.assertEqual([x["symbol"] for x in self.d.state()["positions"]],[p])
        state=self.d.terminate_contract(p)
        self.assertEqual(state["status"],"stopped");self.assertIsNone(state["active_strategy_id"])
        self.assertTrue(state["positions"][0]["manual"])
        self.t+=1;self.event(t+60,80,symbol=p,volume=3)
        self.assertEqual(len(self.d.state()["positions"]),1)
        self.assertEqual(len(self.d.state()["fills"]),1)

    def test_terminate_one_while_paused_does_not_resume_other(self):
        self.d.plan_batch([self.cfg(),self.cfg("DCE.p2705")])
        self.d.action("start");self.d.action("pause")
        state=self.d.terminate_contract("DCE.v2705")
        self.assertEqual(state["status"],"paused")
        self.assertEqual([x["symbol"] for x in state["plans"]],["DCE.p2705"])
    def test_pause_one_blocks_new_openings_and_keeps_other_running(self):
        v,p="DCE.v2705","DCE.p2705"
        self.d.plan_batch([self.cfg(v),self.cfg(p)])
        self.d.action("start")
        self.assertEqual(self.d.pause_contract(v,True)["status"],"running")
        t=self.t
        for code in (v,p):self.event(t,100,symbol=code)
        self.t+=30
        for code in (v,p):self.event(t,101,symbol=code)
        self.t+=30
        for code in (v,p):self.event(t+60,102,symbol=code)
        self.assertEqual(set(self.d.data["pending"]),{p})
        self.t+=1;self.event(t+60,103,symbol=p,volume=2)
        self.d.pause_contract(p,True)
        self.assertEqual(self.d.state()["status"],"paused")
        self.t+=1;self.event(t+60,80,symbol=p,volume=3)
        self.assertEqual(self.d.state()["closed"],1)
        state=self.d.pause_contract(v,False)
        self.assertEqual(state["status"],"running")
        self.assertEqual(state["paused_contracts"],[p])

    def test_restart_pauses_all_symbols_and_resume_is_selective(self):
        v,p="DCE.v2705","DCE.p2705"
        self.d.plan_batch([self.cfg(v),self.cfg(p)])
        self.d.action("start")
        second=Desk(self.path,self.specs,lambda:self.t)
        self.assertEqual(set(second.state()["paused_contracts"]),{v,p})
        self.assertEqual(second.pause_contract(p,False)["paused_contracts"],[v])
    def test_start_selected_contract_does_not_activate_others(self):
        v,p="DCE.v2705","DCE.p2705"
        self.d.plan_batch([self.cfg(v),self.cfg(p)])
        self.d.start_contract(self.cfg(p))
        self.assertEqual([plan["symbol"] for plan in self.d.watch_plans()],[p])
        t=self.t
        for code in (v,p):self.event(t,100,symbol=code)
        self.t+=30
        for code in (v,p):self.event(t,101,symbol=code)
        self.t+=30
        for code in (v,p):self.event(t+60,102,symbol=code)
        self.assertEqual(set(self.d.data["pending"]),{p})
        self.d.start_contract(self.cfg(v))
        self.assertEqual(set(self.d.state()["started_contracts"]),{v,p})
        self.d.terminate_contract(p)
        self.assertEqual(self.d.state()["started_contracts"],[v])
        self.d.terminate_contract(v)
        self.assertEqual(self.d.state()["status"],"stopped")
    def test_termination_archives_once_and_does_not_use_a_slot(self):
        v,p="DCE.v2705","DCE.p2705"
        self.d.start_contract(self.cfg(v));self.d.start_contract(self.cfg(p))
        state=self.d.terminate_contract(v)
        self.assertEqual([x["symbol"] for x in state["terminated_plans"]],[v])
        self.assertEqual(state["started_contracts"],[p])
        self.assertEqual(len(state["plans"]),1)
        self.assertNotIn(v,{x["symbol"] for x in self.d.watch_plans()})
        restarted=Desk(self.path,self.specs,lambda:self.t)
        self.assertEqual(restarted.state()["terminated_plans"][0]["stop_ticks"],4)
        state=restarted.start_contract(self.cfg(v,stop=8))
        self.assertEqual(state["terminated_plans"],[])
        self.assertIn(v,state["started_contracts"])
        archived=restarted.terminate_contract(v)["terminated_plans"]
        self.assertEqual([x["stop_ticks"] for x in archived],[8])

    def test_simulated_lot_ceiling_1000(self):
        with self.assertRaises(Error):
            self.d.start_contract(dict(self.cfg(),lots=1001))
        self.d.start_contract(dict(self.cfg(),lots=1000,target_ticks=100))
        t=self.t
        self.event(t,100)
        self.t+=30;self.event(t,101)
        self.t+=30;self.event(t+60,102)
        self.t+=1;self.event(t+60,103,volume=2)
        self.t+=1;self.event(t+60,112,volume=3)
        self.assertEqual(self.d.state()["closed"],0)
        self.t=t+90;self.event(t+60,112,signal=0,volume=8)
        self.t=t+120;self.event(t+120,112,signal=-1,volume=4)
        state=self.d.state()
        self.assertEqual((state["net_pnl"],state["fees"],state["closed"]),(41000,4000,1))
        self.assertTrue(all(f["lots"]==1000 for f in state["fills"]))

    def test_new_wick_stops_and_same_update_flip_does_not_reopen(self):
        t=self.flat_then_open()
        self.t=t+60
        self.d.observe("DCE.v2705",60,t+60,t,104,5,-1,new_low=98,bar_price_range=(98,105))
        state=self.d.state()
        self.assertEqual((state["fills"][0]["kind"],state["fills"][0]["price"]),("stop",99))
        self.assertEqual(state["positions"],[])
        self.assertFalse(self.d.data["pending"])
        self.t+=1;self.event(t+60,98,signal=0,volume=6)
        self.assertEqual(self.d.state()["positions"],[])

    def test_paused_position_closes_on_opposite_but_does_not_reopen(self):
        t=self.flat_then_open();self.d.pause_contract("DCE.v2705",True)
        self.t=t+30;self.event(t,106,signal=0,volume=8)
        self.t=t+60;self.event(t+60,107,signal=-1,volume=4)
        self.assertEqual(self.d.state()["fills"][0]["kind"],"反向出字")
        self.assertFalse(self.d.data["pending"])

    def test_reversal_pending_expires_without_a_valid_tick(self):
        t=self.flat_then_open()
        self.t=t+30;self.event(t,106,signal=0,volume=8)
        self.t=t+60;self.event(t+60,107,signal=-1,volume=4)
        self.t+=31;self.event(t+60,106,signal=0,volume=5)
        self.assertEqual(self.d.state()["positions"],[])

    def test_target_wick_before_opposite_signal(self):
        t=self.flat_then_open()
        self.t=t+60
        self.d.observe("DCE.v2705",60,t+60,t,104,5,-1,new_high=111,bar_price_range=(102,111))
        state=self.d.state()
        self.assertEqual((state["fills"][0]["kind"],state["fills"][0]["price"]),("target",110))
        self.assertEqual(state["positions"],[])
        self.assertFalse(self.d.data["pending"])

    def test_stop_wins_when_both_thresholds_seen_in_one_update(self):
        t=self.flat_then_open()
        self.t=t+60
        self.d.observe("DCE.v2705",60,t+60,t,104,5,-1,new_low=98,new_high=111,bar_price_range=(98,111))
        self.assertEqual(self.d.state()["fills"][0]["kind"],"stop")
        self.assertFalse(self.d.data["pending"])

    def test_one_way_reversal_closes_without_forbidden_entry(self):
        for mode,sign in (("long",1),("short",-1)):
            with self.subTest(mode=mode):
                t=self.t
                self.d=Desk(self.path.with_name(mode+".json"),self.specs,lambda:self.t)
                self.d.plan(dict(self.cfg(),target_ticks=100,direction=mode))
                self.assertEqual(self.d.state()["supported_directions"],["both","long","short"])
                self.assertEqual(self.d.state()["plans"][0]["direction"],mode)
                self.d.action("start")
                self.event(t,100)
                self.t=t+30;self.event(t,101)
                self.t=t+60;self.event(t+60,102,signal=-sign)
                self.assertFalse(self.d.data["pending"])
                self.d.data["pending"]["DCE.v2705"]=dict(self.d.state()["plans"][0],side="short" if sign==1 else "long",pending_at=self.t)
                self.t+=1;self.event(t+60,103,signal=0,volume=2)
                self.assertFalse(self.d.state()["positions"]);self.assertFalse(self.d.data["pending"])
                self.t=t+90;self.event(t+60,104,signal=0,volume=3)
                self.t=t+120;self.event(t+120,104,signal=sign)
                self.t+=1;self.event(t+120,104,signal=0,volume=2)
                self.assertEqual(self.d.state()["positions"][0]["side"],mode)
                self.t=t+150;self.event(t+120,105,signal=0,volume=3)
                self.t=t+180;self.event(t+180,105,signal=-sign)
                self.assertEqual(self.d.state()["fills"][0]["kind"],"反向出字")
                self.assertFalse(self.d.state()["positions"]);self.assertFalse(self.d.data["pending"])
                self.t+=1;self.event(t+180,105,signal=0,volume=2)
                self.assertFalse(self.d.state()["positions"])

    def test_direction_defaults_and_legacy_migration(self):
        self.assertEqual(self.d.plan(self.cfg())["plans"][0]["direction"],"both")
        del self.d.data["plans"][0]["direction"];self.d.save()
        self.assertEqual(Desk(self.path,self.specs,lambda:self.t).state()["plans"][0]["direction"],"both")
        with self.assertRaises(Error):self.d.plan(dict(self.cfg(),direction="invalid"))

    def test_exit_mode_legacy_and_validation(self):
        self.assertEqual(self.d.plan(self.cfg())["plans"][0]["exit_mode"],"reverse")
        del self.d.data["plans"][0]["exit_mode"]; self.d.save()
        self.assertEqual(Desk(self.path,self.specs,lambda:self.t).state()["plans"][0]["exit_mode"],"reverse")
        with self.assertRaises(Error):self.d.plan(dict(self.cfg(),exit_mode="invalid"))

    def test_exit_modes_frozen_per_position(self):
        for mode in ("fixed","exit_only","reverse"):
            with self.subTest(mode=mode):
                self.path.unlink(missing_ok=True)
                self.d=Desk(self.path,self.specs,lambda:self.t)
                self.t=1797604200; t=self.t
                s=self.d.plan(dict(self.cfg(),target_ticks=100,exit_mode=mode))
                self.assertEqual(s["supported_exit_modes"],["fixed","exit_only","reverse"])
                self.d.action("start")
                self.event(t,100); self.t+=20; self.event(t,101)
                self.t=t+60; self.event(t+60,102)
                self.t+=1; self.event(t+60,103,volume=2)
                self.assertEqual(self.d.state()["positions"][0]["exit_mode"],mode)
                self.d.data["plans"][0]["exit_mode"]="fixed" if mode=="reverse" else "reverse"
                self.t=t+90; self.event(t+60,112,signal=0,volume=8)
                self.t=t+120; self.event(t+120,112,signal=-1,volume=4)
                self.assertEqual(bool(self.d.state()["positions"]),mode=="fixed")
                self.assertEqual(bool(self.d.data["pending"]),mode=="reverse")
                self.t+=1; self.event(t+120,111,signal=0,volume=5)
                self.assertEqual(bool(self.d.state()["positions"]),mode!="exit_only")
