"""Read-only TqSdk K-line HTTP gateway. Bind to loopback; expose only behind authenticated HTTPS reverse proxy."""
import fcntl
import gc
import hmac
import json
import math
import os
import queue
import re
import tempfile
import threading
import time
from collections import deque, OrderedDict
from functools import wraps
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

from tqsdk import TqApi, TqAuth

ROOT = os.path.dirname(os.path.abspath(__file__))
AUTH_PATH = os.environ.get("TQ_AUTH_FILE", "/root/tq_test/auth.json")
# Rollout: unset keeps legacy clients working; configured key protects every
# market /v1 endpoint, independently of the trading access key.
MARKET_ACCESS = os.environ.get("QIHUI_MARKET_ACCESS_KEY", "")


def market_authorized(headers):
    if not MARKET_ACCESS:
        return True
    supplied = headers.get("X-Qihui-Market-Access", "")
    return hmac.compare_digest(supplied.encode("utf-8"), MARKET_ACCESS.encode("utf-8"))
PERIODS = {60, 180, 300, 600, 900, 1800, 3600, 7200, 86400, 604800}
SYMBOLS = {
    "SHFE.rb", "SHFE.ag", "SHFE.au", "SHFE.cu",
    "CZCE.SR", "CZCE.RM", "CZCE.MA", "CZCE.CF", "CZCE.TA", "CZCE.SA",
    "DCE.m", "DCE.p", "DCE.jm", "DCE.c", "DCE.y", "GFEX.lc", "INE.sc",
}
EXCHANGES = {"CFFEX", "SHFE", "DCE", "CZCE", "INE", "GFEX"}
CATALOG_LOCK = threading.Lock()
CATALOG_CACHE = []
CATALOG_UNTIL = 0.0
CATALOG_RETRY_AFTER = 0.0
BOARD_CACHE_PATH = os.environ.get("QIHUI_BOARD_CACHE", "/root/tq_test/cache/quote-board.json")
DYNAMIC_QUOTE_LOCK = threading.Lock()
QUOTE_BATCH_CACHE = {}
QUOTE_BATCH_UNTIL = {}

# Serialize TqSdk requests: the SDK manages its own event loop and is not thread-safe.
LOCK = threading.Lock()


# Short-lived SDK sessions share one admission gate. Persistent quote and
# chart workers stay independent. Reentrant for catalog validation.
SHORT_QUERY_GATE = threading.RLock()
SHORT_QUERY_CACHE = OrderedDict()
SHORT_QUERY_TTL = 6.0
SHORT_QUERY_MAX_KEYS = 64


def process_memory():
    result = {}
    try:
        for line in Path("/proc/self/status").read_text().splitlines():
            field, _, value = line.partition(":")
            if field in ("VmRSS", "VmHWM", "RssAnon", "VmSwap"):
                result[field] = int(value.split()[0])
    except (OSError, ValueError, IndexError):
        pass
    return result


# Collect only after an SDK lifecycle ends, never on each market tick.
# Serialize and rate-limit full collections across owner threads.
MEMORY_RECLAIM_LOCK = threading.Lock()
MEMORY_RECLAIM_LAST = 0.0


def reclaim_sdk_memory(worker):
    global MEMORY_RECLAIM_LAST
    with MEMORY_RECLAIM_LOCK:
        now = time.monotonic()
        if now - MEMORY_RECLAIM_LAST < 30:
            return
        MEMORY_RECLAIM_LAST = now
        before = process_memory()
        collected = gc.collect()
        after = process_memory()
        print("QIHUI_MEMORY", json.dumps({"worker": worker, "before": before,
              "after": after, "collected": collected}, separators=(",", ":")), flush=True)


class QueryWorker:
    def __init__(self, idle_seconds=15, max_calls=6):
        self.idle_seconds = idle_seconds
        self.max_calls = max_calls
        self.jobs = queue.Queue(maxsize=2)
        self.slots = threading.BoundedSemaphore(2)
        self.local = threading.local()
        self.lock = threading.Lock()
        self.thread = None
        self.api = None
        self.calls = 0

    def acquire_api(self):
        if not getattr(self.local, "active", False):
            with open(AUTH_PATH, encoding="utf-8") as handle:
                credentials = json.load(handle)
            return TqApi(auth=TqAuth(credentials["username"], credentials["password"]))
        if self.api is None:
            with open(AUTH_PATH, encoding="utf-8") as handle:
                credentials = json.load(handle)
            self.api = TqApi(auth=TqAuth(credentials["username"], credentials["password"]))
        return self.api

    def release_api(self, api):
        if not getattr(self.local, "active", False):
            api.close()
        # Shared SDK is closed by its owner thread only.

    def reset(self):
        api, self.api = self.api, None
        self.calls = 0
        if api is not None:
            try:
                api.close()
            except Exception:
                pass

    def submit(self, function, *args, **kwargs):
        if getattr(self.local, "active", False):
            return function(*args, **kwargs)
        if not self.slots.acquire(blocking=False):
            raise RuntimeError("market_query_busy")
        done = threading.Event()
        result = {}
        try:
            with self.lock:
                if self.thread is None or not self.thread.is_alive():
                    self.thread = threading.Thread(target=self.run, name="market-query", daemon=True)
                    self.thread.start()
                self.jobs.put_nowait((function, args, kwargs, done, result))
        except BaseException:
            self.slots.release()
            raise
        if not done.wait(30):
            raise RuntimeError("market_query_timeout")
        if "error" in result:
            raise result["error"]
        return result["value"]

    def run(self):
        self.local.active = True
        while True:
            try:
                function, args, kwargs, done, result = self.jobs.get(timeout=self.idle_seconds)
            except queue.Empty:
                self.reset()
                # Keep a small idle thread; release all SDK resources.
                continue
            try:
                result["value"] = function(*args, **kwargs)
                self.calls += 1
                if self.calls >= self.max_calls:
                    self.reset()
            except Exception as exc:
                self.reset()
                result["error"] = exc
            finally:
                self.slots.release()
                done.set()


QUERY_WORKER = QueryWorker()
QUERY_REUSE = os.environ.get("QIHUI_QUERY_REUSE", "0") == "1"


def reusable_query(function):
    @wraps(function)
    def wrapped(*args, **kwargs):
        if QUERY_REUSE:
            return QUERY_WORKER.submit(function, *args, **kwargs)
        return function(*args, **kwargs)
    return wrapped


def short_query(function):
    @wraps(function)
    def wrapped(*args, **kwargs):
        if not SHORT_QUERY_GATE.acquire(timeout=3):
            raise RuntimeError("market_query_busy")
        try:
            return function(*args, **kwargs)
        finally:
            SHORT_QUERY_GATE.release()
    return wrapped


def cached_short_query(function):
    @wraps(function)
    @short_query
    def wrapped(*args):
        key = (function.__name__, *args)
        now = time.monotonic()
        cached = SHORT_QUERY_CACHE.get(key)
        if cached is not None and now < cached[0]:
            SHORT_QUERY_CACHE.move_to_end(key)
            return cached[1]
        result = function(*args)
        if result:
            SHORT_QUERY_CACHE[key] = (time.monotonic() + SHORT_QUERY_TTL, result)
            SHORT_QUERY_CACHE.move_to_end(key)
            while len(SHORT_QUERY_CACHE) > SHORT_QUERY_MAX_KEYS:
                SHORT_QUERY_CACHE.popitem(last=False)
        return result
    return wrapped


contract_cache = {}
contract_cache_until = 0.0


def contract_product(code):
    match = re.fullmatch(r"([A-Z]+\.[A-Za-z]+)[0-9]{3,4}", code)
    return match.group(1) if match else None


def product_catalog():
    global CATALOG_RETRY_AFTER
    now = time.monotonic()
    if CATALOG_CACHE and now < CATALOG_UNTIL:
        return list(CATALOG_CACHE)
    if now < CATALOG_RETRY_AFTER:
        if CATALOG_CACHE:
            return list(CATALOG_CACHE)
        raise RuntimeError("market_data_unavailable")
    try:
        return _refresh_catalog()
    except Exception as exc:
        if str(exc) == "market_query_busy":
            raise
        CATALOG_RETRY_AFTER = time.monotonic() + 30
        if CATALOG_CACHE:
            return list(CATALOG_CACHE)
        raise RuntimeError("market_data_unavailable") from exc


@reusable_query
@short_query
def _refresh_catalog():
    """Discover listed futures from TqSdk's authoritative contract directory."""
    global CATALOG_CACHE, CATALOG_UNTIL, CATALOG_RETRY_AFTER
    with CATALOG_LOCK:
        if CATALOG_CACHE and time.monotonic() < CATALOG_UNTIL:
            return list(CATALOG_CACHE)
        api = QUERY_WORKER.acquire_api()
        try:
            result = discover_catalog(api)
            CATALOG_CACHE = result
            CATALOG_UNTIL = time.monotonic() + 6 * 3600
            CATALOG_RETRY_AFTER = 0.0
            return list(result)
        finally:
            QUERY_WORKER.release_api(api)


def discover_catalog(api):
    """Resolve listed products using the caller's own SDK connection."""
    symbols = api.query_quotes(ins_class="FUTURE",
                               exchange_id=sorted(EXCHANGES), expired=False)
    samples = {}
    for symbol in sorted(set(symbols)):
        product = contract_product(symbol)
        if product and product.split(".")[0] in EXCHANGES:
            samples.setdefault(product, symbol)
    if not samples:
        raise ValueError("TqSdk returned an empty listed futures catalog")
    names = {}
    sample_codes = list(samples.values())
    # Contract metadata is preferred over a live quote subscription
    # when the SDK exposes the symbol-information query.
    if hasattr(api, "query_symbol_info"):
        try:
            for offset in range(0, len(sample_codes), 48):
                frame = api.query_symbol_info(sample_codes[offset:offset + 48])
                for item in frame.itertuples(index=False):
                    code = str(getattr(item, "instrument_id", ""))
                    exchange = str(getattr(item, "exchange_id", ""))
                    if "." not in code and exchange in EXCHANGES:
                        code = exchange + "." + code
                    product = contract_product(code)
                    raw = getattr(item, "instrument_name", "")
                    if product in samples and isinstance(raw, str) and raw.strip():
                        name = re.sub(r"[0-9]{3,4}$", "", raw).strip()
                        if name:
                            names[product] = name
        except Exception:
            # Metadata is optional; ordinary quote names remain a
            # fallback rather than making the entire catalog fail.
            pass
    for offset in range(0, len(sample_codes), 48):
        chunk = sample_codes[offset:offset + 48]
        if all(contract_product(code) in names for code in chunk):
            continue
        quotes = api.get_quote_list(chunk)
        for code, quote in zip(chunk, quotes):
            raw = getattr(quote, "instrument_name", "")
            if isinstance(raw, str) and raw.strip():
                # Quote names generally end with the delivery month.
                name = re.sub(r"[0-9]{3,4}$", "", raw).strip()
                if name and name != raw:
                    names[contract_product(code)] = name
    result = [
        {"id": product, "name": names.get(product, product.split(".")[1]),
         "exchange": product.split(".")[0]}
        for product in sorted(samples)
    ]
    return list(result)


def supported_product(product):
    if product in SYMBOLS:
        return True
    if not re.fullmatch(r"(CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+", product or ""):
        return False
    return any(item["id"] == product for item in product_catalog())


