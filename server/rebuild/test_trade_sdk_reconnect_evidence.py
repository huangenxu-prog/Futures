"""Offline evidence for TqSdk 3.10.6 incident 2026-12-18; no account or socket.

SDK internals below are test fixtures only, not production integration APIs.
"""
import asyncio
from types import SimpleNamespace as NS

from tqsdk import TqApi, __version__
from tqsdk.connect import TdReconnectHandler
from tqsdk.diff import _merge_diff
from tqsdk.entity import Entity
from tqsdk.objs import Order

from server.rebuild.live_cutover import client_v1, trade_gateway as gateway


def test_native_async_order_placeholder_does_not_prove_send_or_broker_ack():
    assert __version__ == "3.10.6"

    class OfflineSDK:
        insert_order = TqApi.insert_order
        _insert_order_async = TqApi._insert_order_async

        def __init__(self):
            self._loop = asyncio.get_running_loop()
            self._account = NS(_check_valid=lambda _: object(), _is_stock_type=lambda _: False)
            self._auth = NS(_has_td_grants=lambda _: None)
            self._data = {"quotes": {"CZCE.MA703": NS(ins_class="FUTURE")}}
            self.gate, self.orders, self.packets, self.tasks = asyncio.Event(), {}, [], []

        def get_order(self, oid, account=None):
            return self.orders.setdefault(oid, Order(self))

        def create_task(self, coro, _caller_api=False):
            task = self._loop.create_task(coro)
            self.tasks.append(task)
            return task

        async def _ensure_symbol_async(self, symbol):
            await self.gate.wait()

        def _get_insert_order_future_pack(self, symbol, direction, offset, volume,
                                          limit_price, advanced, order_id, account, **kwargs):
            return dict(aid="insert_order", order_id=order_id, limit_price=limit_price)

        def _send_pack(self, pack):
            self.packets.append(pack)  # offline capture, never a network send

    async def probe():
        api = OfflineSDK()
        session = object.__new__(gateway.Session)
        session.mode = "live"  # only permits the fake SDK invocation
        oid = "offline-unconfirmed"
        assert session.submit_order(api, api.orders, (oid, "CZCE.MA703", "BUY", "CLOSE", 1, 3240.0)) == 200
        assert not api.packets
        before = client_v1.project_order(gateway.order_row(oid, api.orders[oid]))
        api.gate.set()
        await asyncio.gather(*api.tasks)
        assert api.packets == [dict(aid="insert_order", order_id=oid, limit_price=3240.0)]
        after = client_v1.project_order(gateway.order_row(oid, api.orders[oid]))
        for row in (before, after):
            assert row["price"] is None and row["state_text"] == "待确认"
            assert row["is_online"] is None and row["potentiallyOpen"]
            assert not row["feedback_notice"]  # no false broker acknowledgement

    asyncio.run(probe())


def test_native_reconnect_preserves_unconfirmed_order_but_does_not_replay_it():
    assert __version__ == "3.10.6"
    # Native handler with synthetic input: it may reconcile positions, but
    # absence in a reconnect frame is not proof that an order cannot fill.
    handler = TdReconnectHandler(NS())
    oid = "offline-unconfirmed"
    handler._record_lower_data({"aid": "req_login", "username": "fixture"})
    handler._record_lower_data({"aid": "insert_order", "order_id": oid})
    handler._record_lower_data({"aid": "cancel_order", "order_id": oid})
    assert set(handler._resend_request) == {"req_login"}

    handler._pos_symbols = {"fixture": {"CZCE.MA703"}}
    old = Entity()
    old._instance_entity([])
    _merge_diff(old, {"trade": {"fixture": {"positions": {"CZCE.MA703": {"pos_short": 1}},
                "orders": {oid: {"status": "ALIVE", "volume_orign": 1, "volume_left": 1}}}}}, {}, False)
    fresh = {"trade": {"fixture": {"trade_more_data": False, "positions": {}, "orders": {}}}}
    handler._pending_diffs = [fresh]
    _merge_diff(handler._data, fresh, {}, False)
    assert handler._is_all_received()
    for diff in handler._pending_diffs:
        _merge_diff(old, diff, {}, False)
    assert "CZCE.MA703" not in old["trade"]["fixture"]["positions"]
    assert oid in old["trade"]["fixture"]["orders"]
