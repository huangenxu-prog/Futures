"""Read-only acceptance of the minimal production simulation state patch.

No SDK connection, service restart, live orders, or production file writes.
Only the exact deployed source and the reviewed order_state/order_row block
are accepted. Candidate bytes are built in memory for a later authorized deployment.
"""
import ast
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import types
import unittest

SOURCE = Path("/root/tq_test/server/trade_gateway.py")
EXPECTED = "d04b4c71c898025d6dc8de31df6ea1aee7318e6a63785b83d8a876b09c89894c"
OLD = "def order_state(status, quantity, remaining, message, is_error, exchange_order_id,\n                *, is_dead=None, is_online=None):\n    # SDK certainty flags are tri-state: None is not evidence of success.\n    if quantity <= 0 or remaining < 0 or remaining > quantity:\n        return \"UNKNOWN\"\n    if is_dead is not True and status == \"ALIVE\":\n        return \"PARTIAL\" if 0 < remaining < quantity else \"ALIVE\"\n    if status != \"FINISHED\" and is_dead is not True:\n        return \"UNKNOWN\"\n    if remaining == 0:\n        return \"FILLED\"\n    if is_error is True:\n        return \"REJECTED\" if remaining == quantity else \"FINISHED\"\n    # An explicit SDK terminal flag proves completion, not its cause.\n    # Keep unknown causes distinct from successful cancellation.\n    if any(x in message for x in (\"撤单失败\", \"撤单拒绝\", \"撤单错误\", \"无法撤单\", \"不能撤单\")):\n        return \"FINISHED\"\n    if is_error is not True and any(x in message for x in\n            (\"已撤\", \"撤单成功\", \"撤单完成\", \"撤单已完成\", \"撤销成功\", \"已撤销\", \"部成部撤\", \"全部撤单\")):\n        return \"PARTIAL_CANCELED\" if remaining < quantity else \"CANCELED\"\n    return \"FINISHED\"\n\ndef order_row(oid, o):\n    message = str(o.last_msg or \"\")\n    is_error = getattr(o, \"is_error\", None)\n    exchange_order_id = str(getattr(o, \"exchange_order_id\", \"\") or \"\")\n    is_dead = getattr(o, \"is_dead\", None)\n    is_online = getattr(o, \"is_online\", None)\n    return {\"id\": oid, \"symbol\": str(o.exchange_id) + \".\" + str(o.instrument_id),\n            \"direction\": str(o.direction), \"offset\": str(o.offset),\n            \"price\": number(o.limit_price), \"quantity\": int(o.volume_orign),\n            \"remaining\": int(o.volume_left), \"status\": str(o.status),\n            \"trade_price\": number(getattr(o, \"trade_price\", None)),\n            \"message\": message[:200], \"time_ns\": int(getattr(o, \"insert_date_time\", 0) or 0),\n            \"exchange_order_id\": exchange_order_id,\n            \"is_error\": is_error if isinstance(is_error, bool) else None,\n            \"is_dead\": is_dead if isinstance(is_dead, bool) else None,\n            \"is_online\": is_online if isinstance(is_online, bool) else None,\n            \"display_state\": order_state(str(o.status), int(o.volume_orign), int(o.volume_left), message, is_error, exchange_order_id, is_dead=is_dead, is_online=is_online)}\n\n"
NEW = "def order_state(status, quantity, remaining, message, is_error, exchange_order_id,\n                *, is_dead=None, is_online=None, simulation=False, time_condition=None):\n    # SDK certainty flags are tri-state: None is not evidence of success.\n    if quantity <= 0 or remaining < 0 or remaining > quantity:\n        return \"UNKNOWN\"\n    if is_dead is not True and status == \"ALIVE\":\n        return \"PARTIAL\" if 0 < remaining < quantity else \"ALIVE\"\n    if status != \"FINISHED\" and is_dead is not True:\n        return \"UNKNOWN\"\n    if remaining == 0:\n        return \"FILLED\"\n    if is_error is True:\n        return \"REJECTED\" if remaining == quantity else \"FINISHED\"\n    # An explicit SDK terminal flag proves completion, not its cause.\n    # Keep unknown causes distinct from successful cancellation.\n    if any(x in message for x in (\"撤单失败\", \"撤单拒绝\", \"撤单错误\", \"无法撤单\", \"不能撤单\")):\n        return \"FINISHED\"\n    if is_error is not True and any(x in message for x in\n            (\"已撤\", \"撤单成功\", \"撤单完成\", \"撤单已完成\", \"撤销成功\", \"已撤销\", \"部成部撤\", \"全部撤单\")):\n        return \"PARTIAL_CANCELED\" if remaining < quantity else \"CANCELED\"\n    # TqKq may report an accepted day order with a canceled remainder as\n    # FINISHED without last_msg or certainty flags. Both observed orders\n    # were shown as canceled in the official client. This describes the\n    # canceled remainder, not proof of who initiated cancellation.\n    if (simulation and status == \"FINISHED\" and remaining > 0\n            and time_condition == \"GFD\" and isinstance(exchange_order_id, str)\n            and exchange_order_id.strip() and not message.strip()\n            and is_error is not True and is_online is not True):\n        return \"PARTIAL_CANCELED\" if remaining < quantity else \"CANCELED\"\n    return \"FINISHED\"\n\ndef order_row(oid, o):\n    message = str(o.last_msg or \"\")\n    is_error = getattr(o, \"is_error\", None)\n    exchange_order_id = str(getattr(o, \"exchange_order_id\", \"\") or \"\")\n    is_dead = getattr(o, \"is_dead\", None)\n    is_online = getattr(o, \"is_online\", None)\n    return {\"id\": oid, \"symbol\": str(o.exchange_id) + \".\" + str(o.instrument_id),\n            \"direction\": str(o.direction), \"offset\": str(o.offset),\n            \"price\": number(o.limit_price), \"quantity\": int(o.volume_orign),\n            \"remaining\": int(o.volume_left), \"status\": str(o.status),\n            \"trade_price\": number(getattr(o, \"trade_price\", None)),\n            \"message\": message[:200], \"time_ns\": int(getattr(o, \"insert_date_time\", 0) or 0),\n            \"exchange_order_id\": exchange_order_id,\n            \"is_error\": is_error if isinstance(is_error, bool) else None,\n            \"is_dead\": is_dead if isinstance(is_dead, bool) else None,\n            \"is_online\": is_online if isinstance(is_online, bool) else None,\n            \"display_state\": order_state(str(o.status), int(o.volume_orign), int(o.volume_left), message, is_error, exchange_order_id, is_dead=is_dead, is_online=is_online,\n                                         simulation=TRADE_MODE == \"simulation\",\n                                         time_condition=getattr(o, \"time_condition\", None))}\n\n"
TEST_SOURCE = "\"\"\"Offline tests for order-state normalization; no live trading.\"\"\"\nimport unittest\nfrom types import SimpleNamespace\nfrom trade_gateway import order_row, snapshot, order_state\n\nclass OrderTests(unittest.TestCase):\n    def test_states(self):\n        for status, qty, left, msg, error, exchange_id, expected in [\n            (\"ALIVE\", 1, 1, \"\", False, \"\", \"ALIVE\"),\n            (\"ALIVE\", 3, 1, \"\", False, \"X\", \"PARTIAL\"),\n            (\"FINISHED\", 1, 0, \"\", False, \"X\", \"FILLED\"),\n            (\"FINISHED\", 1, 1, \"撤单成功\", False, \"X\", \"CANCELED\"),\n            (\"FINISHED\", 3, 1, \"撤单成功\", False, \"X\", \"PARTIAL_CANCELED\"),\n            (\"FINISHED\", 1, 1, \"资金不足\", True, \"\", \"REJECTED\"),\n            (\"FINISHED\", 1, 1, \"撤单失败\", False, \"X\", \"FINISHED\"),\n            (\"FINISHED\", 1, 1, \"\", None, \"\", \"FINISHED\"),\n            (\"FINISHED\", 1, 1, \"\", False, \"X\", \"FINISHED\"),\n        ]:\n            self.assertEqual(order_state(status, qty, left, msg, error, exchange_id), expected)\n    def test_sdk_terminal_flags(self):\n        self.assertEqual(order_state(\"ALIVE\", 2, 0, \"\", None, \"\", is_dead=True), \"FILLED\")\n        self.assertEqual(order_state(\"ALIVE\", 2, 1, \"撤单成功\", False, \"X\", is_dead=True), \"PARTIAL_CANCELED\")\n        self.assertEqual(order_state(\"ALIVE\", 2, 2, \"资金不足\", True, \"\", is_dead=True), \"REJECTED\")\n        self.assertEqual(order_state(\"ALIVE\", 2, 2, \"\", False, \"X\", is_dead=True), \"FINISHED\")\n        self.assertEqual(order_state(\"FINISHED\", 2, 1, \"\", True, \"X\"), \"FINISHED\")\n        self.assertEqual(order_state(\"ALIVE\", 2, -1, \"\", False, \"X\"), \"UNKNOWN\")\n        self.assertEqual(order_state(\"ALIVE\", 2, 3, \"\", False, \"X\"), \"UNKNOWN\")\n        self.assertEqual(order_state(\"ALIVE\", 2, 2, \"\", None, \"\", is_online=True), \"ALIVE\")\n\n    def test_simulation_accepted_day_order_canceled_remainder(self):\n        def classify(status=\"FINISHED\", qty=1, left=1, msg=\"\", error=None,\n                     exchange_id=\"X\", simulation=True, time_condition=\"GFD\",\n                     online=None):\n            return order_state(status, qty, left, msg, error, exchange_id,\n                               simulation=simulation, time_condition=time_condition,\n                               is_online=online)\n        self.assertEqual(classify(), \"CANCELED\")\n        self.assertEqual(classify(error=False), \"CANCELED\")\n        self.assertEqual(classify(qty=3, left=1), \"PARTIAL_CANCELED\")\n        self.assertEqual(classify(left=0), \"FILLED\")\n        self.assertEqual(classify(status=\"ALIVE\"), \"ALIVE\")\n        self.assertEqual(classify(error=True), \"REJECTED\")\n        self.assertEqual(classify(msg=\"撤单失败\"), \"FINISHED\")\n        self.assertEqual(classify(msg=\"资金不足\"), \"FINISHED\")\n        self.assertEqual(classify(exchange_id=\"\"), \"FINISHED\")\n        self.assertEqual(classify(simulation=False), \"FINISHED\")\n        self.assertEqual(classify(time_condition=None), \"FINISHED\")\n        self.assertEqual(classify(time_condition=\"IOC\"), \"FINISHED\")\n        self.assertEqual(classify(online=True), \"FINISHED\")\n        self.assertEqual(classify(left=2), \"UNKNOWN\")\n\n    def test_reported_simulation_order_rows(self):\n        from unittest.mock import patch\n        with patch(\"trade_gateway.TRADE_MODE\", \"simulation\"):\n            for instrument, price, offset in ((\"MA701\", 3155, \"OPEN\"),\n                                               (\"PR701\", 7750, \"CLOSE\")):\n                o = SimpleNamespace(exchange_id=\"CZCE\", instrument_id=instrument,\n                    direction=\"BUY\", offset=offset, limit_price=price,\n                    volume_orign=1, volume_left=1, status=\"FINISHED\",\n                    last_msg=\"\", time_condition=\"GFD\", exchange_order_id=\"X\")\n                row = order_row(\"test\", o)\n                self.assertEqual(row[\"display_state\"], \"CANCELED\")\n                self.assertEqual(row[\"status\"], \"FINISHED\")\n                self.assertEqual(row[\"remaining\"], 1)\n                self.assertIsNone(row[\"is_error\"])\n\n    def test_external_cancel_included_and_sorted(self):\n        def order(price, ns):\n            return SimpleNamespace(exchange_id=\"DCE\", instrument_id=\"p2701\", direction=\"SELL\",\n                offset=\"OPEN\", limit_price=price, volume_orign=1, volume_left=1,\n                status=\"FINISHED\", last_msg=\"撤单成功\", insert_date_time=ns,\n                is_error=False, exchange_order_id=\"X\")\n        account = SimpleNamespace(balance=1, available=1)\n        rows = snapshot(account, {}, {\"older\": order(8266, 100), \"external\": order(8278, 200)})[\"orders\"]\n        self.assertEqual([x[\"id\"] for x in rows], [\"external\", \"older\"])\n        self.assertEqual(rows[0][\"price\"], 8278)\n        self.assertEqual(rows[0][\"display_state\"], \"CANCELED\")\n\nif __name__ == \"__main__\":\n    unittest.main()\n"

