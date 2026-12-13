"""On-demand, isolated TqSdk Greeks. Do not run model iteration on the live SDK loop."""
import asyncio
import json
import math
import subprocess
import sys
import time
from collections import OrderedDict
from pathlib import Path

FIELDS = ("delta", "gamma", "theta", "vega", "rho")
RATE = 0.025
MARKER = "QIHUI_GREEKS_JSON "


def finite(value):
    try:
        n = float(value)
        return n if math.isfinite(n) else None
    except (ValueError, TypeError):
        return None


def positive(value):
    n = finite(value)
    return n is not None and n > 0


def convert_records(records, identities, underlying, side):
    result = {}
    for record in records:
        code = str(record.get("instrument_id", ""))
        if "." not in code:
            code = underlying.split(".", 1)[0] + "." + code
        if (code not in identities or code in result
                or record.get("underlying_symbol") != underlying
                or record.get("option_class") != side
                or finite(record.get("strike_price")) != identities[code]):
            raise ValueError("greeks identity mismatch")
        values = {k: finite(record.get(k)) for k in FIELDS}
        d = values["delta"]
        if d is None or not (-1 <= d <= 0 if side == "PUT" else 0 <= d <= 1):
            continue
        if any(values[k] is not None and values[k] < 0 for k in ("gamma", "vega")):
            continue
        # TqSdk uses 360-day annualization and unit volatility/rate changes.
        for k, divisor in (("theta", 360), ("vega", 100), ("rho", 100)):
            if values[k] is not None:
                values[k] /= divisor
        result[code] = values
    return result


def worker(auth_path, request):
    from tqsdk import TqApi, TqAuth, TqSim
    auth = json.loads(Path(auth_path).read_text(encoding="utf-8"))
    underlying, side, codes = request["underlying"], request["side"], request["codes"]
    api = TqApi(account=TqSim(), auth=TqAuth(auth["username"], auth["password"]))
    try:
        # [SDK原生] TqSdk 3.10.6 get_quote_list returns quote references in
        # input order; request underlying and options in a single SDK batch.
        # https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py#L492-L543
        spot, *quotes = api.get_quote_list([underlying, *codes])
        valid = {}
        if positive(spot.last_price) and spot.datetime:
            for code, quote in zip(codes, quotes):
                if (quote.underlying_symbol == underlying and quote.option_class == side
                        and not quote.expired and quote.datetime and positive(quote.last_price)
                        and positive(quote.strike_price) and positive(quote.expire_datetime)):
                    expiry = float(quote.expire_datetime)
                    if expiry > 1e12:
                        expiry /= 1e9
                    if expiry > time.time():
                        valid[code] = float(quote.strike_price)
        if not valid:
            return {}
        frame = api.query_option_greeks(list(valid), r=RATE)
        return convert_records(frame.to_dict("records"), valid, underlying, side)
    finally:
        api.close()


class OptionGreeksService:
    def __init__(self, auth, shared_lock, loader=None):
        self.auth = auth
        self.lock = shared_lock
        self.loader = loader or self._load
        self.cache = OrderedDict()
        self.pending = {}
        self.waiters = {}
        self.running = set()

    def _load(self, underlying, side, codes):
        request = json.dumps(dict(underlying=underlying, side=side, codes=codes))
        completed = subprocess.run([sys.executable, str(Path(__file__).resolve()), str(self.auth)],
                                   input=request, capture_output=True, text=True, timeout=35, check=True)
        lines = [s[len(MARKER):] for s in completed.stdout.splitlines() if s.startswith(MARKER)]
        if len(lines) != 1:
            raise ValueError("missing greeks result")
        result = json.loads(lines[0])
        if not isinstance(result, dict) or not set(result).issubset(codes):
            raise ValueError("unexpected greeks result")
        return result

    async def get(self, underlying, side, codes, *, delivery=None):
        # [用户取消] 512合约硬上限已删；SDK query_option_greeks接受合约列表。
        # https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py （query_option_greeks）；免费账号实际权限另验。
        # Keep cached/pending results separate across reused delivery codes.
        key = underlying, side, tuple(sorted(set(codes))), delivery
        if not key[2]:
            return {"symbol": underlying, "side": side, "rows": {}}
        hit = self.cache.get(key)
        # [待审计] 45秒TTL具体数值未证实；隔离计算设计见docs/ops/option-greeks-integration.md。
        if hit and time.monotonic() - hit[0] < 45:
            self.cache.move_to_end(key)
            return hit[1]
        if key not in self.pending:
            # [用户取消] 无依据的固定排队数量限制已删除；仍由现有共享锁串行执行。
            task = asyncio.create_task(self._fetch(key))
            self.pending[key] = task
            def finish(done):
                if self.pending.get(key) is done:
                    self.pending.pop(key, None)
                if not done.cancelled():
                    done.exception()
            task.add_done_callback(finish)
        task = self.pending[key]
        self.waiters[task] = self.waiters.get(task, 0) + 1
        try:
            return await asyncio.shield(task)
        finally:
            self.waiters[task] -= 1
            if not self.waiters[task]:
                self.waiters.pop(task)
                # Only abandon queued work. Cancelling a running to_thread
                # would release the SDK session lock before its thread exits.
                if not task.done() and task not in self.running:
                    if self.pending.get(key) is task:
                        self.pending.pop(key)
                    task.cancel()

    async def _fetch(self, key):
        async with self.lock:
            task = asyncio.current_task()
            self.running.add(task)
            try:
                rows = await asyncio.to_thread(self.loader, *key[:3])
            finally:
                self.running.discard(task)
        payload = {"symbol": key[0], "side": key[1], "rows": rows}
        if rows:
            self.cache[key] = (time.monotonic(), payload)
            self.cache.move_to_end(key)
            # [待审计] 32条缓存容量未证实，非小Q或SDK上限。
            while len(self.cache) > 32:
                self.cache.popitem(last=False)
        return payload


if __name__ == "__main__":
    payload = worker(sys.argv[1], json.load(sys.stdin))
    print(MARKER + json.dumps(payload, allow_nan=False), flush=True)