def normalize_market_symbol(symbol):
    """Accept recent YYMM CZCE aliases, retaining the SDK's YMM identity.

    Never collapse a distant historical decade into a current contract.
    Other exchanges, product codes and canonical SDK codes are unchanged.
    """
    match = re.fullmatch(r"(CZCE\.[A-Z]+)([0-9]{4})(-?[CP]-?[0-9]+(?:\.[0-9]+)?)?", symbol or "")
    if not match:
        return symbol
    product, yymm, suffix = match.groups()
    year, month = 2000 + int(yymm[:2]), int(yymm[2:])
    now_year = time.gmtime(time.time() + 8 * 3600).tm_year
    if not 1 <= month <= 12 or not now_year - 1 <= year <= now_year + 2:
        raise ValueError("ambiguous or invalid CZCE delivery month")
    return product + yymm[1:] + (suffix or "")


def quote_symbol(symbol):
    """Continuous chart for a product, exact chart for a delivery month."""
    symbol = normalize_market_symbol(symbol)
    if re.fullmatch(r"(CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+", symbol or ""):
        return "KQ.m@" + symbol
    return symbol


def option_underlying_code(symbol):
    match = re.fullmatch(r"((?:CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+[0-9]{3,4})-?[CP]-?[0-9]+(?:\.[0-9]+)?", symbol or "")
    return match.group(1) if match else None


def supported_symbol(symbol):
    # Accept catalog-validated product codes (continuous charts) as well
    # as exact delivery months. Do not bypass catalog validation.
    if re.fullmatch(r"(CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+", symbol or ""):
        return supported_product(symbol)
    try:
        symbol = normalize_market_symbol(symbol)
    except ValueError:
        return False
    underlying = option_underlying_code(symbol)
    return supported_product(contract_product(underlying or symbol))


def selected_quotes(products):
    """Read the shared board; missing prices never create another SDK."""
    requested = sorted(set(products))
    if not requested or len(requested) > 48 or any(not supported_product(p) for p in requested):
        raise ValueError("invalid products")
    live = LIVE_QUOTES.current()
    return {p: live[p] for p in requested if p in live}


@reusable_query
@short_query
def _selected_quotes_cold(requested):
    key = tuple(requested)
    with DYNAMIC_QUOTE_LOCK:
        if time.monotonic() < QUOTE_BATCH_UNTIL.get(key, 0):
            return QUOTE_BATCH_CACHE.get(key, {})
        api = QUERY_WORKER.acquire_api()
        try:
            continuous = api.get_quote_list(["KQ.m@" + p for p in requested])
            deadline = time.time() + 4
            while time.time() < deadline and not all(
                    getattr(q, "underlying_symbol", "") for q in continuous):
                api.wait_update(deadline=time.time() + 0.5)
            pairs = [(p, q.underlying_symbol) for p, q in zip(requested, continuous)
                     if contract_product(getattr(q, "underlying_symbol", "")) == p]
            if not pairs:
                return {}
            quotes = api.get_quote_list([code for _, code in pairs])
            deadline = time.time() + 2
            while time.time() < deadline and not all(getattr(q, "datetime", "") for q in quotes):
                api.wait_update(deadline=time.time() + 0.5)
            result = {}
            for (product, code), quote in zip(pairs, quotes):
                year, month = getattr(quote, "delivery_year", 0), getattr(quote, "delivery_month", 0)
                if not (2000 <= year <= 2099 and 1 <= month <= 12):
                    continue
                fields = snapshot(quote)
                if not fields:
                    continue
                result[product] = dict(fields, code=code,
                                       month=f"{int(year) % 100:02d}{int(month):02d}")
            if result:
                for expired in list(QUOTE_BATCH_UNTIL):
                    if QUOTE_BATCH_UNTIL[expired] <= time.monotonic():
                        QUOTE_BATCH_UNTIL.pop(expired, None)
                        QUOTE_BATCH_CACHE.pop(expired, None)
                if key not in QUOTE_BATCH_CACHE and len(QUOTE_BATCH_CACHE) >= 64:
                    oldest = min(QUOTE_BATCH_UNTIL, key=QUOTE_BATCH_UNTIL.get)
                    QUOTE_BATCH_UNTIL.pop(oldest, None)
                    QUOTE_BATCH_CACHE.pop(oldest, None)
                QUOTE_BATCH_CACHE[key] = result
                QUOTE_BATCH_UNTIL[key] = time.monotonic() + 8
            return result
        finally:
            QUERY_WORKER.release_api(api)


def snapshot(quote):
    if not quote.datetime:
        return {}
    fields = {
        "last": "last_price", "settlement": "pre_settlement", "opening": "open", "bid": "bid_price1",
        "ask": "ask_price1", "volume": "volume", "interest": "open_interest",
        "previousInterest": "pre_open_interest",
        "highest": "highest", "lowest": "lowest",
        "bidVolume": "bid_volume1", "askVolume": "ask_volume1",
    }
    values = {"time": quote.datetime}
    for key, field in fields.items():
        value = getattr(quote, field, None)
        if value is not None and math.isfinite(value):
            values[key] = float(value)
    # Quote.margin, when supplied, is a reference per-lot margin, not a
    # broker-specific margin rate. Hold the inferred rate constant for comparison.
    margin = getattr(quote, "margin", None)
    last = values.get("last")
    interest = values.get("interest")
    previous = values.get("previousInterest")
    settlement = values.get("settlement")
    if (getattr(quote, "ins_class", "") == "FUTURE"
            and isinstance(margin, (int, float)) and math.isfinite(margin) and margin > 0
            and last is not None and last > 0 and interest is not None and interest >= 0):
        funds = interest * margin
        if math.isfinite(funds):
            values["estimatedFunds"] = funds
            if previous is not None and previous >= 0 and settlement is not None and settlement > 0:
                flow = funds - previous * margin * settlement / last
                if math.isfinite(flow):
                    values["estimatedFundFlow"] = flow
    return values


@reusable_query
@short_query
def main_contracts():
    global contract_cache, contract_cache_until
    if time.monotonic() < contract_cache_until:
        return contract_cache
    api = QUERY_WORKER.acquire_api()
    try:
        products = sorted(SYMBOLS)
        continuous = api.get_quote_list(["KQ.m@" + product for product in products])
        pairs = [(product, q.underlying_symbol) for product, q in zip(products, continuous)
                 if q.underlying_symbol and contract_product(q.underlying_symbol) == product]
        if not pairs:
            raise ValueError("missing contract identifiers")
        quotes = api.get_quote_list([code for _, code in pairs])
        result = {}
        for (product, code), quote in zip(pairs, quotes):
            year, month = quote.delivery_year, quote.delivery_month
            if 2000 <= year <= 2099 and 1 <= month <= 12:
                result[product] = {**snapshot(quote), "code": code, "month": f"{int(year) % 100:02d}{int(month):02d}"}
        contract_cache = result
        contract_cache_until = time.monotonic() + 10
        return result
    finally:
        QUERY_WORKER.release_api(api)


def append_order_limits(row, quote):
    """Positive SDK limits only; zero or missing is not a prohibition."""
    for field, key in (("open_min_limit_order_volume", "openMinLimitVolume"),
                       ("open_max_limit_order_volume", "openMaxLimitVolume"),
                       ("min_limit_order_volume", "minLimitVolume"),
                       ("max_limit_order_volume", "maxLimitVolume"),
                       ("open_limit", "dailyOpenLimit")):
        value = getattr(quote, field, None)
        if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and 0 < value <= 2147483647 and int(value) == value:
            row[key] = int(value)
    return row


def option_quote_row(code, quote):
    row = dict(snapshot(quote), code=code, strike=float(quote.strike_price),
               side=quote.option_class)
    for field, key in (("price_tick", "priceTick"), ("volume_multiple", "volumeMultiple"),
                       ("upper_limit", "upperLimit"), ("lower_limit", "lowerLimit"),
                       ("expire_datetime", "expireEpoch")):
        value = getattr(quote, field, None)
        if isinstance(value, (int, float)) and math.isfinite(value) and value > 0:
            if key == "expireEpoch" and value > 1e12:
                value /= 1e9
            row[key] = float(value)
    return append_order_limits(row, quote)


@reusable_query
@cached_short_query
def exact_option_quote(symbol, underlying):
    if option_underlying_code(symbol) != underlying or not supported_product(contract_product(underlying)):
        raise ValueError("invalid option")
    api = QUERY_WORKER.acquire_api()
    try:
        quote = api.get_quote_list([symbol])[0]
        deadline = time.time() + 2
        while not getattr(quote, "datetime", "") and time.time() < deadline:
            api.wait_update(deadline=min(deadline, time.time() + 0.3))
        if (quote.underlying_symbol != underlying or getattr(quote, "expired", False)
                or quote.option_class not in ("CALL", "PUT") or not math.isfinite(quote.strike_price)):
            raise ValueError("invalid option")
        row = option_quote_row(symbol, quote)
        if not row.get("time"):
            raise RuntimeError("option_quote_unavailable")
        return row
    finally:
        QUERY_WORKER.release_api(api)


def cached_option_codes(api, underlying):
    import hashlib
    import json
    import os
    import time
    from pathlib import Path
    path = Path("/root/tq_test/cache/options") / (hashlib.sha256(underlying.encode()).hexdigest() + ".json")
    try:
        data = json.loads(path.read_text())
        age = time.time() - data["saved"]
        codes = data["codes"]
        if 0 <= age < 1800 and data["underlying"] == underlying and isinstance(codes, list) and codes and all(isinstance(c, str) and option_underlying_code(c) == underlying for c in codes):
            return codes
    except (OSError, ValueError, KeyError, TypeError):
        pass
    codes = list(api.query_options(underlying, expired=False))
    if codes:
        try:
            tmp = path.with_suffix(".tmp")
            tmp.write_text(json.dumps(dict(underlying=underlying, saved=time.time(), codes=codes)))
            os.replace(tmp, path)
        except OSError:
            pass
    return codes


@reusable_query
@cached_short_query
def option_chain(underlying):
    api = QUERY_WORKER.acquire_api()
    try:
        codes = cached_option_codes(api, underlying)
        result = []
        for start in range(0, len(codes), 64):
            batch = codes[start:start + 64]
            for code, quote in zip(batch, api.get_quote_list(batch)):
                if (quote.underlying_symbol == underlying and not getattr(quote, "expired", False) and math.isfinite(quote.strike_price)
                        and quote.option_class in ("CALL", "PUT")):
                    row = option_quote_row(code, quote)
                    result.append(row)
        return sorted(result, key=lambda row: (row["strike"], row["side"], row["code"]))
    finally:
        QUERY_WORKER.release_api(api)


def exact_quote_row(symbol, quote):
    if getattr(quote, "expired", False):
        return {}
    year, month = getattr(quote, "delivery_year", 0), getattr(quote, "delivery_month", 0)
    if not (2000 <= year <= 2099 and 1 <= month <= 12):
        return {}
    row = dict(snapshot(quote), code=symbol, month=f"{int(year) % 100:02d}{int(month):02d}")
    for field, key in (("price_tick", "priceTick"), ("volume_multiple", "volumeMultiple"),
                       ("upper_limit", "upperLimit"), ("lower_limit", "lowerLimit")):
        value = getattr(quote, field, None)
        if isinstance(value, (int, float)) and math.isfinite(value) and value > 0:
            row[key] = float(value)
    # Internal TqSdk simulation reference amounts, not account-specific rates.
    for field, key in (("margin", "referenceMargin"), ("commission", "referenceCommission")):
        value = getattr(quote, field, None)
        if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value > 0:
            row[key] = float(value)
    return append_order_limits(row, quote)


