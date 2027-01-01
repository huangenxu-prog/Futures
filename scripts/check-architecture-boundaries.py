#!/usr/bin/env python3
"""Fail closed on known architecture regressions. Read committed Git objects only."""
import argparse
import hashlib
import re
import subprocess
from pathlib import Path
from collections import Counter

ROOT = Path(__file__).resolve().parent.parent
ANCHOR = "c87ccf28eef278bef220d8a200703314899d7866"

# Zero tolerance: these implementations were explicitly removed by the owner.
FORBIDDEN = {
    "NAV-01": r"\b(?:CalendarEdgeReturn|QihuiPadEdgeReturn|qihuiPadEdgeReturn|DetailPageController|interactivePopGestureRecognizer|interactiveContentPopGestureRecognizer|UIScreenEdgePanGestureRecognizer)\b",
    "VELA-01": r"\b(?:VelaContractSwipeRecognizer|QihuiVelaWebView|qihuiNativeSwipe|qihui-input-region|swipeContact|drawingOwnsInput)\b",
    "VELA-02": r"patch-vela-(?:input-ownership|pinch-history-anchor)\.py",
    "BACKTEST-01": r"\b(?:FuturesBacktest|PineBacktestSignals|StrategyBacktestView|register_backtest|executeBacktest|backtestHistory|nativeValues)\b|v1/backtest/run",
    "OPTION-CHART-01": r"\bOptionCandles\b",
    "ENGINE-01": r"\b(?:QihuiChartEngine|QihuiNativeChartSurface|PineIndicatorScheduler|PineTradingChartAdapter|PineCandleKitAdapter|LuaFormulaRuntime|FormulaProgram|TALibMath)\b",
}

