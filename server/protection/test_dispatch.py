from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from server.protection.one_shot import OneShotBook
from server.protection.dispatch import ProtectionDispatch
from server.rebuild.live_cutover.trade_gateway import validate_order

NOW = 100_000_000_000


class ProtectionDispatchTests(unittest.TestCase):
    def setUp(self):
        folder=TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.db=Path(folder.name)/"book.sqlite"
        self.book=OneShotBook(self.db)
        self.api=ProtectionDispatch(self.book)
        self.id=self.book.arm("fake-a","DCE.p2703","long",2,stop=7900,target=8100,
                              tick=1,offset="CLOSE",now_ns=NOW-2,stop_one_tick=True)
        self.frame=dict(symbol="DCE.p2703",last_price=7800,current_tick=1,quote_ns=NOW-1,
                        now_ns=NOW,trading=True,connection_ready=True,existing_close=False,
                        close_capacity={"CLOSE":2},lower_limit=7600,upper_limit=8500)
        self.sent=[]

    def fake_submit(self, payload):
        self.sent.append(payload)
        return validate_order(payload)

    def run_frame(self, *, api=None, check=lambda: True, submit=None):
        return (api or self.api).on_quote("fake-a",self.id,self.frame,
                                         still_current=check,submit_close=submit or self.fake_submit)

    def broker_event(self, state, filled, **other):
        return {**self.sent[-1],"state":state,"filled":filled,**other}

    def test_gateway_contract_and_no_fake_ack(self):
        self.assertEqual(self.run_frame(),"awaiting_broker")
        self.assertEqual(validate_order(self.sent[0]),(self.id,"DCE.p2703","SELL","CLOSE",2,7899.0))
        self.assertEqual(self.api.status("fake-a",self.id)["filled"],0)
        self.assertEqual(self.api.status("fake-a",self.id)["state"],"awaiting_broker")
        self.assertIsNone(self.run_frame())
        self.assertEqual(len(self.sent),1)

    def test_partial_stays_single_after_process_restart(self):
        self.run_frame()
        self.assertTrue(self.api.observe("fake-a",self.id,self.broker_event("working",1),authoritative=True))
        restarted=ProtectionDispatch(OneShotBook(self.db))
        self.assertEqual(restarted.status("fake-a",self.id)["state"],"partially_filled")
        self.assertIsNone(self.run_frame(api=restarted))
        self.assertTrue(restarted.observe("fake-a",self.id,self.broker_event("filled",2),authoritative=True))
        self.assertEqual(self.book.read("fake-a",self.id)["state"],"filled")
        self.assertEqual(len(self.sent),1)

    def test_timeout_is_not_rejection_and_never_retries(self):
        def ambiguous(order):
            self.fake_submit(order)
            raise TimeoutError
        self.assertEqual(self.run_frame(submit=ambiguous),"needs_broker_check")
        self.assertIsNone(self.run_frame(api=ProtectionDispatch(OneShotBook(self.db))))
        self.assertTrue(self.api.observe("fake-a",self.id,self.broker_event("working",0),authoritative=True))
        self.assertEqual(len(self.sent),1)

    def test_owner_session_switch_between_claim_and_send(self):
        checked = iter([True,False])
        self.assertEqual(self.run_frame(check=lambda:next(checked)),"not_sent_session_changed")
        self.assertEqual(self.sent,[])
        self.assertIsNone(self.run_frame())

    def test_wrong_order_account_price_and_state_are_not_evidence(self):
        self.run_frame()
        for account,event,verified in (
            ("fake-b",self.broker_event("working",0),True),
            ("fake-a",self.broker_event("working",0),False),
            ("fake-a",self.broker_event("filled",1),True),
            ("fake-a",self.broker_event("working",0,price=7900),True),
            ("fake-a",self.broker_event("working",0,id="other"),True),
        ):
            self.assertFalse(self.api.observe(account,self.id,event,authoritative=verified))
        self.assertEqual(self.api.status("fake-a",self.id)["state"],"awaiting_broker")