def exact_contract_quote(symbol):
    product = contract_product(symbol)
    if not product or not supported_product(product):
        raise ValueError("invalid contract")
    # Only rows verified on the current SDK connection can authorize a
    # trade ticket. Restored disk snapshots are display-only.
    with LIVE_QUOTES.condition:
        row = LIVE_QUOTES.exact_quotes.get(symbol)
        if (LIVE_QUOTES.connection_state == "polling"
                and LIVE_QUOTES.last_poll
                and time.monotonic() - LIVE_QUOTES.last_poll < 3
                and row and row.get("code") == symbol):
            return dict(row)
    return _exact_contract_cold(symbol)


@reusable_query
@cached_short_query
def _exact_contract_cold(symbol):
    api = QUERY_WORKER.acquire_api()
    try:
        quote = api.get_quote_list([symbol])[0]
        deadline = time.time() + 2
        while not getattr(quote, "datetime", "") and time.time() < deadline:
            api.wait_update(deadline=min(deadline, time.time() + 0.3))
        row = exact_quote_row(symbol, quote)
        if not row.get("time") or not row.get("priceTick") or not row.get("volumeMultiple"):
            raise RuntimeError("contract_quote_unavailable")
        return row
    finally:
        QUERY_WORKER.release_api(api)


@reusable_query
@cached_short_query
def listed_contracts(product):
    """Query genuine unexpired delivery months, with quotes if available."""
    if not supported_product(product):
        raise ValueError("unknown product")
    exchange, product_id = product.split(".", 1)
    api = QUERY_WORKER.acquire_api()
    try:
        available = api.query_quotes(ins_class="FUTURE", exchange_id=exchange,
                                     product_id=product_id, expired=False)
        codes = sorted(code for code in available if contract_product(code) == product)[:48]
        if not codes:
            return []
        quotes = api.get_quote_list(codes)
        # Quote metadata can arrive before the live snapshot. Give it a short
        # window, but don't block the request waiting for off-session ticks.
        deadline = time.time() + 2
        while time.time() < deadline and not any(q.datetime for q in quotes):
            api.wait_update(deadline=time.time() + 0.3)
        contracts = []
        for code, quote in zip(codes, quotes):
            year = getattr(quote, "delivery_year", 0)
            month = getattr(quote, "delivery_month", 0)
            if not (2000 <= year <= 2099 and 1 <= month <= 12):
                continue
            row = dict(snapshot(quote), code=code, month=f"{int(year) % 100:02d}{int(month):02d}")
            for field, key in (("price_tick", "priceTick"),
                               ("volume_multiple", "volumeMultiple")):
                value = getattr(quote, field, None)
                if isinstance(value, (int, float)) and math.isfinite(value) and value > 0:
                    row[key] = float(value)
            contracts.append(row)
        return sorted(contracts, key=lambda row: (row["month"], row["code"]))
    finally:
        QUERY_WORKER.release_api(api)


@short_query
def load_bars(symbol, period, count):
    with open(AUTH_PATH, encoding="utf-8") as handle:
        credentials = json.load(handle)
    api = None
    try:
        api = TqApi(auth=TqAuth(credentials["username"], credentials["password"]))
        serial = api.get_kline_serial(quote_symbol(symbol), period, data_length=count)
        deadline = time.time() + 20
        bars = []
        while time.time() < deadline:
            api.wait_update(deadline=time.time() + 1)
            bars = bars_from_serial(serial)
            # Do not cache a partially initialized historical frame.
            # A cold request can be slower once, but every later page is
            # returned from the VPS disk cache.
            if len(bars) >= max(1, count - 2):
                break
        return bars
    finally:
        if api is not None:
            api.close()


# A single persistent TqSdk connection fans live quotes out to all phone clients.
# HTTP request threads never call methods on this connection.
class LiveQuoteHub:
    def __init__(self):
        self.condition = threading.Condition()
        self.contracts = {}
        self.version = 0
        self.last_received = 0.0
        self.last_poll = 0.0
        self.last_sdk_event = 0.0
        self.connection_state = "starting"
        self.thread = None
        self.expected_products = set()
        self.exact_quotes = {}
        self.sdk_creations = 0
        self.last_disk_save = float('-inf')

    def start(self):
        with self.condition:
            if self.thread is not None and self.thread.is_alive():
                return
            self.thread = threading.Thread(target=self.run, name="quote-feed", daemon=True)
            self.thread.start()

    def current(self):
        with self.condition:
            return dict(self.contracts)

    def status(self):
        with self.condition:
            now = time.monotonic()
            def age(stamp):
                return round(now - stamp, 1) if stamp else None
            return {"products": len(self.contracts),
                    "expected_products": len(self.expected_products),
                    "priced_products": sum("last" in q for q in self.contracts.values()),
                    "missing_products": sorted(self.expected_products - {p for p, q in self.contracts.items() if "last" in q}),
                    "sdk_creations": self.sdk_creations,
                    "connection_state": self.connection_state,
                    "last_change_age_seconds": age(self.last_received),
                    "last_poll_age_seconds": age(self.last_poll),
                    "last_sdk_event_age_seconds": age(self.last_sdk_event)}

    def record_poll(self, updated):
        with self.condition:
            self.last_poll = time.monotonic()
            if updated:
                self.last_sdk_event = self.last_poll
            self.connection_state = "polling"

    def publish(self, contracts):
        with self.condition:
            if self.contracts == contracts:
                return
            self.contracts = contracts
            self.version += 1
            self.last_received = time.monotonic()
            self.condition.notify_all()

    def restore_board(self):
        global CATALOG_CACHE, CATALOG_UNTIL
        try:
            path = Path(BOARD_CACHE_PATH)
            if path.stat().st_size > 1024 * 1024:
                return
            data = json.loads(path.read_text(encoding="utf-8"))
            if time.time() - float(data["saved_at"]) > 7 * 86400:
                return
            catalog = data["catalog"]
            ids = {item["id"] for item in catalog}
            rows = {p: q for p, q in data["quotes"].items()
                    if p in ids and contract_product(q["code"]) == p
                    and isinstance(q.get("last"), (int, float)) and math.isfinite(q["last"])}
            with CATALOG_LOCK:
                if not CATALOG_CACHE:
                    CATALOG_CACHE = catalog
                    CATALOG_UNTIL = time.monotonic() + 60
            with self.condition:
                self.expected_products = ids
                self.connection_state = "cached"
            self.publish(rows)
        except (OSError, ValueError, TypeError, KeyError, AttributeError):
            pass

    def save_board(self, catalog):
        now = time.monotonic()
        if now - self.last_disk_save < 60:
            return
        self.last_disk_save = now
        path = Path(BOARD_CACHE_PATH)
        temp = None
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as f:
                temp = f.name
                json.dump({"saved_at": time.time(), "catalog": catalog, "quotes": self.current()},
                          f, ensure_ascii=False, allow_nan=False)
            os.replace(temp, path)
        except (OSError, ValueError, TypeError):
            if temp:
                try:
                    os.unlink(temp)
                except OSError:
                    pass

    def run(self):
        global CATALOG_CACHE, CATALOG_UNTIL, CATALOG_RETRY_AFTER
        self.restore_board()
        while True:
            api = None
            try:
                with open(AUTH_PATH, encoding="utf-8") as handle:
                    credentials = json.load(handle)
                api = TqApi(auth=TqAuth(credentials["username"], credentials["password"]))
                with self.condition:
                    self.sdk_creations += 1
                catalog = discover_catalog(api)
                products = sorted({item["id"] for item in catalog})
                with CATALOG_LOCK:
                    CATALOG_CACHE = catalog
                    CATALOG_UNTIL = time.monotonic() + 6 * 3600
                    CATALOG_RETRY_AFTER = 0.0
                with self.condition:
                    self.expected_products = set(products)
                continuous = api.get_quote_list(["KQ.m@" + product for product in products])
                live_quotes = {}
                last_sent = 0.0
                last_published = None
                while True:
                    # wait_update is TqSdk's event-driven feed; no periodic HTTP quote polling.
                    updated = api.wait_update(deadline=time.time() + 0.2)
                    self.record_poll(updated)
                    pairs = [(product, q.underlying_symbol)
                             for product, q in zip(products, continuous)
                             if q.underlying_symbol and contract_product(q.underlying_symbol) == product]
                    new_codes = list(dict.fromkeys(code for _, code in pairs if code not in live_quotes))
                    if new_codes:
                        for code, quote in zip(new_codes, api.get_quote_list(new_codes)):
                            live_quotes[code] = quote
                    current = {p: q for p, q in self.current().items() if p in products}
                    exact = {}
                    for product, code in pairs:
                        if product in current and current[product].get("code") != code:
                            current.pop(product)
                        quote = live_quotes.get(code)
                        if quote is None:
                            continue
                        year, month = quote.delivery_year, quote.delivery_month
                        if 2000 <= year <= 2099 and 1 <= month <= 12:
                            details = snapshot(quote)
                            if details.get("time") and "last" in details:
                                current[product] = dict(details, code=code,
                                                        month=f"{int(year) % 100:02d}{int(month):02d}")
                                row = exact_quote_row(code, quote)
                                if row.get("priceTick") and row.get("volumeMultiple"):
                                    exact[code] = row
                    with self.condition:
                        self.exact_quotes = exact
                    now = time.monotonic()
                    if current != last_published:
                        self.publish(current)
                        last_published = current
                        last_sent = now
                    if current and last_published == current:
                        self.save_board(catalog)
            except Exception as exc:
                with self.condition:
                    self.connection_state = "reconnecting"
                    self.exact_quotes = {}
                print("行情推送连接断开，准备重连:", type(exc).__name__, flush=True)
            finally:
                if api is not None:
                    try:
                        api.close()
                    except Exception:
                        pass
            time.sleep(3)


LIVE_QUOTES = LiveQuoteHub()
QUOTE_STREAM_SLOTS = threading.BoundedSemaphore(8)
BAR_STREAM_SLOTS = threading.BoundedSemaphore(8)


def bars_from_serial(serial):
    bars = []
    for row in serial.itertuples(index=False):
        fields = (row.open, row.high, row.low, row.close)
        if not all(math.isfinite(float(value)) for value in fields):
            continue
        bar = {
            "time": int(row.datetime) // 1_000_000_000,
            "open": float(row.open),
            "high": float(row.high),
            "low": float(row.low),
            "close": float(row.close),
            "volume": int(row.volume) if math.isfinite(float(row.volume)) else 0,
        }
        for key, field in (("openInterest", "open_oi"), ("closeInterest", "close_oi")):
            value = getattr(row, field, None)
            if value is not None and math.isfinite(float(value)) and value >= 0:
                bar[key] = int(value)
        bars.append(bar)
    return bars