# Existing technical debt, not approval to retain or expand it. Each identifier
# is tracked separately in each production file, so moving it is not a loophole.
DEBT = (
    "NativeFuturesIndicatorMath", "FuturesIndicatorMath", "nativeValues",
    "CompletedKlineCache", "KlineCorrectionPolicy", "KlineStreamWindow",
    "KLineWindow", "ChartHistoryBudget", "FavoriteNameTouch",
    "ClosedProfitTracker", "close_profit_points", "OrderIntentLedger",
    "ORDER_LEDGER", "close_capacity", "funding_projection",
    "futuresFundingPreview", "optionFundingPreview", "outside_scheduled_session",
    "MarginPreview", "_send_pack", "TradeFeedbackTracker", "TradeReconnectBackoff",
    "SSEConnectionRouter", "SSEFrameDecoder", "ValidatedSerialWindow",
    "closed_archive_delta", "ArchiveWriter", "RecoveryBackoff", "WakeQueue",
    "main_warm_batch", "VerifiedWindows", "SerialHistory", "ColdHistory",
    "installHistoryPaging", "drawingOwnsGesture", "installImmersiveDrawingPolicy",
    "paneContact", "restorePaneWeights", "auditedSignals", "defaultSignals",
    "causalCheckpoints",
)
DEBT_RE = re.compile(r"\b(?:" + "|".join(map(re.escape, DEBT)) + r")\b")
FORBIDDEN_RE = {key: re.compile(value) for key, value in FORBIDDEN.items()}
RETIRED_PATHS = (
    "Vendor/TradingChart", "Vendor/CTALib", "Vendor/CLuaFormula",
    "Experiments/ChartEngines", "ChartAssets/chart.html", "ChartAssets/chart.js",
    "ChartAssets/chart.css", "ChartAssets/native-tools.js",
    "ChartAssets/indicators.js", "ChartAssets/klinecharts.js",
    "scripts/prepare-native-charts.sh", "scripts/prepare-klinechart.sh",
    "scripts/patch-vela-input-ownership.py", "scripts/patch-vela-pinch-history-anchor.py",
    "App/Models/PineIndicatorScheduler.swift", "App/Models/IntradaySession.swift",
    "App/Views/MarketHomeView.swift", "App/Views/FavoriteNameTouch.swift",
    "App/Views/WatchlistView.swift", "App/Views/InstrumentRow.swift",
    "App/Views/StrategyCenterView.swift",
    "App/Views/StrategyBacktestView.swift", "App/Models/FuturesBacktest.swift",
    "App/Models/PineBacktestSignals.swift", "server/rebuild/backtest.py",
    "server/rebuild/backtest_http.py", "server/rebuild/backtest_worker.py",
    "server/rebuild/ohlc_backtest.py", "server/rebuild/requirements-backtest.txt",
    "server/rebuild/replay_trade.py", "server/rebuild/sim_execution.py",
    "server/rebuild/test_sim_execution.py",
)
PATCH_RE = re.compile(r"^scripts/patch-(?:vela|pinets|candlekit)(?:[-_.]|$)", re.I)
APPROVED_PATCHES = {
    "scripts/patch-vela-directional-candles.py",
    "scripts/patch-vela-adaptive-axis.py",
    "scripts/patch-vela-touch-series-anchor.py",
    "scripts/patch-vela-crosshair-readout.py",
    "scripts/patch-vela-native-average-style.py",
    "scripts/patch-vela-native-indicator-review.py",
    "scripts/patch-vela-detail-touch-zones.py",
    "scripts/patch-vela-price-axis-viewport-zoom.py",
    "scripts/patch-vela-min-bar-spacing.py",
    "scripts/patch-vela-legend-values.diff",
}
# Owner 2026-12-21: migrate the existing seven authorized Vela patches to 0.11.4.
# Pin every migrated patch's exact Git blob; all other edits still fail closed.
# Remove the temporary pinch correction when upstream fixes it.
APPROVED_EXACT_PATCH = {
    "scripts/patch-vela-directional-candles.py": "feea1f86b1f805bc7ca0a8bacb7831e2da56b24f",
    "scripts/patch-vela-adaptive-axis.py": "d57a9377be59445461196432d8781c0877636bd8",
    "scripts/patch-vela-touch-series-anchor.py": "571ae4276d5eeab6cf481464c92eadf188ff1a14",
    "scripts/patch-vela-crosshair-readout.py": "9691a57e32e454478522043e2d7e9dae1213cae8",
    "scripts/patch-vela-native-average-style.py": "b428573eaf466ee7690dc21aa8b701afffb0a281",
    "scripts/patch-vela-native-indicator-review.py": "2def61012de68d2fd73181018f6b40915713b4ef",
    "scripts/patch-vela-detail-touch-zones.py": "b687e60549fe11159331411f367fd0f2b2f1b446",
    # Owner 2027-01-01 09:25:27: only these three exact patches.
    "scripts/patch-vela-price-axis-viewport-zoom.py": "b1cd127a9b8e1bc5f9bcf9f6dcf3d393e2cdd924",
    "scripts/patch-vela-min-bar-spacing.py": "7d27774ca74e06ee88062caaa35635ddda69ca30",
    "scripts/patch-vela-legend-values.diff": "e92771c6bc4217ddd1355a8c389a4b51861fce03",
}

# Owner 2026-12-23 21:05: only the exact detail-local native edge policy below.
# No other native-gesture reference or navigation delegate manipulation permitted.
DETAIL_NATIVE_RETURN_PATH = "App/Views/InstrumentDetailView.swift"
DETAIL_NATIVE_RETURN_BEGIN = "// BEGIN OWNER-APPROVED DETAIL NATIVE RETURN 2026-12-23"
DETAIL_NATIVE_RETURN_END = "// END OWNER-APPROVED DETAIL NATIVE RETURN 2026-12-23"
DETAIL_NATIVE_RETURN_BLOB = "bb31d8da0408d2a139ffd3f4ad0381756d14bd8c"

def detail_native_return_block(text):
    if text.count(DETAIL_NATIVE_RETURN_BEGIN) != 1 or text.count(DETAIL_NATIVE_RETURN_END) != 1:
        return None
    start = text.index(DETAIL_NATIVE_RETURN_BEGIN)
    end = text.index(DETAIL_NATIVE_RETURN_END) + len(DETAIL_NATIVE_RETURN_END)
    if end <= start:
        return None
    block = text[start:end]
    data = block.encode("utf-8")
    digest = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
    return block if digest == DETAIL_NATIVE_RETURN_BLOB else None

