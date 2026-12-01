#!/usr/bin/env python3
"""Fail if a retired chart renderer re-enters the current source or packaged app."""
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
retired = ("Vendor/TradingChart", ".native-chart-deps", "Experiments/ChartEngines",
           "ChartAssets/chart.html", "ChartAssets/chart.css", "ChartAssets/chart.js",
           "ChartAssets/native-tools.js", "ChartAssets/indicators.js", "ChartAssets/klinecharts.js",
           "scripts/prepare-native-charts.sh", "scripts/prepare-klinechart.sh",
           "App/Models/PineIndicatorScheduler.swift", "App/Models/IntradaySession.swift")
for name in retired:
    assert not (root / name).exists(), f"Retired asset: {name}"
symbols = re.compile(r"\b(?:TradingChart(?:Core|Model|View|Host)?|CandleKit(?:ChartHost)?|KLineChartCandidate|QihuiChartEngine|QihuiNativeChartSurface|PineTradingChartAdapter|PineCandleKitAdapter|IndicatorWorkspacePreview|PineIndicatorScheduler|IntradayPane|IntradaySession)\b")
for path in list((root / "App").rglob("*.swift")) + [root / "project.yml"]:
    code = re.sub(r"//[^\n]*", "", path.read_text())
    assert not symbols.search(code), f"Retired renderer reference: {path}"
for path in (root / ".github/workflows").glob("*.yml"):
    code = path.read_text()
    assert not re.search(r"prepare-(?:native-charts|klinechart)\.sh|Vendor/TradingChart|klinecharts\.js|test-klc-candidate", code), f"Retired build path: {path}"
if len(sys.argv) > 1:
    app = Path(sys.argv[1])
    assert app.is_dir(), f"Missing archive: {app}"
    assets = app / "ChartAssets"
    assert assets.is_dir()
    for name in ("Vela/index.html","Vela/bridge.js","Vela/vela.global.min.js","Vela/vela-pinets.global.min.js"):
        assert (assets / name).is_file() and (assets / name).stat().st_size, f"Missing Vela resource: {name}"
    assert {p.name for p in assets.iterdir()} <= {"Vela", "PineRuntime"}, "Unexpected chart assets"
    for path in app.rglob("*"):
        assert not re.search(r"TradingChart|CandleKit|KLineChart|klinecharts", path.name, re.I), f"Retired packaged asset: {path}"
print("VELA_ONLY_SOURCE_AND_ASSETS_OK")
