"""Isolated read-only market-service candidate. No production deployment.

TqSdk owns its event loop in one worker thread. FastAPI owns HTTP/SSE.
The configured subscription set is independent of HTTP requests.
"""
import asyncio
import hmac
import json
import logging
import math
import os
import queue
import re
import sqlite3
import threading
import time
from bisect import bisect_left
from collections import deque
from contextlib import asynccontextmanager, closing
from dataclasses import dataclass
from pathlib import Path
from numbers import Real

from fastapi import APIRouter, Depends, FastAPI, Header, HTTPException, Query, Request
from fastapi.routing import APIRoute
from starlette.middleware.gzip import GZipMiddleware
from sse_gzip import CandleSSEGzip
from fastapi.sse import EventSourceResponse, ServerSentEvent
from quotes import QuoteBoard, product_for, watch_main, RecoveryBackoff
from quotes import finite
from catalog import Catalog, refresh_catalog, watch_exact
from options import OptionBook, collect_chain, option_underlying
from history import Archive
from ranking import RankingService, FIELDS, parse_day, CHINA
from option_greeks import OptionGreeksService
from datetime import date, datetime
from serial_history import SerialHistory, current_live_bars, exact_future, MAX_DEPTH

SYMBOL = re.compile(r"(?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+[0-9]{3,4}")

LIVE_STARTUP_WAIT = 18.0  # within the frozen client's 25s HTTP timeout
WARM_PERIODS = (1800, 300, 3600, 900, 86400)
# [项目设计·用户2026-12-22明确授权] 非自选主力仅预热15m/30m/日线；
# 自选继续由原 /v1/cache/warm 使用完整 WARM_PERIODS，按需K线入口不变。
MAIN_WARM_PERIODS = (1800, 900, 86400)
# [项目设计·用户2026-12-22明确授权] 24 products omitted ONLY from
# automatic K-line warming; direct SDK requests, quote board and catalog stay intact.
OWNER_PREWARM_EXCLUDED_PRODUCTS = frozenset({
    "CFFEX.IC", "CFFEX.IF", "CFFEX.IH", "CFFEX.IM",
    "CFFEX.T", "CFFEX.TF", "CFFEX.TL", "CFFEX.TS",
    "CZCE.CY", "CZCE.JR", "CZCE.PF", "CZCE.PM", "CZCE.RI", "CZCE.WH", "CZCE.ZC",
    "DCE.bb", "DCE.fb", "DCE.lg", "DCE.rr",
    "GFEX.pd", "GFEX.pt", "SHFE.ad", "SHFE.op", "SHFE.wr",
})
PRODUCT = re.compile(r"(?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+")

def normalize(symbol):
    if not SYMBOL.fullmatch(symbol):
        raise ValueError("invalid symbol")
    match = re.fullmatch(r"(CZCE\.[A-Z]+)([0-9]{4})", symbol)
    if not match:
        return symbol
    product, yymm = match.groups()
    year, month = 2000 + int(yymm[:2]), int(yymm[2:])
    now_year = time.gmtime(time.time() + 8 * 3600).tm_year
    if not 1 <= month <= 12 or not now_year - 1 <= year <= now_year + 2:
        raise ValueError("ambiguous CZCE delivery month")
    return product + yymm[1:]

@dataclass(frozen=True)
class Config:
    keys: tuple
    access: str
    auth: Path
    archive: Path
    capacity: int | None = None
    pilot_archive: Path | None = None
    warm_limit: int | None = None
    warm_all_main: bool = False
    serial_history: bool = False
    # [用户截图取消] 不再强制1200常驻；沿用小Q已证实200初始图表需求。
    # 实际更深需求由已有SDK订阅入口扩展，10000原生上限不变。
    live_depth: int = 200
    prewarm_excluded_products: frozenset[str] = frozenset()

    def __post_init__(self):
        if not isinstance(self.live_depth, int) or isinstance(self.live_depth, bool) or not 1 <= self.live_depth <= MAX_DEPTH:
            raise ValueError("invalid live Kline depth")

    @classmethod
    def from_env(cls):
        raw = json.loads(os.environ["QIHUI_REBUILD_KEYS"])
        keys = tuple(dict.fromkeys((normalize(s), int(p)) for s, p in raw))
        access = os.environ["QIHUI_MARKET_ACCESS_KEY"]
        # Production admission follows verified business demand; old resource caps are retired.
        capacity = warm_limit = None
        if not keys or any(p <= 0 or (p > 86400 and p % 86400) for _, p in keys):
            raise ValueError("invalid configured series")
        if len(access) < 32 or not access.isascii():
            raise ValueError("invalid access configuration")
        return cls(keys, access, Path(os.environ["TQ_AUTH_FILE"]),
                   Path(os.environ["QIHUI_REBUILD_ARCHIVE"]),
                   capacity=capacity, warm_limit=warm_limit,
                   warm_all_main=os.environ.get("QIHUI_MARKET_WARM_ALL_MAIN") == "1",
                   pilot_archive=Path(os.environ["QIHUI_REBUILD_PILOT_ARCHIVE"]),
                   # Owner uses the free SDK: no paid historical-series credentials.
                   # Use the existing verified rolling-serial history path in production.
                   serial_history=True,
                   live_depth=200, prewarm_excluded_products=OWNER_PREWARM_EXCLUDED_PRODUCTS)

def sdk_finite(value):
    # Accept Python/numpy real numbers, not strings, booleans, or NA.
    if isinstance(value, bool) or not isinstance(value, Real):
        return False
    try:
        return math.isfinite(value)
    except (TypeError, ValueError, OverflowError):
        return False


def convert(serial):
    """Use NumPy column operations on normal SDK DataFrames.

    Preserve scalar validation for unusual dtypes, uninitialized prefixes
    and any invalid/ambiguous row. Never repair or synthesize SDK candles.
    """
    import numpy as np
    import pandas as pd
    if not isinstance(serial, pd.DataFrame) or serial.empty:
        return _convert_scalar(serial)
    names = ("datetime", "id", "open", "high", "low", "close", "volume")
    if not serial.columns.is_unique or not all(name in serial for name in names):
        return _convert_scalar(serial)
    columns = {name: serial[name].to_numpy(copy=False) for name in names}
    for a in columns.values():
        if a.dtype.kind not in ("i", "u", "f") or a.dtype.itemsize > 8 or not np.isfinite(a).all():
            return _convert_scalar(serial)
    dt, ident, op, hi, lo, cl, volume = (columns[n] for n in names)
    # Stay within exact integer/float comparison domains. Nanosecond stamps
    # are converted directly to int64, never via a common float matrix.
    if (np.any(dt <= 0) or np.any(dt >= 2**63) or
            (dt.dtype.kind == "f" and np.any(dt != np.floor(dt))) or
            any(np.any(a < 0) or np.any(a >= 2**53) or
                (a.dtype.kind == "f" and np.any(a != np.floor(a))) for a in (ident, volume)) or
            any(np.any(a <= -2**53) or np.any(a >= 2**53) for a in (op, hi, lo, cl))):
        return _convert_scalar(serial)
    times = dt.astype(np.int64) // 1_000_000_000
    ids = ident.astype(np.int64)
    if (np.any(times <= 0) or np.any(np.diff(times) <= 0) or np.any(np.diff(ids) != 1)
            or np.any(hi < op) or np.any(hi < cl) or np.any(lo > op) or np.any(lo > cl)):
        return _convert_scalar(serial)
    rows = [dict(time=ts, open=o, high=h, low=l, close=c, volume=v)
            for ts,o,h,l,c,v in zip(times.tolist(), op.astype(np.float64).tolist(),
                hi.astype(np.float64).tolist(), lo.astype(np.float64).tolist(),
                cl.astype(np.float64).tolist(), volume.astype(np.int64).tolist())]
    for name, source in (("openInterest", "open_oi"), ("closeInterest", "close_oi")):
        if source not in serial:
            continue
        a = serial[source].to_numpy(copy=False)
        if a.dtype.kind not in ("i", "u", "f") or a.dtype.itemsize > 8:
            return _convert_scalar(serial)
        if np.any(a >= 2**53):
            return _convert_scalar(serial)
        valid = np.isfinite(a) & (a >= 0)
        if a.dtype.kind == "f":
            valid &= a == np.floor(a)
        for i in np.flatnonzero(valid).tolist():
            rows[i][name] = int(a[i])
    return tuple(rows)


