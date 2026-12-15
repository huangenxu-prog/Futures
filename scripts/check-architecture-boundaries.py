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
}
# Owner 2026-12-13: exact verified temporary native touch anchor correction.
# Pin its Git blob digest; all other new/changed patches still fail closed.
# Remove the exception and prepare step when upstream fixes the same bug.
APPROVED_EXACT_PATCH = {
    "scripts/patch-vela-touch-series-anchor.py": "ea350f88517fb6a140e7fea453b11bc3c4a7ce5c",
    # Owner-approved crosshair readout and native MA presentation; exact bytes only.
    "scripts/patch-vela-crosshair-readout.py": "b2ed2bb68b7fd7f07dcbc6ab303dfa01d1c60dd6",
    "scripts/patch-vela-native-average-style.py": "dd28b6b2a9594adc76ab3d13c1f72903683a8771",
    # Owner-approved native BOLL/RSI/SAR/Pivot review; exact bytes only.
    "scripts/patch-vela-native-indicator-review.py": "0986916b81cc787134f1fd61a13c57f46543a51f",
    # Owner-approved native touch-zone separation, exact pinned patch only.
    "scripts/patch-vela-detail-touch-zones.py": "65a04058ae1d3c65b646bcf45b1c13e9e7d74761",
}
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
            if rule == "NAV-01" and path == "App/Views/InstrumentDetailView.swift":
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
        "scripts/patch-vela-adaptive-axis.py": b"approved appearance patch",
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
