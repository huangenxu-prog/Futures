#!/usr/bin/env python3
"""Allow owner-authorized Vela + KLineChart + Lightweight; reject retired paths."""
import re
import sys
from pathlib import Path
from tempfile import TemporaryDirectory


def check(root, app=None):
    retired = ("Experiments/CandleKitIntegration", "scripts/prepare-candlekit.sh",
               "scripts/patch-candlekit-custom-drawing.py", "docs/candlekit-custom-drawing-contract.md",
               "Vendor/TradingChart", ".native-chart-deps", "Experiments/ChartEngines",
               "ChartAssets/chart.html", "ChartAssets/chart.css", "ChartAssets/chart.js",
               "ChartAssets/native-tools.js", "ChartAssets/indicators.js", "ChartAssets/klinecharts.js",
               "scripts/prepare-native-charts.sh", "scripts/prepare-klinechart.sh",
               "App/Models/PineIndicatorScheduler.swift", "App/Models/IntradaySession.swift")
    for name in retired:
        assert not (root / name).exists(), f"Retired asset: {name}"
    symbols = re.compile(r"\b(?:CandleKit(?:Core|DetailHost)?|KLineChartCandidate|QihuiChartEngine|QihuiNativeChartSurface|PineTradingChartAdapter|PineCandleKitAdapter|IndicatorWorkspacePreview|PineIndicatorScheduler|IntradayPane|IntradaySession)\b")
    for path in list((root / "App").rglob("*.swift")) + [root / "project.yml"]:
        code = re.sub(r"//[^\n]*", "", path.read_text())
        assert not symbols.search(code), f"Retired renderer reference: {path}"
    for path in (root / ".github/workflows").glob("*.yml"):
        code = path.read_text()
        assert not re.search(r"prepare-(?:native-charts|klinechart)\.sh|Vendor/TradingChart|klinecharts\.js|test-klc-candidate", code), f"Retired build path: {path}"
    if app is not None:
        assert app.is_dir(), f"Missing archive: {app}"
        assets = app / "ChartAssets"
        assert assets.is_dir()
        for name in ("Vela/index.html","Vela/bridge.js","Vela/vela.global.min.js","Vela/vela-pinets.global.min.js"):
            assert (assets / name).is_file() and (assets / name).stat().st_size, f"Missing Vela resource: {name}"
        approved = {"Vela", "PineRuntime"}
        if (root / "ChartAssets/Candidates").is_dir():
            approved.add("Candidates")
            for name in ("klinechart.html", "lightweight.html", "bridge.js", "pine-output.js",
                         "klc.umd.js", "renderer.js"):
                assert (assets / "Candidates" / name).is_file() and (assets / "Candidates" / name).stat().st_size, f"Missing approved candidate resource: {name}"
                assert (root / "ChartAssets/Candidates" / name).read_bytes() == (assets / "Candidates" / name).read_bytes(), f"Candidate asset mismatch: {name}"
        assert {p.name for p in assets.iterdir()} <= approved, "Unexpected chart assets"
        for path in app.rglob("*"):
            if path == assets / "Candidates/klinechart.html" and "Candidates" in approved:
                continue  # exact authorized entry; all retired names elsewhere remain forbidden
            assert not re.search(r"CandleKit|KLineChart|klinecharts", path.name, re.I), f"Retired packaged asset: {path}"


def self_test():
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "App").mkdir()
        (root / ".github/workflows").mkdir(parents=True)
        (root / "project.yml").write_text("packages: {TradingChart: {}}\n")
        source = root / "App/Host.swift"
        source.write_text("import TradingChart\nstruct TradingChartDetailHost {}\n")
        app = root / "Futures.app"
        vela = app / "ChartAssets/Vela"
        vela.mkdir(parents=True)
        for name in ("index.html", "bridge.js", "vela.global.min.js", "vela-pinets.global.min.js"):
            (vela / name).write_text("fixture")
        (app / "TradingChart.framework").mkdir()
        check(root, app)

        def rejected():
            try:
                check(root, app)
            except AssertionError:
                return
            raise AssertionError("Retired renderer was not rejected")

        for symbol in ("CandleKit", "KLineChartCandidate", "PineCandleKitAdapter", "QihuiNativeChartSurface"):
            source.write_text("import " + symbol)
            rejected()
        source.write_text("import TradingChart")
        for name in ("CandleKit.framework", "KLineChart.framework", "klinecharts.js"):
            bad = app / name
            bad.touch()
            rejected()
            bad.unlink()
        bad = app / "ChartAssets/UnknownEngine"
        bad.mkdir()
        rejected()
        bad.rmdir()
        (vela / "bridge.js").unlink()
        rejected()
    print("CHART_ENGINES_SELF_TEST_OK")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    else:
        check(Path(__file__).resolve().parent.parent, Path(sys.argv[1]) if len(sys.argv) > 1 else None)
        print("CHART_ENGINES_SOURCE_AND_ASSETS_OK")
