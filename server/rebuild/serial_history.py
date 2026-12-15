"""On-demand official rolling K-lines, independent of live subscriptions.

This cache only contains verified SDK snapshots. It is separate from both
existing archives, keyed by full delivery identity, never merges disjoint
windows, and never deletes or rewrites legacy candles. The window start is
an observed SDK boundary, not a claimed exchange listing date.
"""
import asyncio
import calendar
import json
import math
import re
import sqlite3
import time
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from datetime import datetime, timezone, timedelta
from pathlib import Path

EXACT_FUTURE = re.compile(r"(?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+[0-9]{3,4}")
CZCE_SHORT = re.compile(r"CZCE\.[A-Z]+([0-9])([0-9]{2})")
CHINA = timezone(timedelta(hours=8))
# [项目设计·待审计] 5000源于 docs/HISTORY_PAGING_AUDIT_2026-12-06.md
# 的历史加载目标，不是小Q值或SDK限制；保留原完整回溯深度合同。
# 第93/98节：有可靠实时边界时，首次请求不受此最低值强制扩大。
# [SDK原生] TqSdk 3.10.6 get_kline_serial 单序列最大长度；非图表总量上限。
# https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py
MAX_DEPTH = 10000  # TqSdk get_kline_serial native per-series maximum
SCHEMA = """
CREATE TABLE IF NOT EXISTS serial_windows(
 identity TEXT NOT NULL, period INTEGER NOT NULL,
 oldest INTEGER NOT NULL, newest INTEGER NOT NULL,
 requested INTEGER NOT NULL, observed_end INTEGER NOT NULL,
 fetched_at INTEGER NOT NULL, PRIMARY KEY(identity,period)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS serial_bars(
 identity TEXT NOT NULL, period INTEGER NOT NULL,
 ts INTEGER NOT NULL, body TEXT NOT NULL,
 PRIMARY KEY(identity,period,ts)) WITHOUT ROWID;
"""

def exact_future(symbol):
    return bool(EXACT_FUTURE.fullmatch(symbol))

def czce_delivery(symbol, now=None):
    match = CZCE_SHORT.fullmatch(symbol)
    if not match:
        return None
    digit, month = map(int, match.groups())
    year = datetime.fromtimestamp(time.time() if now is None else now, CHINA).year
    years = [y for y in range(year-1, year+3) if y % 10 == digit]
    if len(years) != 1 or not 1 <= month <= 12:
        raise ValueError("unresolved_czce_delivery")
    return years[0], month

def month_end_exclusive(year, month):
    return int(datetime(year,month,calendar.monthrange(year,month)[1],
                        tzinfo=CHINA).timestamp()) + 86400

def epoch_floor(delivery):
    # A previous same-code CZCE delivery month ended ten years earlier.
    # This is an identity fence, NOT an invented one-year listing date.
    year, month = delivery
    return month_end_exclusive(year-10, month)

def epoch_frame(frame, delivery):
    if delivery is None:
        return frame, False
    floor = epoch_floor(delivery)
    # Remove only the obsolete prefix. Never silently drop invalid rows or
    # gaps in the retained current-contract suffix before SDK validation.
    start = len(frame)
    prior_cycle = False
    for i, value in enumerate(frame["datetime"]):
        if not math.isfinite(float(value)) or value <= 0:
            continue
        if value // 1_000_000_000 >= floor:
            start = i
            break
        prior_cycle = True
    return (frame if start == 0 else frame.iloc[start:]), prior_cycle

def current_live_bars(symbol, frame, convert):
    delivery = czce_delivery(symbol)
    if delivery is None:
        return convert(frame)
    retained, _ = epoch_frame(frame, delivery)
    bars = convert(retained)
    if bars and (bars[0]["time"] < epoch_floor(delivery)
                 or bars[-1]["time"] >= month_end_exclusive(*delivery)):
        return ()
    return bars

def identity_for(symbol, month):
    if not exact_future(symbol) or not isinstance(month,str) or not re.fullmatch(r"[0-9]{4}",month):
        raise ValueError("history_identity_unverified")
    year, mm = 2000+int(month[:2]), int(month[2:])
    if not 1 <= mm <= 12:
        raise ValueError("history_identity_unverified")
    short = czce_delivery(symbol)
    if short is not None:
        if short != (year,mm):
            raise ValueError("history_identity_unverified")
    elif not symbol.endswith(month):
        raise ValueError("history_identity_unverified")
    return symbol + "@" + str(year) + f"-{mm:02d}", (year,mm)

def verify_sdk_identity(api, symbol, expected):
    frame = api.query_symbol_info(symbol)
    if len(frame) != 1:
        raise ValueError("history_identity_unverified")
    row = next(frame.itertuples(index=False))
    if getattr(row,"instrument_id",None) != symbol or bool(getattr(row,"expired",True)):
        raise ValueError("history_identity_unverified")
    year, month = getattr(row,"delivery_year",0),getattr(row,"delivery_month",0)
    expiry = getattr(row,"expire_datetime",None)
    if (not all(math.isfinite(float(x)) for x in (year,month,expiry))
            or (year,month) != expected or expiry <= 0):
        raise ValueError("history_identity_unverified")
    return int(expiry)

