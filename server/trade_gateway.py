
"""Shared SDK session and data adapter; HTTP transport is supplied by FastAPI."""
import hmac
import hashlib
import json
import math
import logging
from importlib.metadata import version as package_version
from logging.handlers import RotatingFileHandler
import queue
import re
import os
import secrets
import threading
import time
from datetime import datetime, timezone, timedelta

PREFIX = "/v1/trade/"
IDLE = 1200
LOCK = threading.Lock()
MAINTENANCE = threading.Event()
SESSION = None
LAST_LOGIN = 0.0
TRADE_MODE = os.environ.get("QIHUI_TRADE_MODE", "simulation")



def make_account(mode):
    from tqsdk import TqKq
    if mode == "simulation":
        return TqKq()
    if mode != "live_readonly":
        raise ValueError("unsupported trade mode")
    from tqsdk import TqAccount
    values = [os.environ.get(k, "") for k in ("QIHUI_LIVE_BROKER", "QIHUI_LIVE_ACCOUNT", "QIHUI_LIVE_PASSWORD")]
    if not all(values):
        raise RuntimeError("live account configuration missing")
    return TqAccount(*values)

AUDIT = logging.getLogger("qihui.trade.audit")
AUDIT.propagate = False
AUDIT.addHandler(logging.NullHandler())