# Recent-history snapshots are persisted as ordinary JSON files. Real-time
# subscriptions are *separate* and request only the last two genuine TqSdk
# bars. Never synthesize missing bars, even over exchange session breaks.
KLINE_MAX_SERIES = 8
KLINE_DATA_LENGTH = 2
KLINE_HISTORY_LENGTH = 1200  # prefetch recent history once per symbol/period
KLINE_DISK_HISTORY_LENGTH = 8964  # preserve older pages on VPS across visits
KLINE_MAX_MEMORY_SERIES = 64   # soft LRU bound; active readers take precedence
KLINE_HISTORY_REFRESH_SECONDS = 600
# The favorites' stored history need not be re-downloaded every 10 minutes.
# Opening a chart always requests an up-to-date reconciliation separately.
KLINE_WARM_HISTORY_FRESH_SECONDS = 900
KLINE_SAVE_INTERVAL = 30
KLINE_CACHE_DIR = os.environ.get("QIHUI_KLINE_CACHE_DIR", "/root/tq_test/cache/klines")
KLINE_PERIOD_ORDER = (900, 300, 1800, 3600, 7200, 60, 86400)
# Watchlist hints only; leave the disabled legacy offline planner compatible.
FAVORITE_WARM_PERIODS = (900, 1800, 3600, 7200, 86400)
FAVORITE_WARM_MIN_AVAILABLE_KIB = 1024 * 1024


def favorite_warm_memory_ok():
    try:
        for line in Path('/proc/meminfo').read_text().splitlines():
            if line.startswith('MemAvailable:'):
                return int(line.split()[1]) >= FAVORITE_WARM_MIN_AVAILABLE_KIB
    except (OSError, ValueError, IndexError):
        pass
    return False


def merge_kline_bars(older, newer, limit=KLINE_HISTORY_LENGTH):
    # The identity of a K-line is its exchange-provided start timestamp.
    # This handles overnight sessions and non-trading hours without guessing.
    indexed = {}
    for bar in list(older) + list(newer):
        timestamp = bar.get("time") if isinstance(bar, dict) else None
        if isinstance(timestamp, int) and timestamp > 0:
            indexed[timestamp] = bar
    return [indexed[key] for key in sorted(indexed)[-limit:]]


def next_kline_stream_event(symbol, previous, incoming, count, force_full=False):
    """Return a full correction whenever an earlier candle changed.

    A last-bar-only SSE event is safe only if every preceding displayed
    candle has identical OHLCV. Otherwise the TradingChart must be told to
    replace the corrected series, not just update the current price.
    """
    current = incoming[-count:]
    if not current:
        return None
    before = previous[-count:]
    if force_full or len(current) != len(before) or current[:-1] != before[:-1]:
        return {"symbol": symbol, "bars": current}
    if current[-1] != before[-1]:
        return {"symbol": symbol, "bar": current[-1]}
    return None


class KlineFileCache:
    """Atomic, bounded, non-database cache. Never stores account credentials."""

    def __init__(self, directory=KLINE_CACHE_DIR, max_files=3000):
        self.directory = Path(directory)
        self.max_files = max_files
        self.writes = 0

    def path(self, key):
        symbol, period = key
        if not re.fullmatch(r"[A-Za-z0-9@._-]{1,64}", symbol) or period not in PERIODS:
            raise ValueError("invalid cache key")
        return self.directory / (symbol.replace("@", "_") + "_" + str(period) + ".json")

    def read(self, key, *, frame=False):
        try:
            path = self.path(key)
            if path.stat().st_size > 2_000_000:
                return [], 0.0
            with path.open("r", encoding="utf-8") as handle:
                payload = json.load(handle)
            if (payload.get("symbol") != key[0]
                    or payload.get("period") != key[1]):
                return [], 0.0
            valid = []
            for bar in payload.get("bars", []):
                if (not isinstance(bar, dict)
                        or not isinstance(bar.get("time"), int)
                        or bar["time"] <= 0):
                    continue
                if not all(isinstance(bar.get(field), (float, int))
                           and math.isfinite(bar[field])
                           for field in ("open", "high", "low", "close", "volume")):
                    continue
                row = {name: bar[name] for name in
                       ("time", "open", "high", "low", "close", "volume")}
                for field in ("openInterest", "closeInterest"):
                    value = bar.get(field)
                    if isinstance(value, (int, float)) and math.isfinite(value) and value >= 0:
                        row[field] = int(value)
                valid.append(row)
            rows = merge_kline_bars([], valid, limit=KLINE_DISK_HISTORY_LENGTH)
            if frame:
                first, last, synced = payload.get("history_frame", [0, 0, 0])
                if synced and rows:
                    # Other writers (older pages / prefetch) do not certify a frame.
                    newer_on_disk = rows[-1]["time"] > last
                    rows = [row for row in rows if first <= row["time"] <= last]
                    return rows, 0 if newer_on_disk else synced
                return rows, 0
            return rows, float(payload.get("saved_at", 0))
        except (OSError, ValueError, TypeError, AttributeError, json.JSONDecodeError):
            return [], 0.0

    def write(self, key, bars, *, older=False, history_frame=None):
        if not bars:
            return
        # A separate systemd historical prefetch job also writes these files.
        # A per-series OS lock prevents lost updates across two processes.
        try:
            target = self.path(key)
            self.directory.mkdir(parents=True, exist_ok=True, mode=0o700)
            lock_path = target.with_suffix(".lock")
            with lock_path.open("a+b") as lock_file:
                os.fchmod(lock_file.fileno(), 0o600)
                fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX)
                try:
                    self._write_locked(key, bars, older=older, history_frame=history_frame)
                finally:
                    fcntl.flock(lock_file.fileno(), fcntl.LOCK_UN)
        except (OSError, ValueError) as exc:
            print("K线缓存跨进程写入失败:", type(exc).__name__,
                  str(exc)[:100], flush=True)

    def _write_locked(self, key, bars, *, older=False, history_frame=None):
        target = self.path(key)
        temporary = None
        try:
            self.directory.mkdir(parents=True, exist_ok=True, mode=0o700)
            # Disk is a persistent historical store, not a 200-bar ring.
            # Updating the current bar must not delete already-downloaded
            # older pages; pagination backfills must not overwrite recent
            # candles with a stale historical snapshot.
            certified_write = history_frame is not None and history_frame[2] > 0
            if history_frame is None and target.exists():
                try:
                    history_frame = json.loads(target.read_bytes()).get("history_frame")
                except (ValueError, AttributeError):
                    pass
            persisted, _ = self.read(key)
            if certified_write:
                first, last, _ = history_frame
                persisted = [row for row in persisted if not first <= row["time"] <= last]
            combined = (merge_kline_bars(bars, persisted,
                                         limit=KLINE_DISK_HISTORY_LENGTH)
                        if older else merge_kline_bars(
                            persisted, bars, limit=KLINE_DISK_HISTORY_LENGTH))
            content = json.dumps({
                "symbol": key[0], "period": key[1], "saved_at": time.time(),
                "history_frame": history_frame or [0, 0, 0], "bars": combined
            }, allow_nan=False, separators=(",", ":")).encode("utf-8")
            with tempfile.NamedTemporaryFile(dir=self.directory, prefix=".tmp-",
                                             delete=False) as handle:
                temporary = Path(handle.name)
                os.fchmod(handle.fileno(), 0o600)
                handle.write(content)
            os.replace(temporary, target)
            temporary = None
            self.writes += 1
            if self.writes % 48 == 0:
                snapshots = sorted(self.directory.glob("*.json"),
                                   key=lambda file: file.stat().st_mtime)
                for old in snapshots[:-self.max_files]:
                    old.unlink(missing_ok=True)
        except (OSError, ValueError, TypeError) as exc:
            print("K线缓存写入失败:", type(exc).__name__, str(exc)[:100], flush=True)
        finally:
            if temporary is not None:
                temporary.unlink(missing_ok=True)


class KlineCapacityError(Exception):
    pass


