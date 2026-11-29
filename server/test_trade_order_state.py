"""Offline tests for order-state normalization; no live trading."""
import unittest
from types import SimpleNamespace
from trade_gateway import order_row, snapshot, order_state

class OrderTests(unittest.TestCase):
    def test_states(self):
        for status, qty, left, msg, error, exchange_id, expected in [
            ("ALIVE", 1, 1, "", False, "", "ALIVE"),
            ("ALIVE", 3, 1, "", False, "X", "PARTIAL"),
            ("FINISHED", 1, 0, "", False, "X", "FILLED"),
            ("FINISHED", 1, 1, "撤单成功", False, "X", "CANCELED"),
            ("FINISHED", 3, 1, "撤单成功", False, "X", "PARTIAL_CANCELED"),
            ("FINISHED", 1, 1, "资金不足", True, "", "REJECTED"),
            ("FINISHED", 1, 1, "撤单失败", False, "X", "FINISHED"),
            ("FINISHED", 1, 1, "", None, "", "FINISHED"),
            ("FINISHED", 1, 1, "", False, "X", "FINISHED"),
        ]:
            self.assertEqual(order_state(status, qty, left, msg, error, exchange_id), expected)
    def test_sdk_terminal_flags(self):
        self.assertEqual(order_state("ALIVE", 2, 0, "", None, "", is_dead=True), "FILLED")
        self.assertEqual(order_state("ALIVE", 2, 1, "撤单成功", False, "X", is_dead=True), "PARTIAL_CANCELED")
        self.assertEqual(order_state("ALIVE", 2, 2, "资金不足", True, "", is_dead=True), "REJECTED")
        self.assertEqual(order_state("ALIVE", 2, 2, "", False, "X", is_dead=True), "FINISHED")
        self.assertEqual(order_state("FINISHED", 2, 1, "", True, "X"), "FINISHED")
        self.assertEqual(order_state("ALIVE", 2, -1, "", False, "X"), "UNKNOWN")
        self.assertEqual(order_state("ALIVE", 2, 3, "", False, "X"), "UNKNOWN")
        self.assertEqual(order_state("ALIVE", 2, 2, "", None, "", is_online=True), "ALIVE")

    def test_simulation_accepted_day_order_canceled_remainder(self):
        def classify(status="FINISHED", qty=1, left=1, msg="", error=None,
                     exchange_id="X", simulation=True, time_condition="GFD",
                     online=None):
            return order_state(status, qty, left, msg, error, exchange_id,
                               simulation=simulation, time_condition=time_condition,
                               is_online=online)
        self.assertEqual(classify(), "CANCELED")
        self.assertEqual(classify(error=False), "CANCELED")
        self.assertEqual(classify(qty=3, left=1), "PARTIAL_CANCELED")
        self.assertEqual(classify(left=0), "FILLED")
        self.assertEqual(classify(status="ALIVE"), "ALIVE")
        self.assertEqual(classify(error=True), "REJECTED")
        self.assertEqual(classify(msg="撤单失败"), "FINISHED")
        self.assertEqual(classify(msg="资金不足"), "FINISHED")
        self.assertEqual(classify(exchange_id=""), "FINISHED")
        self.assertEqual(classify(simulation=False), "FINISHED")
        self.assertEqual(classify(time_condition=None), "FINISHED")
        self.assertEqual(classify(time_condition="IOC"), "FINISHED")
        self.assertEqual(classify(online=True), "FINISHED")
        self.assertEqual(classify(left=2), "UNKNOWN")

    def test_reported_simulation_order_rows(self):
        from unittest.mock import patch
        with patch("trade_gateway.TRADE_MODE", "simulation"):
            for instrument, price, offset in (("MA701", 3155, "OPEN"),
                                               ("PR701", 7750, "CLOSE")):
                o = SimpleNamespace(exchange_id="CZCE", instrument_id=instrument,
                    direction="BUY", offset=offset, limit_price=price,
                    volume_orign=1, volume_left=1, status="FINISHED",
                    last_msg="", time_condition="GFD", exchange_order_id="X")
                row = order_row("test", o)
                self.assertEqual(row["display_state"], "CANCELED")
                self.assertEqual(row["status"], "FINISHED")
                self.assertEqual(row["remaining"], 1)
                self.assertIsNone(row["is_error"])

    def test_external_cancel_included_and_sorted(self):
        def order(price, ns):
            return SimpleNamespace(exchange_id="DCE", instrument_id="p2701", direction="SELL",
                offset="OPEN", limit_price=price, volume_orign=1, volume_left=1,
                status="FINISHED", last_msg="撤单成功", insert_date_time=ns,
                is_error=False, exchange_order_id="X")
        account = SimpleNamespace(balance=1, available=1)
        rows = snapshot(account, {}, {"older": order(8266, 100), "external": order(8278, 200)})["orders"]
        self.assertEqual([x["id"] for x in rows], ["external", "older"])
        self.assertEqual(rows[0]["price"], 8278)
        self.assertEqual(rows[0]["display_state"], "CANCELED")

if __name__ == "__main__":
    unittest.main()
