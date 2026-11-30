"""Bounded historical pages using a separately configured official SDK session."""
import asyncio
import json
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone


class ColdHistory:
    def __init__(self, credentials, archive, convert):
        self.credentials = credentials
        self.archive = archive
        self.convert = convert
        self.pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="qihui-history")
        self.api = None
        self.pending = {}
        self.retry_at = 0.

    def load(self, key, before, count, depth):
        from tqsdk import TqApi, TqAuth, TqSim
        symbol, period = key
        cached = self.archive.read(key, count, before)
        if len(cached) == count:
            return cached
        if self.api is None:
            credentials = json.loads(self.credentials.read_text(encoding="utf-8"))
            self.api = TqApi(account=TqSim(), auth=TqAuth(credentials["username"], credentials["password"]))
        # Include the boundary candle to distinguish a completed predecessor.
        end = min(time.time(), before + period)
        span = min(366 * 86400, max(7 * 86400, period * max(count, depth) * 4))
        start = max(0, before - span)
        frame = self.api.get_kline_data_series(symbol, period,
            datetime.fromtimestamp(start, timezone.utc), datetime.fromtimestamp(end, timezone.utc))
        bars = self.convert(frame)
        complete = [b for b in bars[:-1] if start <= b["time"] < end]
        if not complete:
            raise ValueError("incomplete SDK history")
        self.archive.save(key, complete)
        return [b for b in complete if b["time"] < before][-count:]

    async def page(self, key, before, count, depth):
        request = key, before, count, depth
        if request not in self.pending:
            if len(self.pending) >= 4 or time.monotonic() < self.retry_at:
                raise RuntimeError("historical worker busy or unavailable")
            future = asyncio.get_running_loop().run_in_executor(self.pool, self.load, *request)
            self.pending[request] = future
            def finished(done):
                self.pending.pop(request, None)
                if not done.cancelled() and done.exception() is not None:
                    self.retry_at = time.monotonic() + 5
            future.add_done_callback(finished)
        return await asyncio.wait_for(asyncio.shield(self.pending[request]), timeout=25)

    async def close(self):
        def disconnect():
            if self.api is not None:
                self.api.close()
        try:
            await asyncio.get_running_loop().run_in_executor(self.pool, disconnect)
        finally:
            self.pool.shutdown(wait=False, cancel_futures=True)