class VerifiedWindows:
    def __init__(self, path):
        self.path = Path(path)

    def initialize(self):
        self.path.parent.mkdir(parents=True,exist_ok=True)
        with closing(sqlite3.connect(self.path,timeout=2)) as conn,conn:
            conn.execute("PRAGMA journal_mode=WAL")
            conn.executescript(SCHEMA)

    def save(self, key, bars, requested, observed_end):
        if not bars:
            raise ValueError("insufficient_verified_window")
        # Last SDK candle is potentially forming, so keep its boundary in
        # metadata but persist only completed predecessors.
        # Serialize before acquiring the SQLite write lock; readers still see
        # the old complete window until the atomic replacement commits.
        records = [(*key,b["time"],json.dumps(b,separators=(",",":"),allow_nan=False)) for b in bars[:-1]]
        with closing(sqlite3.connect(self.path,timeout=2)) as conn,conn:
            conn.execute("DELETE FROM serial_bars WHERE identity=? AND period=?",key)
            conn.executemany("INSERT INTO serial_bars VALUES(?,?,?,?)",records)
            conn.execute("INSERT INTO serial_windows VALUES(?,?,?,?,?,?,?) "
                "ON CONFLICT(identity,period) DO UPDATE SET oldest=excluded.oldest,"
                "newest=excluded.newest,requested=excluded.requested,"
                "observed_end=excluded.observed_end,fetched_at=excluded.fetched_at",
                (*key,bars[0]["time"],bars[-1]["time"],requested,int(observed_end),int(time.time())))

    def read(self,key,before,count,requested):
        if not self.path.exists():
            return None
        with closing(sqlite3.connect(self.path,timeout=2)) as conn:
            conn.execute("PRAGMA query_only=ON")
            # Atomic snapshot across metadata and page read.
            conn.execute("BEGIN")
            window = conn.execute("SELECT oldest,newest,requested,observed_end FROM serial_windows "
                                  "WHERE identity=? AND period=?",key).fetchone()
            if window is None:
                return None
            oldest,newest,depth,observed_end = window
            if before < oldest:
                # A previous source-window boundary is not evidence of a
                # complete exchange archive. Do not jump a missing interval.
                return ([], "source_window_start") if observed_end else None
            if before > newest:
                # Even a freshly fetched SDK window cannot prove continuity
                # beyond its observed last candle.
                return None
            rows = conn.execute("SELECT body FROM serial_bars WHERE identity=? AND period=? "
                "AND ts<? ORDER BY ts DESC LIMIT ?",(*key,before,count)).fetchall()
            # Decide from SQLite row count and verified window metadata before
            # decoding JSON. An incomplete shallow cache will be replaced by
            # a deeper SDK load; decoding its discarded rows is unnecessary.
            if len(rows)==count:
                status = "page"
            elif observed_end:
                status = "source_window_start"
            elif depth < requested:
                return None
            else:
                # The requested rolling SDK depth is bounded, not a claim
                # that no earlier exchange data exists.
                status = "rolling_window_limit"
            return [json.loads(row[0]) for row in reversed(rows)],status

    def extension_depth(self,key,before,count,requested):
        """Exact oldest boundary of a verified full, shallower SDK window."""
        if not self.path.exists():
            return None
        with closing(sqlite3.connect(self.path,timeout=2)) as conn:
            conn.execute("PRAGMA query_only=ON")
            row=conn.execute("SELECT requested FROM serial_windows WHERE identity=? AND period=? "
                             "AND oldest=? AND observed_end=0 AND requested<?",
                             (*key,before,requested)).fetchone()
        # A non-exhausted SDK snapshot contained its full requested depth.
        # Include that window (forming candle included) and the next page.
        # This is a first-load hint only: the market may have advanced.
        return min(requested,row[0]+count) if row is not None else None

