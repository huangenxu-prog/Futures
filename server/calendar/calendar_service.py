"""Independent read-only financial calendar cache and HTTP gateway.

Refresh from a separate timer; HTTP requests never contact upstream.
Run with Python 3.9+ and system timezone data. No market/trade imports.
"""
import argparse
import json
import logging
import sqlite3
import time
from contextlib import closing
from datetime import date, datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

from wscn_calendar import TZ, fetch_day
from official_calendar import HOLIDAY_URL, fetch_holidays, holiday_status, merge_reports, parse_holidays

LOG = logging.getLogger("qihui.calendar")
HISTORY = 30
FUTURE = 14
CATEGORIES = ("economic", "industry")

def today():
    return datetime.now(TZ).date()

def days(start, end):
    for n in range((end - start).days + 1):
        yield start + timedelta(days=n)

def ttl(day, reference):
    if day == reference:
        return 300
    if day >= reference - timedelta(days=1):
        return 21600
    return 86400

def connect(path):
    db = sqlite3.connect(str(path), timeout=5)
    db.row_factory = sqlite3.Row
    return db

def initialize(path):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    with closing(connect(path)) as db, db:
        db.execute("PRAGMA journal_mode=WAL")
        db.execute("""CREATE TABLE IF NOT EXISTS calendar_day (
            day TEXT PRIMARY KEY,
            events TEXT,
            fetched_at INTEGER,
            attempted_at INTEGER NOT NULL,
            error TEXT
        )""")
        db.execute("""CREATE TABLE IF NOT EXISTS holiday_snapshot (
            id INTEGER PRIMARY KEY CHECK (id=1), dates TEXT, fetched_at INTEGER,
            attempted_at INTEGER NOT NULL, error TEXT
        )""")

def record_success(path, day, rows, now):
    payload = json.dumps(rows, ensure_ascii=False, separators=(",", ":"))
    with closing(connect(path)) as db, db:
        db.execute("""INSERT INTO calendar_day
            (day, events, fetched_at, attempted_at, error)
            VALUES (?, ?, ?, ?, NULL)
            ON CONFLICT(day) DO UPDATE SET events=excluded.events,
            fetched_at=excluded.fetched_at, attempted_at=excluded.attempted_at,
            error=NULL""", (day.isoformat(), payload, now, now))

def record_failure(path, day, now):
    # Do not log upstream response bodies, retain successful cached rows.
    with closing(connect(path)) as db, db:
        db.execute("""INSERT INTO calendar_day
            (day, attempted_at, error) VALUES (?, ?, 'upstream_unavailable')
            ON CONFLICT(day) DO UPDATE SET attempted_at=excluded.attempted_at,
            error=excluded.error""", (day.isoformat(), now))

def refresh(path, fetch=fetch_day, reference=None, clock=time.time, pause=time.sleep):
    reference = reference or today()
    start = reference - timedelta(days=HISTORY)
    end = reference + timedelta(days=FUTURE)
    with closing(connect(path)) as db:
        cached = {r["day"]: r for r in db.execute(
            "SELECT day, fetched_at, attempted_at, error FROM calendar_day")}
    counts = {"updated": 0, "failed": 0, "skipped": 0}
    # Prioritize current, next and recent days before historical backfill.
    ordered = sorted(days(start, end), key=lambda d: (abs((d-reference).days), d))
    for day in ordered:
        now = int(clock())
        old = cached.get(day.isoformat())
        interval = 300 if old and old["error"] else ttl(day, reference)
        if old and now - old["attempted_at"] < interval:
            counts["skipped"] += 1
            continue
        try:
            rows = fetch(day)
            if not isinstance(rows, list):
                raise ValueError("invalid adapter output")
        except Exception as exc:
            record_failure(path, day, now)
            counts["failed"] += 1
            LOG.warning("refresh failed for %s: %s", day, type(exc).__name__)
        else:
            record_success(path, day, rows, int(clock()))
            counts["updated"] += 1
        pause(0.25)
    with closing(connect(path)) as db, db:
        db.execute("DELETE FROM calendar_day WHERE day < ? OR day > ?",
                   (start.isoformat(), end.isoformat()))
    return counts

def read_range(path, start, end, category, reference=None, now=None):
    reference = reference or today()
    now = int(time.time()) if now is None else now
    if category not in CATEGORIES:
        raise ValueError("unsupported category")
    if end < start or (end-start).days > 30:
        raise ValueError("range must contain 1–31 days")
    if start < reference-timedelta(days=HISTORY) or end > reference+timedelta(days=FUTURE):
        raise ValueError("range outside cache window")
    with closing(connect(path)) as db:
        cached = {r["day"]: r for r in db.execute(
            "SELECT * FROM calendar_day WHERE day BETWEEN ? AND ?",
            (start.isoformat(), end.isoformat()))}
    coverage = []
    events = []
    for day in days(start, end):
        key = day.isoformat()
        row = cached.get(key)
        if row is None or row["fetched_at"] is None:
            status = "unavailable"
        else:
            status = "stale" if row["error"] or now-row["fetched_at"] >= ttl(day, reference) else "fresh"
            events.extend(e for e in json.loads(row["events"]) if e["category"] == category)
        coverage.append({"date": key, "status": status,
                         "fetched_at": row["fetched_at"] if row else None})
    if category == "industry":
        events = merge_reports(events, start, end)
    # Repeated upstream IDs must not duplicate rows in a range.
    events = list({e["id"]: e for e in events}.values())
    events.sort(key=lambda e: (e["date"], e["time"] is None, e["time"] or "", e["id"]))
    return {"version": 1, "timezone": "Asia/Shanghai", "source": "wscn",
            "category": category, "start": start.isoformat(), "end": end.isoformat(),
            "coverage": coverage, "events": events}

