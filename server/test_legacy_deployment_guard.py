"""Offline, fail-closed tests for archived deployment entry points.

Only execute the short, verified blocking prefixes; never the deployment bodies.
"""
import ast
from pathlib import Path
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parent
NAMES = ["bootstrap_ubuntu2404.sh","update_gateway_systemd.sh","update_aliyun_gateway.py","upgrade_gateway.py","upgrade_market_board.py","upgrade_market_exact_quote.py","upgrade_market_funds.py","upgrade_market_memory.py","upgrade_market_options.py","upgrade_market_symbols.py","upgrade_trade_gateway.py","upgrade_trade_order_state.py","upgrade_trade_session.py","upgrade_trade_v2.py", "add_kline_interest.py", "add_option_metadata.py", "add_quote_sizes.py", "install_aliyun_main_prefetch.py", "install_trade_gateway.py", "patch_market_columns.py", "patch_market_opening.py", "patch_market_periods.py", "patch_market_resources.py", "patch_market_resources_offline.py", "setup_ip_https_ubuntu2404.sh"]
MARKER = "QIHUI_LEGACY_DEPLOY_BLOCKED"

class LegacyDeploymentTests(unittest.TestCase):
    def test_frozen_entrypoints(self):
        expected_python = ast.parse(
            'if __name__ == "__main__":\n'
            '    import sys\n'
            '    print("QIHUI_LEGACY_DEPLOY_BLOCKED: historical source; use a separately verified release.", file=sys.stderr)\n'
            '    raise SystemExit(78)\n'
        ).body[0]
        for name in NAMES:
            with self.subTest(name=name):
                source = (ROOT / name).read_text()
                if name.endswith(".py"):
                    module = ast.parse(source)
                    guard = module.body[1]
                    self.assertEqual(ast.dump(guard), ast.dump(expected_python))
                    # Execute only the verified guard, never the old body.
                    command = [sys.executable, "-c", ast.get_source_segment(source, guard)]
                else:
                    lines = source.splitlines()
                    self.assertEqual(lines[2], "printf '%s\\n' 'QIHUI_LEGACY_DEPLOY_BLOCKED: historical source; use a separately verified release.' >&2")
                    self.assertEqual(lines[3], "exit 78")
                    command = ["bash", "-c", "\n".join(lines[:4])]
                result = subprocess.run(command, capture_output=True, text=True, timeout=5)
                self.assertEqual(result.returncode, 78)
                self.assertIn(MARKER, result.stderr)

    def test_audit_apply_is_blocked_before_root_or_lock(self):
        source = (ROOT / "upgrade_audit_offline.py").read_text()
        main = next(node for node in ast.parse(source).body
                    if isinstance(node, ast.FunctionDef) and node.name == "main")
        expected = ast.parse('if args.mode.startswith("apply-"):\n'
                             '    raise SystemExit("QIHUI_LEGACY_DEPLOY_BLOCKED: historical patch; use a separately verified release.")').body[0]
        guard_index = next(i for i, node in enumerate(main.body)
                           if ast.dump(node) == ast.dump(expected))
        following = ast.get_source_segment(source, main.body[guard_index + 1])
        self.assertTrue(following.startswith("if os.geteuid()"))
        self.assertFalse(any("deploy(" in ast.unparse(node) or "open(" in ast.unparse(node)
                             for node in main.body[:guard_index]))
        # Check only the guard using inert simulated argument objects.
        for mode in ("apply-market", "apply-trade", "check-market", "check-trade", "self-test"):
            with self.subTest(mode=mode):
                snippet = "from types import SimpleNamespace\nargs = SimpleNamespace(mode=" + repr(mode) + ")\n" + ast.get_source_segment(source, main.body[guard_index])
                result = subprocess.run([sys.executable, "-c", snippet], capture_output=True, text=True, timeout=5)
                if mode.startswith("apply-"):
                    self.assertNotEqual(result.returncode, 0)
                    self.assertIn(MARKER, result.stderr)
                else:
                    self.assertEqual(result.returncode, 0)

if __name__ == "__main__":
    unittest.main()
