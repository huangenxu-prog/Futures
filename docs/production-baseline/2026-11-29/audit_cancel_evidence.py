"""Read-only, bounded scan of the running simulation SDK's existing logs."""
import json
import os
from pathlib import Path
import re
import stat
import subprocess

LIMIT = 24 * 1024 * 1024
FIELDS = ("exchange_id", "instrument_id", "direction", "offset", "limit_price",
          "volume_orign", "volume_left", "status", "last_msg",
          "is_dead", "is_online", "is_error", "exchange_order_id", "time_condition")
TARGETS = {("PR701", 7750), ("PR2701", 7750),
           ("MA701", 3155), ("MA2701", 3155)}
rows = {}
observed = set()
alive_ids = set()
cancel_results = {}


def scan(value, depth=0):
    if depth > 20:
        return
    if isinstance(value, str) and value[:1] in ("{", "["):
        try:
            scan(json.loads(value), depth + 1)
        except (ValueError, RecursionError):
            pass
    elif isinstance(value, list):
        for item in value:
            scan(item, depth + 1)
    elif isinstance(value, dict):
        orders = value.get("orders")
        if isinstance(orders, dict):
            for key, patch in orders.items():
                if isinstance(patch, dict):
                    selected = {k: patch[k] for k in FIELDS if k in patch}
                    if selected:
                        rows.setdefault(key, {}).update(selected)
                        report(rows[key], key)
        if "instrument_id" in value and "limit_price" in value:
            report(value, value.get("order_id"))
        for item in value.values():
            if isinstance(item, (dict, list, str)):
                scan(item, depth + 1)


def report(row, order_id=None):
    code = row.get("instrument_id")
    price = row.get("limit_price")
    if not isinstance(code, str) or type(price) not in (float, int):
        return
    if (code.upper(), price) not in TARGETS or row.get("direction") != "BUY":
        return
    if row.get("offset") != ("CLOSE" if code.upper().startswith("PR") else "OPEN"):
        return
    if row.get("volume_orign") not in (None, 1):
        return
    if row.get("status") == "ALIVE" and order_id:
        alive_ids.add(order_id)
    if row.get("status") not in ("ALIVE", "FINISHED"):
        return
    msg = row.get("last_msg")
    # A status message is the only free text emitted. Redact potential
    # account identifiers, URLs and long numbers before display.
    if isinstance(msg, str):
        msg = re.sub(r"(?i)https?://\S+|[\w.+-]+@[\w.-]+\.[a-z]{2,}|\d{5,}|[a-f0-9]{16,}", "[redacted]", msg[:160])
        if re.search(r"(?i)password|token|secret|密码|账号|账户|密钥|authorization", msg):
            msg = "[redacted]"
    else:
        msg = None
    out = {"instrument": code, "price": price, "direction": "BUY",
           "offset": row.get("offset"), "status": row["status"], "last_msg": msg,
           "last_msg_present": "last_msg" in row,
           "exchange_id_present": "exchange_order_id" in row,
           "exchange_order_id_nonempty": bool(row.get("exchange_order_id")),
           "alive_seen": order_id in alive_ids,
           "local_cancel_results": cancel_results.get(order_id, []),
           "time_condition": row.get("time_condition") if row.get("time_condition") in ("IOC", "GFS", "GFD", "GTC", "GFA") else None}
    for k in ("volume_orign", "volume_left", "is_dead", "is_online", "is_error"):
        v = row.get(k)
        if v is None or type(v) in (int, bool):
            out[k] = v
    key = json.dumps(out, ensure_ascii=False, sort_keys=True)
    if key not in observed:
        observed.add(key)
        print("ORDER_STATUS", key, flush=True)


def main():
    pid = int(subprocess.check_output(["systemctl", "show", "qihui-trade.service",
                                       "-p", "MainPID", "--value"], text=True))
    if pid <= 0:
        raise RuntimeError("trade_not_running")
    mode = next((v.split(b"=", 1)[1] for v in
                 Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
                 if v.startswith(b"QIHUI_TRADE_MODE=")), b"simulation")
    if mode != b"simulation":
        raise RuntimeError("not_simulation")
    # Existing structured gateway audit; correlate locally by exact ID.
    # Never print IDs, account identifiers, or full audit lines.
    cwd = Path(f"/proc/{pid}/cwd").resolve()
    audit_paths = [cwd / "trade-audit.jsonl"] + [cwd / ("trade-audit.jsonl." + str(i)) for i in (1, 2, 3)]
    for p in reversed(audit_paths):
        if not p.is_file() or p.is_symlink():
            continue
        with p.open("rb") as f:
            f.seek(max(0, p.stat().st_size - 2_000_000))
            if f.tell():
                f.readline()
            for line in f:
                try:
                    event = json.loads(line)
                except (ValueError, UnicodeError):
                    continue
                if (isinstance(event, dict) and event.get("event") == "command_result"
                        and event.get("action") == "cancel" and isinstance(event.get("id"), str)
                        and type(event.get("status")) is int):
                    cancel_results.setdefault(event["id"], []).append(event["status"])
    files = set()
    for fd in Path(f"/proc/{pid}/fd").iterdir():
        try:
            p = fd.resolve(strict=True)
            if ".tqsdk" in p.parts and "logs" in p.parts and stat.S_ISREG(p.stat().st_mode):
                files.add(p)
        except OSError:
            pass
    if not files:
        home = next((v.split(b"=", 1)[1] for v in
                     Path(f"/proc/{pid}/environ").read_bytes().split(b"\0")
                     if v.startswith(b"HOME=")), b"")
        if home:
            directory = Path(os.fsdecode(home)) / ".tqsdk" / "logs"
            if directory.is_dir():
                files.update(p for p in directory.iterdir()
                             if p.is_file() and not p.is_symlink())
    selected = sorted(files, key=lambda p: p.stat().st_mtime, reverse=True)[:3]
    print("LOG_FILES", len(selected), flush=True)
    for p in reversed(selected):
        with p.open("rb") as f:
            f.seek(max(0, p.stat().st_size - LIMIT))
            if f.tell():
                f.readline()
            for line in f:
                try:
                    scan(json.loads(line))
                except (ValueError, UnicodeError, RecursionError):
                    continue
    print("MATCHED_STATUS_RECORDS", len(observed), flush=True)
    print("NOTE", "HTTP 200 cancel result proves local processing only; log omissions are not SDK property values.", flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print("ERROR", type(exc).__name__, flush=True)
        raise SystemExit(1)
