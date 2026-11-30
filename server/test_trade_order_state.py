"""Offline tests for order-state normalization; no live trading."""
import unittest
from types import SimpleNamespace
from trade_gateway import order_row, snapshot, order_state

class OrderTests(unittest.TestCase):
    def test_sdk_fields(self):
        for status, qty, left, dead, error, expected in [
            ("ALIVE", 1, 1, None, None, "ALIVE"),
            ("ALIVE", 3, 1, False, False, "PARTIAL"),
            ("FINISHED", 1, 0, True, False, "FILLED"),
            ("FINISHED", 1, 1, True, None, "FINISHED"),
            ("FINISHED", 3, 1, True, False, "FINISHED"),
            ("FINISHED", 1, 1, True, True, "REJECTED"),
            ("ALIVE", 2, 2, False, True, "REJECTED"),
            ("ALIVE", 2, 0, True, None, "FILLED"),
            ("ALIVE", 2, 1, True, None, "FINISHED"),
            ("ALIVE", 2, -1, None, None, "UNKNOWN"),
            ("ALIVE", 2, 3, None, None, "UNKNOWN"),
        ]:
            self.assertEqual(order_state(status, qty, left, is_dead=dead, is_error=error), expected)

    def test_messages_do_not_invent_cancel_cause(self):
        for msg in ("", "撤单成功", "撤单失败", "资金不足"):
            o = SimpleNamespace(exchange_id="CZCE", instrument_id="MA701",
                direction="BUY", offset="OPEN", limit_price=3155,
                volume_orign=1, volume_left=1, status="FINISHED",
                last_msg=msg, time_condition="GFD", exchange_order_id="X")
            row = order_row("test", o)
            self.assertEqual(row["display_state"], "FINISHED")
            self.assertEqual(row["status"], "FINISHED")
            self.assertEqual(row["remaining"], 1)
            self.assertEqual(row["message"], msg)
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
        self.assertEqual(rows[0]["display_state"], "FINISHED")

if __name__ == "__main__":
    unittest.main()
