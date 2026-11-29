
import unittest
from types import SimpleNamespace as Obj
from trade_gateway import snapshot, number, validate_order

class RequestShapeTests(unittest.TestCase):
    def test_non_object_json_login_rejected_before_session(self):
        import io
        import json
        from unittest.mock import Mock, patch
        import trade_gateway as gateway
        for value in (None, [], [1], 1, True, "login"):
            with self.subTest(value=value):
                raw = json.dumps(value).encode("utf-8")
                handler = Obj(path=gateway.PREFIX + "login",
                              headers={"Content-Length": str(len(raw))},
                              rfile=io.BytesIO(raw), authorized=lambda: True,
                              reply=Mock())
                with patch.object(gateway, "Session") as factory:
                    gateway.Handler.handle_request(handler, "POST")
                    handler.reply.assert_called_once_with(400)
                    factory.assert_not_called()

    def test_non_object_json_mutations_not_queued(self):
        import io
        import json
        from unittest.mock import Mock, patch
        import trade_gateway as gateway
        session = Obj(stop=gateway.threading.Event(), token="test-token",
                      mode="simulation", read=lambda: {}, commands=Mock(), inflight=0)
        with patch.object(gateway, "SESSION", session):
            for action in ("order", "cancel"):
                for value in (None, [], 1, False, "invalid"):
                    with self.subTest(action=action, value=value):
                        raw = json.dumps(value).encode("utf-8")
                        handler = Obj(path=gateway.PREFIX + action,
                                      headers={"Content-Length": str(len(raw)),
                                               "Authorization": "Bearer test-token"},
                                      rfile=io.BytesIO(raw), authorized=lambda: True,
                                      reply=Mock())
                        gateway.Handler.handle_request(handler, "POST")
                        handler.reply.assert_called_once_with(400)
        session.commands.put_nowait.assert_not_called()
        self.assertEqual(session.inflight, 0)


