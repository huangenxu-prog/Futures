"""Production Galaxy live HTTP adapter: FastAPI + Pydantic + official TqAccount session.

The SDK is the sole account/order/position authority.
The SDK order collection is authoritative;
the old BaseHTTPRequestHandler is never started by this entrypoint.
"""
import asyncio
import hmac
import hashlib
from collections import OrderedDict
import os
import queue
import secrets
import threading
import time
from contextlib import asynccontextmanager
from datetime import datetime, timedelta
from pathlib import Path
from typing import Literal

from fastapi import Depends, FastAPI, Header, HTTPException, Request
from fastapi.sse import EventSourceResponse, ServerSentEvent
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, SecretStr

from . import trade_gateway as sdk, client_v1


class Body(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)


class Login(Body):
    username: str = Field(min_length=1, max_length=4096)
    password: SecretStr = Field(min_length=1, max_length=4096)
    broker_account: str = Field(min_length=1, max_length=4096)
    broker_password: SecretStr = Field(min_length=1, max_length=4096)
    mode: Literal["live"]


class Ticket(Body):
    symbol: str = Field(min_length=1,max_length=256)
    price_mode: Literal["opponent","queued","latest","limit"]
    limit_price: str = Field(max_length=128)
    quantity: str = Field(max_length=128)
    holding_side: Literal["long","short",""]
    change_basis: Literal["open","settlement"]

class Prepare(Ticket):
    action: Literal["open_long","open_short","close_long","close_short"]
    close_type: str = Field(max_length=32)

class PriceStep(Ticket):
    delta: Literal["-1","1"]

class Confirm(Body):
    confirmation_id: str = Field(min_length=1,max_length=128)

class SubmitOpen(Body):
    id: str = Field(min_length=32,max_length=32)
    symbol: str = Field(min_length=1,max_length=256)
    direction: Literal["BUY","SELL"]
    quantity: str = Field(min_length=1,max_length=128)
    price: str = Field(min_length=1,max_length=128)


class SubmitClose(SubmitOpen):
    offset: Literal["CLOSE","CLOSETODAY"]


class Cancel(Body):
    id: str = Field(min_length=1, max_length=128)


def equal(a, b):
    return hmac.compare_digest(a.encode(), b.encode())


# Owner 2026-12-28: one hard SDK login at 08:30 and 20:30 Beijing time.
# Afternoon is excluded. Use the existing public SDK trading calendar;
# no inferred weekend/holiday sessions or automatic retries after opening.
def _preopen_now():
    return datetime.now(client_v1.TZ)


def _next_preopen_slot(now):
    now = now.astimezone(client_v1.TZ)
    for hour in (8, 20):
        slot = now.replace(hour=hour, minute=30, second=0, microsecond=0)
        if slot > now:
            return slot
    return (now + timedelta(days=1)).replace(hour=8, minute=30, second=0, microsecond=0)


def _preopen_calendar_dates(slot):
    dates = [slot.date()]
    if slot.hour == 20:
        # A night session starts on the previous trading evening; weekends
        # are excluded when finding the next weekday. Official calendar data
        # must confirm both dates (Friday night -> Monday, holiday eve skipped).
        following = slot.date() + timedelta(days=1)
        while following.weekday() >= 5:
            following += timedelta(days=1)
        dates.append(following)
    return dates


def _preopen_window(slot):
    return slot <= _preopen_now() < slot + timedelta(minutes=30)


def _preopen_remaining(slot):
    return max(0, (slot + timedelta(minutes=30) - _preopen_now()).total_seconds())


def _run_preopen_schedule(stop, callback):
    while not stop.is_set():
        now = _preopen_now()
        slot = _next_preopen_slot(now)
        if stop.wait(max(0, (slot - now).total_seconds())):
            return
        if _preopen_window(slot):
            try:
                callback(slot)
            except Exception as exc:
                sdk.audit("preopen_relogin_exception", error_type=type(exc).__name__)


