#!/usr/bin/env python3
"""Apply the owner-approved, visual-only custom indicator drawing hook to pinned CandleKit.

Does not install or activate the package in Futures. The caller supplies a fresh
checkout of the exact upstream revision; reject changes outside the three files.
"""
import hashlib
import subprocess
import sys
from pathlib import Path

PIN = "834f5618578757da9095c6ed11bb91e20476cb4e"
CHANGES = {
    "Sources/CandleKit/Configuration.swift": (
        "3cef595192b9a0a21fd1c2a6f37a6acb4973b33c",
        [
            ("public struct ChartIndicator: Identifiable {",
             """/// Optional drawing extension. Uses the existing chart's clipped canvas,
/// visible index range, pane bounds, candle spacing, x and y transforms.
/// The caller owns only drawing; data, scale, gestures and state remain native.
public typealias CandleKitCustomIndicatorDrawing = (GraphicsContext, Range<Int>, CGRect, CGFloat, (Int) -> CGFloat, (Double) -> CGFloat) -> Void

public struct ChartIndicator: Identifiable {
    public var customDrawing: CandleKitCustomIndicatorDrawing? = nil"""),
            ("struct ResolvedIndicator: Identifiable {",
             """struct ResolvedIndicator: Identifiable {
    var customDrawing: CandleKitCustomIndicatorDrawing? = nil"""),
        ],
    ),
    "Sources/CandleKit/CandleChartState.swift": (
        "dce6b6fe8dcb3a72b3678efc38ef3e2b3dd56939",
        [
            ("            ResolvedIndicator(\n                id: chartIndicator.id,",
             "            ResolvedIndicator(\n                customDrawing: chartIndicator.customDrawing,\n                id: chartIndicator.id,"),
        ],
    ),
    "Sources/CandleKit/BaseLayer.swift": (
        "2470794947b8c48fe260acff4559aa8d23b51d9d",
        [
            ("    private func draw(_ indicator: ResolvedIndicator, using mapping: ValueMapping, in context: inout GraphicsContext) {\n        drawFills",
             """    private func draw(_ indicator: ResolvedIndicator, using mapping: ValueMapping, in context: inout GraphicsContext) {
        if let customDrawing = indicator.customDrawing {
            customDrawing(context, frame.lineRange, mapping.plot, CGFloat(frame.viewport.spacing),
                          { frame.centerX(ofCandle: $0) }, mapping.y)
            return
        }
        drawFills"""),
        ],
    ),
}

def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args]).decode().strip()

def blob(data):
    return hashlib.sha1(b"blob " + str(len(data)).encode() + b"\0" + data).hexdigest()

def apply(root):
    if git(root, "rev-parse", "HEAD") != PIN:
        raise SystemExit("CandleKit revision mismatch")
    if git(root, "status", "--porcelain", "--untracked-files=all"):
        raise SystemExit("CandleKit checkout must be pristine")
    staged = {}
    for path, (expected, edits) in CHANGES.items():
        target = root / path
        original = target.read_bytes()
        if blob(original) != expected:
            raise SystemExit(f"Unexpected source: {path}")
        source = original.decode("utf-8")
        for before, after in edits:
            if source.count(before) != 1:
                raise SystemExit(f"Non-unique anchor: {path}")
            source = source.replace(before, after, 1)
        staged[target] = source.encode("utf-8")
    for target, data in staged.items():
        target.write_bytes(data)
    if set(git(root, "diff", "--name-only").splitlines()) != set(CHANGES):
        raise SystemExit("Unexpected modified files")
    subprocess.run(["git", "-C", str(root), "diff", "--check"], check=True)
    print("CANDLEKIT_VISUAL_ONLY_HOOK_OK", PIN)

if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: patch-candlekit-custom-drawing.py <fresh pinned checkout>")
    apply(Path(sys.argv[1]).resolve())