class SnapshotTests(unittest.TestCase):
    def test_audit_uses_private_file_and_structured_metadata(self):
        import json
        import tempfile
        import os
        import trade_gateway as gateway
        from unittest.mock import patch
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "audit.jsonl")
            with patch.object(gateway.AUDIT, "handlers", []):
                gateway.configure_audit(path)
                try:
                    gateway.audit("order_attempt", id="a"*32, symbol="CZCE.SR701")
                    row = json.loads(open(path, encoding="utf-8").read())
                    self.assertEqual(row["event"], "order_attempt")
                    self.assertEqual(row["id"], "a"*32)
                    self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
                finally:
                    for handler in gateway.AUDIT.handlers:
                        handler.close()

    def test_account_and_positions(self):
        account = Obj(balance=100000, available=90000, margin=10000, float_profit=100, close_profit=0)
        result = snapshot(account, {"DCE.m2701": Obj(pos_long=2, pos_short=0, float_profit=100),
                                    "DCE.m2705": Obj(pos_long=0, pos_short=0)})
        self.assertEqual(result["account"]["balance"], 100000)
        self.assertEqual(len(result["positions"]), 1)
        self.assertEqual(result["positions"][0]["symbol"], "DCE.m2701")
        self.assertEqual(result["positions"][0]["long"], 2)
        self.assertIsNone(result["positions"][0]["open_price_long"])
    def test_split_close_snapshot_matches_order_guard(self):
        from trade_gateway import close_capacity
        account = Obj(balance=10000, available=9000)
        symbol = "SHFE.rb2701"
        pos = Obj(pos_long=8, volume_long_frozen=3, pos_long_today=5,
                  pos_long_his=3, volume_long_frozen_today=2, volume_long_frozen_his=1,
                  pos_short=4, volume_short_frozen=1, pos_short_today=1,
                  pos_short_his=3, volume_short_frozen_today=0, volume_short_frozen_his=1)
        positions = {symbol: pos}
        row = snapshot(account, positions)["positions"][0]
        self.assertTrue(row["split_close_capacity_supported"])
        for field, direction, offset, expected in (
            ("close_long_today", "SELL", "CLOSETODAY", 3),
            ("close_long_his", "SELL", "CLOSE", 2),
            ("close_short_today", "BUY", "CLOSETODAY", 1),
            ("close_short_his", "BUY", "CLOSE", 2),
        ):
            self.assertEqual(row[field], expected)
            self.assertEqual(row[field], close_capacity(positions, symbol, direction, offset))
        del pos.volume_long_frozen_today
        row = snapshot(account, positions)["positions"][0]
        self.assertIsNone(row["close_long_today"])
        self.assertEqual(row["close_long_his"], 2)

    def test_close_capacity_rejects_invalid_sdk_lot_counts(self):
        from trade_gateway import close_capacity
        symbol = "SHFE.rb2701"
        fields = dict(pos_long=8, volume_long_frozen=3, pos_long_today=5,
                      volume_long_frozen_today=2)
        for field in fields:
            for invalid in (None, True, False, -1, 2.8, float("nan"), float("inf")):
                with self.subTest(field=field, invalid=invalid):
                    positions = {symbol: Obj(**dict(fields, **{field: invalid}))}
                    self.assertIsNone(close_capacity(positions, symbol, "SELL", "CLOSETODAY"))
        self.assertEqual(close_capacity({symbol: Obj(**fields)}, symbol, "SELL", "CLOSETODAY"), 3)

    def test_invalid_position_count_never_becomes_flat_or_truncated(self):
        account = Obj(balance=10000, available=9000)
        good = Obj(pos_long=5, pos_short=0)
        for side in ("pos_long", "pos_short"):
            for invalid in (None, float("nan"), float("inf"), -1, 2.8, True, "invalid"):
                with self.subTest(side=side, invalid=invalid):
                    fields = dict(pos_long=2, pos_short=0)
                    fields[side] = invalid
                    self.assertIsNone(snapshot(account, {"DCE.m2701": good,
                                                         "DCE.m2705": Obj(**fields)}))
            fields = dict(pos_long=2, pos_short=0)
            del fields[side]
            self.assertIsNone(snapshot(account, {"DCE.m2701": Obj(**fields)}))
        self.assertEqual(snapshot(account, {"DCE.m2701": Obj(pos_long=0, pos_short=0)})["positions"], [])
        self.assertEqual(snapshot(account, {"DCE.m2701": Obj(pos_long=5, pos_short=3.0)})["positions"][0]["short"], 3)

    def test_frozen_quantity_unknown_stays_null_and_valid_count_is_integer(self):
        account = Obj(balance=10000, available=9000)
        for invalid in (None, float("nan"), float("inf"), -1, 2.8, True):
            with self.subTest(invalid=invalid):
                p = Obj(pos_long=5, pos_short=3, volume_long_frozen=invalid,
                        volume_short_frozen=2.0)
                row = snapshot(account, {"DCE.m2701": p})["positions"][0]
                self.assertIsNone(row["frozen_long"])
                self.assertEqual(row["frozen_short"], 2)
                self.assertIs(type(row["frozen_short"]), int)
        p = Obj(pos_long=5, pos_short=0, volume_long_frozen=0)
        self.assertEqual(snapshot(account, {"DCE.m2701": p})["positions"][0]["frozen_long"], 0)

    def test_invalid_data(self):
        self.assertIsNone(snapshot(Obj(balance=float("nan"), available=0), {}))
        self.assertIsNone(number(float("inf")))
        self.assertIsNone(number(None))

    def test_validate_order(self):
        order = dict(id="a"*32, symbol="CZCE.SR701", direction="BUY", offset="OPEN", quantity=1, price=5120)
        self.assertEqual(validate_order(order)[1], "CZCE.SR701")
        self.assertEqual(validate_order(dict(order, quantity=200))[4], 200)
        for patch in (dict(quantity="11"), dict(price="nan"), dict(symbol="KQ.m@CZCE.SR"), dict(offset="INVALID")):
            with self.assertRaises(ValueError):
                validate_order(dict(order, **patch))

