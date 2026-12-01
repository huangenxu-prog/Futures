#!/usr/bin/env python3
"""Loopback-only, read-only live quote/K-line comparison; no SDK session or service changes."""
import hashlib
import json
import pathlib
import queue
import re
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request

BASE = "http://127.0.0.1:8765"
SYMBOL = sys.argv[1] if len(sys.argv) > 1 else "CZCE.MA701"
PERIOD = int(sys.argv[2]) if len(sys.argv) > 2 else 900
SECONDS = int(sys.argv[3]) if len(sys.argv) > 3 else 25
assert re.fullmatch(r"(CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]+\d{3,4}", SYMBOL)
assert 5 <= SECONDS <= 120 and PERIOD in (60, 180, 300, 600, 900, 1800, 3600, 7200, 86400, 604800)

def emit(tag, value):
    print(tag, json.dumps(value, ensure_ascii=False, separators=(",", ":")), flush=True)

def prop(unit, name):
    return subprocess.check_output(["systemctl", "show", unit, "-p", name, "--value"],
                                   text=True, stderr=subprocess.DEVNULL).strip()

def main():
    active = []
    for unit in ("qihui-rebuild-market.service", "qihui-gateway.service"):
        if prop(unit, "ActiveState") == "active":
            active.append((unit, int(prop(unit, "MainPID"))))
    if len(active) != 1 or active[0][1] <= 0:
        emit("AMBIGUOUS_SERVICE", active)
        return 2
    unit, pid = active[0]
    proc = pathlib.Path("/proc") / str(pid)
    env = (proc / "environ").read_bytes().split(b"\0")
    prefix = b"QIHUI_MARKET_ACCESS_KEY="
    key = next((x[len(prefix):].decode("ascii") for x in env if x.startswith(prefix)), "")
    del env
    args = (proc / "cmdline").read_bytes().decode().split("\0")
    if "--app-dir" in args:
        source = pathlib.Path(args[args.index("--app-dir")+1]) / "market.py"
    else:
        source = pathlib.Path("/root/tq_test/server/market_gateway.py")
    info = {"unit": unit, "pid": pid, "source": str(source)}
    if source.is_file():
        raw = source.read_bytes()
        info["sha256"] = hashlib.sha256(raw).hexdigest()
        info["git_blob"] = hashlib.sha1(("blob %d\0" % len(raw)).encode() + raw).hexdigest()
    emit("RUNTIME", info)
    query = urllib.parse.urlencode(dict(symbol=SYMBOL, period=PERIOD, count=200, intraday="false"))
    def request(path, sse=False):
        headers = {"X-Qihui-Market-Access": key}
        if sse:
            headers["Accept"] = "text/event-stream"
        return urllib.request.urlopen(urllib.request.Request(BASE + path, headers=headers), timeout=10)
    def snapshot(label):
        try:
            with request("/v1/klines?" + query) as r:
                data = json.load(r)
            bars = data.get("bars", [])
            emit(label, {"symbol": data.get("symbol"), "period": data.get("period"),
                         "source": data.get("source"), "count": len(bars), "tail": bars[-1] if bars else None})
        except Exception as e:
            emit(label+"_ERROR", type(e).__name__)
    with request("/health") as r:
        health = json.load(r)
    cache = health.get("kline_cache", {})
    emit("HEALTH", {k: cache.get(k) for k in ("mode", "connected", "tracked", "ready", "sdk_sessions", "sdk_subscriptions")})
    q = queue.Queue(maxsize=4096)
    done = threading.Event()
    def push(item):
        try:
            q.put(item, timeout=0.5)
        except queue.Full:
            done.set()
    def stream(kind, path):
        try:
            with request(path, True) as r:
                if "text/event-stream" not in r.headers.get("Content-Type", ""):
                    raise ValueError("not_sse")
                data = []
                while not done.is_set():
                    line = r.readline(2*1024*1024)
                    if not line:
                        raise EOFError()
                    line = line.rstrip(b"\r\n")
                    if line.startswith(b"data:"):
                        data.append(line[5:].lstrip())
                    elif not line and data:
                        push((time.monotonic(), kind, json.loads(b"\n".join(data))))
                        data = []
        except Exception as e:
            if not done.is_set():
                push((time.monotonic(), "error", {"stream": kind, "type": type(e).__name__}))
    snapshot("HTTP_BEFORE")
    start = time.monotonic()
    for kind, path in (("quote", "/v1/stream/quotes"), ("kline", "/v1/stream/klines?"+query)):
        threading.Thread(target=stream, args=(kind,path), daemon=True).start()
    quote = tail = None
    full = delta = k_changes = quote_changes = invalid = 0
    old_client_ignored = 0
    last_q = last_k = None
    next_print = start
    errors = []
    while time.monotonic() - start < SECONDS and not done.is_set():
        try:
            received, kind, data = q.get(timeout=0.2)
        except queue.Empty:
            kind = None
        if kind == "error":
            errors.append(data)
            emit("STREAM_ERROR", data)
        elif kind == "quote":
            row = next((v for v in data.values() if isinstance(v,dict) and v.get("code")==SYMBOL),None)
            if row is not None:
                identity = (row.get("time"),row.get("last"))
                if identity != last_q:
                    quote_changes += int(last_q is not None)
                    last_q = identity
                quote = {"time": row.get("time"), "last": row.get("last"), "received_ms": round((received-start)*1000)}
        elif kind == "kline":
            if data.get("symbol") != SYMBOL or data.get("period", PERIOD) != PERIOD:
                invalid += 1
            else:
                rows, bar = data.get("bars"),data.get("bar")
                candidate = None
                if isinstance(rows,list) and rows and bar is None:
                    full += 1
                    candidate = rows[-1]
                elif isinstance(bar,dict) and rows is None:
                    delta += 1
                    old_client_ignored += 1
                    if tail and bar.get("time")==tail.get("time"):
                        candidate = bar
                    else:
                        invalid += 1
                else:
                    invalid += 1
                if candidate is not None:
                    if tail and candidate["time"] < tail["time"]:
                        invalid += 1
                    else:
                        identity = tuple(candidate.get(k) for k in ("time","open","high","low","close","volume","closeInterest"))
                        if identity != last_k:
                            k_changes += int(last_k is not None)
                            last_k = identity
                        tail = {**candidate, "received_ms": round((received-start)*1000)}
        now = time.monotonic()
        if now >= next_print and quote is not None and tail is not None:
            emit("SAMPLE", {"t":round(now-start,2),"quote":quote,
                            "bar_time":tail.get("time"),"close":tail.get("close"),
                            "volume":tail.get("volume"),"bar_received_ms":tail.get("received_ms")})
            next_print = now + 2
    done.set()
    snapshot("HTTP_AFTER")
    emit("SUMMARY", {"full":full,"delta":delta,"quote_changes":quote_changes,
                     "kline_changes":k_changes,"invalid":invalid,
                     "previous_full_only_client_would_ignore":old_client_ignored,
                     "errors":errors,"same_pid":int(prop(unit,"MainPID"))==pid,
                     "final_quote":quote,"final_bar":tail})
    return 0 if quote is not None and tail is not None and not errors and not invalid else 2

if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        emit("ERROR", {"type":type(e).__name__})
        sys.exit(2)
