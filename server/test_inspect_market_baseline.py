import hashlib
import unittest

from inspect_market_baseline import source_identity, selected_environment, selected_health


class MarketBaselineTest(unittest.TestCase):
    def test_git_blob_identity(self):
        data = b"test\n"
        info = source_identity(data)
        self.assertEqual(info["sha256"], hashlib.sha256(data).hexdigest())
        self.assertEqual(info["git_blob"], hashlib.sha1(b"blob 5\0test\n").hexdigest())
        self.assertEqual(info["known_source"], "unmatched")

    def test_environment_allowlist(self):
        raw = b"SECRET=do-not-print\0QIHUI_UNIFIED_KLINES=1\0QIHUI_UNIFIED_MAX_SERIES=128\0QIHUI_PORT=8765\0"
        self.assertEqual(selected_environment(raw), {
            "QIHUI_UNIFIED_KLINES": "1", "QIHUI_UNIFIED_MAX_SERIES": "128", "QIHUI_PORT": "8765"})
        self.assertEqual(selected_environment(b"QIHUI_PORT=private\0")["QIHUI_PORT"], "invalid")

    def test_health_allowlist(self):
        data = {"ok": True, "secret": "private", "kline_cache": {
            "mode": "unified-sdk", "history_length": 1200, "secret": "private"}}
        result = selected_health(data)
        self.assertTrue(result["ok"])
        self.assertEqual(result["kline_cache"]["mode"], "unified-sdk")
        self.assertEqual(result["kline_cache"]["history_length"], 1200)
        self.assertNotIn("secret", result)
        self.assertNotIn("secret", result["kline_cache"])


if __name__ == "__main__":
    unittest.main()
