"""Synthetic offline samples; these are not production or SDK measurements."""
import copy
import unittest
from audit_kline_samples import compare, index_sample

SYMBOL = "CZCE.SR701"
PERIOD = 900


def sample(times):
    return {"symbol": SYMBOL, "period": PERIOD, "bars": [
        {"time": t, "open": 10., "high": 12., "low": 9., "close": 11., "volume": 0}
        for t in times]}


class SampleAuditTests(unittest.TestCase):
    def compare(self, a, b, minimum=2):
        return compare(a, b, SYMBOL, PERIOD, minimum)

    def test_empty_disjoint_or_tail_only_never_pass(self):
        for a, b in [([], []), ([100, 200], [300, 400]), ([100, 200], [200, 300])]:
            self.assertEqual(self.compare(sample(a), sample(b))["status"], "insufficient_overlap")

    def test_completed_match_excludes_live_tail_and_session_break(self):
        a = sample([100, 200, 100000, 100100])
        b = copy.deepcopy(a)
        b["bars"][-1]["close"] = 10.
        result = self.compare(a, b)
        self.assertEqual(result["status"], "matched_completed_overlap")
        self.assertEqual(result["completed_overlap"], 3)
        self.assertEqual(result["optional_missing"]["openInterest"], 3)
        self.assertEqual(self.compare(a, b, 4)["status"], "insufficient_overlap")

    def test_missing_reference_timestamp_not_invented(self):
        a = sample([100, 200, 300, 400])
        b = sample([100, 300, 400])
        result = self.compare(a, b)
        self.assertEqual(result["status"], "mismatch")
        self.assertEqual(result["reference_only"], [200])
        self.assertEqual(self.compare(b, a)["candidate_only"], [200])

    def test_completed_ohlcv_and_optional_interest_mismatch(self):
        a = sample([100, 200, 300])
        b = copy.deepcopy(a)
        a["bars"][0]["openInterest"] = 3
        b["bars"][0]["openInterest"] = 4
        b["bars"][1]["volume"] = 2
        result = self.compare(a, b)
        self.assertEqual(result["status"], "mismatch")
        self.assertEqual(result["mismatches"], [
            {"time": 100, "fields": ["openInterest"]}, {"time": 200, "fields": ["volume"]}])

    def test_identity_and_schema(self):
        for changes in ({"symbol": "CZCE.SR705"}, {"period": 300}, {"period": None}, {"bars": {}}):
            with self.assertRaises(ValueError):
                index_sample(dict(sample([100]), **changes), SYMBOL, PERIOD)
        for times in ([100, 100], [200, 100], [True], [0]):
            with self.assertRaises(ValueError):
                index_sample(sample(times), SYMBOL, PERIOD)

    def test_invalid_numbers_never_compare_as_valid(self):
        for field, value in (("close", float("nan")), ("open", True), ("volume", -1),
                             ("volume", 1.5), ("high", 8), ("openInterest", 1.5)):
            a = sample([100])
            a["bars"][0][field] = value
            with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                index_sample(a, SYMBOL, PERIOD)

    def test_asymmetric_window_reports_coverage(self):
        result = self.compare(sample([100, 200, 300, 400]), sample([200, 300, 400, 500]))
        self.assertEqual(result["status"], "matched_completed_overlap")
        self.assertEqual(result["reference_range"], [100, 400])
        self.assertEqual(result["candidate_range"], [200, 500])
        self.assertEqual(result["completed_overlap"], 2)


if __name__ == "__main__":
    unittest.main()
