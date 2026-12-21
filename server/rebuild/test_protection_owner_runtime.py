import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Event
from types import SimpleNamespace as NS

from server.protection.owner_bridge import timestamp_ns
from server.protection.owner_runtime import OptInProtectionOwner

SYM="DCE.p2703"
STAMP="2026-12-21 10:01:00.000000"
NOW=timestamp_ns(STAMP)
DRAFT=dict(symbol=SYM,side="long",offset="CLOSE",lots=2,stop="7900",target="8100",stop_one_tick=True)


def session(owner):
    r=Event()
    r.set()
    return NS(mode="live",ready=r,stop=Event(),closing=False,protection_owner=owner,account_scope=lambda:"a")


class OwnerRuntimeTests(unittest.TestCase):
    def setUp(self):
        t=TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.now=NOW-1
        self.owner=OptInProtectionOwner(Path(t.name)/"rules.db",lambda *a: None,now=lambda:self.now)
        self.s=session(self.owner)
        self.quote=NS(instrument_id=SYM,ins_class="FUTURE",last_price=7800,lower_limit=7500,
                      upper_limit=8500,price_tick=1,datetime=STAMP)
        self.snapshot={"positions":[dict(symbol=SYM,long=2,short=0,open_price_long=8000,frozen_long=0)],"fills":[]}
        self.sent=[]

    def arm(self, **values):
        args=dict(quote=self.quote,snapshot=self.snapshot,still_current=lambda:True,orders=[])
        args.update(values)
        self.id=self.owner.owner_arm(self.s,DRAFT,**args)["id"]

    def submit(self,payload):
        self.sent.append(payload)
        return 200

    def tick(self, **values):
        args=dict(watch_quote=lambda _:self.quote,trade_status=lambda _:"CONTINOUS",
                  changed=lambda _: True,orders=[],snapshot=self.snapshot,still_current=lambda:True,
                  existing_submit=self.submit)
        args.update(values)
        self.owner.owner_tick(self.s,**args)

    def test_limit_once_and_actual_partial_feedback(self):
        self.arm()
        self.now=NOW+1
        self.tick()
        self.assertEqual(self.sent,[(self.id,SYM,"SELL","CLOSE",2,7899.0)])
        row=dict(id=self.id,symbol=SYM,direction="SELL",offset="CLOSE",quantity=2,
                 price=7899,remaining=1,display_state="PARTIAL")
        self.tick(orders=[row])
        self.assertEqual(self.owner.read(self.s,self.id)["state"],"partially_filled")
        self.assertEqual(len(self.sent),1)
        self.tick(orders=[dict(row,remaining=0,display_state="FILLED")])
        self.assertEqual(self.owner.read(self.s,self.id)["state"],"filled")
        self.assertEqual(len(self.sent),1)

    def test_no_send_on_closed_or_unproven_session_or_old_quote(self):
        self.arm()
        self.tick()
        self.now=NOW+1
        self.tick(trade_status=lambda _:"AUCTIONORDERING")
        self.tick(still_current=lambda:False)
        self.tick(changed=lambda _:False)
        self.assertEqual(self.sent,[])
        self.assertEqual(self.owner.read(self.s,self.id)["state"],"armed")

    def test_flatten_or_replace_position_does_not_inherit_old_protection(self):
        self.arm()
        self.now=NOW+1
        self.snapshot["fills"]=[dict(symbol=SYM,direction="SELL",offset="CLOSE",id="outside")]
        self.tick()
        self.assertEqual(self.sent,[])
        self.assertEqual(self.owner.read(self.s,self.id)["state"],"disarmed")

    def test_new_session_requires_reconfirmation_no_replay(self):
        self.arm()
        self.owner.release_session(self.s)
        self.s=session(self.owner)
        self.now=NOW+1
        self.tick()
        self.assertEqual(self.sent,[])
        self.assertEqual(self.owner.read(self.s,self.id)["state"],"paused_session_changed")
        self.assertTrue(self.owner.owner_disarm(self.s,self.id))

    def test_arm_fails_during_existing_close_or_if_no_accurate_position(self):
        with self.assertRaises(ValueError):
            self.arm(orders=None)
        with self.assertRaises(ValueError):
            self.arm(snapshot={"positions":[],"fills":[]})
        with self.assertRaises(ValueError):
            self.arm(orders=[dict(symbol=SYM,direction="SELL",offset="CLOSE",display_state="PARTIAL")])
