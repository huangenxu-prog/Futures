import json
import tempfile
import threading
import unittest
from datetime import date, timedelta
from http.server import ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import urlopen

from calendar_service import (
    handler_for, initialize, read_range, record_failure, record_success,
    refresh, today,
)

class ServiceTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.db = Path(self.tmp.name) / "calendar.db"
        initialize(self.db)
        self.day = date(2026, 12, 11)
        self.now = 1796990000

    def event(self, day=None, category="economic", id="wscn:1", time="15:00"):
        return {"id": id, "date": (day or self.day).isoformat(),
                "category": category, "time": time, "actual": "0",
                "title": "测试指标", "source_type": "FD"}

    def read(self, end=None, category="economic", now=None):
        return read_range(self.db, self.day, end or self.day, category,
                          reference=self.day, now=self.now if now is None else now)

    def test_missing_is_not_empty_success(self):
        self.assertEqual(self.read()["coverage"][0]["status"], "unavailable")
        record_success(self.db, self.day, [], self.now)
        self.assertEqual(self.read()["coverage"][0]["status"], "fresh")
        self.assertEqual(self.read()["events"], [])

    def test_failure_preserves_last_good_snapshot(self):
        record_success(self.db, self.day, [self.event()], self.now)
        record_failure(self.db, self.day, self.now+300)
        output = self.read(now=self.now+300)
        self.assertEqual(output["coverage"][0]["status"], "stale")
        self.assertEqual(output["events"][0]["actual"], "0")
        self.assertEqual(output["coverage"][0]["fetched_at"], self.now)

    def test_success_replaces_removed_events(self):
        record_success(self.db, self.day, [self.event()], self.now)
        record_success(self.db, self.day, [], self.now+1)
        self.assertEqual(self.read(now=self.now+1)["events"], [])

    def test_category_and_day_coverage(self):
        record_success(self.db, self.day, [self.event(), self.event(category="industry", id="wscn:2")], self.now)
        result = self.read(end=self.day+timedelta(days=1))
        self.assertEqual(len(result["events"]), 1)
        self.assertEqual([x["status"] for x in result["coverage"]], ["fresh", "unavailable"])
        self.assertEqual({r["id"] for r in self.read(category="industry")["events"]},
                         {"wscn:2", "usda:2026-12-10"})

    def test_refresh_bounded_and_cached(self):
        calls = []
        def fetch(day):
            calls.append(day)
            return []
        counts = refresh(self.db, fetch=fetch, reference=self.day,
                         clock=lambda: self.now, pause=lambda _: None)
        self.assertEqual(counts["updated"], 45)
        self.assertEqual(calls[0], self.day)
        counts = refresh(self.db, fetch=fetch, reference=self.day,
                         clock=lambda: self.now+299, pause=lambda _: None)
        self.assertEqual(counts["skipped"], 45)
        self.assertEqual(len(calls), 45)
        counts = refresh(self.db, fetch=fetch, reference=self.day,
                         clock=lambda: self.now+300, pause=lambda _: None)
        self.assertEqual(counts["updated"], 1)
        self.assertEqual(calls[-1], self.day)

    def test_range_validation(self):
        with self.assertRaises(ValueError):
            self.read(end=self.day+timedelta(days=31))
        with self.assertRaises(ValueError):
            self.read(category="holiday")

    def test_http_read_only(self):
        day = today()
        record_success(self.db, day, [self.event(day=day)], 1796990000)
        with ThreadingHTTPServer(("127.0.0.1", 0), handler_for(self.db)) as server:
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                root = "http://127.0.0.1:" + str(server.server_port)
                with urlopen(root+"/v1/calendar/health", timeout=5) as response:
                    self.assertEqual(json.load(response)["cached_days"], 1)
                with urlopen(root+f"/v1/calendar/events?start={day}&end={day}&category=economic", timeout=5) as response:
                    self.assertEqual(json.load(response)["events"][0]["actual"], "0")
                with self.assertRaises(HTTPError) as err:
                    urlopen(root+"/v1/calendar/events", timeout=5)
                self.assertEqual(err.exception.code, 400)
            finally:
                server.shutdown()
                worker.join(timeout=5)

if __name__ == "__main__":
    unittest.main()