class SharedKlineHub:
    """24 live subscriptions, bounded RAM, persistent K-line disk cache.

    The live and interactive history workers use separate TqApi instances.
    A scheduled systemd job prefetches all active main contracts through a
    third low-priority process and shares only the locked disk files.
    """

    def __init__(self, max_series=KLINE_MAX_SERIES, store=None):
        self.condition = threading.Condition()
        self.max_series = max_series
        self.store = store
        self.entries = {}           # active live subscription entries
        self.cache = {}             # key -> (deduplicated bars, version)
        self.cached_used = {}       # key -> monotonic LRU clock
        self.live_tail = {}         # last 2 authoritative live bars
        self.live_observed = {}       # monotonic receipt of last distinct exchange observation
        self.live_timing = {}       # key -> (version, TqSdk observation epoch)
        self.last_saved = {}
        self.file_write_lock = threading.Lock()
        self.pending_disk_writes = OrderedDict()
        self.disk_writer = None
        self.last_history = {}
        self.pending_history = set()
        self.history_enqueued = {}
        self.history_completed = set()
        self.urgent_history = deque()
        self.background_history = deque()
        self.history_running = set()
        self.warm_until = {}
        self.history_retry_after = {}
        self.generation = 0
        self.thread = None
        self.history_thread = None
        self.connected = False
        self.error = None

    @property
    def max_memory_series(self):
        return KLINE_MAX_MEMORY_SERIES

    def _trim_cache_locked(self, protect=None):
        while len(self.cache) > self.max_memory_series:
            evictable = [(self.cached_used.get(old, 0), old)
                         for old in self.cache if old != protect
                         and old not in self.entries
                         and old not in self.history_running]
            if not evictable:
                break
            oldest = min(evictable)[1]
            del self.cache[oldest]
            self.cached_used.pop(oldest, None)
            self.live_tail.pop(oldest, None)
            self.live_observed.pop(oldest, None)
            self.live_timing.pop(oldest, None)
            self.history_completed.discard(oldest)
            self.last_history.pop(oldest, None)

    def _restore_locked(self, key):
        if key in self.cache or self.store is None:
            return
        bars, synced = self.store.read(key, frame=True)
        if bars:
            self.cache[key] = (bars[-KLINE_HISTORY_LENGTH:], 1)
            self.cached_used[key] = time.monotonic()
            # A disk file is instantly displayable but must be reconciled
            # before being treated as a current exchange snapshot.
            self.last_history[key] = synced
            if synced:
                self.history_completed.add(key)
            self._trim_cache_locked(protect=key)

    def _schedule_locked(self, key, urgent=False):
        if time.monotonic() < self.history_retry_after.get(key, 0):
            return
        if key in self.history_running:
            return
        if key in self.pending_history:
            if urgent and key not in self.urgent_history:
                self.urgent_history.append(key)  # one priority upgrade only
            return
        # The foreground chart must not lose backfill priority to a backlog
        # of public warm hints. Discard one speculative task when necessary.
        if len(self.pending_history) >= 144:
            if urgent and self.background_history:
                dropped = self.background_history.pop()
                self.pending_history.discard(dropped)
            else:
                return
        self.pending_history.add(key)
        (self.urgent_history if urgent else self.background_history).append(key)
        self.condition.notify_all()

    def start(self):
        with self.condition:
            if self.thread is None or not self.thread.is_alive():
                self.thread = threading.Thread(target=self.run, name="kline-live",
                                               daemon=True)
                self.thread.start()
            if self.history_thread is None or not self.history_thread.is_alive():
                self.history_thread = threading.Thread(
                    target=self.run_history, name="kline-history", daemon=True)
                self.history_thread.start()

    def reserve(self, symbol, period, *, listener=False, waiter=False):
        key = (quote_symbol(symbol), period)
        with self.condition:
            self._restore_locked(key)
            if key not in self.entries:
                if len(self.entries) >= self.max_series:
                    inactive = [(row["used"], old) for old, row in self.entries.items()
                                if not row["listeners"] and not row["waiters"]]
                    if not inactive:
                        raise KlineCapacityError("kline_subscription_limit")
                    victim = min(inactive)[1]
                    del self.entries[victim]
                    self.live_tail.pop(victim, None)
                    self.live_observed.pop(victim, None)
                    self.generation += 1  # TqSdk cannot unsubscribe old serials
                self.entries[key] = {
                    "used": time.monotonic(), "listeners": 0, "waiters": 0,
                }
            entry = self.entries[key]
            entry["used"] = time.monotonic()
            if listener:
                entry["listeners"] += 1
            if waiter:
                entry["waiters"] += 1
            bars = self.cache.get(key, ([], 0))[0]
            refreshed = self.last_history.get(key, 0)
            if ((len(bars) <= KLINE_DATA_LENGTH and key not in self.history_completed) or time.time() - refreshed > KLINE_HISTORY_REFRESH_SECONDS):
                self._schedule_locked(key, urgent=True)
            self.condition.notify_all()
        self.start()
        return key

    def release(self, key, *, listener=False, waiter=False):
        with self.condition:
            entry = self.entries.get(key)
            if entry:
                if listener:
                    entry["listeners"] = max(0, entry["listeners"] - 1)
                if waiter:
                    entry["waiters"] = max(0, entry["waiters"] - 1)
                entry["used"] = time.monotonic()
            self.condition.notify_all()

    def publish(self, key, bars, *, history=False, received_at=None, history_started=None):
        if not bars:
            return
        to_save = None
        with self.condition:
            self._restore_locked(key)
            previous, version = self.cache.get(key, ([], 0))
            cache_end = previous[-1]["time"] if previous else 0
            if history:
                live = self.live_tail.get(key, [])
                end = bars[-1]["time"]
                if (live and live[0]["time"] > end) or cache_end > max(
                        end, live[-1]["time"] if live else 0):
                    # The history worker has not caught the retained live pair.
                    self.history_retry_after[key] = time.monotonic() + 3
                    print(f"QIHUI_FIRST_FRAME event=history gap=unbridged key={key} "
                          f"cache_tail={cache_end} history_tail={end} "
                          f"live_tail={live[-1]['time'] if live else 0}", flush=True)
                    return False
                # The SDK window supplies the complete recent series. An old
                # disconnected prefix remains available to historical pagination.
                combined = merge_kline_bars([], bars)
                concurrent_live = (history_started is None
                                   or self.live_observed.get(key, 0) >= history_started)
                if live and (live[-1]["time"] > end or live[-1]["time"] == end and concurrent_live):
                    combined = merge_kline_bars(combined, live[-1:])
                self.last_history[key] = time.time()
                self.history_completed.add(key)
                self.condition.notify_all()
            else:
                live = bars[-2:]
                prior_live = self.live_tail.get(key, [])
                if prior_live and live[-1]["time"] < prior_live[-1]["time"]:
                    return
                if live != prior_live:
                    self.live_observed[key] = time.monotonic()
                self.live_tail[key] = list(live)
                times = {bar["time"] for bar in live}
                if not previous or (live[-1]["time"] > cache_end and cache_end not in times):
                    self._schedule_locked(key, urgent=True)
                    if not prior_live or prior_live[-1]["time"] != live[-1]["time"]:
                        print(f"QIHUI_FIRST_FRAME event=hold gap=no_overlap key={key} "
                              f"cache_tail={cache_end} live_tail={live[-1]['time']}", flush=True)
                    return
                if live[-1]["time"] < cache_end:
                    return
                # Replayed observations must not undo a finalized history correction.
                updates = [bar for bar in live if bar not in prior_live]
                combined = merge_kline_bars(previous, updates)
            if combined != previous:
                self.cache[key] = (combined, version + 1)
                if not history and received_at is not None:
                    self.live_timing[key] = (version + 1, received_at)
                else:
                    self.live_timing.pop(key, None)
                self.cached_used[key] = time.monotonic()
                self.condition.notify_all()
            now = time.monotonic()
            if self.store is not None and (history
                  or combined != previous and now - self.last_saved.get(key, 0) > KLINE_SAVE_INTERVAL):
                self.last_saved[key] = now
                to_save = combined
            self._trim_cache_locked(protect=key)
        if to_save is not None:
            if history:
                self._persist_latest(key, to_save)
            else:
                self._queue_live_write(key, to_save)

        return True

    def _persist_latest(self, key, fallback):
        with self.file_write_lock:
            with self.condition:
                newest = self.cache.get(key, (fallback, 0))[0]
                synced = self.last_history.get(key, 0)
            self.store.write(key, newest, history_frame=[newest[0]["time"], newest[-1]["time"], synced])

    def _queue_live_write(self, key, bars):
        with self.condition:
            self.pending_disk_writes[key] = bars
            self.pending_disk_writes.move_to_end(key)
            while len(self.pending_disk_writes) > self.max_series:
                dropped, _ = self.pending_disk_writes.popitem(last=False)
                self.last_saved.pop(dropped, None)
            if self.disk_writer is None or not self.disk_writer.is_alive():
                self.disk_writer = threading.Thread(target=self._run_disk_writer,
                                                    name="kline-disk", daemon=True)
                self.disk_writer.start()
            self.condition.notify_all()

    def _run_disk_writer(self):
        while True:
            with self.condition:
                while not self.pending_disk_writes:
                    self.condition.wait()
            try:
                # Lock order matches history pagination. Do not hold the hub
                # condition during disk I/O. Coalesce by key before writing.
                with self.file_write_lock:
                    with self.condition:
                        if not self.pending_disk_writes:
                            continue
                        key, fallback = self.pending_disk_writes.popitem(last=False)
                        newest = self.cache.get(key, ([], 0))[0]
                        synced = self.last_history.get(key, 0)
                    # Evicted keys are already recoverable from disk/history;
                    # don't persist an obsolete queued frame over newer data.
                    if newest:
                        self.store.write(key, newest, history_frame=[newest[0]["time"], newest[-1]["time"], synced])
            except Exception as exc:
                print("K线异步写盘失败:", type(exc).__name__, flush=True)

    def timing_for(self, key, version):
        with self.condition:
            record = self.live_timing.get(key)
            return record[1] if record and record[0] == version else None

    def read(self, key, after_version=-1, timeout=10):
        started = time.monotonic()
        deadline = started + timeout
        with self.condition:
            self._restore_locked(key)
            while True:
                bars, version = self.cache.get(key, ([], 0))
                if after_version < 0:
                    live = self.live_tail.get(key, [])
                    tail = bars[-1]["time"] if bars else 0
                    gap = bool(live and live[-1]["time"] > tail)
                    synced = self.last_history.get(key, 0)
                    ready = bool(bars and not gap and 0 <= time.time() - synced
                                 <= KLINE_HISTORY_REFRESH_SECONDS)
                    remaining = (min(deadline, started + 2) if bars else deadline) - time.monotonic()
                    waiting = key in self.pending_history or key in self.history_running
                    if ready or remaining <= 0 or (bars and not waiting):
                        wait_ms = (time.monotonic() - started) * 1000
                        print(f"QIHUI_FIRST_FRAME event=read key={key} cache_tail={tail} "
                              f"live_tail={live[-1]['time'] if live else 0} gap={int(gap)} "
                              f"ready={int(ready)} wait_ms={wait_ms:.1f}", flush=True)
                        if bars:
                            self.cached_used[key] = time.monotonic()
                        return list(bars), version
                else:
                    remaining = deadline - time.monotonic()
                    if (bars and version != after_version) or remaining <= 0:
                        return list(bars), version
                self.condition.wait(timeout=remaining)

    def snapshot(self, symbol, period, count, timeout=11):
        # HTTP previews never consume a live subscription slot.
        key = (quote_symbol(symbol), period)
        with self.condition:
            self._restore_locked(key)
            bars = self.cache.get(key, ([], 0))[0]
            if ((len(bars) <= KLINE_DATA_LENGTH and key not in self.history_completed) or time.time() - self.last_history.get(key, 0)
                    > KLINE_HISTORY_REFRESH_SECONDS):
                self._schedule_locked(key, urgent=True)
        self.start()
        bars, _ = self.read(key, timeout=timeout)
        return bars[-count:]

    def warm_symbols(self, symbols):
        if not favorite_warm_memory_ok():
            return 0
        accepted = 0
        with self.condition:
            now = time.monotonic()
            self.warm_until = {symbol: until for symbol, until in self.warm_until.items() if until > now}
            for symbol in list(dict.fromkeys(symbols)):
                if now < self.warm_until.get(symbol, 0):
                    continue
                self.warm_until[symbol] = now + KLINE_WARM_HISTORY_FRESH_SECONDS
                accepted += 1
                for period in FAVORITE_WARM_PERIODS:
                    key = (quote_symbol(symbol), period)
                    # Inspect disk freshness without populating the RAM LRU.
                    if key in self.cache:
                        bars = self.cache[key][0]
                        saved = self.last_history.get(key, 0)
                    elif self.store is not None:
                        bars, saved = self.store.read(key, frame=True)
                    else:
                        bars, saved = [], 0
                    if bars and time.time() - saved < KLINE_WARM_HISTORY_FRESH_SECONDS:
                        continue
                    self._schedule_locked(key)
        if accepted:
            self.start()
        return accepted

    def status(self):
        with self.condition:
            return {"connected": self.connected, "tracked": len(self.entries),
                    "ready": len(self.cache), "data_length": KLINE_DATA_LENGTH,
                    "history_length": KLINE_HISTORY_LENGTH,
                    "max_live_series": self.max_series,
                    "max_memory_series": self.max_memory_series,
                    "favorite_warm_periods": FAVORITE_WARM_PERIODS,
                    "pending_history": len(self.pending_history),
                    "disk_enabled": self.store is not None}

    def run_history(self):
        # Keep one TqApi for a small batch to avoid login per contract, but
        # close it periodically so finished serials release SDK resources.
        api = None
        serial = None
        batches = 0
        while True:
            with self.condition:
                while not self.urgent_history and not self.background_history:
                    self.condition.wait(timeout=5)
                    if api is not None:
                        break
                key = None
                while self.urgent_history or self.background_history:
                    if not self.urgent_history and not favorite_warm_memory_ok():
                        # Optional work is discarded under pressure; foreground
                        # requests can still enqueue the same series urgently.
                        for deferred in self.background_history:
                            self.pending_history.discard(deferred)
                            self.history_enqueued.pop(deferred, None)
                            self.warm_until.pop(deferred[0], None)
                        self.background_history.clear()
                        break
                    candidate = (self.urgent_history.popleft()
                                 if self.urgent_history else self.background_history.popleft())
                    if candidate in self.pending_history:
                        self.pending_history.remove(candidate)
                        self.history_running.add(candidate)
                        queued = self.history_enqueued.pop(candidate, None)
                        queue_ms = f"{(time.monotonic() - queued) * 1000:.1f}" if queued is not None else "unknown"
                        key = candidate
                        break
            if key is None:
                if api is not None:
                    try:
                        api.close()
                    except Exception:
                        pass
                    api = None
                    serial = None
                    batches = 0
                    reclaim_sdk_memory("history-idle")
                continue
            try:
                sdk_started = time.monotonic()
                if api is None:
                    with open(AUTH_PATH, encoding="utf-8") as handle:
                        credentials = json.load(handle)
                    api = TqApi(auth=TqAuth(credentials["username"], credentials["password"]))
                serial = api.get_kline_serial(key[0], key[1], data_length=KLINE_HISTORY_LENGTH)
                deadline = time.monotonic() + 15
                api.wait_update(deadline=time.time() + 1)
                while not api.is_serial_ready(serial) and time.monotonic() < deadline:
                    api.wait_update(deadline=time.time() + min(1, max(0, deadline - time.monotonic())))
                bars = bars_from_serial(serial) if api.is_serial_ready(serial) else []
                sdk_ms = (time.monotonic() - sdk_started) * 1000
                if bars:
                    publish_started = time.monotonic()
                    accepted = self.publish(key, bars, history=True, history_started=sdk_started)
                    publish_ms = (time.monotonic() - publish_started) * 1000
                    with self.condition:
                        if accepted:
                            self.history_retry_after.pop(key, None)
                        self.condition.notify_all()
                    print(f"QIHUI_FIRST_FRAME event=history accepted={int(bool(accepted))} history_tail={bars[-1]['time']} symbol={key[0]} period={key[1]} queue_ms={queue_ms} sdk_ms={sdk_ms:.1f} publish_ms={publish_ms:.1f} bars={len(bars)}", flush=True)
                else:
                    with self.condition:
                        self.history_retry_after[key] = time.monotonic() + 60
                    print(f"QIHUI_FIRST_FRAME event=history_empty key={key} sdk_ms={sdk_ms:.1f}", flush=True)
                batches += 1
            except Exception as exc:
                with self.condition:
                    self.history_retry_after[key] = time.monotonic() + 60
                print(f"QIHUI_FIRST_FRAME event=history_error key={key} sdk_ms={(time.monotonic()-sdk_started)*1000:.1f}", type(exc).__name__,
                      str(exc)[:120], flush=True)
                if api is not None:
                    try:
                        api.close()
                    except Exception:
                        pass
                api = None
                serial = None
                batches = 0
                reclaim_sdk_memory("history-error")
            finally:
                serial = None
                with self.condition:
                    self.history_running.discard(key)
                    self.condition.notify_all()
            if batches >= 8:
                try:
                    api.close()
                except Exception:
                    pass
                api = None
                batches = 0
                reclaim_sdk_memory("history-batch")

    def _install_pending(self, api, installed, targets, generation):
        # Register the bounded batch before waiting for SDK updates. Preserve
        # reservation order among active readers to avoid starving older calls.
        for key in targets:
            with self.condition:
                if generation != self.generation:
                    return
            if key not in installed:
                installed[key] = api.get_kline_serial(
                    key[0], key[1], data_length=KLINE_HISTORY_LENGTH)
                with self.condition:
                    self.sdk_subscriptions += 1

    def run(self):
        while True:
            api = None
            installed = {}
            serial = None
            try:
                with open(AUTH_PATH, encoding="utf-8") as handle:
                    credentials = json.load(handle)
                api = TqApi(auth=TqAuth(credentials["username"], credentials["password"]))
                installed = {}
                with self.condition:
                    generation = self.generation
                    self.connected = True
                    self.error = None
                    self.condition.notify_all()
                while True:
                    with self.condition:
                        if generation != self.generation:
                            break
                        targets = sorted(self.entries, key=lambda key: -self.entries[key]["used"])
                    for key in targets:
                        if key not in installed:
                            started = time.monotonic()
                            installed[key] = api.get_kline_serial(
                                key[0], key[1], data_length=KLINE_DATA_LENGTH)
                            elapsed = (time.monotonic() - started) * 1000
                            if elapsed >= 300:
                                print(f"QIHUI_LATENCY subscribe symbol={key[0]} period={key[1]} ms={elapsed:.1f}", flush=True)
                            break
                    updated = api.wait_update(deadline=time.time() + 0.3)
                    received_at = time.time()
                    for key in targets:
                        serial = installed.get(key)
                        if serial is None:
                            continue
                        if updated and api.is_changing(serial):
                            started = time.monotonic()
                            self.publish(key, bars_from_serial(serial), received_at=received_at)
                            elapsed = (time.monotonic() - started) * 1000
                            if elapsed >= 100:
                                print(f"QIHUI_LATENCY publish symbol={key[0]} period={key[1]} ms={elapsed:.1f}", flush=True)
                        with self.condition:
                            last = self.last_history.get(key, 0)
                            tail = self.live_tail.get(key, [])
                            cached = self.cache.get(key, ([], 0))[0]
                            if (tail and (not cached or tail[-1]["time"] > cached[-1]["time"])
                                    or time.time() - last > KLINE_HISTORY_REFRESH_SECONDS):
                                self._schedule_locked(key, urgent=True)
            except Exception as exc:
                with self.condition:
                    self.error = type(exc).__name__ + ": " + str(exc)[:140]
                    self.connected = False
                    self.condition.notify_all()
                print("K线实时连接异常，准备重连:", self.error, flush=True)
                time.sleep(3)
            finally:
                with self.condition:
                    self.connected = False
                    self.condition.notify_all()
                if api is not None:
                    try:
                        api.close()
                    except Exception:
                        pass
                    api = None
                    installed.clear()
                    serial = None
                    reclaim_sdk_memory("kline-live")


