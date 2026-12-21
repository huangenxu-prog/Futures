
"""Single-owner Galaxy live trading gateway; official SDK is the account and order authority."""
import asyncio
import hmac
from . import client_v1
from .margin_preview import MarginPreview
import hashlib
import json
import math
import operator
import logging
from logging.handlers import RotatingFileHandler, QueueHandler, QueueListener
import queue
import re
import os
import secrets
import signal
import threading
import time
import traceback
from datetime import date, datetime, timezone, timedelta
from collections.abc import Mapping

PREFIX = "/v1/trade/"
LOCK = threading.Lock()
IDLE = threading.Condition(LOCK)
MAINTENANCE = threading.Event()
SESSION = None
TRADE_MODE = "live"


def bank_transfer_capability(api, account):
    """Inspect the current SDK account only; never send a query or transfer packet."""
    result = {"transfer_enabled": False, "status": "sdk_account_data_unavailable",
              "banks_present": False, "transfers_present": False,
              "bank_count": None, "transfer_count": None}
    try:
        key = api._account._get_account_key(account)
        trade = api._data.get("trade")
        row = trade.get(key) if isinstance(trade, Mapping) else None
        if not isinstance(row, Mapping):
            return result
        for field, count in (("banks","bank_count"),("transfers","transfer_count")):
            value = row.get(field)
            if isinstance(value, Mapping):
                result[field+"_present"] = True
                result[count] = len(value)
        result["status"] = ("read_path_observed" if result["banks_present"] or
                            result["transfers_present"] else "bank_data_not_observed")
        return result
    except Exception:
        return result


def make_account(mode, broker_account, broker_password):
    if mode != "live":
        raise ValueError("unsupported trade mode")
    from tqsdk import TqAccount
    return TqAccount("Y银河期货", broker_account, broker_password)

AUDIT = logging.getLogger("qihui.trade.audit")
AUDIT.propagate = False
AUDIT.addHandler(logging.NullHandler())
AUDIT_LISTENER = None
AUDIT_FILE = None


def close_audit():
    global AUDIT_LISTENER,AUDIT_FILE
    AUDIT.handlers[:] = [logging.NullHandler()]
    if AUDIT_LISTENER is not None:
        AUDIT_LISTENER.stop()
        AUDIT_LISTENER = None
    if AUDIT_FILE is not None:
        AUDIT_FILE.close()
        AUDIT_FILE = None


