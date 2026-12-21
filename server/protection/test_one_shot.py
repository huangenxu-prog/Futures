import concurrent.futures
from decimal import Decimal
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from server.protection.one_shot import OneShotBook, estimate_at_limit

NOW = 100_000_000_000


class OneShotTests(unittest.TestCase):
    def setUp(self):
        self.dir = TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.path = Path(self.dir.name) / "rules.sqlite"
        self.book = OneShotBook(self.path)

    def arm(self, side="long", **override):
        params = dict(scope="a",symbol="DCE.p2703",side=side,lots=2,stop=7900 if side=="long" else 8100,
                      target=8100 if side=="long" else 7900,tick=1,offset="CLOSE",now_ns=NOW-2)
        params.update(override)
        return self.book.arm(**params)

    def claim(self, rid, price, *, book=None, **override):
        params = dict(scope="a",rule_id=rid,symbol="DCE.p2703",last_price=price,
                      quote_ns=NOW-1,now_ns=NOW,trading=True,connection_ready=True,
                      close_capacity={"CLOSE":2},existing_close=False,current_tick=1)
        params.update(override)
        return (book or self.book).claim(**params)

    def test_gap_does_not_change_stop_limit_or_rearm_other_leg(self):
        rid = self.arm()
        intent = self.claim(rid,7800)
        self.assertEqual((intent.reason,intent.limit_price,intent.direction,intent.lots),("stop",Decimal(7900),"SELL",2))
        self.assertIsNone(self.claim(rid,8200,book=OneShotBook(self.path)))
        self.assertFalse(self.book.confirm_terminal("a",rid,"partially_filled"))

    def test_short_target_exact_limit(self):
        x = self.claim(self.arm("short"), 7700)
        self.assertEqual((x.reason,x.direction,x.limit_price),("target","BUY",Decimal(7900)))

    def test_unknown_confirmation_does_not_retry(self):
        rid = self.arm()
        self.assertIsNotNone(self.claim(rid,7800))
        reloaded = OneShotBook(self.path)
        self.assertFalse(reloaded.confirm_terminal("a",rid,"timeout"))
        self.assertEqual(reloaded.read("a",rid)["state"],"claimed")
        with self.assertRaises(ValueError):
            self.arm()

    def test_does_not_touch_order_on_disarm_after_claim(self):
        rid = self.arm()
        self.assertIsNotNone(self.claim(rid,7800))
        self.assertFalse(self.book.disarm("a",rid))
        self.assertTrue(self.book.confirm_terminal("a",rid,"cancelled"))
        self.assertIsNone(self.claim(rid,7800))

    def test_no_claim_between_trigger_prices(self):
        self.assertIsNone(self.claim(self.arm(),8000))

    def test_confirmed_capacity_and_single_offset_are_required(self):
        rid = self.arm(symbol="SHFE.sp2703",offset="CLOSETODAY")
        self.assertIsNone(self.claim(rid,7800,symbol="SHFE.sp2703",
                                     close_capacity={"CLOSE":2,"CLOSETODAY":1}))
        self.assertIsNotNone(self.claim(rid,7800,symbol="SHFE.sp2703",
                                        close_capacity={"CLOSE":0,"CLOSETODAY":2}))

    def test_rejects_stale_prearm_wrong_symbol_offhours_or_existing_close(self):
        rid = self.arm()
        for args in (dict(quote_ns=NOW-6_000_000_000),dict(quote_ns=NOW-2),dict(quote_ns=NOW+1),dict(symbol="DCE.p2705"),
                     dict(trading=False),dict(connection_ready=False),dict(existing_close=True),dict(close_capacity={}),dict(current_tick=2)):
            self.assertIsNone(self.claim(rid,7800,**args),args)
        self.assertEqual(self.book.read("a",rid)["state"],"armed")

    def test_concurrent_updates_reserve_only_one_order(self):
        rid=self.arm()
        with concurrent.futures.ThreadPoolExecutor(8) as ex:
            items=list(ex.map(lambda _:self.claim(rid,7800),range(16)))
        self.assertEqual(sum(item is not None for item in items),1)

    def test_account_scope_isolation(self):
        rid=self.arm()
        self.assertIsNone(self.claim(rid,7800,scope="b"))
        self.assertIsNone(self.book.read("b",rid))

    def test_reject_invalid_tick_price_or_offset(self):
        for p in (dict(stop=7900.1),dict(stop=8190),dict(offset="CLOSETODAY"),
                  dict(lots=True),dict(stop=float("nan")),dict(stop=None,target=None)):
            with self.assertRaises(ValueError):
                self.arm(**p)

    def test_expected_profit_uses_position_open_cost_size_and_multiplier(self):
        params = dict(open_cost=8000, target_price=8100, lots=2, multiplier=10, tick=1)
        self.assertEqual(estimate_at_limit(side="long",**params), Decimal(2000))
        self.assertEqual(estimate_at_limit(side="short",**params), Decimal(-2000))

    def test_stop_can_concede_one_tick_from_configured_trigger_only(self):
        rid = self.arm(stop_one_tick=True)
        x = self.claim(rid,7700,lower_limit=7600,upper_limit=8500)
        self.assertEqual((x.reason,x.limit_price),("stop",Decimal(7899)))
        short = self.arm("short",scope="b",stop_one_tick=True,tick="0.5")
        x = self.claim(short,8200,scope="b",current_tick="0.5",lower_limit=7600,upper_limit=8500)
        self.assertEqual((x.reason,x.limit_price),("stop",Decimal("8100.5")))

    def test_stop_tick_option_does_not_affect_take_profit(self):
        x = self.claim(self.arm(stop_one_tick=True),8200)
        self.assertEqual((x.reason,x.limit_price),("target",Decimal(8100)))

    def test_no_tick_beyond_daily_limit_or_without_verified_bounds(self):
        rid = self.arm(stop_one_tick=True)
        self.assertIsNone(self.claim(rid,7900))
        self.assertEqual(self.book.read("a",rid)["state"],"armed")
        x = self.claim(rid,7900,lower_limit=7900,upper_limit=8500)
        self.assertEqual(x.limit_price,Decimal(7900))