def exact_patch_allowed(path, data):
    digest = hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()
    return APPROVED_EXACT_PATCH.get(path) == digest


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)

def ancestor(a, b):
    return subprocess.run(["git", "merge-base", "--is-ancestor", a, b],
                          cwd=ROOT, check=False).returncode == 0

def runtime(path):
    if path.startswith("App/"):
        return path.endswith((".swift", ".m", ".mm", ".h", ".c", ".cpp", ".js"))
    if path.startswith("ChartAssets/"):
        return path.endswith((".js", ".ts", ".html", ".css")) and not path.endswith(".min.js")
    if path.startswith("server/"):
        return (path.endswith(".py") and "/ops/" not in path
                and not Path(path).name.startswith("test_"))
    return path == "project.yml" or path.startswith("scripts/prepare-")

def inspect_files(files):
    debt, forbidden, patches = Counter(), [], {}
    for path, data in files.items():
        if any(path == x or path.startswith(x + "/") for x in RETIRED_PATHS):
            forbidden.append(("RETIRED-01", path))
        if PATCH_RE.match(path):
            if path not in APPROVED_PATCHES:
                forbidden.append(("PATCH-01", path))
            patches[path] = data
        if not runtime(path):
            continue
        text = data.decode("utf-8")
        for rule, pattern in FORBIDDEN_RE.items():
            scanned = text
            # Owner explicitly restored left-edge return for detail/profit pages.
            # Permit only the three exact native recognizer declarations in the
            # shared page-scoped bridge, never navigation delegate manipulation.
            if rule == "NAV-01" and path == DETAIL_NATIVE_RETURN_PATH:
                block = detail_native_return_block(scanned)
                if block is not None:
                    scanned = scanned.replace(block, "", 1)
                for line in (
                    "    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {",
                    "        let recognizer = UIScreenEdgePanGestureRecognizer()",
                    "    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {",
                ):
                    if scanned.count(line) == 1:
                        scanned = scanned.replace(line, "", 1)
            if pattern.search(scanned):
                forbidden.append((rule, path))
        for symbol, count in Counter(DEBT_RE.findall(text)).items():
            debt[(path, symbol)] = count
    return debt, forbidden, patches

def snapshot(commit):
    paths = git("ls-tree", "-r", "--name-only", "-z", commit).decode().split("\0")
    files = {}
    for p in filter(None, paths):
        if runtime(p) or PATCH_RE.match(p) or any(
                p == x or p.startswith(x + "/") for x in RETIRED_PATHS):
            files[p] = git("show", f"{commit}:{p}")
    return inspect_files(files)

def compare(current, prior, label):
    debt, forbidden, patches = current
    old_debt, _, old_patches = prior
    errors = [f"{rule}: {path}" for rule, path in forbidden]
    for (path, symbol), count in sorted(debt.items()):
        allowed = old_debt.get((path, symbol), 0)
        if count > allowed:
            errors.append(f"DEBT-01 {label}: {path}: {symbol} {allowed} -> {count}")
    for path, data in sorted(patches.items()):
        if path in APPROVED_EXACT_PATCH:
            if not exact_patch_allowed(path, data):
                errors.append(f"PATCH-02 {label}: unapproved exact patch bytes: {path}")
            continue
        if path not in old_patches or old_patches[path] != data:
            errors.append(f"PATCH-02 {label}: new/restored/modified upstream patch: {path}")
    return errors

