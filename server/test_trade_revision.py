"""Offline transport tests. The SDK session is never started."""
from types import SimpleNamespace
import threading
import time
import unittest
from unittest.mock import Mock, patch

import trade_gateway as g


class RevisionTests(unittest.TestCase):
    def setUp(self):
        with patch.object(threading.Thread, "start"):
            self.session = g.Session("offline", "offline")
        self.session.data = {"positions": [{"symbol": "SHFE.al2701", "short": 1}]}
        self.session.revision = 1

    def read(self, revision, entered=None):
        session = self.session
        handler = SimpleNamespace(
            path=g.PREFIX + "snapshot", authorized=lambda: True, reply=Mock(),
            headers={"X-Qihui-After-Revision": revision, "Authorization": "Bearer " + session.token})
        if entered:
            entered.set()
        g.Handler.handle_request(handler, "GET")
        return handler.reply.call_args.args

    def test_changed_revision_returns_without_wait(self):
        with patch.object(g, "SESSION", self.session):
            code, body = self.read("0")
        self.assertEqual(code, 200)
        self.assertEqual(body["snapshot"]["snapshot_revision"], 1)
        self.assertLess(body["snapshot"]["server_wait_ms"], 500)

    def test_waiting_readers_wake_together_on_authoritative_flat_position(self):
        session = self.session
        results = []
        with patch.object(g, "SESSION", session):
            readers = [threading.Thread(target=lambda: results.append(self.read("1"))) for _ in range(4)]
            for worker in readers:
                worker.start()
            time.sleep(0.05)
            with session.data_lock:
                session.data = {"positions": []}
                session.revision = 2
                session.data_lock.notify_all()
            for worker in readers:
                worker.join(1)
        self.assertEqual(len(results), 4)
        for code, reply in results:
            self.assertEqual(code, 200)
            self.assertEqual(reply["snapshot"]["positions"], [])
            self.assertEqual(reply["snapshot"]["snapshot_revision"], 2)

    def test_wait_rechecks_rotated_token(self):
        session = self.session
        entered = threading.Event()
        result = []
        with patch.object(g, "SESSION", session):
            worker = threading.Thread(target=lambda: result.append(self.read("1", entered)))
            worker.start()
            self.assertTrue(entered.wait(1))
            with session.data_lock:
                session.token = "rotated"
                session.revision = 2
                session.data_lock.notify_all()
            worker.join(1)
        self.assertEqual(result, [(401,)])

    def test_invalid_revision(self):
        with patch.object(g, "SESSION", self.session):
            self.assertEqual(self.read("-1"), (400,))

    def test_option_and_future_exact_sdk_payload(self):
        session = self.session
        for i, symbol in enumerate(("DCE.y2701-P-8500", "DCE.y2701-C-8700", "SHFE.al2701")):
            for j, (direction, offset) in enumerate((("BUY", "OPEN"), ("SELL", "OPEN"), ("BUY", "CLOSE"), ("SELL", "CLOSE"))):
                oid = f"{i*4+j:032x}"
                body = dict(id=oid, symbol=symbol, direction=direction, offset=offset, quantity=2, price=57.0)
                payload = g.validate_order(body)
                api = Mock()
                with patch.object(g, "ORDER_LEDGER", None):
                    self.assertEqual(session.submit_order(api, {}, payload), 200)
                    self.assertEqual(session.submit_order(api, {}, payload), 200)
                api.insert_order.assert_called_once_with(symbol=symbol, direction=direction, offset=offset,
                                                         volume=2, limit_price=57.0, order_id=oid)