def _convert_scalar(serial):
    """Reference validation and compatibility path for unusual SDK windows."""
    result = []
    for row in serial.itertuples(index=False):
        values = (row.datetime, row.id, row.open, row.high, row.low, row.close, row.volume)
        if not all(sdk_finite(v) for v in values) or row.datetime <= 0:
            continue
        ident, ts = int(row.id), int(row.datetime) // 1_000_000_000
        if (ts <= 0 or int(row.datetime) != row.datetime or ident < 0 or ident != row.id
                or row.volume < 0 or int(row.volume) != row.volume
                or row.high < max(row.open, row.close) or row.low > min(row.open, row.close)
                or (result and ts <= result[-1]["time"])):
            # [用户截图取消] 忽略单条无效历史记录，不拒绝其他真实K线。
            continue
        bar = dict(time=ts, open=float(row.open), high=float(row.high),
                   low=float(row.low), close=float(row.close), volume=int(row.volume))
        for name, source in (("openInterest", "open_oi"), ("closeInterest", "close_oi")):
            v = getattr(row, source, None)
            if sdk_finite(v) and v >= 0 and int(v) == v:
                bar[name] = int(v)
        result.append(bar)
    return tuple(result)

def live_wire_bars(serial):
    """Only encode actual SDK fields; no local ID continuity or OHLC rules.

    The initialized SDK DataFrame can still have leading padding (datetime=0).
    NaN/infinite required values cannot be represented by the JSON/Swift wire.
    Historical archive verification remains separate from realtime encoding.
    """
    rows = []
    for row in serial.itertuples(index=False):
        # [用户明确授权 2026-12-15] SDK padding must not enter Vela.
        if sdk_finite(row.datetime) and row.datetime <= 0:
            continue
        if any(isinstance(v, Real) and not isinstance(v, bool) and math.isnan(v)
               for v in (row.open, row.close)):
            continue
        if not all(sdk_finite(v) for v in
                   (row.datetime, row.open, row.high, row.low, row.close, row.volume)):
            raise ValueError("unencodable_sdk_candle")
        if int(row.datetime) != row.datetime or int(row.volume) != row.volume:
            raise ValueError("unencodable_sdk_integer")
        bar = dict(time=int(row.datetime)//1_000_000_000, open=float(row.open),
                   high=float(row.high), low=float(row.low), close=float(row.close),
                   volume=int(row.volume))
        for name, source in (("openInterest", "open_oi"), ("closeInterest", "close_oi")):
            v = getattr(row, source, None)
            if sdk_finite(v) and int(v) == v:
                bar[name] = int(v)
        rows.append(bar)
    return tuple(rows)


def closed_archive_delta(previous, current):
    """Only persist new or corrected completed SDK candles.

    The live collector advances its baseline after handing the delta to the
    ordered retrying archive writer.
    """
    if current == previous:
        return ()
    by_time = {row["time"]: row for row in previous}
    return tuple(row for row in current if by_time.get(row["time"]) != row)


class ArchiveWriter:
    """Single FIFO writer on the ASGI loop, independent of the SDK loop.

    Queue only new/corrected completed rows. Retry the same batch before
    later writes so an older retry cannot overwrite a newer correction.
    Never pass mutable SDK objects across threads.
    """
    # Bound transaction size in batches, not history length. Do not wait
    # for a batch to fill or impose a timer on the live producer.
    MAX_TRANSACTION_BATCHES = 64

    def __init__(self, archive, retry_delay=0.25):
        self.archive = archive
        self.queue = asyncio.Queue()
        self.retry_delay = retry_delay
        self.pending_rows = 0
        self.failures = 0
        self.last_error = None

    def submit(self, key, rows):
        if rows:
            self.pending_rows += len(rows)
            self.queue.put_nowait((key, rows))

    def health(self):
        return dict(queued_batches=self.queue.qsize(),
                    pending_rows=self.pending_rows,
                    failures=self.failures, last_error=self.last_error)

    async def run(self):
        while True:
            batches = [await self.queue.get()]
            while len(batches) < self.MAX_TRANSACTION_BATCHES:
                try:
                    batches.append(self.queue.get_nowait())
                except asyncio.QueueEmpty:
                    break
            row_count = sum(len(rows) for _, rows in batches)
            delay = self.retry_delay
            while True:
                try:
                    await asyncio.to_thread(self.archive.save_many, batches)
                except (sqlite3.Error, OSError) as exc:
                    self.failures += 1
                    self.last_error = type(exc).__name__
                    await asyncio.sleep(delay)
                    delay = min(delay * 2, 5.0)
                else:
                    self.last_error = None
                    self.pending_rows -= row_count
                    for _ in batches:
                        self.queue.task_done()
                    break

    async def close(self, task, timeout=5.0):
        # The feed must stop submitting before drain. Shutdown is bounded
        # even during a persistent disk failure; expose unsaved row count.
        try:
            await asyncio.wait_for(self.queue.join(), timeout)
        except asyncio.TimeoutError:
            logging.getLogger(__name__).error(
                "archive_shutdown_pending rows=%d", self.pending_rows)
        finally:
            task.cancel()
            await asyncio.gather(task, return_exceptions=True)


