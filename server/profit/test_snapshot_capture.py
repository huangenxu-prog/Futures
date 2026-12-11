import unittest
from datetime import datetime
from zoneinfo import ZoneInfo
from server.profit.snapshot_capture import candidate, session_day

TZ = ZoneInfo("Asia/Shanghai")
STATUSES = {"2026-12-11":"trading","2026-12-12":"weekend","2026-12-13":"weekend",
            "2026-12-14":"trading","2026-12-15":"trading"}
def ts(s):
    return datetime.fromisoformat(s).replace(tzinfo=TZ).timestamp()
def snap(fill, **changes):
    item = {"trade_mode":"live","simulation_orders":False,"snapshot_age_ms":0,
            "positions":[],"account":{"close_profit":100,"position_profit":0,"commission":3.3},
            "fills":[{"time_ns":int(ts(fill)*1e9)}]}
    item.update(changes)
    return item

class CaptureTests(unittest.TestCase):
    def test_day_and_night_map(self):
        for t, expected in (("2026-12-11T14:00:00","2026-12-11"),
                            ("2026-12-11T22:00:00","2026-12-14"),
                            ("2026-12-12T01:00:00","2026-12-14"),
                            ("2026-12-14T09:00:00","2026-12-14")):
            self.assertEqual(session_day(datetime.fromtimestamp(ts(t),TZ),STATUSES),expected)

    def test_unknown_calendar_and_outside_sessions(self):
        self.assertIsNone(session_day(datetime.fromtimestamp(ts("2026-12-11T22:00:00"),TZ),
                                      {"2026-12-11":"trading"}))
        self.assertIsNone(session_day(datetime.fromtimestamp(ts("2026-12-11T18:00:00"),TZ),STATUSES))

    def test_capture_current_and_reject_previous(self):
        row = snap("2026-12-11T21:30:00")
        self.assertEqual(candidate(row,ts("2026-12-12T01:00:00"),STATUSES)[:2],("2026-12-14",9670))
        self.assertEqual(candidate(row,ts("2026-12-14T10:00:00"),STATUSES)[:2],("2026-12-14",9670))
        old = snap("2026-12-11T14:00:00")
        self.assertIsNone(candidate(old,ts("2026-12-11T22:00:00"),STATUSES))
        self.assertIsNone(candidate(old,ts("2026-12-14T10:00:00"),STATUSES))

    def test_missing_fills_and_stale_snapshots(self):
        when = ts("2026-12-14T10:00:00")
        for changes in ({"fills":[]},{"snapshot_age_ms":120001},{"maintenance":True},
                        {"simulation_orders":True}):
            self.assertIsNone(candidate(snap("2026-12-14T09:30:00",**changes),when,STATUSES))

    def test_no_snapshot_after_settlement_window(self):
        self.assertIsNone(candidate(snap("2026-12-14T14:00:00"),
                                    ts("2026-12-14T16:00:00"),STATUSES))

if __name__ == "__main__":
    unittest.main()
