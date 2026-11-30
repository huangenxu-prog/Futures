#!/usr/bin/env python3
"""Structural regression guard, supplementary to runtime tests."""
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parent.parent
BASE = "4486d81521b5bc53f6227c9d4be8923615c3b678"

def require(condition, message):
    if not condition:
        raise SystemExit(message)

engine = (ROOT / "App/Models/FormulaEngine.swift").read_text()
require("LuaFormulaRuntime.evaluate(source,bars:bars)" in engine,
        "FormulaProgram must use Lua")
for forbidden in ("FormulaParser", "FormulaToken", "FormulaExpr", "FormulaStatement"):
    require(not re.search(r"\b" + forbidden + r"\b", engine),
            "legacy interpreter symbol: " + forbidden)

# Every production FormulaProgram construction must name the Lua initializer.
# Comments and string literals containing this marker would also be flagged;
# this deliberately conservative guard is not a Swift parser.
for path in (ROOT / "App").rglob("*.swift"):
    source = path.read_text()
    for match in re.finditer(r"\bFormulaProgram\s*\(", source):
        require(re.match(r"\s*luaSource\s*:", source[match.end():]) is not None,
                f"non-Lua formula constructor: {path.relative_to(ROOT)}")

# Retired structure modules may not re-enter the application.
for name in ("ChanStructure.swift", "StructureIndicators.swift"):
    require(not (ROOT / "App/Models" / name).exists(), "retired module: " + name)
for path in (ROOT / "App").rglob("*.swift"):
    require(not re.search(r"\b(?:ChanStructure|HuntSignals|HuntConfirmation|MultiPeriodHunt|QihuiChanStructure|QihuiHuntPreview)\b", path.read_text()), "retired structure reference: " + str(path))
require(not (ROOT / "Vendor/TradingChart").exists(), "retired chart package")
require("TradingChart" not in (ROOT / "project.yml").read_text(), "retired chart dependency")
for path in (ROOT / "App").rglob("*.swift"):
    require(not re.search(r"\b(?:TradingChart|TradingChartModel|TradingChartView|TradingSessionAxis)\b", path.read_text()), "retired chart reference: " + str(path))
for path in (ROOT / "App").rglob("*.swift"):
    require(not re.search(r"\b(?:PaperLedger|PaperOrder|PaperPosition|PaperFill|PaperOrderStatus|PaperPositionSide|PaperFailure)\b", path.read_text()), "retired local simulator reference: " + str(path))
for name in ("CloudOrderState.swift", "OpenCandleQuotePolicy.swift"):
    require(not (ROOT / "App/Models" / name).exists(), "retired unused policy: " + name)
print("SINGLE_LUA_AND_RETIRED_STRUCTURES_OK")