def intraday_session(rows):
    """Use the pinned SDK's own timestamp-to-trading-day convention."""
    from tqsdk.datetime import _get_trading_day_from_timestamp
    if not rows:
        return {}
    def day(bar):
        return _get_trading_day_from_timestamp(bar["time"] * 1_000_000_000)
    trading_day = day(rows[-1])
    # The pinned SDK's trading-day mapping is nondecreasing on the
    # validated chronological candle window, including weekend rollover.
    start = bisect_left(rows, trading_day, key=day)
    return {
        "trading_day": int(trading_day // 1_000_000_000),
        "session_start": rows[start]["time"],
        "session_complete": start > 0,
    }

def minute_averages(serial):
    """Select last valid official Tick.average per exchange minute, not VWAP math.

    SDK ticks are normally chronological. For that case NumPy can select
    group boundaries directly, without building a pandas groupby object.
    Keep the reference path for unordered or unusual input.
    """
    import numpy as np
    stamp = serial["datetime"].to_numpy(copy=False)
    average = serial["average"].to_numpy(copy=False)
    if stamp.dtype.kind not in "if" or average.dtype.kind not in "if":
        return _minute_averages_grouped(serial)
    valid = (np.isfinite(stamp) & (stamp > 0)
             & np.isfinite(average) & (average > 0))
    stamp, average = stamp[valid], average[valid]
    if not len(stamp):
        return {}
    if np.any(stamp >= 2**63):
        return _minute_averages_grouped(serial)
    minute = (stamp.astype("int64") // 60_000_000_000) * 60
    if np.any(minute[1:] < minute[:-1]):
        return _minute_averages_grouped(serial)
    last = np.r_[minute[1:] != minute[:-1], True]
    return {int(ts): float(value) for ts, value in zip(minute[last], average[last])}


def _minute_averages_grouped(serial):
    """Original authoritative aggregation, including nonchronological rows."""
    import numpy as np
    frame = serial.loc[:, ["datetime", "average"]]
    frame = frame.loc[np.isfinite(frame.datetime) & (frame.datetime > 0)
                      & np.isfinite(frame.average) & (frame.average > 0)]
    if frame.empty:
        return {}
    minute = (frame.datetime.astype("int64") // 60_000_000_000) * 60
    return {int(ts): float(value) for ts, value in frame.groupby(minute, sort=False).average.last().items()}

class MarketTimings:
    """Bounded, process-local stage timings; no per-symbol label growth.

    All observations and summaries run on the ASGI loop. Durations use
    monotonic clocks shared by the SDK and ASGI threads in this process.
    """
    def __init__(self):
        self.samples = {name: deque(maxlen=2048) for name in
                        ("sdk_convert", "sdk_to_asgi", "first_ready", "sse_prepare")}
        self.counts = dict.fromkeys(self.samples, 0)

    def observe(self, name, seconds):
        self.samples[name].append(max(0.0, seconds) * 1000)
        self.counts[name] += 1

    def health(self):
        result = {}
        for name, samples in self.samples.items():
            values = sorted(samples)
            n = len(values)
            result[name] = dict(count=self.counts[name], sample_count=n,
                                p50_ms=round(values[(n-1)//2], 3) if n else None,
                                p95_ms=round(values[math.ceil(n*.95)-1], 3) if n else None,
                                max_ms=round(values[-1], 3) if n else None)
        return result


class Snapshots:
    """Small API adapter: all access takes place on the ASGI event loop."""
    def __init__(self, keys):
        self.keys = set(keys)
        self.rows = {}
        self.frames = {}  # (wire revision, tail replacement); no previous window
        # Completed native request depth, independent of valid row count.
        self.source_depths = {}
        self.averages = {}
        self.events = {key: asyncio.Event() for key in keys}
        self.errors = {}
        self.pending_since = {key: time.monotonic() for key in keys}
        self.phases = {key: 'queued' for key in keys}
        self.sessions = 0
        self.timings = MarketTimings()

    def add(self, key):
        if key not in self.keys:
            self.keys.add(key)
            self.events[key] = asyncio.Event()
            self.pending_since[key] = time.monotonic()
            self.phases[key] = "queued"

    def mark(self, key, phase):
        if key not in self.rows:
            self.pending_since.setdefault(key,time.monotonic())
            self.phases[key] = phase

    def pending_detail(self):
        now = time.monotonic()
        return [{"symbol":key[0],"period":key[1],"phase":self.phases.get(key,"queued"),
                 "pending_ms":int((now-self.pending_since.get(key,now))*1000),
                 "error":self.errors.get(key)}
                for key in sorted(self.keys-self.rows.keys(),
                                  key=lambda k:self.pending_since.get(k,now))[:30]]

    def publish(self, key, bars, convert_seconds=None, queued_at=None, tail_only=False, source_depth=None):
        if convert_seconds is not None:
            self.timings.observe("sdk_convert", convert_seconds)
        if queued_at is not None:
            self.timings.observe("sdk_to_asgi", time.monotonic() - queued_at)
        if not bars:
            self.invalidate(key)
            return
        revision = self.frames.get(key, (0, False))[0] + 1
        self.frames[key] = (revision, tail_only and key in self.rows)
        self.rows[key] = bars
        if source_depth is not None:
            self.source_depths[key] = source_depth
        self.errors.pop(key, None)
        pending = self.pending_since.pop(key, None)
        if pending is not None:
            self.timings.observe("first_ready", time.monotonic() - pending)
        self.phases.pop(key,None)
        self.notify(key)

    def publish_tail(self, key, bar, convert_seconds, queued_at):
        # Transport baseline for the existing full HTTP/SSE wire protocol,
        # not a second market-data window on the SDK thread.
        rows = self.rows.get(key)
        if not rows or rows[-1]["time"] != bar["time"]:
            # A full SDK frame is required after an invalidated baseline.
            self.invalidate(key)
            return
        self.publish(key, rows[:-1] + (bar,), convert_seconds, queued_at, True)

    def publish_averages(self, key, values):
        if self.averages.get(key, {}) == values:
            return
        self.averages[key] = values
        self.notify(key)

    def notify(self, key):
        old = self.events[key]
        self.events[key] = asyncio.Event()
        old.set()

    def invalidate(self, key):
        self.rows.pop(key, None)
        self.source_depths.pop(key, None)
        self.frames[key] = (self.frames.get(key, (0, False))[0] + 1, False)
        self.averages.pop(key, None)
        self.mark(key,"invalidated")
        self.notify(key)

    def fail(self, key, error):
        self.errors[key] = error
        self.invalidate(key)
        self.mark(key,"retry_wait")

    def reset(self):
        for key in self.keys:
            self.invalidate(key)

    def session(self):
        self.sessions += 1

class WakeQueue(queue.SimpleQueue):
    """A thread-safe SDK inbox; publishing work wakes its owning event loop."""
    def __init__(self):
        super().__init__()
        self.target = None

    def bind(self, loop, callback):
        self.target = (loop, callback)
        if not self.empty():
            self.wake()

    def unbind(self):
        self.target = None

    def wake(self):
        target = self.target
        if target is not None:
            loop, callback = target
            try:
                loop.call_soon_threadsafe(callback)
            except RuntimeError:
                # The next SDK connection binds again and drains retained work.
                pass

    def put(self, item, *args, **kwargs):
        super().put(item, *args, **kwargs)
        self.wake()

    def put_nowait(self, item):
        self.put(item)



async def wait_kline_ready(api, serial, pending):
    # [SDK原生/官方 TqSdk 3.10.6] get_kline_serial synchronous path
    # checks is_serial_ready after wait_update. The async DataFrame await
    # and all-data notification candidate both failed production acceptance.
    # Reuse the existing SDK owner's wait_update loop, including false
    # returns; no extra timer, data polling thread or row-count condition.
    if api.is_serial_ready(serial):
        return
    waiter = asyncio.get_running_loop().create_future()
    pending[waiter] = serial
    try:
        await waiter
    finally:
        pending.pop(waiter, None)


def resolve_kline_ready(api, pending):
    for waiter, serial in tuple(pending.items()):
        if waiter.done():
            pending.pop(waiter, None)
            continue
        try:
            ready = api.is_serial_ready(serial)
        except Exception as exc:
            pending.pop(waiter, None)
            waiter.set_exception(exc)
            continue
        if ready:
            pending.pop(waiter, None)
            waiter.set_result(None)


def collect(config, store, board, catalog, requests, quote_requests, options, option_requests, average_requests, archive_writer, loop, stop):
    """Official asynchronous subscription pattern; no synchronous batch loop."""
    from tqsdk import TqApi, TqAuth, TqSim
    def send(fn, *args):
        if not stop.is_set():
            loop.call_soon_threadsafe(fn, *args)
    wanted = set(config.keys)
    depths = {key:config.live_depth for key in wanted}
    wanted_averages = set()
    exact = {s for s, _ in config.keys}
    inboxes = (requests, quote_requests, option_requests, average_requests)
    reconnect = RecoveryBackoff()
    while not stop.is_set():
        api = None
        sdk_loop = None
        try:
            auth = json.loads(config.auth.read_text(encoding="utf-8"))
            sdk_loop = asyncio.new_event_loop()
            api = TqApi(account=TqSim(), auth=TqAuth(auth["username"], auth["password"]), loop=sdk_loop)
            send(store.session)
            pending_kline_ready = {}
            async def watch_averages(key):
                try:
                    serial = await api.get_tick_serial(key[0], data_length=10000)
                    async with api.register_update_notify(serial) as updates:
                        if api.is_serial_ready(serial):
                            send(store.publish_averages, key, minute_averages(serial))
                        async for _ in updates:
                            if api.is_serial_ready(serial):
                                send(store.publish_averages, key, minute_averages(serial))
                            else:
                                send(store.publish_averages, key, {})
                except Exception:
                    # Missing Tick permission must not stop the price series.
                    send(store.publish_averages, key, {})

            async def watch_once(key, recovery):
                queued_closed = ()
                wire_tail_time = None
                send(store.mark,key,"await_serial")
                requested_depth = depths[key]
                serial = api.get_kline_serial(key[0], duration_seconds=key[1], data_length=requested_depth)
                await wait_kline_ready(api, serial, pending_kline_ready)
                def refresh(ready, tail=False):
                    nonlocal queued_closed, wire_tail_time
                    if not ready:
                        wire_tail_time = None
                        send(store.invalidate, key)
                        send(store.mark,key,"serial_not_ready")
                        return
                    started = time.monotonic()
                    if tail and wire_tail_time is not None:
                        rows = live_wire_bars(serial.iloc[-1:])
                        # This is a wire-frame identity, not a time-order veto.
                        # If the source changes time, send its full snapshot.
                        if rows and rows[0]["time"] == wire_tail_time:
                            converted = time.monotonic()
                            send(store.publish_tail,key,rows[0],converted-started,converted)
                            recovery.reset()
                            return
                    # Identity fence for reused CZCE codes retains only the
                    # current delivery; no ID/OHLC validation on the live wire.
                    bars = (current_live_bars(key[0], serial, live_wire_bars)
                            if config.serial_history else live_wire_bars(serial))
                    converted = time.monotonic()
                    send(store.publish,key,bars,converted-started,converted,False,requested_depth)
                    wire_tail_time = bars[-1]["time"] if bars else None
                    if bars:
                        recovery.reset()
                    if len(bars)>1:
                        closed = bars[:-1]
                        changed = closed_archive_delta(queued_closed,closed)
                        if changed:
                            send(archive_writer.submit,key,changed)
                        queued_closed = closed
                async with api.register_update_notify(serial) as updates:
                    refresh(api.is_serial_ready(serial))
                    async for _ in updates:
                        ready = api.is_serial_ready(serial)
                        if wire_tail_time is None or not ready:
                            refresh(ready)
                        elif api.is_changing(serial):
                            # [SDK原生] TqSdk 3.10.6 is_changing; new candle
                            # is indicated by the datetime field, not a local ID.
                            # https://doc.shinnytech.com/tqsdk/latest/usage/mddatas.html
                            tail = (api.is_changing(serial.iloc[-1]) and
                                    not api.is_changing(serial.iloc[-1],"datetime"))
                            refresh(ready,tail)
            async def watch(key):
                # One supervised task per key; exceptions cannot leave a
                # permanently tracked but abandoned subscription.
                recovery = RecoveryBackoff()
                while not stop.is_set():
                    try:
                        await watch_once(key, recovery)
                        if stop.is_set():
                            return
                        raise RuntimeError("subscription_stream_ended")
                    except Exception as exc:
                        send(store.fail,key,type(exc).__name__)
                        await asyncio.sleep(recovery.next_delay())
            # One watcher per series; larger actual requests reuse the SDK entry.
            watch_tasks = {key:api.create_task(watch(key)) for key in wanted}
            for key in wanted_averages:
                api.create_task(watch_averages(key))
            main_tasks = {}
            catalog_refresh = asyncio.Event()
            def configure_products(products):
                active = set(products)
                send(board.configure, active)
                for product in main_tasks.keys() - active:
                    main_tasks.pop(product).cancel()
                for product in active - main_tasks.keys():
                    main_tasks[product] = api.create_task(watch_main(api, product, board, send, on_roll=catalog_refresh.set))
            configure_products({product_for(s) for s, _ in config.keys})
            api.create_task(refresh_catalog(api, catalog, send, configure_products, refresh_event=catalog_refresh))
            for symbol in sorted(exact):
                api.create_task(watch_exact(api, catalog, symbol, send))
            def drain_requests():
                if stop.is_set():
                    return
                while True:
                    try:
                        underlying = option_requests.get_nowait()
                    except queue.Empty:
                        break
                    api.create_task(collect_chain(api, options, underlying, send))
                while True:
                    try:
                        symbol = quote_requests.get_nowait()
                    except queue.Empty:
                        break
                    if symbol not in exact:
                        exact.add(symbol)
                        api.create_task(watch_exact(api, catalog, symbol, send))
                # Standard queue bridges the ASGI and SDK threads. Only the
                # SDK thread creates SDK tasks. New keys never reset old ones.
                while True:
                    try:
                        item = requests.get_nowait()
                    except queue.Empty:
                        break
                    # Existing warm requests carry a key; explicit new deep
                    # requests additionally carry their native serial length.
                    key, depth = (item[0], item[1]) if isinstance(item[0],tuple) else (item,config.live_depth)
                    if key in wanted and depth <= depths[key]:
                        continue
                    previous = watch_tasks.get(key)
                    if previous is not None:
                        previous.cancel()
                    wanted.add(key)
                    depths[key] = depth
                    watch_tasks[key] = api.create_task(watch(key))
                while True:
                    try:
                        key = average_requests.get_nowait()
                    except queue.Empty:
                        break
                    if key not in wanted_averages:
                        wanted_averages.add(key)
                        api.create_task(watch_averages(key))
            for inbox in inboxes:
                inbox.bind(sdk_loop, drain_requests)
            while not stop.is_set():
                if api.wait_update(deadline=time.time() + 0.5):
                    reconnect.reset()
                resolve_kline_ready(api, pending_kline_ready)
        except Exception as exc:
            for key in wanted:
                send(store.fail, key, type(exc).__name__)
        finally:
            for inbox in inboxes:
                inbox.unbind()
            send(store.reset)
            send(board.reset)
            send(catalog.reset_quotes)
            send(options.reset)
            if api is not None:
                try:
                    api.close()
                except Exception:
                    pass
            if sdk_loop is not None and not sdk_loop.is_closed():
                sdk_loop.close()
        stop.wait(reconnect.next_delay())

def verified_main_codes(board, catalog):
    """Current SDK main identities that are present in the official catalog."""
    return frozenset(row["code"] for row in board.rows.values() if row["code"] in catalog.contracts)


def main_warm_batch(codes, tracked, admitted, register, capacity, limit, excluded_products=frozenset()):
    """Admit the verified main snapshot; prioritize 30m across products."""
    codes = sorted(code for code in codes if product_for(code) not in excluded_products)
    added = 0
    for period in MAIN_WARM_PERIODS:
        for code in codes:
            key = (code, period)
            if key in admitted:
                continue
            if limit is not None and len(admitted) >= limit:
                return added
            if key not in tracked:
                if capacity is not None and len(tracked) >= capacity:
                    return added
                register(key)
                added += 1
            admitted.add(key)
    return added


async def until_disconnect(request, operation):
    """Cancel the HTTP waiter on disconnect; keep the shared SDK subscription."""
    async def disconnected():
        while True:
            if (await request.receive())["type"] == "http.disconnect":
                return
    result=asyncio.create_task(operation)
    gone=asyncio.create_task(disconnected())
    try:
        finished,_=await asyncio.wait((result,gone),return_when=asyncio.FIRST_COMPLETED)
        if result in finished:
            return result.result()
        raise HTTPException(499,"client_disconnected")
    finally:
        for task in (result,gone):
            if not task.done():
                task.cancel()
        await asyncio.gather(result,gone,return_exceptions=True)


def create_app(config, *, start_feed=True, live_wait=LIVE_STARTUP_WAIT, sdk_authoritative=False):
    if not config.keys or (config.capacity is not None and len(config.keys) > config.capacity):
        raise ValueError('invalid live subscription configuration')
    if config.warm_limit is not None and (config.warm_limit < 0 or (config.capacity is not None and config.warm_limit > config.capacity)):
        raise ValueError('invalid warm limit')
    warm_ceiling = config.warm_limit
    if config.capacity is not None:
        warm_ceiling = min(max(0, config.capacity - 2), warm_ceiling if warm_ceiling is not None else config.capacity)
    archive = Archive(config.archive,config.pilot_archive)
    archive_writer = ArchiveWriter(archive)
    if config.serial_history and config.pilot_archive is None:
        raise ValueError("serial history requires separate pilot archive")
    serial_history = (SerialHistory(config.auth, Path(str(config.pilot_archive)+".serial-v1.sqlite3"), convert)
                      if config.serial_history else None)
    ranking = RankingService(config.auth)
    greeks = OptionGreeksService(config.auth, ranking.lock)
    store = Snapshots(config.keys)
    requests = WakeQueue()
    average_requests = WakeQueue()
    quote_requests = WakeQueue()
    quote_symbols = {s for s, _ in config.keys}
    board = QuoteBoard(tuple(sorted({product_for(s) for s, _ in config.keys})))
    catalog = Catalog(on_replace=board.notify_structure)
    options = OptionBook()
    option_requests = WakeQueue()
    main_warmed = set()
    async def warm_main_loop():
        previous = None
        while True:
            changed = board.structure_event
            codes = verified_main_codes(board, catalog)
            if codes != previous:
                # Reuse the same verified SDK identity snapshot; no second
                # traversal of the board or catalog on structural changes.
                main_warm_batch(codes, store.keys, main_warmed, register, config.capacity, warm_ceiling, config.prewarm_excluded_products)
                previous = codes
            await changed.wait()
    @asynccontextmanager
    async def lifespan(app):
        stop = threading.Event()
        thread = None
        warmer = None
        writer = None
        if serial_history:
            await asyncio.to_thread(serial_history.cache.initialize)
        if start_feed:
            if config.pilot_archive is None:
                raise ValueError('separate pilot archive required')
            await asyncio.to_thread(archive.initialize)
            writer = asyncio.create_task(archive_writer.run())
            thread = threading.Thread(target=collect,
                args=(config, store, board, catalog, requests, quote_requests, options, option_requests, average_requests, archive_writer, asyncio.get_running_loop(), stop), daemon=True)
            thread.start()
            if config.warm_all_main:
                warmer = asyncio.create_task(warm_main_loop())
        try:
            yield
        finally:
            if warmer:
                warmer.cancel()
                await asyncio.gather(warmer, return_exceptions=True)
            stop.set()
            if serial_history:
                await serial_history.close()
            if thread:
                await asyncio.to_thread(thread.join, 5)
                if thread.is_alive():
                    logging.getLogger(__name__).error("market_sdk_shutdown_timeout")
            if writer:
                await archive_writer.close(writer)
    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)
    app.add_middleware(CandleSSEGzip)
    app.state.snapshots = store
    app.state.quote_board = board
    app.state.catalog = catalog
    app.state.subscription_requests = requests
    app.state.average_requests = average_requests
    app.state.quote_requests = quote_requests
    app.state.option_book = options
    app.state.option_requests = option_requests

    def authorize(x_qihui_market_access: str = Header(default="")):
        if not hmac.compare_digest(x_qihui_market_access.encode(), config.access.encode()):
            raise HTTPException(403, "forbidden")

    def key_for(symbol, period):
        try:
            underlying = option_underlying(symbol)
            if underlying:
                canonical = normalize(underlying) + symbol[len(underlying):]
            elif PRODUCT.fullmatch(symbol):
                canonical = "KQ.m@" + symbol
            elif sdk_authoritative and not SYMBOL.fullmatch(symbol) and symbol.partition(".")[0] in ("CFFEX","SHFE","DCE","CZCE","INE","GFEX") and symbol.partition(".")[2]:
                # [用户取消] 旧期权正则无法识别的SDK代码直接交给SDK。
                canonical = symbol
            else:
                canonical = normalize(symbol)
            key = canonical, period
        except ValueError:
            raise HTTPException(400, "invalid symbol")
        # TqSdk accepts positive seconds, and whole-day multiples above one day.
        # The UI's selectable periods are unchanged.
        if period <= 0 or (period > 86400 and period % 86400):
            raise HTTPException(400, "invalid period")
        return key
    def payload(symbol, period, bars):
        return {"symbol": symbol, "period": period, "bars": list(bars)}
    def register(key, count=None):
        depth=max(config.live_depth,count or 0)
        if key not in store.keys:
            store.add(key)
            requests.put((key,depth) if depth>config.live_depth else key)
        elif depth>config.live_depth:
            # An explicit larger SDK window must not be blocked by prewarming.
            # Existing SDK worker deduplicates already requested lengths.
            requests.put((key,depth))

    @app.get("/v1/cache/warm", dependencies=[Depends(authorize)])
    # [用户取消] 16合约分批、900秒客户端限时不得恢复；生产不设额外容量上限。
    async def warm(symbol: list[str] = Query(...)):
        if not symbol:
            raise HTTPException(400, "invalid_warm_symbols")
        try:
            codes = tuple(dict.fromkeys(normalize(code) for code in symbol))
        except ValueError:
            raise HTTPException(400, "invalid_warm_symbols")
        if not sdk_authoritative and any(code not in catalog.contracts for code in codes):
            raise HTTPException(503, "contract_not_verified")
        # All-main warming owns the preheat budget; a watchlist request must
        # not crowd out the official mains. Direct chart requests remain active.
        if config.warm_all_main and warm_ceiling is not None:
            return {"accepted": 0, "pending": len(store.keys - store.rows.keys())}
        accepted = 0
        for code in codes:
            if product_for(code) in config.prewarm_excluded_products:
                continue
            previous = len(store.keys)
            for period in WARM_PERIODS:
                if warm_ceiling is not None and len(store.keys) >= warm_ceiling:
                    break
                register((code, period))
            accepted += int(len(store.keys) > previous)
        return {"accepted": accepted, "pending": len(store.keys - store.rows.keys())}

    async def require_live(key, count=None):
        if key not in store.keys:
            code = key[0]
            underlying = option_underlying(code)
            if not sdk_authoritative and underlying:
                chain = await option_chain(underlying)
                if not any(row["code"] == code for row in chain):
                    raise HTTPException(503, "option_not_verified")
            elif not sdk_authoritative and code.startswith("KQ.m@"):
                if code[5:] not in catalog.products:
                    raise HTTPException(503, "product_not_verified")
            elif not sdk_authoritative and code not in catalog.contracts:
                raise HTTPException(503, "contract_not_verified")
            if config.capacity is not None and key not in store.keys and len(store.keys) >= config.capacity:
                raise HTTPException(503, "pilot_capacity_reached")
            register(key,count)
        # Bounded startup wait; current snapshots are never discarded to
        # make room for a request. Multiple readers await the same event.
        # Production waits for SDK data or an SDK error, not a gateway deadline.
        deadline = None if live_wait is None else asyncio.get_running_loop().time() + live_wait
        while key not in store.rows:
            if sdk_authoritative and key in store.errors:
                raise HTTPException(503,"kline_subscription_failed")
            remaining = None if deadline is None else deadline - asyncio.get_running_loop().time()
            if remaining is not None and remaining <= 0:
                detail = "kline_subscription_failed" if key in store.errors else "kline_not_ready"
                raise HTTPException(503, detail)
            event = store.events[key]
            try:
                await asyncio.wait_for(event.wait(), timeout=remaining)
            except asyncio.TimeoutError:
                # Recheck rows at the timeout boundary; a valid publication
                # may have arrived on the same event-loop turn.
                if key not in store.rows:
                    detail = "kline_subscription_failed" if key in store.errors else "kline_not_ready"
                    raise HTTPException(503, detail)

    @app.get("/health", dependencies=[Depends(authorize)])
    async def health():
        return {"ok": True, "kline_cache": {"mode": "official-async-pilot",
                "tracked": len(store.keys), "ready": len(store.rows),
                "max_live_series": config.capacity, "warm_ceiling": warm_ceiling,
                "warm_all_main": config.warm_all_main, "main_warmed": len(main_warmed),
                "sdk_sessions": store.sessions, "errors": len(store.errors),
                "serial_history_enabled": serial_history is not None,
                "pending": store.pending_detail(), "startup_wait_seconds": live_wait,
                "live_depth": config.live_depth},
                "archive_writer": archive_writer.health(),
                "market_timings": store.timings.health(),
                "quote_feed": {"products": len(board.rows), "expected_products": len(board.products)},
                "catalog": {"products": len(catalog.products), "contracts": len(catalog.contracts),
                            "exact_quotes": len(catalog.quotes), "error": catalog.error}}

    @app.get("/v1/catalog", dependencies=[Depends(authorize)])
    async def get_catalog():
        if not catalog.products:
            raise HTTPException(503, "catalog_unavailable")
        return list(catalog.products.values())

    @app.get("/v1/contracts", dependencies=[Depends(authorize)])
    async def contracts(product: str):
        if not catalog.products:
            raise HTTPException(503, "catalog_unavailable")
        if product not in catalog.products:
            raise HTTPException(400, "invalid_product")
        # Directory entries can be metadata-only. Never invent quote prices.
        return [dict(meta, **catalog.quotes.get(code, {})) for code, meta in
                catalog.contracts.items() if product_for(code) == product]

    def subscribe_exact(symbol):
        try:
            canonical = normalize(symbol)
        except ValueError:
            raise HTTPException(400, "invalid_contract")
        meta = catalog.contracts.get(canonical)
        if meta is None or not meta.get("month"):
            raise HTTPException(503, "contract_quote_unavailable")
        month = meta["month"]
        # A four-digit CZCE request explicitly names the delivery year.
        # Do not relabel a reused three-digit code as a different year.
        if symbol != canonical and symbol[-4:] != month:
            raise HTTPException(503, "contract_delivery_changed")
        if canonical not in quote_symbols:
            if config.capacity is not None and len(quote_symbols) >= config.capacity:
                raise HTTPException(503, "quote_capacity_reached")
            quote_symbols.add(canonical)
            quote_requests.put(canonical)
        return canonical, month

    @app.get("/v1/ranking", dependencies=[Depends(authorize)])
    async def contract_ranking(symbol: str, request: Request, kind: str = "LONG", day: str | None = None):
        try:
            canonical = normalize(symbol)
            selected = parse_day(day) if day is not None else None
        except ValueError:
            raise HTTPException(400, "invalid_ranking_request")
        if kind not in FIELDS and kind != "SUMMARY":
            raise HTTPException(400, "invalid_ranking_kind")
        today = datetime.now(CHINA).date()
        # [SDK官方范围] 2020-07-20起；用户取消原365/366天额外限制。
        # https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L2756-L2848
        # 具体合约、日期和免费账号能否取得数据由SDK决定。
        if selected is not None and not date(2020, 7, 20) <= selected <= today:
            raise HTTPException(400, "invalid_ranking_date")
        meta = catalog.contracts.get(canonical)
        if meta is None or not meta.get("month"):
            raise HTTPException(503, "contract_unavailable")
        month = meta["month"]
        if symbol != canonical and symbol[-4:] != month:
            raise HTTPException(400, "contract_delivery_changed")
        async def query():
            try:
                # [用户取消] 不再施加额外40秒业务截止。
                return await ranking.get(canonical, kind, selected, delivery=month)
            except Exception:
                raise HTTPException(503, "ranking_unavailable")
        result = await until_disconnect(request, query())
        if catalog.contracts.get(canonical, {}).get("month") != month:
            raise HTTPException(503, "contract_delivery_changed")
        return dict(result, symbol=symbol)

    @app.get("/v1/quote", dependencies=[Depends(authorize)])
    async def exact_quote(symbol: str, request: Request):
        canonical, month=subscribe_exact(symbol)
        await until_disconnect(request,catalog.await_quote(canonical,timeout=None if sdk_authoritative else 2))
        row = catalog.quotes.get(canonical)
        meta = catalog.contracts.get(canonical)
        if meta is None:
            raise HTTPException(503, "contract_quote_unavailable")
        if meta.get("month") != month or (row is not None and row.get("month") != month):
            raise HTTPException(503, "contract_delivery_changed")
        if not row:
            # Static verified exchange metadata is independent of live prices.
            # Never invent a timestamp, last price or order-book values.
            if not (meta.get("month") and finite(meta.get("priceTick")) and
                    meta["priceTick"] > 0 and finite(meta.get("volumeMultiple")) and
                    meta["volumeMultiple"] > 0):
                raise HTTPException(503, "contract_quote_unavailable")
            return dict(meta, code=symbol, quoteAvailable=False)
        # Preserve requested identity: iOS checks exact equality.
        return dict(meta, **row) | {"code":symbol, "quoteAvailable":True}

    @app.get("/v1/stream/quote",response_class=EventSourceResponse,dependencies=[Depends(authorize)])
    async def stream_exact(symbol: str):
        canonical, month=subscribe_exact(symbol)
        with catalog.exact_stream(canonical):
            previous=None
            while True:
                event=catalog.stream_events[canonical]
                meta=catalog.contracts.get(canonical)
                if meta is None or meta.get("month") != month:
                    return
                row=catalog.quotes.get(canonical)
                if row is not None and row.get("month") != month:
                    return
                if row is None and previous is not None:
                    return  # explicit disconnect instead of pretending stale prices are live
                if row is not None:
                    payload=dict(meta,**row)|{"code":symbol,"quoteAvailable":True}
                    if payload!=previous:
                        yield ServerSentEvent(data=payload)
                        previous=payload
                await event.wait()

    async def option_chain(symbol):
        try:
            underlying = normalize(symbol)
        except ValueError:
            raise HTTPException(400, "invalid_underlying")
        # [用户截图取消] 生产期权发现由SDK负责，不等待本地目录。
        if not sdk_authoritative and underlying not in catalog.contracts:
            raise HTTPException(503, "underlying_not_verified")
        if underlying not in options.rows:
            if underlying not in options.pending:
                if not options.begin(underlying):
                    raise HTTPException(503, "option_pilot_capacity")
                option_requests.put(underlying)
            deadline = None if sdk_authoritative else asyncio.get_running_loop().time() + 5
            with options.chain_stream(underlying):
                while underlying not in options.rows:
                    if underlying in options.errors:
                        raise HTTPException(503, "options_unavailable")
                    remaining = None if deadline is None else deadline - asyncio.get_running_loop().time()
                    if remaining is not None and remaining <= 0:
                        raise HTTPException(503, "options_not_ready")
                    try:
                        await asyncio.wait_for(options.stream_events[underlying].wait(), remaining)
                    except asyncio.TimeoutError:
                        raise HTTPException(503, "options_not_ready")
        return options.rows[underlying]

    @app.get("/v1/options", dependencies=[Depends(authorize)])
    async def list_options(symbol: str, request: Request):
        return await until_disconnect(request,option_chain(symbol))

    @app.get("/v1/option-greeks", dependencies=[Depends(authorize)])
    async def option_greeks(symbol: str, side: str, request: Request):
        try:
            underlying = normalize(symbol)
        except ValueError:
            raise HTTPException(400, "invalid_underlying")
        if side not in ("CALL", "PUT"):
            raise HTTPException(400, "invalid_option_side")
        meta = catalog.contracts.get(underlying)
        if not meta or not meta.get("month") or (symbol != underlying and symbol[-4:] != meta["month"]):
            raise HTTPException(503, "underlying_not_verified")
        month = meta["month"]
        chain = options.rows.get(underlying)
        if chain is None:
            raise HTTPException(503, "options_not_ready")
        codes = [row["code"] for row in chain if row["side"] == side]
        async def query():
            try:
                # [用户取消] 不再施加额外40秒业务截止。
                return await greeks.get(underlying, side, codes, delivery=month)
            except Exception:
                raise HTTPException(503, "greeks_unavailable")
        result = await until_disconnect(request, query())
        if catalog.contracts.get(underlying, {}).get("month") != month:
            raise HTTPException(503, "contract_delivery_changed")
        return dict(result, symbol=symbol)

    @app.get("/v1/stream/options", response_class=EventSourceResponse, dependencies=[Depends(authorize)])
    async def stream_options(symbol: str, request: Request):
        await until_disconnect(request,option_chain(symbol))
        canonical = normalize(symbol)
        # [用户取消] 20秒轮询改为既有SDK通知与原生SSE。
        with options.chain_stream(canonical):
            while True:
                event = options.stream_events[canonical]
                rows = options.rows.get(canonical)
                if rows is None:
                    return
                yield ServerSentEvent(data={"symbol":symbol,"rows":rows})
                await event.wait()

    def sdk_option_code(symbol, underlying, canonical, rows):
        # [用户取消] 用实际SDK期权链成员身份替代本地格式拒绝。
        if any(row["code"] == symbol for row in rows):
            return symbol
        if underlying != canonical and symbol.startswith(underlying):
            alias = canonical + symbol[len(underlying):]
            if any(row["code"] == alias for row in rows):
                return alias
        # Reject the wrong chain member, not a locally guessed symbol format.
        raise HTTPException(400,"invalid_option")

    @app.get("/v1/option-quote", dependencies=[Depends(authorize)])
    async def option_quote(symbol: str, underlying: str, request: Request):
        rows = await until_disconnect(request,option_chain(underlying))
        canonical = normalize(underlying)
        code = sdk_option_code(symbol,underlying,canonical,rows)
        for row in rows:
            if row["code"] == code:
                # [用户取消] 真实字段不因缺少时间戳而被拒绝。
                return dict(row, code=symbol)
        raise HTTPException(503, "option_quote_unavailable")

    @app.get("/v1/stream/option-quote",response_class=EventSourceResponse,dependencies=[Depends(authorize)])
    async def stream_option(symbol: str, underlying: str, request: Request):
        chain = await until_disconnect(request,option_chain(underlying))
        canonical=normalize(underlying)
        code=sdk_option_code(symbol,underlying,canonical,chain)
        with options.chain_stream(canonical):
            previous=None
            while True:
                event=options.stream_events[canonical]
                rows=options.rows.get(canonical)
                if rows is None:
                    return
                row=next((r for r in rows if r["code"]==code),None)
                if row is None:
                    return
                payload=dict(row,code=symbol)
                if payload!=previous:
                    yield ServerSentEvent(data=payload)
                    previous=payload
                await event.wait()

    @app.get("/v1/main-contracts", dependencies=[Depends(authorize)])
    async def main_contracts():
        if not board.rows:
            raise HTTPException(503, "quotes_not_ready")
        return board.rows

    @app.get("/v1/product-quotes", dependencies=[Depends(authorize)])
    # [用户取消] M09/M10 48品种硬上限不得恢复；24仅客户端可视窗口。
    async def product_quotes(product: list[str] = Query(...)):
        if not product or any(p not in board.products for p in product):
            raise HTTPException(400, "product_not_configured")
        return {p: board.rows[p] for p in product if p in board.rows}

    @app.get("/v1/stream/quotes", response_class=EventSourceResponse,
             dependencies=[Depends(authorize)])
    async def stream_quotes(delta: bool = False, product: list[str] | None = Query(default=None)):
        # Opt-in: same full initial board, then only rows changed by the
        # existing SDK notification/publish path. Versions are bounded by
        # current products, independent of subscriber speed and reconnects.
        requested = None if product is None else frozenset(product)
        seen = None
        while True:
            event = board.event
            current = (dict(board.revisions) if requested is None else
                       {p: board.revisions[p] for p in requested if p in board.revisions})
            if seen is None:
                rows = {p: board.rows[p] for p in current}
                frame = dict(snapshot=True, rows=rows, removed=[]) if delta else rows
                yield ServerSentEvent(data=frame)
            elif current != seen:
                if delta:
                    rows = {p: board.rows[p] for p, rev in current.items() if seen.get(p) != rev}
                    removed = sorted(seen.keys() - current.keys())
                    yield ServerSentEvent(data=dict(snapshot=False, rows=rows, removed=removed))
                else:
                    yield ServerSentEvent(data={p: board.rows[p] for p in current})
            seen = current
            await event.wait()

    # Use Starlette's standard HTTP compression only on finite candle pages.
    # Candle SSE uses its separate negotiated, immediate-flush middleware.
    # Quote and trading streams never pass through a compressor.
    class CandlePageRoute(APIRoute):
        async def handle(self, scope, receive, send):
            await GZipMiddleware(super().handle, minimum_size=1024, compresslevel=3)(scope, receive, send)

    candle_pages = APIRouter(route_class=CandlePageRoute)

    @candle_pages.get("/v1/klines", dependencies=[Depends(authorize)])
    async def klines(symbol: str, period: int, request: Request, count: int = Query(100, ge=1, le=10000),
                     local: bool = False, ready_only: bool = False):
        key = key_for(symbol, period)
        # Legacy query flags remain read-only aliases for diagnostics.
        # The current SDK serial is the only market snapshot source.
        rows = store.rows.get(key)
        if rows and not (local or ready_only) and len(rows)<count:
            register(key,count)
        if not rows and not (local or ready_only):
            await until_disconnect(request, require_live(key, count))
            # SDK reset may run while the disconnect watcher is being joined.
            rows = store.rows.get(key)
        if not rows:
            raise HTTPException(503, "kline_not_ready")
        return dict(payload(symbol, period, rows[-count:]), source="live")

    @candle_pages.get("/v1/history", dependencies=[Depends(authorize)])
    async def history(symbol: str, period: int, request: Request, before: int = Query(gt=0),
                      count: int = Query(300, ge=1, le=10000), depth: int = Query(1100, ge=1, le=10000)):
        return await until_disconnect(request, history_page(symbol,period,before,count,depth))

    app.include_router(candle_pages)

    async def history_page(symbol,period,before,count,depth):
        key = key_for(symbol, period)
        # Reject a conflicting explicit delivery before even the live-page
        # fast path. A reused canonical code must not masquerade as its alias.
        verified_future = serial_history is not None and exact_future(key[0])
        reused_code = key[0].startswith("CZCE.")
        if verified_future and reused_code and symbol != key[0]:
            meta = catalog.contracts.get(key[0])
            if meta is None or meta.get("month") != symbol[-4:]:
                raise HTTPException(503, "history_identity_unverified")
        # Prefer a complete page from the current official SDK serial.
        # A requested boundary must actually belong to that serial.
        rows = store.rows.get(key, ())
        # The SDK adapter publishes strictly increasing validated timestamps.
        # Locate the exclusive boundary without scanning/copying the prefix.
        end = bisect_left(rows, before, key=lambda row: row["time"])
        if count <= end < len(rows) and rows[end]["time"] == before:
            return payload(symbol, period, rows[end-count:end])
        # Preserve already complete legacy pages for exact non-CZCE futures
        # (their four-digit delivery codes do not recur every ten years).
        # Reused three-digit CZCE futures must use the verified identity
        # window instead, even if a legacy page appears full.
        if verified_future and not reused_code:
            try:
                existing = await asyncio.to_thread(archive.read,key,count,before)
            except sqlite3.Error:
                raise HTTPException(503, "archive_unavailable")
            if len(existing)==count:
                return payload(symbol,period,existing)
        # Never splice unverified legacy rows into a verified SDK window.
        if verified_future:
            meta = catalog.contracts.get(key[0])
            if not meta or not meta.get("month"):
                raise HTTPException(503, "history_identity_unverified")
            delivery = meta["month"]
            try:
                # [项目设计] Vela's maximum-depth request and legacy requests
                # below the 5000 compatibility floor can start at the actual
                # live boundary plus page demand (including the forming row).
                # Preserve explicit intermediate depths and the original full
                # history contract if that first load cannot supply the page.
                # See DEVELOPMENT_LOG §§93,98; 5000 is not an SDK minimum.
                if end < len(rows) and rows[end]["time"] == before:
                    initial_depth = len(rows) - end + count
                    bars, status = await serial_history.page(key[0],period,delivery,before,count,depth,initial_depth)
                else:
                    bars, status = await serial_history.page(key[0],period,delivery,before,count,depth)
            except (ValueError, TypeError):
                raise HTTPException(503, "serial_history_unverified")
            except sqlite3.Error:
                raise HTTPException(503, "serial_archive_unavailable")
            except Exception:
                raise HTTPException(503, "serial_history_unavailable")
            current = catalog.contracts.get(key[0])
            if current is None or current.get("month") != delivery:
                raise HTTPException(503, "history_identity_unverified")
            return dict(payload(symbol,period,bars), history_status=status)
        # Continuous series, options and isolated archive fixtures read only
        # existing genuine history. Never combine SDK rows with an archived page.
        try:
            bars = await asyncio.to_thread(archive.read, key, count, before)
        except sqlite3.Error:
            raise HTTPException(503, "archive_unavailable")
        # Partial pages from an existing source are not proof of exhausted
        # exchange history. Return actual rows with an explicit status.
        if not bars:
            raise HTTPException(503, "archive_page_incomplete")
        if len(bars) < count:
            return dict(payload(symbol,period,bars),history_status="archive_partial")
        return payload(symbol, period, bars)

    async def stream_ready(symbol: str, period: int, request: Request, intraday: bool = False,
                           count: int = Query(200, ge=1, le=10000), _=Depends(authorize)):
        if intraday and period != 60:
            raise HTTPException(400, "intraday requires period 60")
        key = key_for(symbol, period)
        # Match the warm HTTP path: a ready snapshot needs no startup waiter.
        # Cold requests retain disconnect cancellation; native SSE owns the
        # connection lifecycle after startup, including for warm requests.
        if count in (1500, 3000) and not intraday:
            # [用户明确授权 2026-12-17] Main Vela waits for the requested 1500-row
            # SDK window; retain 3000 for installed older clients. Never emit a 200-row warm snapshot.
            async def wait_window():
                if key in store.keys and store.source_depths.get(key,0)<count:
                    register(key,count)
                await require_live(key,count)
                while key not in store.rows or store.source_depths.get(key,0)<count:
                    if key in store.errors:
                        raise HTTPException(503,"kline_subscription_failed")
                    await store.events[key].wait()
            await until_disconnect(request,wait_window())
        elif key not in store.rows:
            await until_disconnect(request,require_live(key,count))
        elif len(store.rows[key])<count:
            register(key,count)
        if intraday:
            average_requests.put(key)
        return key

    @app.get("/v1/stream/klines", response_class=EventSourceResponse)
    async def stream(symbol: str, period: int,
                     count: int = Query(200, ge=1, le=10000),
                     intraday: bool = False,
                     delta: bool = False,
                     key=Depends(stream_ready)):
        # Native routing encodes ServerSentEvent, pings and cancels on disconnect.
        last_revision = None
        last_meta = None
        # [用户明确授权] Main Vela has exactly one initial snapshot.
        # The cursor is the last SDK timestamp actually sent on this connection.
        last_time = None
        while True:
            event = store.events[key]
            rows = store.rows.get(key)
            if not rows:
                return
            prepare_started = time.monotonic()
            current = rows[-count:] if period == 60 else None
            meta = {"symbol": symbol, "period": period}
            if period == 60:
                meta.update(intraday_session(current))
            if intraday:
                averages = store.averages.get(key, {})
                meta["averages"] = [averages.get(row["time"]) for row in current]
            revision, tail_only = store.frames[key]
            if revision != last_revision or meta != last_meta:
                if count in (1500, 3000) and delta and not intraday:
                    # Never use a 200-row prewarm or a full-frame rollover
                    # fallback in the owner's fixed main-chart stream.
                    if store.source_depths.get(key,0)<count:
                        return
                    if last_time is None:
                        wire = dict(meta, bars=list(rows[-count:]))
                        store.timings.observe("sse_prepare", time.monotonic() - prepare_started)
                        yield ServerSentEvent(data=wire)
                    else:
                        # The SDK's previous forming candle is authoritative
                        # at rollover. Send that candle and every subsequent
                        # actual SDK bar in order, using the existing bar wire.
                        # A timestamp outside the retained SDK window cannot
                        # be bridged without inventing data: end the stream.
                        start = bisect_left(rows,last_time,key=lambda b:b["time"])
                        if start==len(rows) or rows[start]["time"]!=last_time:
                            return
                        store.timings.observe("sse_prepare", time.monotonic() - prepare_started)
                        for bar in rows[start:]:
                            yield ServerSentEvent(data=dict(meta,bar=bar))
                    last_time = rows[-1]["time"]
                else:
                    # Existing secondary/legacy streams keep their contract.
                    use_tail = (delta and not intraday and last_revision is not None
                                and revision == last_revision + 1 and tail_only and meta == last_meta)
                    if use_tail:
                        wire = dict(meta, bar=rows[-1])
                    else:
                        wire = dict(meta, bars=list(current if current is not None else rows[-count:]))
                    store.timings.observe("sse_prepare", time.monotonic() - prepare_started)
                    yield ServerSentEvent(data=wire)
                last_revision, last_meta = revision, meta
            await event.wait()

    return app

def app_factory():
    return create_app(Config.from_env(),live_wait=None,sdk_authoritative=True)