def refresh_holiday(path, fetch=fetch_holidays, now=None):
    now = int(time.time()) if now is None else now
    with closing(connect(path)) as db:
        old = db.execute("SELECT * FROM holiday_snapshot WHERE id=1").fetchone()
    interval = 300 if old and old["error"] else 21600
    if old and now-old["attempted_at"] < interval:
        return "skipped"
    try:
        rows = parse_holidays(fetch())
    except Exception as exc:
        LOG.warning("holiday refresh failed: %s", type(exc).__name__)
        with closing(connect(path)) as db, db:
            db.execute("""INSERT INTO holiday_snapshot(id, attempted_at, error)
                VALUES (1, ?, 'upstream_unavailable')
                ON CONFLICT(id) DO UPDATE SET attempted_at=excluded.attempted_at,
                error=excluded.error""", (now,))
        return "failed"
    with closing(connect(path)) as db, db:
        db.execute("""INSERT INTO holiday_snapshot(id, dates, fetched_at, attempted_at)
            VALUES (1, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET dates=excluded.dates,
            fetched_at=excluded.fetched_at, attempted_at=excluded.attempted_at,error=NULL""",
            (json.dumps(rows), now, now))
    return "updated"

def read_holidays(path, start, end, now=None):
    if end < start or (end-start).days > 30:
        raise ValueError("range must contain 1–31 days")
    now = int(time.time()) if now is None else now
    with closing(connect(path)) as db:
        snapshot = db.execute("SELECT * FROM holiday_snapshot WHERE id=1").fetchone()
    values = json.loads(snapshot["dates"]) if snapshot and snapshot["dates"] else []
    fetched = snapshot["fetched_at"] if snapshot else None
    status = "unavailable" if fetched is None else (
        "stale" if snapshot["error"] or now-fetched >= 21600 else "fresh")
    return {"version": 1, "timezone": "Asia/Shanghai", "source": "tqsdk",
            "source_url": HOLIDAY_URL, "coverage": status, "fetched_at": fetched,
            "start": start.isoformat(), "end": end.isoformat(),
            "scope": "domestic_daytime_only",
            "days": [{"date": day.isoformat(), "status": holiday_status(day, values),
                      "night_session": None} for day in days(start, end)]}

def handler_for(path):
    class Handler(BaseHTTPRequestHandler):
        def reply(self, status, payload):
            raw = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def do_GET(self):
            url = urlsplit(self.path)
            if url.path == "/v1/calendar/health":
                try:
                    with closing(connect(path)) as db:
                        count = db.execute("SELECT count(*) FROM calendar_day WHERE fetched_at IS NOT NULL").fetchone()[0]
                    self.reply(200, {"ok": True, "cached_days": count})
                except sqlite3.Error:
                    self.reply(503, {"ok": False, "error": "cache_unavailable"})
                return
            if url.path == "/v1/calendar/holidays":
                try:
                    query = parse_qs(url.query, strict_parsing=True, max_num_fields=2)
                    if set(query) != {"start", "end"} or any(len(v)!=1 for v in query.values()):
                        raise ValueError("provide start and end once")
                    start, end = (date.fromisoformat(query[k][0]) for k in ("start", "end"))
                    result = read_holidays(path, start, end)
                except ValueError as exc:
                    self.reply(400, {"error": str(exc)})
                except (sqlite3.Error, TypeError, KeyError):
                    self.reply(503, {"error": "cache_unavailable"})
                else:
                    self.reply(200, result)
                return
            if url.path != "/v1/calendar/events":
                self.reply(404, {"error": "not_found"})
                return
            try:
                query = parse_qs(url.query, strict_parsing=True, max_num_fields=3)
                if set(query) != {"start", "end", "category"} or any(len(v)!=1 for v in query.values()):
                    raise ValueError("provide start, end and category once")
                start, end = (date.fromisoformat(query[k][0]) for k in ("start", "end"))
                result = read_range(path, start, end, query["category"][0])
            except ValueError as exc:
                self.reply(400, {"error": str(exc)})
            except (sqlite3.Error, KeyError, TypeError):
                self.reply(503, {"error": "cache_unavailable"})
            else:
                self.reply(200, result)

        def log_message(self, fmt, *args):
            LOG.info(fmt, *args)
    return Handler

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", default="/var/lib/qihui-calendar/calendar.sqlite3")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("refresh")
    serve = sub.add_parser("serve")
    serve.add_argument("--port", type=int, default=8774)
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO)
    initialize(args.db)
    if args.command == "refresh":
        counts = refresh(args.db)
        counts["holidays"] = refresh_holiday(args.db)
        print(json.dumps(counts))
        return 1 if counts["failed"] or counts["holidays"] == "failed" else 0
    with ThreadingHTTPServer(("127.0.0.1", args.port), handler_for(args.db)) as http:
        http.serve_forever()
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