def self_test():
    base = inspect_files({
        "App/Models/Old.swift": b"class CompletedKlineCache {}",
        "scripts/patch-vela-adaptive-axis.py": (ROOT / "scripts/patch-vela-adaptive-axis.py").read_bytes(),
    })
    clean = inspect_files({})
    assert not compare(base, base, "self")
    assert not compare(clean, base, "delete")
    assert compare(base, clean, "restore")
    assert compare(inspect_files({"App/New.swift": b"class CompletedKlineCache {}"}), base, "move")
    assert compare(inspect_files({"App/New.swift": b"nav.interactivePopGestureRecognizer"}), base, "native override")
    approved_edge = b"        let recognizer = UIScreenEdgePanGestureRecognizer()"
    detail_path = "App/Views/InstrumentDetailView.swift"
    assert not compare(inspect_files({detail_path: approved_edge}), clean, "approved edge API")
    assert compare(inspect_files({"App/New.swift": approved_edge}), clean, "edge API outside approved bridge")
    assert compare(inspect_files({detail_path: approved_edge + b"\n" + approved_edge}), clean, "duplicate edge API")
    assert compare(inspect_files({detail_path: approved_edge + b"\nnav.interactivePopGestureRecognizer"}), clean, "native delegate remains forbidden")
    approved_block = detail_native_return_block((ROOT / detail_path).read_text())
    assert approved_block is not None, "authorized detail-local block hash mismatch"
    block_bytes = approved_block.encode()
    assert not compare(inspect_files({detail_path: block_bytes}), clean, "exact detail native edge")
    assert compare(inspect_files({"App/New.swift": block_bytes}), clean, "native edge outside detail")
    assert compare(inspect_files({detail_path: block_bytes.replace(b"previousEnabled = false", b"previousEnabled = true")}), clean, "tampered local edge")
    assert compare(inspect_files({detail_path: block_bytes + b"\n" + block_bytes}), clean, "duplicate local edge")
    assert compare(inspect_files({detail_path: block_bytes + b"\nnav.interactivePopGestureRecognizer"}), clean, "native override outside exact block")
    assert compare(inspect_files({"ChartAssets/Vela/bridge.js": b"window.qihuiNativeSwipe = true"}), base, "web arbitration")
    assert compare(inspect_files({"scripts/patch-vela-new.py": b"x"}), base, "new patch")
    assert compare(inspect_files({"scripts/patch-candlekit-new.py": b"x"}), base, "new CandleKit patch")
    assert compare(inspect_files({"scripts/patch-candlekit-custom-drawing.py": b"tampered"}), base, "unapproved CandleKit patch bytes")
    assert compare(inspect_files({"scripts/patch-vela-touch-series-anchor.py": b"tampered"}), base, "unapproved patch bytes")
    assert compare(inspect_files({"scripts/patch-vela-adaptive-axis.py": b"modified"}), base, "changed patch")
    assert not compare(inspect_files({"Tests/Foo.swift": b"CalendarEdgeReturn",
                                      "docs/example.md": b"CalendarEdgeReturn"}), clean, "test/doc")
    print("ARCHITECTURE_SELF_TEST_OK")

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--before", default="")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    head = git("rev-parse", "HEAD").decode().strip()
    if not ancestor(ANCHOR, head):
        raise SystemExit("ARCHITECTURE FAIL: approved architecture anchor is not an ancestor")
    anchor = snapshot(ANCHOR)
    before = args.before.strip()
    if not before or set(before) == {"0"}:
        before = git("rev-parse", "HEAD^").decode().strip()
    if not re.fullmatch(r"[0-9a-f]{40}", before):
        raise SystemExit("ARCHITECTURE FAIL: invalid prior commit")
    if not ancestor(ANCHOR, before) or not ancestor(before, head):
        raise SystemExit("ARCHITECTURE FAIL: prior commit missing or history rewritten; owner review required")
    prior = snapshot(before)
    # Check each first-parent commit, not only the final diff. Once removed,
    # a known implementation or approved patch cannot be restored later in a push.
    commits = git("rev-list", "--first-parent", "--reverse", f"{before}..{head}").decode().split()
    if not commits:
        commits = [head]
    for commit in commits:
        current = snapshot(commit)
        errors = sorted(set(compare(current, anchor, "anchor") +
                            compare(current, prior, "previous")))
        if errors:
            print("\n".join(errors))
            raise SystemExit(f"ARCHITECTURE_BOUNDARY_FAILED {commit}")
        prior = current
    print(f"ARCHITECTURE_BOUNDARY_OK {head}; {len(commits)} commit(s); "
          f"{sum(prior[0].values())} grandfathered references remain")
    print("Existing debt is not approved for expansion. Semantic duplication still requires review.")

if __name__ == "__main__":
    main()