class SerialHistory:
    def __init__(self, credentials, archive_path, convert):
        self.credentials=Path(credentials)
        self.cache=VerifiedWindows(archive_path)
        self.convert=convert
        self.pool=ThreadPoolExecutor(thread_name_prefix="qihui-serial-history")
        self.pending={}
        self.readers={}

    def load(self,symbol,period,month,requested):
        from tqsdk import TqApi,TqAuth,TqSim
        identity,delivery=identity_for(symbol,month)
        credentials=json.loads(self.credentials.read_text(encoding="utf-8"))
        # A bounded transient official session avoids accumulating dormant
        # 5000-bar subscriptions on the live SDK thread.
        api=TqApi(account=TqSim(),auth=TqAuth(credentials["username"],credentials["password"]))
        try:
            expiry=verify_sdk_identity(api,symbol,delivery)
            frame=api.get_kline_serial(symbol,duration_seconds=period,data_length=requested)
            if not api.is_serial_ready(frame):
                raise ValueError("history_serial_not_ready")
            retained,old_cycle=epoch_frame(frame,delivery if CZCE_SHORT.fullmatch(symbol) else None)
            bars=self.convert(retained)
            if not bars or len(bars)>requested:
                raise ValueError("history_serial_invalid")
            if CZCE_SHORT.fullmatch(symbol) and any(
                b["time"]-a["time"] > 5*366*86400 for a,b in zip(bars,bars[1:])):
                raise ValueError("history_epoch_gap")
            if any(b["time"]>expiry+max(period,86400) for b in bars):
                raise ValueError("history_after_expiry")
            if CZCE_SHORT.fullmatch(symbol) and (
                bars[0]["time"] < epoch_floor(delivery) or
                bars[-1]["time"] >= month_end_exclusive(*delivery)):
                raise ValueError("history_epoch_invalid")
            # Invalid individual rows are not evidence of an exhausted SDK window.
            observed_count=sum(1 for row in retained.itertuples(index=False) if row.datetime>0)
            self.cache.save((identity,period),bars,requested,
                            old_cycle or observed_count<requested)
        finally:
            api.close()

    async def page(self,symbol,period,month,before,count,depth,initial_depth=None):
        identity,_=identity_for(symbol,month)
        key=identity,period
        self.readers[key]=self.readers.get(key,0)+1
        try:
            return await self._page(key,symbol,period,month,before,count,depth,initial_depth)
        finally:
            self.readers[key]-=1
            if not self.readers[key]:
                self.readers.pop(key)
                current=self.pending.get(key)
                if current is not None:
                    # Only cancel work not yet started in the native executor.
                    # A running SDK call must finish on its own owner thread.
                    if current[0].done() or current[2].cancel():
                        self.pending.pop(key,None)

    async def _page(self,key,symbol,period,month,before,count,depth,initial_depth):
        # One SDK row is potentially forming and is excluded from storage.
        # Honor the requested page size as well as the requested history depth.
        # [用户截图取消] 不再强制至少5000；按显式请求及实际分页边界。
        requested=min(MAX_DEPTH,max(depth,count+1,initial_depth or 0))
        extension=await asyncio.to_thread(self.cache.extension_depth,key,before,count,MAX_DEPTH)
        if extension is not None:
            requested=max(requested,extension)
        # [项目设计] A verified live boundary gives an exact first-load demand.
        # Keep requested as the existing full-depth contract: a partial initial
        # window is not proof of history exhaustion. See DEVELOPMENT_LOG §93.
        target=requested if initial_depth is None else min(requested,max(initial_depth,count+1))
        found=await asyncio.to_thread(self.cache.read,key,before,count,requested)
        if found is not None:
            return found
        if initial_depth is None:
            # [项目设计] Continue a verified shallow SDK window from its exact
            # oldest boundary rather than immediately expanding to full depth.
            # The original full-depth fallback remains authoritative.
            extension=await asyncio.to_thread(self.cache.extension_depth,key,before,count,requested)
            if extension is not None:
                target=extension
        # Different identities may run concurrently, each with its own SDK
        # owner thread. Same identity shares its load; a deeper request may
        # need a second load after the earlier one completes.
        while True:
            pending=self.pending.get(key)
            if pending is None or (pending[0].done() and pending[1]<target):
                native=self.pool.submit(self.load,symbol,period,month,target)
                future=asyncio.wrap_future(native)
                pending=(future,target,native)
                self.pending[key]=pending
                def finished(done):
                    current=self.pending.get(key)
                    if current is not None and current[0] is done and not self.readers.get(key):
                        self.pending.pop(key,None)
                    if not done.cancelled():
                        done.exception()
                future.add_done_callback(finished)
            future,loaded_depth,_=pending
            await asyncio.shield(future)
            found=await asyncio.to_thread(self.cache.read,key,before,count,requested)
            if found is not None:
                return found
            # A shared load at sufficient depth is just as authoritative as
            # our own. Do not open another SDK session for the same miss.
            if loaded_depth>=requested:
                # A shallow request can miss the requested live boundary if
                # the market advanced. Only then expand to the native maximum.
                if requested==MAX_DEPTH:
                    raise ValueError("history_boundary_outside_serial")
                requested=MAX_DEPTH
            # The live snapshot may lag the SDK or the requested page may have
            # moved outside it. Use the existing full-depth contract, not an
            # invented history-end marker or a second data source.
            target=requested

    async def close(self):
        # Running jobs own their SDK lifetime and close it in finally.
        await asyncio.to_thread(self.pool.shutdown,wait=True,cancel_futures=True)
