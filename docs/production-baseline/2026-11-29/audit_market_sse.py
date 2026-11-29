"""Owner-run loopback-only market audit; no deployment, orders or new SDK session.
Default: one existing SR701 15-minute stream for 40 seconds. Run during an
active session to observe live updates; a quiet stream is not a live pass.
"""
import hashlib
import json
import math
from pathlib import Path
import subprocess
import time
import urllib.request

ROOT = Path("/root/tq_test/server")
EXPECTED = {
    "market_gateway.py": "0c8aee61f62d0a916814db87f01a496c665f4716f1aed7c4316c10b029295912",
    "trade_gateway.py": "d04b4c71c898025d6dc8de31df6ea1aee7318e6a63785b83d8a876b09c89894c",
    "local_history.py": "bca5ee50088f45b290f592cdf243429e0cdb216baef34151c163ef7d97bedeee",
}
UNIT = "qihui-gateway.service"
BASE = "http://127.0.0.1:8765"
SYMBOL = "CZCE.SR701"
PERIOD = 900
COUNT = 200
OBSERVE = 40
REQUIRED = ("time", "open", "high", "low", "close", "volume")
OPTIONAL = ("openInterest", "closeInterest")
QUERY = f"symbol={SYMBOL}&period={PERIOD}&count={COUNT}"


def emit(tag, **data):
    print(tag, json.dumps(data, ensure_ascii=False, allow_nan=False), flush=True)


def service_pid():
    return int(subprocess.check_output(
        ["systemctl", "show", UNIT, "-p", "MainPID", "--value"],
        text=True).strip())


def request(path, headers, timeout=18):
    return urllib.request.urlopen(
        urllib.request.Request(BASE + path, headers=headers), timeout=timeout)


def fetch(path, headers):
    with request(path, headers) as response:
        return json.load(response)


def health(headers):
    row = fetch("/health", headers)
    cache = row["kline_cache"]
    return {
        "pid": service_pid(),
        **{k: cache.get(k) for k in
           ("mode", "connected", "tracked", "ready", "sdk_sessions",
            "sdk_subscriptions", "max_live_series", "max_memory_series",
            "history_length")},
        "rss_kib": row.get("process_memory_kib", {}).get("VmRSS"),
    }


def valid_bar(bar):
    if not isinstance(bar, dict):
        raise ValueError("bar_not_object")
    if type(bar.get("time")) is not int or bar["time"] <= 0:
        raise ValueError("invalid_timestamp")
    for field in REQUIRED[1:] + OPTIONAL:
        if field in OPTIONAL and field not in bar:
            continue
        value = bar.get(field)
        if type(value) not in (int, float) or not math.isfinite(value):
            raise ValueError("invalid_" + field)
        if field in ("volume",) + OPTIONAL and (value < 0 or int(value) != value):
            raise ValueError("invalid_count_" + field)
    if not (bar["low"] <= min(bar["open"], bar["close"]) and
            bar["high"] >= max(bar["open"], bar["close"])):
        raise ValueError("invalid_ohlc")


def frame(rows):
    if not isinstance(rows, list) or not 1 <= len(rows) <= COUNT:
        raise ValueError("invalid_frame_size")
    for bar in rows:
        valid_bar(bar)
    times = [bar["time"] for bar in rows]
    if times != sorted(set(times)):
        raise ValueError("unordered_or_duplicate_times")
    return rows


def compare(local, streamed):
    # Exclude each frame's potentially open last candle. Only compare the
    # common time interval and report missing timestamps, not wall-clock gaps.
    left = {b["time"]: b for b in local[:-1]}
    right = {b["time"]: b for b in streamed[:-1]}
    shared = sorted(left.keys() & right.keys())
    if not shared:
        return {"overlap": 0, "result": "NO_EVIDENCE"}
    start, end = max(min(left), min(right)), min(max(left), max(right))
    lset = {t for t in left if start <= t <= end}
    rset = {t for t in right if start <= t <= end}
    mismatches = {f: sum(left[t].get(f) != right[t].get(f) for t in shared)
                  for f in REQUIRED[1:] + OPTIONAL}
    optional_missing = {f: sum(f not in left[t] or f not in right[t] for t in shared)
                        for f in OPTIONAL}
    return {"overlap": len(shared), "local_only": len(lset-rset),
            "sse_only": len(rset-lset), "mismatches": mismatches,
            "optional_missing": optional_missing,
            "result": "MATCH" if not any(mismatches.values()) and lset == rset
            else "DIFFERENCE"}