def unified_capacity():
    value = int(os.environ.get("QIHUI_UNIFIED_MAX_SERIES", "32"))
    if not 32 <= value <= 128:
        raise ValueError("QIHUI_UNIFIED_MAX_SERIES must be between 32 and 128")
    return value


UNIFIED_MAX_SERIES = unified_capacity()


class UnifiedKlineHub(SharedKlineHub):
    """Experimental single-source SDK window; disk is an archive, not a live source.

    Every active key is installed once per SDK session with HISTORY_LENGTH.
    HTTP and SSE read the same immutable snapshot. There is no two-bar merge,
    no historical worker and no quote-based inference of K-line freshness.
    """

    def __init__(self, max_series=UNIFIED_MAX_SERIES, store=None):
        super().__init__(max_series=max_series, store=store)
        self.ready_generation = {}
        self.sdk_sessions = 0
        self.sdk_subscriptions = 0
        self.missing_symbols = {}

    @property
    def max_memory_series(self):
        return max(KLINE_MAX_MEMORY_SERIES, self.max_series * 2)

    def start(self):
        with self.condition:
            if self.thread is None or not self.thread.is_alive():
                self.thread = threading.Thread(target=self.run, name="kline-unified", daemon=True)
                self.thread.start()

    def _invalidate_locked(self):
        self.ready_generation.clear()
        self.connected = False
        self.condition.notify_all()

    def reserve(self, symbol, period, *, listener=False, waiter=False):
        key = (quote_symbol(symbol), period)
        with self.condition:
            if self._missing_locked(key[0]):
                raise KlineCapacityError("kline_subscription_limit")
            if key not in self.entries:
                if (self.max_series > 32 and len(self.entries) >= 32
                        and not favorite_warm_memory_ok()):
                    raise KlineCapacityError("kline_subscription_limit")
                if len(self.entries) >= self.max_series:
                    candidates = [(row["used"], old) for old, row in self.entries.items()
                                  if not row["listeners"] and not row["waiters"]]
                    if not candidates:
                        raise KlineCapacityError("kline_subscription_limit")
                    del self.entries[min(candidates)[1]]
                    # SDK subscriptions cannot simply be deleted from a DataFrame.
                    # Rebuild the bounded session rather than accumulating serials.
                    self.generation += 1
                    self._invalidate_locked()
                self.entries[key] = {"used": time.monotonic(), "listeners": 0, "waiters": 0}
            entry = self.entries[key]
            entry["used"] = time.monotonic()
            entry["listeners"] += int(listener)
            entry["waiters"] += int(waiter)
            self.condition.notify_all()
        self.start()
        return key

    def _missing_locked(self, symbol):
        now = time.monotonic()
        for code, until in list(self.missing_symbols.items()):
            if until <= now:
                del self.missing_symbols[code]
        return symbol in self.missing_symbols

    def _drop_missing_symbol(self, exc):
        # Match only the SDK explicit missing-single-symbol message. Never
        # discard subscriptions because of transport, timeout or auth errors.
        with self.condition:
            symbols = {key[0] for key in self.entries}
            for symbol in symbols:
                if str(exc) != "代码 %s 不存在, 请检查合约代码是否填写正确" % [symbol]:
                    continue
                self._missing_locked(symbol)
                if len(self.missing_symbols) >= self.max_series:
                    del self.missing_symbols[min(self.missing_symbols, key=self.missing_symbols.get)]
                self.missing_symbols[symbol] = time.monotonic() + 300
                for key in list(self.entries):
                    if key[0] == symbol:
                        del self.entries[key]
                        self.ready_generation.pop(key, None)
                self.condition.notify_all()
                print("QIHUI_KLINE_MISSING_SYMBOL", symbol, flush=True)
                return True
        return False

    def _publish_sdk(self, key, bars, generation, received_at=None):
        if not bars:
            return False
        times = [row["time"] for row in bars]
        if times != sorted(set(times)) or times[0] <= 0:
            return False
        with self.condition:
            if generation != self.generation or key not in self.entries or not self.connected:
                return False
            previous, version = self.cache.get(key, ([], 0))
            if previous and times[-1] < previous[-1]["time"]:
                # A reconnect may initially replay old observations.
                self.ready_generation.pop(key, None)
                self.condition.notify_all()
                return False
            current = list(bars[-KLINE_HISTORY_LENGTH:])
            newly_ready = self.ready_generation.get(key) != generation
            changed = previous != current
            self.ready_generation[key] = generation
            self.last_history[key] = time.time()
            self.cached_used[key] = time.monotonic()
            if newly_ready or changed:
                self.cache[key] = (current, version + 1)
                if received_at is not None:
                    self.live_timing[key] = (version + 1, received_at)
                self.condition.notify_all()
            now = time.monotonic()
            save = self.store is not None and (newly_ready or
                    changed and now - self.last_saved.get(key, 0) >= KLINE_SAVE_INTERVAL)
            if save:
                self.last_saved[key] = now
            self._trim_cache_locked(protect=key)
        if save:
            self._queue_live_write(key, current)
        return True

    def _refresh_serial(self, api, key, serial, generation, received_at=None):
        if not api.is_serial_ready(serial):
            with self.condition:
                if generation == self.generation:
                    self.ready_generation.pop(key, None)
                    self.condition.notify_all()
            return False
        # Ignore only leading SDK padding. An internal missing SDK row must
        # not be silently treated as a valid complete recent window.
        valid = []
        for row in serial.itertuples(index=False):
            stamp = int(row.datetime) if math.isfinite(float(row.datetime)) else 0
            finite = all(math.isfinite(float(x)) for x in
                         (row.open, row.high, row.low, row.close))
            if stamp <= 0 or not finite:
                if valid:
                    return self._reject_serial(key, generation)
                continue
            if not math.isfinite(float(row.id)):
                return self._reject_serial(key, generation)
            valid.append(int(row.id))
        if not valid or any(b != a + 1 for a, b in zip(valid, valid[1:])):
            return self._reject_serial(key, generation)
        return self._publish_sdk(key, bars_from_serial(serial), generation, received_at)

    def _reject_serial(self, key, generation):
        with self.condition:
            if generation == self.generation:
                self.ready_generation.pop(key, None)
                self.condition.notify_all()
        return False

    def read(self, key, after_version=-1, timeout=10):
        deadline = time.monotonic() + timeout
        with self.condition:
            while True:
                bars, version = self.cache.get(key, ([], 0))
                ready = (self.connected and key in self.entries
                         and self.ready_generation.get(key) == self.generation)
                if ready and bars and (after_version < 0 or version != after_version):
                    self.cached_used[key] = time.monotonic()
                    return list(bars), version
                # Do not continue an existing SSE stream on a disconnected or
                # invalid generation; client already knows how to reconnect.
                if after_version >= 0 and not ready:
                    return [], version
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return (list(bars) if ready else []), version
                self.condition.wait(timeout=remaining)

    def snapshot(self, symbol, period, count, timeout=11):
        key = self.reserve(symbol, period, waiter=True)
        try:
            bars, _ = self.read(key, timeout=timeout)
            return bars[-count:]
        finally:
            self.release(key, waiter=True)

    def warm_symbols(self, symbols):
        # Keep two spare slots for interactive requests. The separate existing
        # disk-prefetch service remains responsible for broad historical coverage.
        if not favorite_warm_memory_ok():
            return 0
        accepted = 0
        with self.condition:
            limit = min(30, max(0, self.max_series - 2))
            for symbol in dict.fromkeys(symbols):
                if self._missing_locked(quote_symbol(symbol)):
                    continue
                added = False
                for period in FAVORITE_WARM_PERIODS:
                    if len(self.entries) >= limit:
                        break
                    key = (quote_symbol(symbol), period)
                    if key not in self.entries:
                        self.entries[key] = {"used": time.monotonic(), "listeners": 0, "waiters": 0}
                        added = True
                accepted += int(added)
                if len(self.entries) >= limit:
                    break
            self.condition.notify_all()
        if accepted:
            self.start()
        return accepted

    def status(self):
        with self.condition:
            result = super().status()
            result.update(mode="unified-sdk", data_length=KLINE_HISTORY_LENGTH,
                          ready=len(self.ready_generation), sdk_sessions=self.sdk_sessions,
                          sdk_subscriptions=self.sdk_subscriptions)
            return result

    def run(self):
        while True:
            api = None
            installed = {}
            try:
                with self.condition:
                    while not self.entries:
                        self.condition.wait()
                    generation = self.generation
                with open(AUTH_PATH, encoding="utf-8") as handle:
                    credentials = json.load(handle)
                api = TqApi(auth=TqAuth(credentials["username"], credentials["password"]))
                with self.condition:
                    if generation != self.generation:
                        continue
                    self.connected = True
                    self.error = None
                    self.sdk_sessions += 1
                    self.condition.notify_all()
                while True:
                    with self.condition:
                        if generation != self.generation:
                            break
                        targets = sorted(self.entries, key=lambda key: (
                            not (self.entries[key]["listeners"] or self.entries[key]["waiters"]),
                            ))
                    self._install_pending(api, installed, targets, generation)
                    updated = api.wait_update(deadline=time.time() + 0.3)
                    received_at = time.time()
                    for key, serial in list(installed.items()):
                        with self.condition:
                            ready = self.ready_generation.get(key) == generation
                        if not ready or not api.is_serial_ready(serial) or (
                                updated and api.is_changing(serial)):
                            self._refresh_serial(api, key, serial, generation, received_at)
            except Exception as exc:
                with self.condition:
                    self.error = type(exc).__name__ + ": " + str(exc)[:140]
                self._drop_missing_symbol(exc)
                print("统一K线连接异常:", type(exc).__name__, flush=True)
                # Diagnostic only: never emit exception text, source lines or arbitrary locals.
                try:
                    stack = []
                    failed_key = None
                    tb = exc.__traceback__
                    while tb is not None:
                        frame = tb.tb_frame
                        name = frame.f_code.co_name
                        stack.append([os.path.basename(frame.f_code.co_filename), name, tb.tb_lineno])
                        if name in ("_install_pending", "_refresh_serial"):
                            item = frame.f_locals.get("key")
                            if (isinstance(item, tuple) and len(item) == 2
                                    and isinstance(item[0], str)
                                    and re.fullmatch(r"[A-Za-z0-9@._-]{1,64}", item[0])
                                    and type(item[1]) is int and item[1] in PERIODS):
                                failed_key = list(item)
                        tb = tb.tb_next
                    msg = str(exc).lower()
                    words = ("不存在", "无效", "错误", "订阅", "权限", "限制", "数量",
                             "合约", "行情", "超时", "超过", "上限", "免费", "账户",
                             "不支持", "认证", "登录", "连接", "断开", "拒绝",
                             "timeout", "limit", "permission", "invalid", "not found",
                             "not supported", "unauthorized", "connection", "closed")
                    print("QIHUI_UNIFIED_DIAG " + json.dumps({
                        "type": type(exc).__name__, "reason_tags": [w for w in words if w in msg],
                        "stack": stack[-16:], "failed_key": failed_key,
                        "installed": len(installed), "tracked": len(self.entries)
                    }, ensure_ascii=False), flush=True)
                except Exception:
                    pass
            finally:
                with self.condition:
                    self._invalidate_locked()
                if api is not None:
                    try:
                        api.close()
                    except Exception:
                        pass
                    installed.clear()
                    reclaim_sdk_memory("kline-unified")
            if self.error:
                time.sleep(3)