def create_app(access, state_path, *, audit_path=None, profit_capture=False):
    if not isinstance(access, str) or len(access) < 32 or not access.isascii():
        raise ValueError("private trade access required")
    if sdk.TRADE_MODE != "live":
        raise ValueError("live only")

    def read_profit_snapshot():
        with sdk.LOCK:
            s = sdk.SESSION
            if s is None or s.closing or s.stop.is_set() or sdk.MAINTENANCE.is_set():
                return None
            scope = s.account_scope()
        data = s.read()
        with sdk.LOCK:
            if s is not sdk.SESSION or s.closing or s.stop.is_set():
                return None
        return scope, data, s

    @asynccontextmanager
    async def lifespan(app):
        if sdk.SESSION is not None and sdk.SESSION.worker.is_alive():
            raise RuntimeError("another SDK session is active")
        sdk.SESSION = None
        sdk.MAINTENANCE.clear()
        if audit_path is not None:
            sdk.configure_audit(str(audit_path))
        capture_stop = threading.Event()
        capture_thread = None
        if profit_capture:
            from server.profit.snapshot_capture import run_capture
            profit_path = Path(state_path).resolve().parent / "daily-profit.sqlite3"
            capture_thread = threading.Thread(target=run_capture,
                args=(capture_stop,profit_path,read_profit_snapshot),
                name="qihui-profit-capture",daemon=True)
            capture_thread.start()
        preopen_stop = threading.Event()
        preopen_thread = threading.Thread(target=_run_preopen_schedule,
            args=(preopen_stop,lambda slot: preopen_relogin(slot,preopen_stop)),
            name="qihui-preopen-login",daemon=True)
        preopen_thread.start()
        try:
            yield
        finally:
            capture_stop.set()
            preopen_stop.set()
            sdk.MAINTENANCE.set()
            if capture_thread is not None:
                await asyncio.to_thread(capture_thread.join, 5)
            sdk.audit("maintenance_started")
            while not await asyncio.to_thread(sdk.drain_session):
                sdk.audit("maintenance_drain_pending")
            sdk.audit("maintenance_drained")
            await asyncio.to_thread(preopen_thread.join)
            if audit_path is not None:
                await asyncio.to_thread(sdk.close_audit)

    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)
    transition = threading.Lock()  # session lifecycle only; never held by trade commands
    # Only fingerprints of replaced credentials; no device binding or database.
    # Access is serialized by sdk.LOCK/IDLE. Retain at most 64 for 24 hours.
    replaced_tokens = OrderedDict()

    def token_fingerprint(bearer):
        return hashlib.sha256(bearer.encode()).digest()

    def prune_replaced():
        now = time.monotonic()
        while replaced_tokens and (len(replaced_tokens) > 64 or next(iter(replaced_tokens.values())) <= now):
            replaced_tokens.popitem(last=False)

    def remember_replaced(token):
        if token:
            replaced_tokens[token_fingerprint("Bearer " + token)] = time.monotonic() + 86400
            prune_replaced()

    def was_replaced(bearer):
        prune_replaced()
        return token_fingerprint(bearer) in replaced_tokens

    def replacement_event(bearer):
        # Called under the admission lock; this contains no account data.
        return {"session_error": "session_replaced"} if was_replaced(bearer) else None

    @app.middleware("http")
    async def guard(request: Request, call_next):
        if not equal(request.headers.get("x-qihui-access", ""), access):
            return JSONResponse(status_code=403, content={}, headers={"Cache-Control":"no-store"})
        # [用户截图取消] 不再自设64KB报文限制，HTTP及Pydantic负责协议解析。
        # Authentication and typed command validation remain unchanged.
        response = await call_next(request)
        response.headers["Cache-Control"] = "no-store"
        return response

    @app.exception_handler(RequestValidationError)
    async def invalid(request, exc):
        return JSONResponse(status_code=400, content={"error":"invalid_request"})

    def authenticated(bearer):
        # All callers hold the SDK admission lock.
        s = sdk.SESSION
        if s is not None and getattr(s,"preopen_relogin_pending",False) and equal(bearer,"Bearer "+s.token):
            # A scheduled intentional SDK lifecycle gap is not an expired
            # handset token. Do not queue user mutations into a future session.
            raise HTTPException(503,"preopen_relogin_in_progress")
        if s is None or s.stop.is_set() or getattr(s,"closing",False) or not equal(bearer, "Bearer "+s.token):
            if (s is not None and equal(bearer,"Bearer "+s.token)
                    and (getattr(s,"preopen_login",None) or {}).get("state")=="failed"):
                raise HTTPException(401,"preopen_relogin_failed",headers={"X-Qihui-Session-Reason":"preopen_relogin_failed"})
            if was_replaced(bearer):
                raise HTTPException(401, "session_replaced", headers={"X-Qihui-Session-Reason": "session_replaced"})
            raise HTTPException(401)
        return s

    def live_data(s):
        data = s.read()
        if not data or data.get("trade_mode") != "live" or data.get("simulation_orders") is not False:
            raise HTTPException(503)
        return data

    def current(s):
        data = dict(client_v1.project_snapshot(live_data(s)), direct_open_supported=True, direct_close_supported=True, order_feedback_supported=True)
        if getattr(s,"preopen_login",None) is not None:
            data["preopen_login"] = dict(s.preopen_login)
        if getattr(s,"sdk_initialized_at",None) is not None:
            data["sdk_initialized_at"] = s.sdk_initialized_at
        if getattr(s,"front_last_notice",None) is not None:
            data["front_last_notice"] = s.front_last_notice
        return data

    @app.post("/v1/trade/login")
    def login(body: Login):
        # A login is an explicit account selection. Same credentials reuse
        # the SDK session; different credentials replace it after drain.
        with transition:
            password = body.password.get_secret_value()
            broker_password = body.broker_password.get_secret_value()
            with sdk.LOCK:
                if sdk.MAINTENANCE.is_set():
                    raise HTTPException(503)
                s = sdk.SESSION
                active = s is not None and s.worker.is_alive() and not s.stop.is_set() and not s.closing
            reuse = active and s.matches(body.username,password,body.broker_account,broker_password)
            if s is not None and not reuse and s.worker.is_alive():
                sdk.close_session(s)
            def issue_token():
                # Caller holds the admission lock for the complete transition.
                if sdk.MAINTENANCE.is_set() or s is not sdk.SESSION or s.stop.is_set() or s.closing:
                    raise HTTPException(503)
                data = current(s)
                if reuse:
                    remember_replaced(s.token)
                s.token = secrets.token_urlsafe(32)
                s.drafts.clear()
                s.notify_updates()
                s.last_access = time.monotonic()
                return {"token":s.token,"snapshot":data}

            with sdk.IDLE:
                if sdk.MAINTENANCE.is_set():
                    raise HTTPException(503)
                if not reuse:
                    s = sdk.SESSION = sdk.Session(body.username,password,body.broker_account,broker_password)
                del password,broker_password
            s.ready.wait()
            with sdk.IDLE:
                if reuse:
                    # Keep the zero-inflight predicate and token rotation in
                    # the same lock acquisition. No old request can slip in.
                    sdk.IDLE.wait_for(lambda: not s.inflight or s.stop.is_set())
                reply = issue_token()
                s.preopen_credentials = (body.password, body.broker_password)
                return reply

    @app.get("/v1/trade/profit-calendar")
    def profit_calendar(year: int, authorization: str = Header(default=""), basis: str = "", day: str | None = None):
        from server.profit.daily_profit import BASIS as LEGACY_BASIS, Ledger, trade_date
        from server.profit.close_calendar import BASIS, CloseLedger
        if basis not in ("", BASIS):
            raise HTTPException(400, "unsupported_profit_basis")
        from datetime import datetime
        with sdk.LOCK:
            session = authenticated(authorization)
            scope = session.account_scope()
        current_year = datetime.now(client_v1.TZ).year
        if not current_year - 30 <= year <= current_year:
            raise HTTPException(400)
        # Never hold the SDK admission lock across database IO. Do not open
        # another brokerage session or change the authenticated trade state.
        try:
            profit_path = Path(state_path).resolve().parent / "daily-profit.sqlite3"
            start, end = f"{year:04d}-01-01", f"{year:04d}-12-31"
            if day is not None:
                try:
                    valid_day = basis == BASIS and trade_date(day) == day and start <= day <= end
                except ValueError:
                    valid_day = False
                if not valid_day:
                    raise HTTPException(400, "invalid_profit_day")
                details, truncated = CloseLedger(profit_path).details(scope, day)
                with sdk.LOCK:
                    if authenticated(authorization) is not session:
                        raise HTTPException(401)
                return {"year":year,"basis":BASIS,"records":[],"detail_day":day,
                        "details":details,"details_truncated":truncated}
            records = (CloseLedger(profit_path).calendar(scope, start, end) if basis
                       else Ledger(profit_path).read(scope, start, end))
        except HTTPException:
            raise
        except Exception:
            raise HTTPException(503, "profit_calendar_unavailable")
        with sdk.LOCK:
            if authenticated(authorization) is not session:
                raise HTTPException(401)
            attempt = enqueue(session,"trading_calendar",year)
        calendar = wait(attempt)["reply"]["trading_days"]
        with sdk.LOCK:
            if authenticated(authorization) is not session:
                raise HTTPException(401)
        return {"year": year, "basis": basis or LEGACY_BASIS, "records": records, "trading_days":calendar}

    @app.get("/v1/trade/snapshot")
    def snapshot(authorization: str = Header(default="")):
        with sdk.LOCK:
            s = authenticated(authorization)
            s.last_access = time.monotonic()
            return {"snapshot":current(s)}

    @app.post("/v1/trade/logout")
    def logout(authorization: str = Header(default="")):
        with transition:
            with sdk.LOCK:
                s = authenticated(authorization)
                s.closing = True
            sdk.close_session(s)
        return {}

    # Drafts are session-scoped. No extra wall-clock expiry.
    # Confirmation remains explicit and preserves the exact prepared payload.

    def enqueue(s, action, payload):
        # Caller holds LOCK; SDK objects are accessed only by its owner thread.
        done, result = threading.Event(), {"queued_at": time.monotonic()}
        s.commands.put_nowait((action,payload,done,result))
        s.inflight += 1
        s.wake_commands()
        return done,result

    def wait(attempt):
        done,result = attempt
        done.wait()  # worker releases waiters on completion or termination
        status = result.get("status",503)
        if status != 200:
            raise HTTPException(status)
        return result

    def preopen_relogin(slot, stop):
        """One owner-approved lifecycle operation; no order/cancel/replay."""
        with transition:
            if stop.is_set() or sdk.MAINTENANCE.is_set() or not _preopen_window(slot):
                return
            with sdk.LOCK:
                s = sdk.SESSION
                if (s is None or s.preopen_credentials is None
                        or not s.worker.is_alive() or s.stop.is_set() or s.closing):
                    sdk.audit("preopen_relogin_skipped_no_active_login")
                    return
            def record(target, state):
                # Gateway lifecycle evidence, never an inferred exchange login.
                # Only the selected account's current session receives it.
                with sdk.LOCK:
                    if target is not sdk.SESSION:
                        return
                    target.preopen_login = {"scheduled_at": slot.strftime("%Y-%m-%d %H:%M"), "state": state}
                    target.preopen_relogin_pending = False
                target.notify_updates()
                sdk.audit("preopen_relogin_result", state=state, scheduled_at=slot.strftime("%Y-%m-%d %H:%M"))

            dates = _preopen_calendar_dates(slot)
            calendar = {}
            for year in sorted({day.year for day in dates}):
                if stop.is_set() or sdk.MAINTENANCE.is_set() or not _preopen_window(slot):
                    return
                try:
                    with sdk.LOCK:
                        if s is not sdk.SESSION or s.stop.is_set() or s.closing:
                            return
                        attempt = enqueue(s,"trading_calendar",year)
                    if not attempt[0].wait(_preopen_remaining(slot)):
                        record(s,"calendar_unavailable")
                        return
                    result = wait(attempt)["reply"]["trading_days"]
                    if result is None:
                        record(s,"calendar_unavailable")
                        return
                    calendar.update({row["date"]: row["trading"] for row in result})
                except Exception:
                    record(s,"calendar_unavailable")
                    return
            if not all(day.isoformat() in calendar for day in dates):
                record(s,"calendar_unavailable")
                return
            if not all(calendar[day.isoformat()] is True for day in dates):
                return  # holiday/weekend is not a failed login

            try:
                # Close admission atomically for this explicitly scheduled lifecycle
                # operation, finish already-admitted commands, and ask the actual SDK
                # owner for order terminal state before closing any connection.
                with sdk.IDLE:
                    if (stop.is_set() or sdk.MAINTENANCE.is_set() or not _preopen_window(slot)
                            or s is not sdk.SESSION or s.closing or s.stop.is_set()):
                        return
                    s.preopen_relogin_pending = True
                    drained = sdk.IDLE.wait_for(lambda: not s.inflight or s.stop.is_set(),timeout=_preopen_remaining(slot))
                    probe = None if not drained or s.stop.is_set() else enqueue(s,"preopen_order_probe",None)
                if probe is None or not probe[0].wait(_preopen_remaining(slot)):
                    record(s,"orders_unavailable")
                    return
                try:
                    result = wait(probe)["reply"]
                except HTTPException:
                    record(s,"orders_unavailable")
                    return
                if not result["orders_known"]:
                    record(s,"orders_unavailable")
                    return
                if result["unfinished"]:
                    record(s,"skipped_unfinished")
                    return
                # The official TqApi initializer has a 60-second data deadline
                # (SDK 3.10.6 api.py:311); do not start an overdue renewal.
                if stop.is_set() or sdk.MAINTENANCE.is_set() or _preopen_remaining(slot) < 60:
                    record(s,"skipped_late")
                    return
                with sdk.LOCK:
                    credentials = s.preopen_credentials if not s.stop.is_set() else None
                    if credentials is not None:
                        tq_password, broker_password = credentials
                        token = s.token
                        s.closing = True
                if credentials is None:
                    record(s,"failed")
                    return
                s.notify_updates()
                if not sdk.close_session(s,timeout=_preopen_remaining(slot)):
                    record(s,"failed")
                    return  # never open a second live SDK while old owner survives
                # Do not begin a new scheduled login after the opening window.
                if not _preopen_window(slot):
                    record(s,"failed")
                    return
                with sdk.LOCK:
                    if stop.is_set() or sdk.MAINTENANCE.is_set():
                        return
                    try:
                        fresh = sdk.Session(s.username,tq_password.get_secret_value(),s.broker_account,broker_password.get_secret_value())
                    except Exception:
                        fresh = None
                    if fresh is not None:
                        fresh.token = token
                        fresh.preopen_relogin_pending = True
                        sdk.SESSION = fresh
                        fresh.preopen_credentials = (tq_password,broker_password)
                if fresh is None:
                    record(s,"failed")
                    return
                # Do not hold the scheduled lifecycle barrier into trading time.
                # Existing close_session stops admission; never start a second SDK
                # if the first owner is still exiting.
                if not fresh.ready.wait(_preopen_remaining(slot)):
                    sdk.close_session(fresh,timeout=0)
                    record(fresh,"failed")
                    return
                with sdk.LOCK:
                    initialized = not fresh.stop.is_set() and fresh.read() is not None
                    if not initialized:
                        fresh.preopen_credentials = None
                record(fresh,"sdk_initialized" if initialized else "failed")
            finally:
                # Unexpected exceptions must not leave a still-live, unclosed
                # session behind the temporary lifecycle barrier.
                with sdk.LOCK:
                    dangling = s is sdk.SESSION and s.preopen_relogin_pending
                if dangling:
                    record(s,"failed")

    def read_event(action, fields, authorization):
        if not fields["symbol"].partition(".")[0] or not fields["symbol"].partition(".")[2]:
            raise HTTPException(400)
        with sdk.LOCK:
            if sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
            s = authenticated(authorization)
            live_data(s)
            s.last_access = time.monotonic()
            attempt = enqueue(s,action,fields)
        result = wait(attempt)
        with sdk.LOCK:
            if authenticated(authorization) is not s or sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
            if action == "prepare" and result.get("draft_payload") is not None:
                public = result["reply"]["draft"]
                s.drafts[public["id"]] = {"payload":result["draft_payload"],"attempt":None}
        return result["reply"]

    @app.post("/v1/trade/ticket")
    def ticket(body: Ticket, authorization: str = Header(default="")):
        return read_event("ticket",body.model_dump(),authorization)

    def stream_session(authorization: str = Header(default="")):
        with sdk.LOCK:
            return authenticated(authorization), authorization

    async def updates(session, authorization, read, *, snapshot=False):
        loop=asyncio.get_running_loop()
        event=asyncio.Event()
        session.subscribe_updates(loop,event,notifications=snapshot)
        previous=None
        try:
            while True:
                event.clear()
                with sdk.LOCK:
                    invalid = (session is not sdk.SESSION or session.stop.is_set() or getattr(session,"closing",False)
                               or not equal(authorization,"Bearer "+session.token))
                    terminal = replacement_event(authorization) if invalid else None
                if invalid:
                    if terminal is not None:
                        yield ServerSentEvent(data=terminal)
                    return
                try:
                    payload=await asyncio.to_thread(read)
                except HTTPException as exc:
                    if exc.status_code in (401,403,503):
                        with sdk.LOCK:
                            terminal = replacement_event(authorization)
                        if terminal is not None:
                            yield ServerSentEvent(data=terminal)
                        return
                    raise
                # Reading on the worker can suspend across logout or token
                # rotation. Revalidate before publishing any resulting frame.
                with sdk.LOCK:
                    invalid = (session is not sdk.SESSION or session.stop.is_set() or getattr(session,"closing",False)
                               or not equal(authorization,"Bearer "+session.token))
                    terminal = replacement_event(authorization) if invalid else None
                if invalid:
                    if terminal is not None:
                        yield ServerSentEvent(data=terminal)
                    return
                # Timestamp ages are diagnostics, not changes in broker data.
                comparable=payload
                if snapshot:
                    comparable={"snapshot":{k:v for k,v in payload["snapshot"].items()
                                if k not in ("snapshot_age_ms","sdk_update_age_ms")}}
                if payload.get("sdk_notifications") or comparable != previous:
                    yield ServerSentEvent(data=payload)
                    previous=comparable
                await event.wait()
        finally:
            session.unsubscribe_updates(loop,event)

    @app.get("/v1/trade/stream/snapshot",response_class=EventSourceResponse)
    async def stream_snapshot(identity=Depends(stream_session)):
        session,authorization=identity
        def read():
            with sdk.LOCK:
                if authenticated(authorization) is not session:
                    raise HTTPException(401)
                attempt = enqueue(session,"sdk_notifications",None)
            notices = wait(attempt)["reply"]["sdk_notifications"]
            with sdk.LOCK:
                if authenticated(authorization) is not session:
                    raise HTTPException(401)
                payload = {"snapshot":current(session)}
            if notices:
                payload["sdk_notifications"] = notices
            return payload
        async for event in updates(session,authorization,read,snapshot=True):
            yield event

    @app.get("/v1/trade/stream/orders",response_class=EventSourceResponse)
    async def stream_orders(identity=Depends(stream_session)):
        session, authorization = identity
        def read():
            with sdk.LOCK:
                if authenticated(authorization) is not session:
                    raise HTTPException(401)
                rows = session.read_order_feedback()
                if rows is None:
                    raise HTTPException(503)
                return {"order_feedback": rows}
        async for event in updates(session, authorization, read):
            yield event

    @app.post("/v1/trade/stream/ticket",response_class=EventSourceResponse)
    async def stream_ticket(body: Ticket,identity=Depends(stream_session)):
        session,authorization=identity
        fields=body.model_dump()
        async for event in updates(session,authorization,lambda:read_event("ticket",fields,authorization)):
            yield event

    @app.post("/v1/trade/price_step")
    def price_step(body: PriceStep, authorization: str = Header(default="")):
        return read_event("price_step",body.model_dump(),authorization)

    @app.post("/v1/trade/prepare")
    def prepare(body: Prepare, authorization: str = Header(default="")):
        return read_event("prepare",body.model_dump(),authorization)

    @app.post("/v1/trade/confirm")
    def confirm(body: Confirm, authorization: str = Header(default="")):
        with sdk.LOCK:
            if sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
            s = authenticated(authorization)
            now = time.monotonic()
            record = s.drafts.get(body.confirmation_id)
            if record is None:
                raise HTTPException(409)
            attempt = record["attempt"]
            if attempt is None:
                # Atomic claim before queue admission. Never re-price, re-size,
                # change offset, or create a replacement order on retry.
                attempt = record["attempt"] = enqueue(s,"order",record["payload"])
                s.last_access = now
        wait(attempt)
        return {"message":"网关已接收委托，等待柜台回报"}

    def submit_confirmed(body, authorization, offset):
        # The user confirmed the exact explicit price and quantity on the phone.
        # Do not request a ticket, reprice, or wait for a quote/guarantee estimate.
        with sdk.LOCK:
            if sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
            session = authenticated(authorization)
            quantity = client_v1.qty(body.quantity)
            price = client_v1.positive(body.price)
            if quantity is None or price is None:
                raise HTTPException(400)
            try:
                payload = sdk.validate_order(dict(id=body.id,symbol=body.symbol,
                    direction=body.direction,offset=offset,quantity=quantity,price=price))
            except (ValueError,TypeError,OverflowError):
                raise HTTPException(400)
            # Forward the confirmed instruction on the SDK owner thread.
            attempt = enqueue(session,"order",payload)
            session.last_access = time.monotonic()
        wait(attempt)
        return {"message":"网关已接收委托，等待柜台回报"}

    @app.post("/v1/trade/submit_open")
    def submit_open(body: SubmitOpen, authorization: str = Header(default="")):
        return submit_confirmed(body, authorization, "OPEN")

    @app.post("/v1/trade/submit_close")
    def submit_close(body: SubmitClose, authorization: str = Header(default="")):
        return submit_confirmed(body, authorization, body.offset)

    @app.post("/v1/trade/cancel")
    def cancel(body: Cancel, authorization: str = Header(default="")):
        with sdk.LOCK:
            if sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
            s = authenticated(authorization)
            s.last_access = time.monotonic()
            attempt = enqueue(s,"cancel",body.id)
        wait(attempt)
        return {"message":"网关已接收撤单请求，等待柜台回报"}

    @app.get("/v1/trade/bank-transfer/capability")
    def bank_transfer_capability(authorization: str = Header(default="")):
        with sdk.LOCK:
            if sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
            s = authenticated(authorization)
            live_data(s)
            attempt = enqueue(s, "bank_transfer_capability", None)
        result = wait(attempt)
        with sdk.LOCK:
            if authenticated(authorization) is not s or sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
        return result["reply"]

    @app.get("/v1/trade/health")
    def health():
        with sdk.LOCK:
            s = sdk.SESSION
            active = bool(s is not None and s.worker.is_alive() and not s.stop.is_set() and not s.closing)
            data = client_v1.project_snapshot(s.read()) if active else None
            return {"mode":"live","transport":"fastapi-uvicorn","protocol_version":1,
                    "maintenance":sdk.MAINTENANCE.is_set(),"session_active":active,
                    "snapshot_ready":bool(data and data["snapshot_ready"]),
                    "snapshot_age_ms":data.get("snapshot_age_ms") if data else None,
                    "sdk_update_age_ms":data.get("sdk_update_age_ms") if data else None,
                    "positions":len(data["positions"]) if data else None,
                    "orders":len(data["orders"]) if data else None,
                    "fills":len(data["fills"]) if data else None,
                    "account_fields_available":sorted(k for k,v in data["account"].items()
                        if v is not None and v != "--") if data else [],
                    "broker_connection_verified":False,
                    "preopen_login":getattr(s,"preopen_login",None) if s is not None else None}
    return app


def app_factory():
    # The existing environment variable locates the account state directory.
    # The legacy intent DB itself is no longer read, written or required.
    path = Path(os.environ["QIHUI_LIVE_INTENT_DB"]).resolve()
    return create_app(os.environ["QIHUI_TRADE_ACCESS_KEY"], path,
                      audit_path=path.parent/"live-trade-audit.jsonl", profit_capture=True)