def main():
    hashes = {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
              for name in EXPECTED}
    emit("SOURCE", sha256=hashes, matches_deployed=hashes == EXPECTED)
    if hashes != EXPECTED:
        raise RuntimeError("unexpected_production_source")
    pid = service_pid()
    if pid <= 0:
        raise RuntimeError("market_not_running")
    # Select just the existing market access key. Never print the environment.
    prefix = b"QIHUI_MARKET_ACCESS_KEY="
    raw = next((v[len(prefix):] for v in
                Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
                if v.startswith(prefix)), b"")
    headers = {"X-Qihui-Market-Access": raw.decode("ascii")}
    before = health(headers)
    emit("BEFORE", **before)
    if before["pid"] != pid or before["mode"] != "unified-sdk":
        raise RuntimeError("unexpected_market_runtime")
    local = fetch("/v1/klines?" + QUERY + "&local=1", headers)
    if local.get("symbol") != SYMBOL or local.get("period") != PERIOD:
        raise ValueError("local_identity_mismatch")
    rows = frame(local["bars"])
    started = time.monotonic()
    updates = heartbeats = full = delta = 0
    first = None
    previous = None
    clean_end = False
    try:
        with request("/v1/stream/klines?" + QUERY, headers) as response:
            if "text/event-stream" not in response.headers.get("Content-Type", ""):
                raise ValueError("not_sse")
            deadline = time.monotonic() + OBSERVE
            while time.monotonic() < deadline:
                line = response.readline(1024 * 1024)
                if not line:
                    raise EOFError("stream_closed")
                if line.startswith(b": heartbeat"):
                    heartbeats += 1
                if not line.startswith(b"data: "):
                    continue
                event = json.loads(line[6:])
                if event.get("symbol") != SYMBOL:
                    raise ValueError("sse_identity_mismatch")
                if "bars" in event:
                    current = frame(event["bars"])
                    full += 1
                    if first is None:
                        first = current
                        emit("FIRST", bars=len(first), local_bars=len(rows),
                             first_frame_ms=round((time.monotonic()-started)*1000, 1),
                             **compare(rows, first))
                    else:
                        if current[-1]["time"] < previous[-1]["time"]:
                            raise ValueError("full_frame_tail_regression")
                        updates += int(current != previous)
                    previous = current
                elif "bar" in event and previous:
                    bar = event["bar"]
                    valid_bar(bar)
                    if bar["time"] != previous[-1]["time"]:
                        raise ValueError("delta_not_current_tail")
                    updates += int(bar != previous[-1])
                    previous = previous[:-1] + [bar]
                    delta += 1
                else:
                    raise ValueError("invalid_sse_event")
            clean_end = True
    finally:
        after = health(headers)
        emit("AFTER", **after)
        emit("STREAM", clean_end=clean_end, first_seen=first is not None,
             full_frames=full, delta_frames=delta, changed_frames=updates,
             heartbeats=heartbeats, observed_seconds=round(time.monotonic()-started, 1),
             same_pid=before["pid"] == after["pid"],
             session_delta=(after["sdk_sessions"]-before["sdk_sessions"]
                            if before["sdk_sessions"] is not None
                            and after["sdk_sessions"] is not None else None),
             live_evidence="UPDATES_OBSERVED" if updates else "NOT_OBSERVED")
    if first is None:
        raise RuntimeError("no_first_frame")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        # Never print arbitrary exception messages or HTTP headers.
        emit("ERROR", type=type(exc).__name__)
        raise SystemExit(1)
