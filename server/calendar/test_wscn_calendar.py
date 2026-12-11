"""Offline tests: python3 -m unittest discover -s server/calendar -p 'test_*.py'."""
import unittest
from datetime import date, datetime
from wscn_calendar import TZ, normalize, parse

DAY = date(2026, 12, 11)

def sample(**changes):
    row = dict(id=16004, public_date=int(datetime(2026, 12, 11, 12, 2, tzinfo=TZ).timestamp()),
               country="美国", country_id="US", title="美棉On-Call周报",
               calendar_type="FE", importance=1, previous="", actual="",
               forecast="", revised="", unit="", assets="", deleted_at=0)
    row.update(changes)
    return row

class CalendarTests(unittest.TestCase):
    def test_placeholder_is_not_exact_time(self):
        row = normalize(sample())
        self.assertIsNone(row["time"])
        self.assertEqual(row["category"], "industry")
        self.assertEqual(row["importance"], 1)

    def test_zero_and_units_preserved(self):
        row = normalize(sample(calendar_type="FD", title="CPI同比",
                               previous="0.3", actual=0, forecast=None, unit="%"))
        self.assertEqual(row["actual"], "0")
        self.assertEqual(row["forecast"], "")
        self.assertEqual(row["unit"], "%")
        self.assertEqual(row["category"], "economic")

    def test_energy_data_goes_to_industry(self):
        row = normalize(sample(calendar_type="FD", title="EIA原油库存变动"))
        self.assertEqual(row["category"], "industry")

    def test_unverified_holiday_is_not_published(self):
        row = normalize(sample(title="亚太市场休市"))
        self.assertEqual(row["category"], "other")

    def test_deleted_duplicate_and_wrong_day(self):
        rows = [sample(), sample(title="美棉On-Call周报（修正）"),
                sample(id=2, deleted_at=1),
                sample(id=3, public_date=0)]
        result = parse({"data": {"items": rows}}, DAY)
        self.assertEqual(len(result), 1)
        self.assertIn("修正", result[0]["title"])

    def test_bad_payload_not_empty_success(self):
        with self.assertRaises((ValueError, KeyError)):
            parse({"data": {"items": None}}, DAY)

if __name__ == "__main__":
    unittest.main()