def configure_audit(path):
    # The installer already provides a private, mode-0700 working directory.
    fd = os.open(path, os.O_APPEND | os.O_CREAT | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
    try:
        os.fchmod(fd, 0o600)
    finally:
        os.close(fd)
    handler = RotatingFileHandler(path, maxBytes=2_000_000, backupCount=3, encoding="utf-8")
    handler.setFormatter(logging.Formatter("%(message)s"))
    AUDIT.handlers[:] = [handler]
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

def order_state(status, quantity, remaining, *, is_dead=None, is_error=None):
    """Translate documented SDK fields for the existing UI; no guessed cancel cause."""
    if quantity <= 0 or remaining < 0 or remaining > quantity:
        return "UNKNOWN"
    if is_error is True and remaining == quantity:
        return "REJECTED"
    if status == "FINISHED" or is_dead is True:
        return "FILLED" if remaining == 0 else "FINISHED"
    if status == "ALIVE":
        return "PARTIAL" if 0 < remaining < quantity else "ALIVE"
    return "UNKNOWN"

def order_row(oid, o):
    message = str(o.last_msg or "")
    is_error = getattr(o, "is_error", None)
    exchange_order_id = str(getattr(o, "exchange_order_id", "") or "")
    is_dead = getattr(o, "is_dead", None)
    is_online = getattr(o, "is_online", None)
    return {"id": oid, "symbol": str(o.exchange_id) + "." + str(o.instrument_id),
            "direction": str(o.direction), "offset": str(o.offset),
            "price": number(o.limit_price), "quantity": int(o.volume_orign),
            "remaining": int(o.volume_left), "status": str(o.status),
            "trade_price": number(getattr(o, "trade_price", None)),
            "message": message[:200], "time_ns": int(getattr(o, "insert_date_time", 0) or 0),
            "exchange_order_id": exchange_order_id,
            "is_error": is_error if isinstance(is_error, bool) else None,
            "is_dead": is_dead if isinstance(is_dead, bool) else None,
            "is_online": is_online if isinstance(is_online, bool) else None,
            "display_state": order_state(str(o.status), int(o.volume_orign), int(o.volume_left),
                                         is_dead=is_dead, is_error=is_error)}

def fill_row(tid, t):
    fee = number(getattr(t, "commission", None))
    return {"id": tid, "order_id": str(t.order_id),
            "symbol": str(t.exchange_id) + "." + str(t.instrument_id),
            "direction": str(t.direction), "offset": str(t.offset),
            "price": number(t.price), "quantity": int(t.volume),
            "time_ns": int(t.trade_date_time),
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
    if not isinstance(symbol, str) or not re.fullmatch(r"(SHFE|INE|DCE|CZCE|GFEX|CFFEX)\.[A-Za-z]+[0-9]{3,4}([CP][0-9]+(?:\.[0-9]+)?|-[CP]-[0-9]+(?:\.[0-9]+)?)?", symbol):
        raise ValueError("invalid symbol")
    if direction not in ("BUY", "SELL") or offset not in ("OPEN", "CLOSE", "CLOSETODAY"):
        raise ValueError("invalid direction or offset")
    if offset == "CLOSETODAY" and symbol.split(".")[0] not in ("SHFE", "INE"):
        raise ValueError("invalid close today")
    if quantity <= 0 or not math.isfinite(price) or not 0 < price:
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
    if total is None or frozen is None:
        return None
    capacity = max(0, total - frozen)
    if symbol.split(".")[0] in ("SHFE", "INE"):
        bucket = "today" if offset == "CLOSETODAY" else "his"
        held = count("pos_" + side + "_" + bucket)
        locked = count("volume_" + side + "_frozen_" + bucket)
        if held is None or locked is None:
            return None
        capacity = min(capacity, max(0, held - locked))
    return capacity


def snapshot(account, positions, orders=None, fills=None):
    fields = ("balance", "available", "margin", "float_profit", "close_profit", "commission", "market_value", "risk_ratio", "frozen_margin", "frozen_commission", "premium")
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
    return {"account": data, "positions": sorted(rows, key=lambda x: x["symbol"]),
            "orders": sorted([order_row(k, v) for k, v in (orders or {}).items() if v.instrument_id and v.volume_orign > 0], key=lambda x: (x["time_ns"], x["id"]), reverse=True),
            "fills": [fill_row(k, v) for k, v in (fills or {}).items() if v.instrument_id and v.volume > 0],
            "simulation_orders": True}

# TqSdk 3.10.6 OTG pre_insert_order: read-only one-lot preview.
# All SDK access stays on its existing owner thread; no nested wait_update.
class FundingPreview:
    TTL = 20.0
    TIMEOUT = 5.0
    INTEREST = 15.0
    UNDERLYING_TTL = 120.0
    RETRY = 2.0

    def __init__(self):
        self.lock = threading.Lock()
        self.symbol = None
        self.requested_at = 0.0
        self.results = {}
        self.pending = None
        self.enabled = False
        self.quotes = {}
        self.requested = set()
        self.underlying_margin = {}

    def configure(self, api, account):
        try:
            self.enabled = (package_version("tqsdk") == "3.10.6"
                            and type(account).__name__ == "TqKq"
                            and callable(getattr(api, "_send_pack", None)))
        except Exception:
            self.enabled = False

    @staticmethod
    def directions(symbol):
        return ("SELL",) if re.search(r"[0-9](?:[CP]|-[CP]-)[0-9]", symbol) else ("BUY", "SELL")

    @staticmethod
    def option_parts(symbol):
        # Only reviewed commodity-futures rules. No index-option extrapolation.
        m = re.fullmatch(r"(DCE\.[A-Za-z]+[0-9]{3,4})-([CP])-([0-9]+(?:\.[0-9]+)?)",symbol)
        return (m.group(1),m.group(2),float(m.group(3))) if m else None

    @staticmethod
    def option_margin(option_settle, underlying_settle, strike, multiplier, future_margin, side):
        vals = (option_settle,underlying_settle,strike,multiplier,future_margin)
        if any(isinstance(v,bool) or not isinstance(v,(int,float)) or not math.isfinite(v) or v<=0 for v in vals):
            return None
        if side not in ("C","P"):
            return None
        # DCE Options Trading Rules: preceding settlement, single-leg gross
        # margin. Underlying margin is the simulation account's preview amount.
        otm=max(0.,strike-underlying_settle if side=="C" else underlying_settle-strike)*multiplier
        amount=option_settle*multiplier+max(future_margin-.5*otm,.5*future_margin)
        return round(amount,2) if math.isfinite(amount) and amount>0 else None

    def request(self, symbol):
        with self.lock:
            now = time.monotonic()
            if self.symbol != symbol:
                self.symbol = symbol
                self.results = {}
            self.requested_at = now
            source = "commodity_margin_estimate" if self.directions(symbol)==("SELL",) else "otg_pre_margin"
            reply = {"symbol":symbol,"source":source,"enabled":self.enabled}
            for direction in ("BUY","SELL"):
                amount, stamp = self.results.get(direction,(None,0.0))
                fresh = self.enabled and amount is not None and 0 <= now-stamp < self.TTL
                key = direction.lower()
                reply[key+"_per_lot"] = amount if fresh else None
                reply[key+"_age_ms"] = int((now-stamp)*1000) if fresh else None
            return reply

    def watch(self, api, symbol):
        if symbol in self.requested or len(self.requested) >= 256:
            return
        if not callable(getattr(api,"create_task",None)):
            return
        self.requested.add(symbol)
        async def read():
            try:
                self.quotes[symbol] = await api.get_quote(symbol)
            except Exception as exc:
                self.requested.discard(symbol)
                audit("funding_preview_quote_failed",symbol=symbol,error_type=type(exc).__name__)
        api.create_task(read())

    def inputs(self,symbol):
        parts=self.option_parts(symbol)
        if not parts:
            return None
        underlying,side,strike=parts
        q,f=self.quotes.get(symbol),self.quotes.get(underlying)
        if q is None or f is None:
            return None
        if (getattr(q,"instrument_id",None)!=symbol or getattr(f,"instrument_id",None)!=underlying
                or getattr(q,"underlying_symbol",None)!=underlying
                or getattr(q,"option_class",None)!=("CALL" if side=="C" else "PUT")
                or number(getattr(q,"strike_price",None))!=strike
                or getattr(q,"expired",True) or getattr(f,"expired",True)
                or getattr(f,"ins_class",None)!="FUTURE"):
            return None
        premium,settle,mult,fmult=(number(getattr(o,k,None)) for o,k in
            ((q,"pre_settlement"),(f,"pre_settlement"),(q,"volume_multiple"),(f,"volume_multiple")))
        if any(x is None or x<=0 for x in (premium,settle,mult,fmult)) or mult!=fmult:
            return None
        # A changed previous settlement invalidates cached underlying margin.
        return underlying,side,strike,premium,settle,mult

    @staticmethod
    def response(api, pack):
        obj=(api._data.get("trade",{}).get(pack["account_key"],{})
             .get("pre_insert_orders",{}).get(pack["order_id"],{}))
        if not obj or any(obj.get(k)!=pack[k] for k in ("exchange_id","instrument_id","direction")):
            return None
        raw=obj.get("pre_margin")
        if isinstance(raw,bool):
            return None
        value=number(raw)
        return value if value is not None and value>0 else None

    def finish(self, api, amount, now):
        if self.pending is None:
            return
        pack,symbol,direction,_,context=self.pending
        self.pending=None
        try:
            api._send_pack(dict(pack,instrument_id=""))
        except Exception:
            audit("funding_preview_cleanup_failed")
        if context is not None:
            underlying,side,strike,premium,settle,mult=context
            # Account preview queried the underlying, NEVER the option.
            # A changed settlement while waiting invalidates the response.
            if amount is not None and self.inputs(symbol)==context:
                self.underlying_margin[(underlying,pack["direction"],settle)]=(amount,now)
                amount=self.option_margin(premium,settle,strike,mult,amount,side)
            else:
                amount=None
        with self.lock:
            if self.symbol==symbol:
                self.results[direction]=(amount,now)
        audit("funding_preview_result",symbol=symbol,direction=direction,
              status="returned" if amount is not None else "unavailable",
              source="commodity_margin_estimate" if context is not None else "otg_pre_margin",
              per_lot=amount)

    def step(self, api, account):
        if not self.enabled:
            return
        now=time.monotonic()
        if self.pending is not None:
            pack,symbol,_,deadline,_=self.pending
            with self.lock:
                active=self.symbol==symbol and now-self.requested_at<self.INTEREST
            amount=self.response(api,pack) if active and now<deadline else None
            if amount is not None or now>=deadline or not active or MAINTENANCE.is_set():
                self.finish(api,amount if active and not MAINTENANCE.is_set() else None,now)
            return
        if MAINTENANCE.is_set():
            return
        with self.lock:
            symbol=self.symbol
            if not symbol or now-self.requested_at>=self.INTEREST:
                return
            direction=next((d for d in self.directions(symbol) if d not in self.results or
                now-self.results[d][1]>=(self.TTL if self.results[d][0] is not None else self.RETRY)),None)
            if direction is None:
                return
        context=None
        target=symbol
        query_direction=direction
        if self.directions(symbol)==("SELL",):
            parts=self.option_parts(symbol)
            if parts is None:
                return
            target,side,_=parts
            self.watch(api,symbol)
            self.watch(api,target)
            context=self.inputs(symbol)
            if context is None:
                return
            _,_,strike,premium,settle,mult=context
            # Call writer exercises into short futures, put writer into long.
            query_direction="SELL" if side=="C" else "BUY"
            self.underlying_margin={k:v for k,v in self.underlying_margin.items() if 0<=now-v[1]<self.UNDERLYING_TTL}
            cached=self.underlying_margin.get((target,query_direction,settle))
            if cached is not None:
                amount=self.option_margin(premium,settle,strike,mult,cached[0],side)
                with self.lock:
                    if self.symbol==symbol:
                        self.results[direction]=(amount,now)
                audit("funding_preview_result",symbol=symbol,direction=direction,
                      status="returned" if amount is not None else "unavailable",
                      source="commodity_margin_estimate_cached",per_lot=amount)
                return
        try:
            key=api._account._get_account_key(account)
            user=api._account._get_account_id(account)
            exchange,instrument=target.split(".",1)
            pack={"aid":"pre_insert_order","account_key":key,"user_id":user,
                  "order_id":secrets.token_hex(16),"exchange_id":exchange,
                  "instrument_id":instrument,"direction":query_direction,"offset":"OPEN",
                  "limit_price":0.0,"volume":1,"price_type":"LIMIT",
                  "volume_condition":"ANY","time_condition":"GFD",
                  "hedge_flag":"SPECULATION","contingent_condition":"IMMEDIATELY"}
            api._send_pack(pack.copy())
            self.pending=(pack,symbol,direction,now+self.TIMEOUT,context)
        except Exception as exc:
            with self.lock:
                if self.symbol==symbol:
                    self.results[direction]=(None,now)
            audit("funding_preview_failed",error_type=type(exc).__name__)


class Session:
    def __init__(self, username, password, keepalive=False):
        self.keepalive = keepalive
        self.token = secrets.token_urlsafe(32)
        self.username = username
        self.mode = TRADE_MODE
        self.salt = secrets.token_bytes(16)
        self.verifier = self.password_digest(password)
        self.inflight = 0
        self.stop = threading.Event()
        self.ready = threading.Event()
        self.data_lock = threading.Lock()
        self.data = None
        self.commands = queue.Queue(maxsize=16)
        self.funding = FundingPreview()
        self.snapshot_monotonic = None
        self.sdk_update_monotonic = None
        self.last_access = time.monotonic()
        self.worker = threading.Thread(target=self.run, args=(username, password), daemon=True)
        self.worker.start()

    def password_digest(self, password):
        return hashlib.scrypt(password.encode('utf-8'), salt=self.salt, n=16384, r=8, p=1)

    def matches(self, username, password):
        return equal(self.username, username) and hmac.compare_digest(self.verifier, self.password_digest(password))

    def run(self, username, password):
        api = None
        try:
            from tqsdk import TqApi, TqAuth
            sdk_account = make_account(self.mode)
            api = TqApi(sdk_account, auth=TqAuth(username, password))
            if self.mode == "simulation":
                self.funding.configure(api,sdk_account)
            password = None
            account = api.get_account()
            positions = api.get_position()
            orders = api.get_order()
            fills = api.get_trade()
            while not self.stop.is_set() and (self.keepalive or time.monotonic() - self.last_access < IDLE):
                try:
                    action, payload, done, result = self.commands.get_nowait()
                except queue.Empty:
                    pass
                else:
                    with LOCK:
                        if result.get("abandoned"):
                            self.inflight -= 1
                            done.set()
                            continue
                        result["started"] = True
                    try:
                        if self.mode != "simulation":
                            result["status"] = 403
                        elif action == "order":
                            oid, symbol, direction, offset, qty, price = payload
                            audit("order_attempt", id=oid, symbol=symbol, direction=direction,
                                  offset=offset, quantity=qty, price=price)
                            result["status"] = self.submit_order(api, orders, payload, positions)
                        else:
                            audit("cancel_attempt", id=payload)
                            order = orders.get(payload)
                            if order is None or order.status != "ALIVE":
                                result["status"] = 409
                            else:
                                api.cancel_order(order)
                                result["status"] = 200
                    except Exception as exc:
                        result["status"] = 503
                        audit("command_exception", action=action, error_type=type(exc).__name__)
                    finally:
                        audit("command_result", action=action, id=payload[0] if action == "order" else payload,
                              status=result.get("status", 503))
                        with LOCK:
                            self.inflight -= 1
                        done.set()
                try:
                    self.funding.step(api,sdk_account)
                except Exception as exc:
                    self.funding.finish(api,None,time.monotonic())
                    self.funding.enabled = False
                    audit("funding_preview_disabled",error_type=type(exc).__name__)
                updated = api.wait_update(deadline=time.time() + 0.5)
                if updated:
                    with self.data_lock:
                        self.sdk_update_monotonic = time.monotonic()
                data = snapshot(account, positions, orders, fills)
                if data is not None:
                    data["simulation_orders"] = self.mode == "simulation"
                    data["trade_mode"] = self.mode
                    data["order_submission_enabled"] = self.mode == "simulation"
                with self.data_lock:
                    self.data = data
                    self.snapshot_monotonic = time.monotonic() if data is not None else None
                if data is not None:
                    self.ready.set()
        except Exception as exc:
            audit("session_exception", error_type=type(exc).__name__)
        finally:
            audit("session_end")
            with LOCK:
                self.stop.set()
                # No command can be admitted after stop is set under LOCK.
                while True:
                    try:
                        action, payload, done, result = self.commands.get_nowait()
                    except queue.Empty:
                        break
                    result["status"] = 503
                    self.inflight -= 1
                    done.set()
            with self.data_lock:
                self.data = None
            self.ready.set()
            if api is not None:
                try:
                    self.funding.finish(api,None,time.monotonic())
                    api.close()
                except Exception:
                    pass

    def submit_order(self, api, orders, payload, positions=None):
        # No application intent ledger or replay. The official SDK order set
        # is the only existing-order source. One request, one insert_order call.
        if self.mode != "simulation":
            return 403
        oid, symbol, direction, offset, qty, price = payload
        if oid in orders:
            return 409
        if offset != "OPEN":
            capacity = close_capacity(positions, symbol, direction, offset)
            if capacity is None or qty > capacity:
                audit("close_capacity_warning", id=oid, quantity=qty, capacity=capacity)
        api.insert_order(symbol=symbol, direction=direction, offset=offset,
                         volume=qty, limit_price=price, order_id=oid)
        return 200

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
            if MAINTENANCE.is_set():
                result["order_submission_enabled"] = False
            result["snapshot_age_ms"] = (int((time.monotonic() - self.snapshot_monotonic) * 1000)
                                         if self.snapshot_monotonic is not None else None)
            return result

def drain_session(timeout=30):
    """Stop admission, wait for local command processing, then close SDK worker.
    This is not a broker acknowledgement; consult official order records.
    """
    with LOCK:
        MAINTENANCE.set()
        s = SESSION
    deadline = time.monotonic() + timeout
    while True:
        with LOCK:
            if s is None:
                return True
            if not s.inflight:
                s.stop.set()
                break
        if time.monotonic() >= deadline:
            return False
        time.sleep(0.05)
    s.worker.join(max(0.0, deadline - time.monotonic()))
    return not s.worker.is_alive()


def startup_credentials():
    """Explicit opt-in; credentials supplied by private service configuration."""
    if os.environ.get("QIHUI_TRADE_AUTO_LOGIN", "0") != "1":
        return None
    username = os.environ.get("QIHUI_TQ_USERNAME", "")
    password = os.environ.get("QIHUI_TQ_PASSWORD", "")
    if not all(0 < len(value) <= 512 for value in (username, password)):
        raise RuntimeError("automatic login credentials missing or invalid")
    return username, password


def start_configured_session():
    """Start the configured SDK session once at service startup, not on failure."""
    global SESSION
    credentials = startup_credentials()
    if credentials is None:
        return False
    with LOCK:
        if MAINTENANCE.is_set() or (SESSION is not None and SESSION.worker.is_alive()):
            return False
        SESSION = Session(*credentials, keepalive=True)
    audit("configured_session_started")
    return True


if __name__ == "__main__":
    raise SystemExit("Legacy HTTP entry retired; use the FastAPI simulation gateway")
