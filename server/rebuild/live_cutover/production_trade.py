"""Production Galaxy live HTTP adapter: FastAPI + Pydantic + official TqAccount session.

The SDK is the sole account/order/position authority.
The existing SQLite intent ledger and SDK command safety adapter are reused;
the old BaseHTTPRequestHandler is never started by this entrypoint.
"""
import asyncio
import hmac
import os
import queue
import secrets
import threading
import time
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Literal

from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, SecretStr

from . import trade_gateway as sdk


class Body(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)


class Login(Body):
    username: str = Field(min_length=1, max_length=512)
    password: SecretStr = Field(min_length=1, max_length=512)
    mode: Literal["live"]


class Order(Body):
    id: str = Field(pattern=r"^[a-f0-9]{32}$")
    symbol: str = Field(min_length=1, max_length=64)
    direction: Literal["BUY", "SELL"]
    offset: Literal["OPEN", "CLOSE", "CLOSETODAY"]
    quantity: int = Field(gt=0)
    price: float = Field(gt=0)


class Funding(Body):
    symbol: str = Field(min_length=1, max_length=64)


class Cancel(Body):
    id: str = Field(min_length=1, max_length=128)


def equal(a, b):
    return hmac.compare_digest(a.encode(), b.encode())


def create_app(access, ledger_path, *, owner_username, audit_path=None, auto_login=False):
    if not isinstance(access, str) or len(access) < 32 or not access.isascii():
        raise ValueError("private trade access required")
    if not isinstance(owner_username, str) or not owner_username:
        raise ValueError("private owner account required")
    if sdk.TRADE_MODE != "live":
        raise ValueError("live only")

    async def recover(stop):
        supervisor = sdk.RecoverySupervisor()
        while not stop.is_set():
            if not sdk.MAINTENANCE.is_set():
                try:
                    await asyncio.to_thread(supervisor.tick, time.monotonic())
                except Exception as exc:
                    sdk.audit("recovery_error", error_type=type(exc).__name__)
            try:
                await asyncio.wait_for(stop.wait(), timeout=.5)
            except TimeoutError:
                pass

    @asynccontextmanager
    async def lifespan(app):
        if sdk.SESSION is not None and sdk.SESSION.worker.is_alive():
            raise RuntimeError("another SDK session is active")
        sdk.SESSION = None
        sdk.LAST_LOGIN = 0.
        sdk.MAINTENANCE.clear()
        sdk.AUTO_RECOVERY_PAUSED.clear()
        sdk.ORDER_LEDGER = sdk.OrderIntentLedger(ledger_path)
        if audit_path is not None:
            sdk.configure_audit(str(audit_path))
        if auto_login:
            if sdk.startup_credentials() is None or sdk.startup_credentials()[0] != owner_username:
                raise RuntimeError("configured live credentials required")
        stop = asyncio.Event()
        recovery = asyncio.create_task(recover(stop)) if auto_login else None
        try:
            yield
        finally:
            sdk.MAINTENANCE.set()
            stop.set()
            if recovery is not None:
                await recovery
            sdk.audit("maintenance_started")
            while not await asyncio.to_thread(sdk.drain_session):
                sdk.audit("maintenance_drain_pending")
            sdk.audit("maintenance_drained")

    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)

    @app.middleware("http")
    async def guard(request: Request, call_next):
        if not equal(request.headers.get("x-qihui-access", ""), access):
            return JSONResponse(status_code=403, content={}, headers={"Cache-Control":"no-store"})
        if request.method == "POST":
            size = request.headers.get("content-length", "")
            if (request.headers.get("transfer-encoding") or not size.isdecimal()
                    or len(size) > 4 or not 0 < int(size) <= 8192):
                return JSONResponse(status_code=400, content={}, headers={"Cache-Control":"no-store"})
        response = await call_next(request)
        response.headers["Cache-Control"] = "no-store"
        return response

    @app.exception_handler(RequestValidationError)
    async def invalid(request, exc):
        return JSONResponse(status_code=400, content={"error":"invalid_request"})

    def authenticated(bearer):
        # All callers hold the SDK admission lock.
        s = sdk.SESSION
        if s is None or s.stop.is_set() or not equal(bearer, "Bearer "+s.token):
            raise HTTPException(401)
        return s

    def current(s):
        data = s.read()
        if not data or data.get("trade_mode") != "live" or data.get("simulation_orders") is not False:
            raise HTTPException(503)
        return data

    @app.post("/v1/trade/login")
    def login(body: Login):
        with sdk.LOCK:
            if sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
            if not equal(body.username, owner_username):
                raise HTTPException(403)
            now = time.monotonic()
            if now-sdk.LAST_LOGIN < 5:
                raise HTTPException(429)
            sdk.LAST_LOGIN = now
            password = body.password.get_secret_value()
            s = sdk.SESSION
            if s is not None and s.worker.is_alive():
                if s.stop.is_set() or s.inflight:
                    raise HTTPException(409)
                if not s.matches(body.username,password):
                    raise HTTPException(403)
                s.last_access = now
            else:
                s = sdk.SESSION = sdk.Session(body.username,password)
            del password
        if not s.ready.wait(60):
            raise HTTPException(503)
        with sdk.LOCK:
            if sdk.MAINTENANCE.is_set() or s is not sdk.SESSION or s.stop.is_set():
                raise HTTPException(503)
            if s.inflight:
                raise HTTPException(409)
            data = current(s)
            s.token = secrets.token_urlsafe(32)
            s.last_access = time.monotonic()
            sdk.AUTO_RECOVERY_PAUSED.clear()
            return {"token":s.token,"snapshot":data}

    @app.get("/v1/trade/snapshot")
    def snapshot(authorization: str = Header(default="")):
        with sdk.LOCK:
            s = authenticated(authorization)
            s.last_access = time.monotonic()
            return {"snapshot":current(s)}

    @app.post("/v1/trade/logout")
    def logout(authorization: str = Header(default="")):
        with sdk.LOCK:
            s = authenticated(authorization)
            if s.inflight:
                raise HTTPException(409)
            sdk.AUTO_RECOVERY_PAUSED.set()
            s.stop.set()
        return {}

    def dispatch(action,payload,authorization):
        done,result = threading.Event(),{}
        with sdk.LOCK:
            if sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
            s = authenticated(authorization)
            if s.mode != "live":
                raise HTTPException(403)
            data = current(s)
            # Snapshot freshness is NOT proof of broker connectivity. Do not
            # treat the absence of SDK changes in a closed market as a fault.
            age = data.get("snapshot_age_ms")
            if data.get("order_submission_enabled") is not True or age is None or not 0 <= age <= 5000:
                raise HTTPException(503)
            s.last_access = time.monotonic()
            if s.inflight:
                raise HTTPException(409)
            try:
                s.commands.put_nowait((action,payload,done,result))
            except queue.Full:
                raise HTTPException(429)
            s.inflight += 1
        if not done.wait(12):
            with sdk.LOCK:
                if not done.is_set():
                    if not result.get("started"):
                        result["abandoned"] = True
                    sdk.audit("command_wait_timeout",action=action,id=payload[0] if action=="order" else payload)
                    raise HTTPException(503)
        status = result.get("status",503)
        if status != 200:
            raise HTTPException(status)
        return {"broker_acknowledged":False,"local_request_processed":True}

    @app.post("/v1/trade/funding")
    def funding(body: Funding, authorization: str = Header(default="")):
        try:
            sdk.validate_order({"id":"0"*32,"symbol":body.symbol,"direction":"BUY",
                                "offset":"OPEN","quantity":1,"price":1.0})
        except (ValueError,TypeError,OverflowError):
            raise HTTPException(400)
        with sdk.LOCK:
            if sdk.MAINTENANCE.is_set():
                raise HTTPException(503)
            s = authenticated(authorization)
            if s.mode != "live":
                raise HTTPException(403)
            current(s)
            s.last_access = time.monotonic()
            return {"funding":s.funding.request(body.symbol)}

    @app.post("/v1/trade/order")
    def order(body: Order, authorization: str = Header(default="")):
        try:
            payload = sdk.validate_order(body.model_dump())
        except (ValueError,TypeError,OverflowError):
            raise HTTPException(400)
        return dispatch("order",payload,authorization)

    @app.post("/v1/trade/cancel")
    def cancel(body: Cancel, authorization: str = Header(default="")):
        return dispatch("cancel",body.id,authorization)

    @app.get("/v1/trade/health")
    def health():
        with sdk.LOCK:
            s = sdk.SESSION
            return {"mode":"live","transport":"fastapi-uvicorn",
                    "maintenance":sdk.MAINTENANCE.is_set(),
                    "session_active":bool(s is not None and s.worker.is_alive() and not s.stop.is_set()),
                    "snapshot_ready":bool(s is not None and not s.stop.is_set() and s.read() is not None)}
    return app


def app_factory():
    # Keep the production ledger in the existing working directory.
    # Refuse a missing database instead of silently creating an empty ledger.
    path = Path(os.environ["QIHUI_LIVE_INTENT_DB"]).resolve()
    if not path.is_file():
        raise RuntimeError("live intent ledger is missing")
    if os.environ.get("QIHUI_LIVE_BROKER") != "Y银河期货" or not all(os.environ.get(k) for k in ("QIHUI_LIVE_ACCOUNT","QIHUI_LIVE_PASSWORD")):
        raise RuntimeError("Galaxy account configuration missing")
    return create_app(os.environ["QIHUI_TRADE_ACCESS_KEY"], path,
                      owner_username=os.environ["QIHUI_LIVE_TQ_USERNAME"],
                      audit_path=path.parent/"trade-audit.jsonl",
                      auto_login=os.environ.get("QIHUI_TRADE_AUTO_LOGIN")=="1")
