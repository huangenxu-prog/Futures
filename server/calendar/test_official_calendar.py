import tempfile
import unittest
from datetime import date
from pathlib import Path

from official_calendar import official_events, merge_reports, parse_holidays, holiday_status
from calendar_service import initialize, refresh_holiday, read_holidays

class OfficialTests(unittest.TestCase):
    def test_usda_winter_next_beijing_day(self):
        rows = official_events(date(2026,12,11), date(2026,12,11))
        self.assertEqual([(x["source"], x["time"]) for x in rows], [("usda","01:00")])

    def test_usda_dst(self):
        rows = official_events(date(2027,7,10), date(2027,7,10))
        self.assertEqual(rows[0]["time"], "00:00")

    def test_mpob_not_guessed_time(self):
        rows = official_events(date(2027,1,11), date(2027,1,11))
        self.assertEqual(rows[0]["source"], "mpob")
        self.assertIsNone(rows[0]["time"])

    def test_replace_matching_headline_not_numeric_indicator(self):
        start = end = date(2026,12,11)
        duplicate = {"date": str(start), "title": "USDA供需报告", "source_type": "FE"}
        indicator = dict(duplicate, actual="0")
        rows = merge_reports([duplicate, indicator], start, end)
        self.assertEqual(len(rows), 2)
        self.assertIn(indicator, rows)

    def test_unknown_future_year(self):
        values = parse_holidays(["2026-01-01", "2026-10-01"])
        self.assertEqual(holiday_status(date(2027,1,4), values), "unknown")
        self.assertEqual(holiday_status(date(2026,12,12), values), "weekend")
        self.assertEqual(holiday_status(date(2026,12,11), values), "trading")
        self.assertEqual(holiday_status(date(2026,10,1), values), "holiday")

    def test_bad_holiday_table(self):
        for values in ([], ["2026-01-01", "2028-01-01"], ["nonsense"]):
            with self.assertRaises(ValueError):
                parse_holidays(values)

    def test_holiday_cache_retains_last_good(self):
        with tempfile.TemporaryDirectory() as folder:
            db = Path(folder)/"calendar.sqlite3"
            initialize(db)
            day = date(2026,12,11)
            self.assertEqual(read_holidays(db,day,day)["days"][0]["status"], "unknown")
            self.assertEqual(refresh_holiday(db,lambda: ["2026-01-01"],now=100), "updated")
            self.assertEqual(read_holidays(db,day,day,now=100)["days"][0]["status"], "trading")
            self.assertEqual(refresh_holiday(db,lambda: [],now=22000), "failed")
            result = read_holidays(db,day,day,now=22000)
            self.assertEqual(result["coverage"],"stale")
            self.assertEqual(result["fetched_at"],100)
            self.assertEqual(result["days"][0]["status"],"trading")
            self.assertIsNone(result["days"][0]["night_session"])