def main():
    pid = int(subprocess.check_output(
        ["systemctl", "show", "qihui-trade.service", "-p", "MainPID", "--value"],
        text=True).strip())
    if pid <= 0:
        raise RuntimeError("trade_not_running")
    env = Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
    mode = next((x.split(b"=", 1)[1] for x in env
                 if x.startswith(b"QIHUI_TRADE_MODE=")), b"simulation")
    del env
    if mode != b"simulation":
        raise RuntimeError("not_simulation")
    raw = SOURCE.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    print("SOURCE", digest, flush=True)
    if digest != EXPECTED:
        raise RuntimeError("source_fingerprint_mismatch")
    original = raw.decode("utf-8")
    if original.count(OLD) != 1:
        raise RuntimeError("nonunique_patch_anchor")
    candidate = original.replace(OLD, NEW, 1)
    compile(candidate, "trade_gateway_candidate.py", "exec")
    # Ensure every AST node other than these two functions is unchanged.
    def unchanged(text):
        return [ast.dump(n, include_attributes=False) for n in ast.parse(text).body
                if not (isinstance(n, ast.FunctionDef)
                        and n.name in ("order_state", "order_row"))]
    if unchanged(original) != unchanged(candidate):
        raise RuntimeError("unexpected_ast_change")
    # Import under a non-main module name; no SDK session or DB is started.
    module = types.ModuleType("trade_gateway")
    module.__file__ = str(SOURCE)
    sys.modules["trade_gateway"] = module
    exec(compile(candidate, str(SOURCE), "exec"), module.__dict__)
    module.TRADE_MODE = "simulation"
    test_module = types.ModuleType("cancel_state_tests")
    exec(compile(TEST_SOURCE, "cancel_state_tests.py", "exec"), test_module.__dict__)
    suite = unittest.defaultTestLoader.loadTestsFromModule(test_module)
    result = unittest.TextTestRunner(stream=sys.stdout, verbosity=2).run(suite)
    if not result.wasSuccessful():
        raise RuntimeError("offline_tests_failed")
    print("CANDIDATE", hashlib.sha256(candidate.encode("utf-8")).hexdigest(), flush=True)
    print("AUDIT_OK", json.dumps({"tests": result.testsRun,
          "pid": pid, "mode": "simulation", "changed_functions": ["order_state", "order_row"],
          "production_written": False, "service_restarted": False}), flush=True)

if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print("ERROR", type(exc).__name__, flush=True)
        raise SystemExit(1)
