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
        self.readers = {}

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
        try:
            frame = self.api.get_kline_data_series(symbol, period,
                datetime.fromtimestamp(start, timezone.utc), datetime.fromtimestamp(end, timezone.utc))
        except Exception:
            # A broken owner-thread session must not poison every later page.
            # Do not retry a failed query implicitly or substitute cached data.
            failed, self.api = self.api, None
            try:
                failed.close()
            except Exception:
                pass
            raise
        bars = self.convert(frame)
        complete = [b for b in bars[:-1] if start <= b["time"] < end]
        if not complete:
            raise ValueError("incomplete SDK history")
        self.archive.save(key, complete)
        return [b for b in complete if b["time"] < before][-count:]

    async def page(self, key, before, count, depth):
        request = key, before, count, depth
        self.readers[request] = self.readers.get(request, 0) + 1
        try:
            if request not in self.pending:
                native = self.pool.submit(self.load, *request)
                future = asyncio.wrap_future(native)
                self.pending[request] = (future, native)
                def finished(done):
                    current = self.pending.get(request)
                    if current is not None and current[0] is done:
                        self.pending.pop(request, None)
                    if not done.cancelled():
                        done.exception()
                future.add_done_callback(finished)
            future, _ = self.pending[request]
            return await asyncio.shield(future)
        finally:
            self.readers[request] -= 1
            if not self.readers[request]:
                self.readers.pop(request)
                current = self.pending.get(request)
                if current is not None and current[1].cancel():
                    self.pending.pop(request, None)

    async def close(self):
        def disconnect():
            if self.api is not None:
                self.api.close()
        try:
            await asyncio.get_running_loop().run_in_executor(self.pool, disconnect)
        finally:
            self.pool.shutdown(wait=False, cancel_futures=True)