# Explicit opt-in only; the production path is unchanged on this branch.
UNIFIED_KLINES = os.environ.get("QIHUI_UNIFIED_KLINES", "0") == "1"
KLINE_HUB = (UnifiedKlineHub if UNIFIED_KLINES else SharedKlineHub)(store=KlineFileCache())


# This lock serializes only cold historical pagination. It never blocks
# quote updates; actual TqApi objects are not shared between threads.
HISTORY_QUERY_LOCK = threading.Lock()
HISTORY_SHORT_PROBES = OrderedDict()
HISTORY_SHORT_PROBE_TTL = 300
HISTORY_SHORT_PROBE_MAX = 128


def historical_page(symbol, period, before, count, depth, *, page_info=None):
    """Serve prior candles from Aliyun disk; fetch only a genuinely missing page.

    Disk can retain up to 8964 genuine TqSdk bars per symbol/period. A 1200-bar
    prewarm covers normal swipes without a new TqSdk login. Requests beyond the
    stored depth fetch once, merge atomically and remain fast on repeat.
    """
    key = (quote_symbol(symbol), period)

    def available():
        if KLINE_HUB.store is not None:
            return KLINE_HUB.store.read(key)[0]
        with KLINE_HUB.condition:
            return list(KLINE_HUB.cache.get(key, ([], 0))[0])

    def older_rows(candles):
        recent = [bar for bar in candles if bar["time"] < before]
        try:
            from local_history import read_history
            archived = read_history(key[0], period, count, before=before)
        except Exception as exc:
            print("SQLite history fallback:", type(exc).__name__, flush=True)
            archived = []
        return merge_kline_bars(archived, recent, limit=count)

    stored = available()
    older = older_rows(stored)
    if len(older) >= count or len(stored) >= depth:
        return older[-count:]

    # One cold request can download missing history; subsequent requests will
    # be served entirely from disk, including after a gateway restart.
    if not HISTORY_QUERY_LOCK.acquire(timeout=3):
        raise RuntimeError("history_query_busy")
    try:
        stored = available()
        older = older_rows(stored)
        if len(older) >= count or len(stored) >= depth:
            return older[-count:]
        probe_key = (key, depth)
        previous_probe = HISTORY_SHORT_PROBES.get(probe_key)
        if (previous_probe is not None and time.monotonic() < previous_probe[0]
                and stored and stored[0]["time"] <= previous_probe[1]):
            return older[-count:]
        fetched = load_bars(symbol, period, depth)
        if fetched and len(fetched) < depth - 2:
            # A short SDK response is not proof of listing-date exhaustion.
            # Two different depths with the same earliest timestamp justify
            # pausing this interactive search, not declaring permanent EOF.
            if page_info is not None and fetched[0]["time"] >= before:
                now = time.monotonic()
                if any(other_key == key and other_depth < depth
                       and expiry > now and earliest == fetched[0]["time"]
                       for (other_key, other_depth), (expiry, earliest)
                       in HISTORY_SHORT_PROBES.items()):
                    page_info["retry_after_seconds"] = 300
            HISTORY_SHORT_PROBES[probe_key] = (time.monotonic() + HISTORY_SHORT_PROBE_TTL,
                                              fetched[0]["time"])
            HISTORY_SHORT_PROBES.move_to_end(probe_key)
            while len(HISTORY_SHORT_PROBES) > HISTORY_SHORT_PROBE_MAX:
                HISTORY_SHORT_PROBES.popitem(last=False)
        if not fetched:
            return older[-count:]
        if KLINE_HUB.store is None:
            return older_rows(merge_kline_bars(
                fetched, stored, limit=KLINE_DISK_HISTORY_LENGTH))[-count:]
        with KLINE_HUB.file_write_lock:
            try:
                KLINE_HUB.store.write(key, fetched, older=True)
            except OSError as exc:
                print("历史缓存持久化失败:", type(exc).__name__, flush=True)
            persisted = available()
        # Storage may be unavailable (read-only volume, exhausted disk).
        # A valid upstream response must still reach the phone: persistence
        # is a performance optimization, never a correctness prerequisite.
        merged = merge_kline_bars(
            fetched, persisted or stored, limit=KLINE_DISK_HISTORY_LENGTH)
        return older_rows(merged)[-count:]
    finally:
        HISTORY_QUERY_LOCK.release()