class ClosedProfitTests(unittest.TestCase):
    def test_partial_and_full_close(self):
        from trade_gateway import close_profit_points
        p = {"symbol": "CZCE.SR701", "long": 3, "open_price_long": 10}
        q = {"symbol": "CZCE.SR701", "long": 2, "open_price_long": 11}
        f = {"symbol": p["symbol"], "direction": "SELL", "offset": "CLOSE", "quantity": 1, "price": 18}
        self.assertEqual(close_profit_points([p], [q], [f]), [(f, 10)])
        f = dict(f, quantity=3)
        self.assertEqual(close_profit_points([p], [], [f]), [(f, 24)])
        self.assertEqual(close_profit_points([p], [q], [f]), [])
        self.assertEqual(close_profit_points([p], [], [f, f]), [])

    def test_short_and_missing_cost(self):
        from trade_gateway import close_profit_points
        p = {"symbol": "DCE.m2701", "short": 2, "open_price_short": 20}
        f = {"symbol": p["symbol"], "direction": "BUY", "offset": "CLOSE", "quantity": 2, "price": 15}
        self.assertEqual(close_profit_points([p], [], [f]), [(f, 10)])
        self.assertEqual(close_profit_points([], [], [f]), [])
        self.assertEqual(close_profit_points([dict(p, open_price_short=None)], [], [f]), [])

    def test_invalid_position_snapshot_breaks_profit_baseline(self):
        from trade_gateway import ClosedProfitTracker
        from unittest.mock import Mock
        ledger = Mock()
        ledger.closed_profit.return_value = None
        api = Mock()
        tracker = ClosedProfitTracker(ledger, "test")
        account = Obj(balance=10000, available=9000)
        symbol = "CZCE.SR701"
        original = Obj(pos_long=3, pos_short=0, open_price_long=10)
        tracker.update(api, snapshot(account, {symbol: original}))
        self.assertIsNotNone(tracker.previous)
        invalid = snapshot(account, {symbol: Obj(pos_long=float("nan"), pos_short=0)})
        self.assertIsNone(invalid)
        tracker.update(api, invalid)
        self.assertIsNone(tracker.previous)
        self.assertEqual(tracker.pending, {})
        fill = Obj(order_id="o", exchange_id="CZCE", instrument_id="SR701",
                   direction="SELL", offset="CLOSE", price=18, volume=3, trade_date_time=1)
        recovered = snapshot(account, {}, fills={"f": fill})
        tracker.update(api, recovered)
        self.assertNotIn("calculated_close_profit", recovered["fills"][0])
        ledger.save_closed_profit.assert_not_called()
        api.create_task.assert_not_called()

    def test_persistence_and_account_isolation(self):
        import tempfile, os
        from trade_gateway import OrderIntentLedger
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "ledger.sqlite3")
            ledger = OrderIntentLedger(path)
            ledger.save_closed_profit("a", "fill", 12.5)
            ledger.save_closed_profit("a", "fill", 99)
            self.assertEqual(OrderIntentLedger(path).closed_profit("a", "fill"), 12.5)
            self.assertIsNone(ledger.closed_profit("b", "fill"))

class FillCommissionTests(unittest.TestCase):
    def test_explicit_fee_only(self):
        from trade_gateway import fill_row
        base = dict(order_id="o", exchange_id="CZCE", instrument_id="MA701",
                    direction="SELL", offset="OPEN", price=3126, volume=1, trade_date_time=1)
        self.assertIsNone(fill_row("f", Obj(**base))["commission"])
        self.assertEqual(fill_row("f", Obj(**base, commission=0))["commission"], 0)
        self.assertEqual(fill_row("f", Obj(**base, commission=3.17))["commission"], 3.17)
        self.assertIsNone(fill_row("f", Obj(**base, commission=float("nan")))["commission"])

if __name__ == "__main__":
    unittest.main()
