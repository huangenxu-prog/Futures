"""Isolated TqKq only. Run from the repository root in one Uvicorn worker."""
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

from fastapi import FastAPI, Header, HTTPException
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, SecretStr

from server import trade_gateway as protocol


class Body(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)


class Login(Body):
    username: str = Field(min_length=1, max_length=512)
    password: SecretStr = Field(min_length=1, max_length=512)
    mode: Literal["simulation"] = "simulation"


class Order(Body):
    id: str = Field(pattern=r"^[a-f0-9]{32}$")
    symbol: str = Field(max_length=64)
    direction: Literal["BUY", "SELL"]
    offset: Literal["OPEN", "CLOSE", "CLOSETODAY"]
    quantity: int = Field(gt=0)
    price: float = Field(gt=0, allow_inf_nan=False)


class Cancel(Body):
    id: str = Field(min_length=1, max_length=128)


def safe_equal(a, b):
    return hmac.compare_digest(a.encode(), b.encode())


def create_app(access, ledger_path, *, session_factory=protocol.Session):
    if not isinstance(access, str) or len(access) < 32 or not access.isascii():
        raise ValueError("private simulator access key required")
    if protocol.TRADE_MODE != "simulation":
        raise ValueError("simulation only")
    session = None
    next_login = 0.

    @asynccontextmanager
    async def lifespan(app):
        nonlocal session
        protocol.ORDER_LEDGER = protocol.OrderIntentLedger(ledger_path)
        try:
            yield
        finally:
            with protocol.LOCK:
                if session is not None:
                    session.stop.set()
            if session is not None:
                await asyncio.to_thread(session.worker.join, 15)

    app = FastAPI(lifespan=lifespan, docs_url=None,
                  redoc_url=None, openapi_url=None)

    @app.middleware("http")
    async def limit_request(request, call_next):
        if not safe_equal(request.headers.get("x-qihui-access", ""), access):
            return JSONResponse(status_code=403, content={})
        if request.method == "POST":
            size = request.headers.get("content-length", "")
            if (request.headers.get("transfer-encoding") or not size.isdecimal()
                    or len(size) > 4 or not 0 < int(size) <= 8192):
                return JSONResponse(status_code=400, content={})
        return await call_next(request)

    @app.exception_handler(RequestValidationError)
    async def invalid_body(request, exc):
        return JSONResponse(status_code=400, content={"error": "invalid_request"})

    def authenticated(bearer):
        # Caller holds the same lock as the SDK command queue and shutdown.
        if session is None or session.stop.is_set() or not safe_equal(bearer, "Bearer " + session.token):
            raise HTTPException(401)
        session.last_access = time.monotonic()
        return session

    def current(s):
        data = s.read()
        if not data or data.get("trade_mode") != "simulation" or not data.get("simulation_orders"):
            raise HTTPException(503)
        return data

    @app.post("/v1/trade/login")
    def login(body: Login):
        nonlocal session, next_login
        password = body.password.get_secret_value()
        with protocol.LOCK:
            now = time.monotonic()
            if now < next_login:
                raise HTTPException(429)
            next_login = now + 5
            if session is not None and session.worker.is_alive():
                if session.stop.is_set() or session.inflight:
                    raise HTTPException(409)
                if not session.matches(body.username, password):
                    raise HTTPException(403)
            else:
                session = session_factory(body.username, password)
            s = session
        if not s.ready.wait(60):
            raise HTTPException(503)
        with protocol.LOCK:
            if s is not session or s.stop.is_set() or s.inflight:
                raise HTTPException(503)
            data = current(s)
            s.token = secrets.token_urlsafe(32)
            s.last_access = time.monotonic()
            return {"token": s.token, "snapshot": data}

    @app.get("/v1/trade/snapshot")
    def snapshot(authorization: str = Header(default="")):
        with protocol.LOCK:
            return {"snapshot": current(authenticated(authorization))}

    @app.post("/v1/trade/logout")
    def logout(authorization: str = Header(default="")):
        with protocol.LOCK:
            s = authenticated(authorization)
            if s.inflight:
                raise HTTPException(409)
            s.stop.set()
            return {}

    def dispatch(action, payload, authorization):
        done, result = threading.Event(), {}
        with protocol.LOCK:
            s = authenticated(authorization)
            data = current(s)
            age = data.get("sdk_update_age_ms")
            if data.get("order_submission_enabled") is not True or age is None or age > 5000:
                raise HTTPException(503)
            if s.inflight:
                raise HTTPException(409)
            try:
                s.commands.put_nowait((action, payload, done, result))
            except queue.Full:
                raise HTTPException(429)
            s.inflight += 1
        if not done.wait(12):
            with protocol.LOCK:
                if not done.is_set():
                    if not result.get("started"):
                        result["abandoned"] = True
                    raise HTTPException(503)
        status = result.get("status", 503)
        if status != 200:
            raise HTTPException(status)
        return {"broker_acknowledged": False, "local_request_processed": True}

    @app.post("/v1/trade/order")
    def order(body: Order, authorization: str = Header(default="")):
        try:
            payload = protocol.validate_order(body.model_dump())
        except ValueError:
            raise HTTPException(400)
        return dispatch("order", payload, authorization)

    @app.post("/v1/trade/cancel")
    def cancel(body: Cancel, authorization: str = Header(default="")):
        return dispatch("cancel", body.id, authorization)

    return app


def app_factory():
    if os.environ.get("QIHUI_REBUILD_CLOUD_SIM") != "1":
        raise ValueError("isolated cloud simulation must be enabled explicitly")
    path = Path(os.environ["QIHUI_REBUILD_TRADE_STATE"]).resolve()
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    protocol.configure_audit(str(path / "sim-audit.jsonl"))
    return create_app(os.environ["QIHUI_TRADE_PILOT_KEY"], path / "sim-order-intents.db")
