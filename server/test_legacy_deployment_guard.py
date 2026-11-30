"""Prevent retired market and simulation deployment entrypoints from returning."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parent
RETIRED = ["bootstrap_ubuntu2404.sh","update_gateway_systemd.sh","update_aliyun_gateway.py","upgrade_gateway.py","upgrade_market_board.py","upgrade_market_exact_quote.py","upgrade_market_funds.py","upgrade_market_memory.py","upgrade_market_options.py","upgrade_market_symbols.py","upgrade_trade_gateway.py","upgrade_trade_order_state.py","upgrade_trade_session.py","upgrade_trade_v2.py","add_kline_interest.py","add_option_metadata.py","add_quote_sizes.py","install_aliyun_main_prefetch.py","install_trade_gateway.py","patch_market_columns.py","patch_market_opening.py","patch_market_periods.py","patch_market_resources.py","patch_market_resources_offline.py","setup_ip_https_ubuntu2404.sh","market_gateway.py","prefetch_main_history.py","upgrade_audit_offline.py","test_gateway_stream.py","test_prefetch_main_history.py","test_bootstrap.sh","test_ip_https.sh","test_install_aliyun_main_prefetch.py","test_aliyun_update.sh","test_gateway_upgrade.sh"]
class LegacyDeploymentTests(unittest.TestCase):
    def test_retired_sources_absent(self):
        for name in RETIRED:
            with self.subTest(name=name):
                self.assertFalse((ROOT / name).exists())

if __name__ == "__main__":
    unittest.main()