def configure_audit(path):
    global AUDIT_LISTENER,AUDIT_FILE
    close_audit()
    # The installer already provides a private, mode-0700 working directory.
    fd = os.open(path, os.O_APPEND | os.O_CREAT | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
    try:
        os.fchmod(fd, 0o600)
    finally:
        os.close(fd)
    handler = RotatingFileHandler(path, maxBytes=2_000_000, backupCount=3, encoding="utf-8")
    handler.setFormatter(logging.Formatter("%(message)s"))
    records=queue.SimpleQueue()
    AUDIT_FILE=handler
    AUDIT_LISTENER=QueueListener(records,handler)
    AUDIT_LISTENER.start()
    AUDIT.handlers[:] = [QueueHandler(records)]
    AUDIT.setLevel(logging.INFO)


def audit(event, **fields):
    # Only explicitly selected metadata; never raw request/exception messages.
    try:
        if "id" in fields and not re.fullmatch(r"[A-Za-z0-9._-]{1,128}", fields["id"]):
            fields["id"] = hashlib.sha256(fields["id"].encode("utf-8")).hexdigest()
        AUDIT.info(json.dumps(dict(event=event, time_ns=time.time_ns(), **fields),
                              ensure_ascii=False, allow_nan=False))
    except Exception:
        pass


def equal(a, b):
    return hmac.compare_digest(a.encode("utf-8"), b.encode("utf-8"))

def number(v):
    if isinstance(v, bool):
        return None
    try:
        v = float(v)
        return v if math.isfinite(v) else None
    except (TypeError, ValueError, OverflowError):
        return None

def position_count(raw):
    """An SDK lot count is a nonnegative integer, never a boolean."""
    if isinstance(raw, bool):
        return None
    value = number(raw)
    if value is None or value < 0 or not value.is_integer():
        return None
    return int(value)

def order_state(status, quantity, remaining, message, is_error, *, is_dead=None):
    # SDK certainty flags are tri-state: None is not evidence of success.
    if quantity <= 0 or remaining < 0 or remaining > quantity:
        return "UNKNOWN"
    # A positive SDK error flag is stronger than a transient ALIVE status
    # when no fills exist. Contradictory partial/zero remainder without a
    # terminal report must not generate a working or filled notification.
    if is_error is True and remaining == quantity:
        return "REJECTED"
    if is_dead is not True and status == "ALIVE":
        if remaining == 0 or is_error is True:
            return "UNKNOWN"
        return "PARTIAL" if remaining < quantity else "ALIVE"
    if status != "FINISHED" and is_dead is not True:
        return "UNKNOWN"
    if remaining == 0:
        return "FILLED"
    if is_error is True:
        return "REJECTED" if remaining == quantity else "FINISHED"
    # An explicit SDK terminal flag proves completion, not its cause.
    # Keep unknown causes distinct from successful cancellation.
    if any(x in message for x in ("撤单失败", "撤单拒绝", "撤单错误", "无法撤单", "不能撤单")):
        return "FINISHED"
    if is_error is not True and any(x in message for x in
            ("已撤", "撤单成功", "撤单完成", "撤单已完成", "撤销成功", "已撤销", "部成部撤", "全部撤单")):
        return "PARTIAL_CANCELED" if remaining < quantity else "CANCELED"
    return "FINISHED"

def command_batch(commands):
    """Drain the queued-at-entry batch, preserving FIFO within each class.

    User mutations run before display-only ticket/quote work. No commands are
    dropped or preempted; an already executing SDK operation is not interrupted.
    """
    batch = []
    for _ in range(commands.qsize()):
        try:
            batch.append(commands.get_nowait())
        except queue.Empty:
            break
    return sorted(batch, key=lambda command: command[0] not in ("order", "cancel"))


def timestamp_ns(value):
    # Preserve nanosecond precision; never round through a floating point value.
    if isinstance(value, bool):
        raise ValueError("invalid timestamp")
    stamp = operator.index(value)
    if not 0 <= stamp <= (1 << 63) - 1:
        raise ValueError("invalid timestamp")
    return stamp


def order_row(oid, o):
    quantity = position_count(o.volume_orign)
    remaining = position_count(o.volume_left)
    if quantity is None or quantity == 0 or remaining is None:
        raise ValueError("invalid order quantity")
    message = str(o.last_msg or "")
    is_error = getattr(o, "is_error", None)
    exchange_order_id = str(getattr(o, "exchange_order_id", "") or "")
    is_dead = getattr(o, "is_dead", None)
    is_online = getattr(o, "is_online", None)
    return {"id": oid, "symbol": str(o.exchange_id) + "." + str(o.instrument_id),
            "direction": str(o.direction), "offset": str(o.offset),
            "price": number(o.limit_price), "quantity": quantity,
            "remaining": remaining, "status": str(o.status),
            "trade_price": number(getattr(o, "trade_price", None)),
            "message": message[:200], "time_ns": timestamp_ns(getattr(o, "insert_date_time", 0)),
            "exchange_order_id": exchange_order_id,
            "is_error": is_error if isinstance(is_error, bool) else None,
            "is_dead": is_dead if isinstance(is_dead, bool) else None,
            "is_online": is_online if isinstance(is_online, bool) else None,
            "display_state": order_state(str(o.status), quantity, remaining, message, is_error, is_dead=is_dead)}

def fill_row(tid, t):
    quantity = position_count(t.volume)
    if quantity is None or quantity == 0:
        raise ValueError("invalid fill quantity")
    fee = number(getattr(t, "commission", None))
    return {"id": tid, "order_id": str(t.order_id),
            "symbol": str(t.exchange_id) + "." + str(t.instrument_id),
            "direction": str(t.direction), "offset": str(t.offset),
            "price": number(t.price), "quantity": quantity,
            "time_ns": timestamp_ns(t.trade_date_time),
            "commission": fee if fee is not None and fee >= 0 else None}

def validate_order(body):
    oid = body["id"]
    symbol = body["symbol"]
    direction, offset = body["direction"], body["offset"]
    quantity = body["quantity"]
    raw_price = body["price"]
    # Reject fractional quantities and JSON booleans instead of coercing them.
    if type(quantity) is not int or type(raw_price) not in (int, float):
        raise ValueError("invalid price or volume type")
    price = float(raw_price)
    if not isinstance(oid, str) or not re.fullmatch(r"[a-f0-9]{32}", oid):
        raise ValueError("invalid id")
    if not isinstance(symbol, str) or not symbol.partition(".")[0] or not symbol.partition(".")[2]:
        raise ValueError("invalid symbol")
    if direction not in ("BUY", "SELL") or offset not in ("OPEN", "CLOSE", "CLOSETODAY"):
        raise ValueError("invalid direction or offset")
    if offset == "CLOSETODAY" and symbol.split(".")[0] not in ("SHFE", "INE"):
        raise ValueError("invalid close today")
    if quantity <= 0 or not math.isfinite(price):
        raise ValueError("invalid price or volume")
    return oid, symbol, direction, offset, quantity, price

def close_capacity(positions, symbol, direction, offset):
    """Local SDK position guard. Unknown quantities fail closed."""
    pos = positions.get(symbol) if positions is not None else None
    if pos is None:
        return None
    side = "long" if direction == "SELL" else "short"

    def count(field):
        return position_count(getattr(pos, field, None))

    total = count("pos_" + side)
    frozen = count("volume_" + side + "_frozen")
    if total is None or frozen is None or frozen > total:
        return None
    capacity = total - frozen
    if symbol.split(".")[0] in ("SHFE", "INE"):
        bucket = "today" if offset == "CLOSETODAY" else "his"
        held = count("pos_" + side + "_" + bucket)
        locked = count("volume_" + side + "_frozen_" + bucket)
        if held is None or locked is None or held > total or locked > held or locked > frozen:
            return None
        other = "his" if bucket == "today" else "today"
        other_held = count("pos_" + side + "_" + other)
        other_locked = count("volume_" + side + "_frozen_" + other)
        if other_held is not None and held + other_held != total:
            return None
        if other_locked is not None and locked + other_locked != frozen:
            return None
        capacity = min(capacity, held - locked)
    return capacity


def order_records(orders):
    # SDK owner thread only. Retain the existing order-state classifier.
    rows = []
    try:
        for key, value in (orders or {}).items():
            if not value.instrument_id:
                continue
            count = position_count(value.volume_orign)
            if count is None:
                return None
            if count:
                rows.append(order_row(key, value))
    except (AttributeError, TypeError, ValueError, OverflowError):
        return None
    return sorted(rows, key=lambda x: (x["time_ns"], x["id"]), reverse=True)


_ORDERS_NOT_PROJECTED = object()


def snapshot(account, positions, orders=None, fills=None, *, cached_orders=_ORDERS_NOT_PROJECTED):
    fields = ("balance", "available", "margin", "float_profit", "position_profit", "close_profit", "commission", "market_value", "risk_ratio", "frozen_margin", "frozen_commission", "premium")
    data = {field: number(getattr(account, field, None)) for field in fields}
    if data["balance"] is None or data["available"] is None:
        return None
    rows = []
    for symbol, pos in positions.items():
        long = position_count(getattr(pos, "pos_long", None))
        short = position_count(getattr(pos, "pos_short", None))
        if long is None or short is None:
            return None
        if long or short:
            rows.append({"symbol": symbol, "long": long, "short": short,
                         "float_profit": number(getattr(pos, "float_profit", None)),
                         "open_price_long": number(getattr(pos, "open_price_long", None)),
                         "open_price_short": number(getattr(pos, "open_price_short", None)),
                         "float_profit_long": number(getattr(pos, "float_profit_long", None)),
                         "float_profit_short": number(getattr(pos, "float_profit_short", None)),
                         "margin_long": number(getattr(pos, "margin_long", None)),
                         "margin_short": number(getattr(pos, "margin_short", None)),
                         "market_value_long": number(getattr(pos, "market_value_long", None)),
                         "market_value_short": number(getattr(pos, "market_value_short", None)),
                         "frozen_long": position_count(getattr(pos, "volume_long_frozen", None)),
                         "frozen_short": position_count(getattr(pos, "volume_short_frozen", None))})
            if symbol.split(".")[0] in ("SHFE", "INE"):
                rows[-1].update(
                    split_close_capacity_supported=True,
                    close_long_today=close_capacity(positions, symbol, "SELL", "CLOSETODAY"),
                    close_long_his=close_capacity(positions, symbol, "SELL", "CLOSE"),
                    close_short_today=close_capacity(positions, symbol, "BUY", "CLOSETODAY"),
                    close_short_his=close_capacity(positions, symbol, "BUY", "CLOSE"),
                )
    # Named SDK records can be transiently incomplete. Never silently truncate
    # quantities, omit malformed nonempty records, or terminate the session.
    # An unavailable snapshot can recover on the next SDK update.
    # The owner has already projected SDK orders in this update. An explicit
    # None is an invalid projection, not a request to parse the same objects again.
    order_rows = order_records(orders) if cached_orders is _ORDERS_NOT_PROJECTED else cached_orders
    if order_rows is None:
        return None
    fill_rows = []
    try:
        for key, value in (fills or {}).items():
            if not value.instrument_id:
                continue
            count = position_count(value.volume)
            if count is None:
                return None
            if count:
                fill_rows.append(fill_row(key, value))
    except (AttributeError, TypeError, ValueError, OverflowError):
        return None
    return {"account": data, "positions": sorted(rows, key=lambda x: x["symbol"]),
            "orders": order_rows,
            "fills": fill_rows,
            "simulation_orders": False}

class Session:
    def __init__(self, username, password, broker_account, broker_password, *, protection_owner=None):
        self.protection_owner = protection_owner
        self.token = secrets.token_urlsafe(32)
        self.username = username
        self.broker_account = broker_account
        self.mode = TRADE_MODE
        self.salt = secrets.token_bytes(16)
        self.verifier = self.password_digest(password)
        self.broker_verifier = self.password_digest(broker_password)
        self.inflight = 0
        self.closing = False
        self.stop = threading.Event()
        self.ready = threading.Event()
        self.data_lock = threading.Lock()
        self.subscribers = set()
        self.data = None
        self.feedback_orders = None
        self.commands = queue.Queue()
        self.command_dispatch = None
        self.quotes = {}
        self.quote_tasks = {}
        self.trading_statuses = {}  # SDK-owned references, not locally calculated state.
        self.drafts = {}
        self.margin_preview = MarginPreview(audit)
        self.snapshot_monotonic = None
        self.sdk_update_monotonic = None
        self.last_access = time.monotonic()
        self.worker = threading.Thread(target=self.run, args=(username, password, broker_password), daemon=True)
        self.worker.start()

    def password_digest(self, password):
        return hashlib.scrypt(password.encode('utf-8'), salt=self.salt, n=16384, r=8, p=1)

    def matches(self, username, password, broker_account, broker_password):
        return (equal(self.username, username) and equal(self.broker_account, broker_account)
                and hmac.compare_digest(self.verifier, self.password_digest(password))
                and hmac.compare_digest(self.broker_verifier, self.password_digest(broker_password)))

    def watch_quote(self, api, symbol):
        # Only called on SDK owner thread. TqSdk supports awaiting get_quote
        # in its own coroutine, so initial market subscription never blocks orders.
        if symbol not in self.quotes and symbol not in self.quote_tasks:
            async def load():
                try:
                    self.quotes[symbol] = await api.get_quote(symbol)
                    self.notify_updates()
                except Exception as exc:
                    audit("quote_subscribe_error", symbol=symbol, error_type=type(exc).__name__)
                finally:
                    self.quote_tasks.pop(symbol, None)
            self.quote_tasks[symbol] = api.create_task(load())
        return self.quotes.get(symbol)

    def watch_trading_status(self, api, symbol):
        # [SDK原生/官方] 3.10.6 get_trading_status returns a live reference
        # in the running SDK loop. Never wait for it before issuing an order.
        if symbol not in self.trading_statuses:
            try:
                self.trading_statuses[symbol] = api.get_trading_status(symbol)
            except Exception as exc:
                # Missing entitlement affects display only; do not infer state.
                self.trading_statuses[symbol] = None
                audit("trading_status_unavailable",symbol=symbol,error_type=type(exc).__name__)
        return getattr(self.trading_statuses[symbol],"trade_status",None) or None

    def subscribe_updates(self, loop, event, *, notifications=False):
        with self.data_lock:
            self.subscribers.add((loop,event,notifications))

    def unsubscribe_updates(self, loop, event):
        with self.data_lock:
            self.subscribers.discard((loop,event,False))
            self.subscribers.discard((loop,event,True))

    def notify_updates(self, *, notifications_only=False):
        with self.data_lock:
            listeners=tuple(self.subscribers)
        for loop,event,notifications in listeners:
            if notifications_only and not notifications:
                continue
            try:
                loop.call_soon_threadsafe(event.set)
            except RuntimeError:
                self.unsubscribe_updates(loop,event)

    def wake_commands(self):
        # Called under LOCK; SDK objects stay on the SDK owner loop.
        if self.command_dispatch is not None:
            loop, dispatch = self.command_dispatch
            loop.call_soon_threadsafe(dispatch)

    def run(self, username, password, broker_password):
        api = None
        sdk_loop = None
        active = {}
        started = time.monotonic()
        phase = "import_sdk"
        def progress(name):
            audit("login_phase", phase=name, elapsed_ms=int((time.monotonic()-started)*1000))
            return name
        try:
            phase = progress("import_sdk")
            from tqsdk import TqApi, TqAuth
            phase = progress("create_account")
            sdk_account = make_account(self.mode, self.broker_account, broker_password)
            broker_password = None
            phase = progress("create_auth")
            auth = TqAuth(username, password)
            password = None
            phase = progress("create_api")
            sdk_loop = asyncio.new_event_loop()
            api = TqApi(sdk_account, auth=auth, loop=sdk_loop)
            self.margin_preview.configure(api,sdk_account)
            # [SDK原生/官方] TqNotify owns the unread collection.
            # No additional app queue, retention or classification.
            notifier = None
            try:
                from tqsdk import TqNotify
                notifier = TqNotify(api)
            except Exception as exc:
                audit("sdk_notify_unavailable",error_type=type(exc).__name__)
            phase = progress("get_account")
            account = api.get_account()
            phase = progress("get_position")
            positions = api.get_position()
            phase = progress("get_order")
            orders = api.get_order()
            phase = progress("get_trade")
            fills = api.get_trade()
            phase = progress("wait_update")

            def protection_current():
                with LOCK:
                    return (SESSION is self and self.mode == "live" and self.ready.is_set()
                            and not MAINTENANCE.is_set() and not self.stop.is_set() and not self.closing)

            def protection_submit(payload):
                # The same SDK owner handles this command. Fence session replacement
                # under admission lock immediately before sending one exact limit.
                with LOCK:
                    if (SESSION is not self or self.mode != "live" or self.closing
                            or self.stop.is_set() or MAINTENANCE.is_set()):
                        return 503
                    return self.submit_order(api, orders, payload)

            async def process_command(action, payload, done, result):
                with LOCK:
                    if result.get("abandoned"):
                        self.inflight -= 1
                        IDLE.notify_all()
                        active.pop(id(result),None)
                        done.set()
                        return
                    result["started"] = True
                owner_started = time.monotonic()
                try:
                    if self.mode != "live":
                        result["status"] = 403
                    elif action == "order":
                        oid, symbol, direction, offset, qty, price = payload
                        audit("order_attempt", id=oid, symbol=symbol, direction=direction,
                              offset=offset, quantity=qty, price=price)
                        result["status"] = self.submit_order(api, orders, payload)
                    elif action in ("protection_arm", "protection_disarm"):
                        owner = self.protection_owner
                        if owner is None or not protection_current():
                            result["status"] = 503
                        elif action == "protection_disarm":
                            result["reply"] = {"value":owner.owner_disarm(self,payload)}
                            result["status"] = 200
                        else:
                            quote = self.watch_quote(api,payload["symbol"])
                            if quote is None:
                                task = self.quote_tasks.get(payload["symbol"])
                                if task is not None:
                                    await task
                                quote = self.quotes.get(payload["symbol"])
                            try:
                                data = snapshot(account,positions,orders,fills)
                                value = owner.owner_arm(self,payload,quote=quote,snapshot=data,
                                    still_current=protection_current,orders=None if data is None else data["orders"])
                                result["reply"] = {"value":value}
                                result["status"] = 200
                            except (KeyError, ValueError, TypeError, ArithmeticError):
                                result["status"] = 409
                    elif action in ("ticket", "prepare", "price_step"):
                        data = self.read()
                        if data is None:
                            result["status"] = 503
                        else:
                            quote = self.watch_quote(api, payload["symbol"])
                            if quote is None and (action == "price_step" or payload["price_mode"] != "limit"):
                                task = self.quote_tasks.get(payload["symbol"])
                                if task is not None:
                                    await task
                                quote = self.quotes.get(payload["symbol"])
                            # Quote acquisition can suspend the owner task. Do not
                            # reuse an earlier account snapshot after invalidation.
                            data = self.read()
                            if data is None:
                                result["status"] = 503
                                return
                            if action == "ticket":
                                status = self.watch_trading_status(api,payload["symbol"])
                                margins = {}
                                try:
                                    margins = self.margin_preview.request(payload["symbol"],quote)
                                except Exception as exc:
                                    # A read-only margin failure cannot prevent a trade ticket.
                                    audit("margin_preview_ticket_error",error_type=type(exc).__name__)
                                result["reply"] = {"ticket":client_v1.ticket(data, quote, payload,margins,trade_status=status)}
                                result["status"] = 200
                            elif action == "price_step":
                                price = client_v1.step(quote, payload)
                                result["status"] = 200 if price is not None else 409
                                result["reply"] = {"limit_price":price}
                            else:
                                status = self.watch_trading_status(api,payload["symbol"])
                                public, order_payload = client_v1.prepare(data, quote, payload,trade_status=status)
                                if order_payload is not None:
                                    oid,symbol,direction,offset,n,price = order_payload
                                    order_payload = validate_order(dict(id=oid,symbol=symbol,direction=direction,offset=offset,quantity=n,price=price))
                                result["reply"] = {"draft":public}
                                result["draft_payload"] = order_payload
                                result["status"] = 200
                    elif action == "trading_calendar":
                        # Official 3.10.6 calendar is synchronous HTTP/DataFrame
                        # work, not an event-loop or trade operation. Offload
                        # only this read to avoid blocking order/cancel work.
                        try:
                            year = payload
                            frame = await asyncio.to_thread(api.get_trading_calendar,date(year,1,1),date(year,12,31))
                            result["reply"] = {"trading_days":[
                                {"date":row.date.strftime("%Y-%m-%d"),"trading":bool(row.trading)}
                                for row in frame.itertuples(index=False)]}
                        except Exception as exc:
                            audit("trading_calendar_unavailable",error_type=type(exc).__name__)
                            result["reply"] = {"trading_days":None}
                        result["status"] = 200
                    elif action == "sdk_notifications":
                        # Existing owner command, SDK's own unread collection.
                        result["reply"] = {"sdk_notifications":(
                            [dict(item) for item in notifier.get_notifies() if item]
                            if notifier is not None else [])}
                        result["status"] = 200
                    elif action == "bank_transfer_capability":
                        result["reply"] = bank_transfer_capability(api, sdk_account)
                        result["status"] = 200
                    elif action == "cancel":
                        audit("cancel_attempt", id=payload)
                        api.cancel_order(payload)
                        result["status"] = 200
                    else:
                        result["status"] = 400
                except Exception as exc:
                    result["status"] = 503
                    audit("command_exception", action=action, error_type=type(exc).__name__)
                finally:
                    if action in ("order", "cancel"):
                        audit("command_result", action=action, id=payload[0] if action == "order" else payload,
                              status=result.get("status", 503),
                              queue_ms=round((owner_started-result.get("queued_at",owner_started))*1000,3),
                              owner_ms=round((time.monotonic()-owner_started)*1000,3))
                    with LOCK:
                        if not done.is_set():
                            self.inflight -= 1
                            IDLE.notify_all()
                            active.pop(id(result),None)
                            done.set()
            def dispatch_commands():
                # Native SDK tasks run even while wait_update awaits network data.
                if self.stop.is_set():
                    return
                for command in command_batch(self.commands):
                    active[id(command[3])] = command
                    coro = process_command(*command)
                    try:
                        api.create_task(coro)
                    except Exception:
                        coro.close()
                        with LOCK:
                            active.pop(id(command[3]),None)
                            command[3]["status"] = 503
                            self.inflight -= 1
                            IDLE.notify_all()
                            command[2].set()
            with LOCK:
                self.command_dispatch = (sdk_loop, dispatch_commands)
            data = None
            cached_orders = None
            refresh_after_scenario = False
            while not self.stop.is_set():
                phase = "wait_update"
                # TqScenario is synchronous on the SDK owner and may consume
                # SDK diffs. Reproject immediately before the next wait.
                refreshed = refresh_after_scenario
                refresh_after_scenario = False
                updated = False if refreshed else api.wait_update(deadline=time.time() + 0.5)
                if updated:
                    with self.data_lock:
                        self.sdk_update_monotonic = time.monotonic()
                # Forward actual SDK order changes before margin work and
                # full account projection. Order feedback remains independent
                # of account/position validity and never implies a fill itself.
                sdk_orders_changed = refreshed or (updated and api.is_changing(orders))
                if cached_orders is None or sdk_orders_changed:
                    cached_orders = order_records(orders)
                    feedback = None if cached_orders is None else [client_v1.project_order(row) for row in cached_orders]
                    with self.data_lock:
                        changed = feedback != self.feedback_orders
                        self.feedback_orders = feedback
                    if changed:
                        self.notify_updates()
                phase = "build_snapshot"
                # [SDK原生] TqSdk 3.10.6 is_changing accepts a list and
                # short-circuits on the first changed object. Delegate batch
                # change detection to the SDK, keeping order feedback separate.
                # https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L2293-L2304
                snapshot_changed = refreshed or data is None or (updated and (sdk_orders_changed or
                    api.is_changing([account, positions, fills])))
                if snapshot_changed:
                    data = snapshot(account, positions, orders, fills, cached_orders=cached_orders)
                    if data is not None:
                        data["trade_mode"] = self.mode
                        data["order_submission_enabled"] = self.mode == "live"
                    with self.data_lock:
                        self.data = data
                        self.snapshot_monotonic = time.monotonic() if data is not None else None
                # [用户截图取消] 持仓、委托、成交类别来自SDK Quote，
                # reuse existing official quote subscriptions, not symbol regex.
                if data is not None:
                    symbols = {row["symbol"] for name in ("positions","orders","fills") for row in data.get(name,())}
                    if snapshot_changed:
                        for symbol in symbols:
                            self.watch_quote(api,symbol)
                    metadata = {}
                    for symbol in symbols:
                        quote = self.quotes.get(symbol)
                        kind = getattr(quote,"ins_class",None)
                        identity = getattr(quote,"instrument_id",None)
                        if identity != symbol or not isinstance(kind,str) or not kind:
                            continue
                        item = {"ins_class":kind}
                        multiple = number(getattr(quote, "volume_multiple", None))
                        if multiple is not None and multiple > 0:
                            item["volume_multiple"] = multiple
                        if kind in ("OPTION","FUTURE_OPTION"):
                            underlying = getattr(quote,"underlying_symbol",None)
                            side = getattr(quote,"option_class",None)
                            strike = number(getattr(quote,"strike_price",None))
                            if isinstance(underlying,str) and underlying and side in ("CALL","PUT") and strike is not None and strike>0:
                                item.update(underlying=underlying,side=side,strike=strike)
                        metadata[symbol] = item
                    if data.get("instrument_metadata") != metadata:
                        data = dict(data,instrument_metadata=metadata)
                        with self.data_lock:
                            self.data = data
                        snapshot_changed = True
                if self.protection_owner is not None and updated and data is not None:
                    try:
                        self.protection_owner.owner_tick(self,watch_quote=lambda sym:self.watch_quote(api,sym),
                            trade_status=lambda sym:self.watch_trading_status(api,sym),
                            changed=lambda q:api.is_changing(q,"datetime"),orders=cached_orders,
                            snapshot=data,still_current=protection_current,existing_submit=protection_submit)
                    except Exception as exc:
                        audit("protection_tick_unavailable",error_type=type(exc).__name__)
                if snapshot_changed or (updated and api.is_changing(list(self.quotes.values()) +
                    [ts for ts in self.trading_statuses.values() if ts is not None])):
                    self.notify_updates()
                elif updated and notifier is not None:
                    # TqNotify has no public notification-ready callback.
                    # Wake only the existing snapshot consumer, not tickets
                    # or order feedback, on otherwise unhandled SDK updates.
                    self.notify_updates(notifications_only=True)
                if data is not None:
                    if not self.ready.is_set():
                        progress("initial_snapshot_ready")
                    self.ready.set()
                # Public synchronous scenario only outside the running SDK loop.
                # No second login. First uncached rate can wait inside SDK.
                if not refreshed and not self.stop.is_set():
                    refresh_after_scenario = self.margin_preview.run_scenario(api, sdk_account, self.quotes)
        except Exception as exc:
            # No exception text, source lines, locals or credential values.
            frames = [{"file":os.path.basename(f.filename),"line":f.lineno,"function":f.name}
                      for f in traceback.extract_tb(exc.__traceback__)[-8:]]
            audit("session_exception", phase=phase, error_type=type(exc).__name__,
                  elapsed_ms=int((time.monotonic()-started)*1000), frames=frames)
        finally:
            if self.protection_owner is not None:
                self.protection_owner.release_session(self)
            audit("session_end")
            with LOCK:
                self.command_dispatch = None
                self.stop.set()
                for _,_,done,result in active.values():
                    if not done.is_set():
                        result["status"] = 503
                        self.inflight -= 1
                        IDLE.notify_all()
                        done.set()
                active.clear()
                # No command can be admitted after stop is set under LOCK.
                while True:
                    try:
                        action, payload, done, result = self.commands.get_nowait()
                    except queue.Empty:
                        break
                    result["status"] = 503
                    self.inflight -= 1
                    IDLE.notify_all()
                    done.set()
            with self.data_lock:
                self.data = None
                self.feedback_orders = None
            self.ready.set()
            self.notify_updates()
            if api is not None:
                try:
                    api.close()
                except Exception:
                    pass
            if sdk_loop is not None and not sdk_loop.is_closed():
                sdk_loop.close()

    def account_scope(self):
        identity = "TqAccount:Y银河期货:" + self.broker_account
        return hashlib.sha256(identity.encode("utf-8")).hexdigest()

    def submit_order(self, api, orders, payload):
        # TqSdk's own order collection is the only order record. No independent
        # intent persistence, pending map, reconciliation or automatic resend.
        if self.mode != "live":
            return 403
        oid, symbol, direction, offset, qty, price = payload
        if oid in orders:
            # Read an existing SDK order rather than calling insert_order again.
            # The SDK's asynchronous initial Order may not yet contain a price.
            try:
                row = order_row(oid, orders[oid])
            except (AttributeError, ValueError, TypeError, OverflowError):
                return 503
            if row["price"] is None:
                return 503
            actual = (oid, row["symbol"], row["direction"], row["offset"], row["quantity"], row["price"])
            return 200 if actual == payload else 409
        sdk_started = time.monotonic()
        api.insert_order(symbol=symbol, direction=direction, offset=offset,
                         volume=qty, limit_price=price, order_id=oid)
        audit("sdk_insert_returned", id=oid, elapsed_ms=round((time.monotonic()-sdk_started)*1000,3))
        return 200

    def read_order_feedback(self):
        with self.data_lock:
            return self.feedback_orders

    def read(self):
        with self.data_lock:
            if self.data is None:
                return None
            result = dict(self.data)
            # Measures worker snapshot age, not upstream exchange connectivity.
            result["sdk_update_age_ms"] = (int((time.monotonic() - self.sdk_update_monotonic) * 1000)
                                           if self.sdk_update_monotonic is not None else None)
            # Neither timestamp proves an authenticated broker connection.
            result["broker_connection_verified"] = False
            result["maintenance"] = MAINTENANCE.is_set()
            if MAINTENANCE.is_set() or self.closing:
                result["order_submission_enabled"] = False
            result["snapshot_age_ms"] = (int((time.monotonic() - self.snapshot_monotonic) * 1000)
                                         if self.snapshot_monotonic is not None else None)
            return result

def close_session(s, timeout=None):
    """Finish admitted commands, then close their SDK owner. No polling."""
    deadline = None if timeout is None else time.monotonic() + timeout
    with IDLE:
        s.closing = True
        IDLE.notify_all()  # publish the lifecycle transition, not just command completion
        s.notify_updates()
        if not IDLE.wait_for(lambda: not s.inflight,timeout=timeout):
            return False
        s.stop.set()
        IDLE.notify_all()
    s.notify_updates()
    remaining = None if deadline is None else max(0.,deadline-time.monotonic())
    s.worker.join(remaining)
    return not s.worker.is_alive()


def drain_session(timeout=30):
    # Maintenance stops admission before waiting for already admitted commands.
    # A worker's completion does not prove the broker has acknowledged an order.
    with LOCK:
        MAINTENANCE.set()
        s = SESSION
    return True if s is None else close_session(s,timeout)


if __name__ == "__main__":
    raise SystemExit("Use the FastAPI live adapter")