class BoundedMarketServer(ThreadingHTTPServer):
    """Reserve a fixed process-wide budget, including SSE connections."""
    def __init__(self, *args, **kwargs):
        self.request_slots = threading.BoundedSemaphore(32)
        super().__init__(*args, **kwargs)

    def process_request(self, request, client_address):
        if not self.request_slots.acquire(blocking=False):
            try:
                request.settimeout(0.2)
                request.sendall(b"HTTP/1.1 503 Service Unavailable\r\nConnection: close\r\nContent-Length: 0\r\nRetry-After: 3\r\n\r\n")
            except OSError:
                pass
            finally:
                self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self.request_slots.release()
            raise

    def process_request_thread(self, request, client_address):
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.request_slots.release()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 30

    def begin_stream(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-cache, no-transform")
        self.send_header("X-Accel-Buffering", "no")
        self.send_header("Connection", "keep-alive")
        self.end_headers()
        self.wfile.write(b": connected\n\n")
        self.wfile.flush()

    def push_event(self, payload):
        data = json.dumps(payload, ensure_ascii=False, allow_nan=False, separators=(",", ":"))
        self.wfile.write(b"data: " + data.encode("utf-8") + b"\n\n")
        self.wfile.flush()

    def stream_quotes(self):
        if not QUOTE_STREAM_SLOTS.acquire(blocking=False):
            self.reply(503, {"error": "too_many_streams"})
            return
        try:
            self.begin_stream()
            last_version = -1
            while True:
                with LIVE_QUOTES.condition:
                    if LIVE_QUOTES.version == last_version:
                        LIVE_QUOTES.condition.wait(timeout=12)
                    version = LIVE_QUOTES.version
                    data = dict(LIVE_QUOTES.contracts)
                if data and version != last_version:
                    self.push_event(data)
                    last_version = version
                else:
                    self.wfile.write(b": heartbeat\n\n")
                    self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass
        finally:
            QUOTE_STREAM_SLOTS.release()

    def stream_bars(self, symbol, period, count):
        if not BAR_STREAM_SLOTS.acquire(blocking=False):
            self.reply(503, {"error": "too_many_streams"})
            return
        key = None
        try:
            try:
                key = KLINE_HUB.reserve(symbol, period, listener=True)
            except KlineCapacityError:
                self.reply(503, {"error": "kline_subscription_limit"})
                return
            # A first-time contract takes time to subscribe. Delay HTTP 200
            # until an actual full K-line frame exists so the phone can recover
            # from cold-start / disconnected feeds instead of spinning forever.
            bars, version = KLINE_HUB.read(key, timeout=11)
            if not bars:
                self.reply(503, {"error": "kline_not_ready"})
                return
            self.begin_stream()
            self.push_event({"symbol": symbol, "bars": bars[-count:]})
            previous_frame = bars[-count:]
            last_full = time.monotonic()
            last_trace = float('-inf')
            while True:
                bars, next_version = KLINE_HUB.read(key, after_version=version, timeout=12)
                if isinstance(KLINE_HUB, UnifiedKlineHub) and not bars:
                    self.close_connection = True
                    return
                now = time.monotonic()
                if bars and next_version != version:
                    event = next_kline_stream_event(
                        symbol, previous_frame, bars, count,
                        force_full=(now - last_full >= 60))
                    if event is not None:
                        received_at = KLINE_HUB.timing_for(key, next_version) if now - last_trace >= 2 else None
                        if received_at is not None:
                            sent_at = time.time()
                            event["diag"] = {"version": next_version, "received_at": received_at,
                                             "sent_at": sent_at}
                            started = time.monotonic()
                            self.push_event(event)
                            print(f"QIHUI_LATENCY sse symbol={symbol} period={period} version={next_version} "
                                  f"server_ms={(sent_at - received_at) * 1000:.1f} "
                                  f"flush_ms={(time.monotonic() - started) * 1000:.1f}", flush=True)
                            last_trace = now
                        else:
                            self.push_event(event)
                        if "bars" in event:
                            last_full = now
                    previous_frame = bars[-count:]
                    version = next_version
                else:
                    self.wfile.write(b": heartbeat\n\n")
                    self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass
        finally:
            if key is not None:
                KLINE_HUB.release(key, listener=True)
            BAR_STREAM_SLOTS.release()

    def reply(self, status, payload):
        data = json.dumps(payload, ensure_ascii=False, allow_nan=False).encode("utf-8")
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            self.close_connection = True

    def do_GET(self):
        try:
            Handler.handle_get(self)
        except (BrokenPipeError, ConnectionResetError):
            self.close_connection = True
        except RuntimeError as exc:
            self.reply(503, {"error": "market_query_busy" if str(exc) == "market_query_busy"
                             else "market_data_unavailable"})

    def handle_get(self):
        url = urlsplit(self.path)
        if url.path.startswith("/v1/") and not market_authorized(getattr(self, "headers", {})):
            self.reply(403, {"error": "market_access_denied"})
            return
        if url.path == "/health":
            self.reply(200, {"ok": True, "quote_stream": True, "bar_stream": True,
                             "kline_cache": KLINE_HUB.status(),
                             "quote_feed": LIVE_QUOTES.status(),
                             "query_reuse_enabled": QUERY_REUSE, "process_memory_kib": process_memory()})
            return
        if url.path == "/v1/stream/quotes":
            self.stream_quotes()
            return
        if url.path == "/v1/stream/klines":
            try:
                params = parse_qs(url.query)
                symbol = params["symbol"][0]
                period = int(params["period"][0])
                count = int(params.get("count", ["500"])[0])
                if (not supported_symbol(symbol)) or period not in PERIODS or not 5 <= count <= 500:
                    raise ValueError("invalid stream")
            except (KeyError, ValueError, IndexError):
                self.reply(400, {"error": "invalid_stream_parameters"})
                return
            self.stream_bars(symbol, period, count)
            return
        if url.path == "/v1/cache/warm":
            # A bounded GET-only cache hint, never an account/favorites write
            # API. The public gateway cannot delete cache files or set server
            # credentials. Repeated hints are throttled per contract.
            symbols = parse_qs(url.query).get("symbol", [])
            if (not 1 <= len(symbols) <= 16
                    or any(not re.fullmatch(r"(CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+[0-9]{3,4}",
                                            symbol) for symbol in symbols)):
                self.reply(400, {"error": "invalid_warm_symbols"})
                return
            try:
                symbols = list(dict.fromkeys(normalize_market_symbol(s) for s in symbols))
            except ValueError:
                self.reply(400, {"error": "invalid_warm_symbols"})
                return
            # Validate against already resolved, genuine contract identifiers.
            # Arbitrary synthetic delivery months cannot trigger TqSdk traffic.
            current_codes = {item.get("code") for item in LIVE_QUOTES.current().values()}
            with DYNAMIC_QUOTE_LOCK:
                known_codes = {
                    quote.get("code") for snapshot in QUOTE_BATCH_CACHE.values()
                    for quote in snapshot.values()
                }
            if any(symbol not in current_codes and symbol not in known_codes
                   for symbol in symbols):
                self.reply(400, {"error": "unsupported_warm_symbols"})
                return
            accepted = KLINE_HUB.warm_symbols(symbols)
            self.reply(200, {"accepted": accepted,
                             "pending": KLINE_HUB.status()["pending_history"]})
            return
        if url.path == "/v1/catalog":
            try:
                self.reply(200, product_catalog())
            except Exception as exc:
                print("合约目录查询失败:", type(exc).__name__, str(exc)[:120], flush=True)
                self.reply(503, {"error": "catalog_unavailable"})
            return
        if url.path == "/v1/product-quotes":
            params = parse_qs(url.query)
            products = params.get("product", [])
            if not products or len(products) > 48 or any(not supported_product(p) for p in products):
                self.reply(400, {"error": "invalid_products"})
                return
            try:
                self.reply(200, selected_quotes(products))
            except Exception as exc:
                print("按需报价查询失败:", type(exc).__name__, str(exc)[:120], flush=True)
                self.reply(503, {"error": "quotes_unavailable"})
            return
        if url.path == "/v1/main-contracts":
            try:
                contracts = LIVE_QUOTES.current()
                self.reply(200 if contracts else 503, contracts if contracts else {"error": "market_data_unavailable"})
            except Exception:
                self.reply(503, {"error": "market_data_unavailable"})
            return
        if url.path == "/v1/quote":
            symbol = parse_qs(url.query).get("symbol", [""])[0]
            try:
                self.reply(200, exact_contract_quote(normalize_market_symbol(symbol)))
            except ValueError:
                self.reply(400, {"error": "invalid_contract"})
            except Exception:
                self.reply(503, {"error": "contract_quote_unavailable"})
            return
        if url.path == "/v1/contracts":
            product = parse_qs(url.query).get("product", [""])[0]
            if not supported_product(product):
                self.reply(400, {"error": "invalid_product"})
                return
            try:
                contracts = listed_contracts(product)
                self.reply(200, contracts)
            except Exception as exc:
                print("挂牌合约查询失败:", type(exc).__name__, str(exc)[:140], flush=True)
                self.reply(503, {"error": "contracts_unavailable"})
            return
        if url.path == "/v1/option-quote":
            params = parse_qs(url.query)
            try:
                self.reply(200, exact_option_quote(normalize_market_symbol(params.get("symbol", [""])[0]), normalize_market_symbol(params.get("underlying", [""])[0])))
            except ValueError:
                self.reply(400, {"error": "invalid_option"})
            except Exception:
                self.reply(503, {"error": "option_quote_unavailable"})
            return
        if url.path == "/v1/options":
            code = parse_qs(url.query).get("symbol", [""])[0]
            if not supported_symbol(code):
                self.reply(400, {"error": "invalid_underlying"})
                return
            try:
                chain = option_chain(normalize_market_symbol(code))
                self.reply(200, chain)
            except Exception:
                self.reply(503, {"error": "options_unavailable"})
            return
        if url.path == "/v1/history":
            try:
                params = parse_qs(url.query)
                symbol = params["symbol"][0]
                period = int(params["period"][0])
                before = int(params["before"][0])
                count = int(params.get("count", ["300"])[0])
                depth = int(params.get("depth", ["1100"])[0])
                if ((not supported_symbol(symbol))
                        or period not in PERIODS or before <= 0
                        or not 5 <= count <= 300 or not 500 <= depth <= 8964):
                    raise ValueError("invalid history request")
            except (KeyError, ValueError, IndexError):
                self.reply(400, {"error": "invalid_history_parameters"})
                return
            try:
                page_info = {}
                older = historical_page(symbol, period, before, count, depth, page_info=page_info)
                self.reply(200, {"symbol": symbol, "period": period, "bars": older, **page_info})
            except Exception:
                self.reply(503, {"error": "history_unavailable"})
            return
        if url.path != "/v1/klines":
            self.reply(404, {"error": "not_found"})
            return
        try:
            params = parse_qs(url.query)
            symbol = params["symbol"][0]
            period = int(params["period"][0])
            count = int(params.get("count", ["100"])[0])
            if (not supported_symbol(symbol)) or period not in PERIODS or not 5 <= count <= 500:
                raise ValueError("invalid symbol, period or count")
        except (KeyError, ValueError, IndexError) as exc:
            self.reply(400, {"error": str(exc)})
            return
        try:
            if params.get("local") == ["1"]:
                from local_history import read_history
                bars = read_history(normalize_market_symbol(symbol), period, count)
                self.reply(200 if bars else 503, {"symbol": symbol, "period": period, "bars": bars})
                return
            bars = KLINE_HUB.snapshot(symbol, period, count)
            self.reply(200 if bars else 503, {
                "symbol": symbol, "period": period, "bars": bars,
                "error": None if bars else "no_data",
            })
        except KlineCapacityError:
            self.reply(503, {"error": "kline_subscription_limit"})
        except Exception as exc:
            print("K线缓存查询失败:", type(exc).__name__, str(exc)[:120], flush=True)
            self.reply(503, {"error": "market_data_unavailable"})

    def log_message(self, format, *args):
        print("%s %s" % (self.address_string(), format % args), flush=True)


if __name__ == "__main__":
    if MARKET_ACCESS and (len(MARKET_ACCESS) < 32 or not MARKET_ACCESS.isascii()):
        raise SystemExit("QIHUI_MARKET_ACCESS_KEY must be at least 32 ASCII characters")
    host = os.environ.get("QIHUI_BIND", "127.0.0.1")
    port = int(os.environ.get("QIHUI_PORT", "8765"))
    print("Qihui read-only gateway listening on %s:%s" % (host, port), flush=True)
    LIVE_QUOTES.start()
    KLINE_HUB.start()
    BoundedMarketServer((host, port), Handler).serve_forever()
