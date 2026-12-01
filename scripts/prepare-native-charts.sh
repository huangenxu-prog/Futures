#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Generated dependency directory outside App/Vendor tracked baseline.
dest=.native-chart-deps
mkdir -p "$dest"
clone_exact() {
  local url="$1" sha="$2" dir="$3"
  if [ ! -d "$dir/.git" ]; then git clone "$url" "$dir"; fi
  git -C "$dir" fetch origin "$sha"
  git -C "$dir" checkout --detach --force "$sha"
  test "$(git -C "$dir" rev-parse HEAD)" = "$sha"
}
clone_exact https://github.com/LalanaChami/CandleKit.git 834f5618578757da9095c6ed11bb91e20476cb4e "$dest/CandleKit"
python3 - "$dest" <<'PY'
import pathlib, sys
root=pathlib.Path(sys.argv[1])
# CandleKit has no distinct doji setting at the pinned revision. Add one
# optional color to its native style, and use its existing batched geometry
# for dojis in both normal and reveal-animation render paths.
ck=root/"CandleKit/Sources/CandleKit"
def replace_candle(path,old,new,count=1):
    p=ck/path
    content=p.read_text()
    if content.count(old)!=count:
        raise RuntimeError("CandleKit patch mismatch: "+path+" "+old[:60])
    p.write_text(content.replace(old,new))
replace_candle("Configuration.swift","    public var downColor: Color","    public var downColor: Color\n    public var dojiColor: Color? = nil")
replace_candle("BaseLayer.swift","        var dimFallingWicks = Path()","""        var dimFallingWicks = Path()
        var dojis=Path()
        var dimDojis=Path()""")
replace_candle("BaseLayer.swift","            let isDimmed = focusedCandleIndex != nil && focusedCandleIndex != index","""            let isDimmed = focusedCandleIndex != nil && focusedCandleIndex != index
            if candle.open == candle.close && style.dojiColor != nil {
                if isDimmed {
                    dimDojis.addRect(wick)
                    if drawsBodies{dimDojis.addRect(body)}
                } else {
                    dojis.addRect(wick)
                    if drawsBodies{dojis.addRect(body)}
                }
                continue
            }""")
replace_candle("BaseLayer.swift","        context.fill(risingWicks, with: .color(style.upColor))","""        if let color=style.dojiColor{context.fill(dojis,with:.color(color))}
        context.fill(risingWicks, with: .color(style.upColor))""")
replace_candle("BaseLayer.swift","            context.fill(dimRisingWicks, with: .color(style.upColor.opacity(dimOpacity)))","""            if let color=style.dojiColor{context.fill(dimDojis,with:.color(color.opacity(dimOpacity)))}
            context.fill(dimRisingWicks, with: .color(style.upColor.opacity(dimOpacity)))""")
replace_candle("BaseLayer.swift","        var hollowBodies  = [Path](repeating: Path(), count: buckets)","""        var hollowBodies  = [Path](repeating: Path(), count: buckets)
        var dojis = [Path](repeating: Path(), count: buckets)""")
replace_candle("BaseLayer.swift","            let body    = CGRect(x: bodyLeft / scale, y: bodyTop, width: bodyWidth / scale, height: bodyH)","""            let body    = CGRect(x: bodyLeft / scale, y: bodyTop, width: bodyWidth / scale, height: bodyH)
            if candle.open == candle.close && style.dojiColor != nil {
                dojis[bucket].addRect(CGRect(x:wickX,y:highY,width:wickPts,height:max(lowY-highY,pixels.hairline)))
                if drawsBodies{dojis[bucket].addRect(body)}
                continue
            }""")
replace_candle("BaseLayer.swift","            bucketContext.opacity *= opacity","""            bucketContext.opacity *= opacity
            if let color=style.dojiColor{bucketContext.fill(dojis[bucket],with:.color(color))}""")
replace_candle("Configuration.swift","    public var dojiColor: Color? = nil","    public var dojiColor: Color? = nil\n    public var qihuiShowsTimeAxis: Bool = true")
replace_candle("CandlestickChart.swift","timeAxisHeight: timeAxisHeight,","timeAxisHeight: style.qihuiShowsTimeAxis ? timeAxisHeight : 0,")
replace_candle("BaseLayer.swift","        let timeFadeZone = 48.0","        guard style.qihuiShowsTimeAxis else { return }\n        let timeFadeZone = 48.0")
p=root/"CandleKit/Sources/CandleKitCore/Indicators/Tier2Indicators.swift"
content=p.read_text()
if content.count("Williams %R") < 2: raise RuntimeError("WR label mismatch")
p.write_text(content.replace("Williams %R","WR"))
# Chinese futures convention: scale only the native MACD histogram,
# leaving EMA seeding, DIFF, DEA, and all other indicator math untouched.
p=root/"CandleKit/Sources/CandleKitCore/Indicators/StandardIndicators.swift"
content=p.read_text()
old='IndicatorPlot(key: "histogram", name: "Histogram", values: result.histogram,'
new='IndicatorPlot(key: "histogram", name: "MACD柱", values: result.histogram.map { $0.map { 2 * $0 } },'
if content.count(old)!=1: raise RuntimeError("MACD histogram patch mismatch")
p.write_text(content.replace(old,new).replace('key: "macd", name: "MACD", values: result.line','key: "macd", name: "DIFF", values: result.line').replace('key: "signal", name: "Signal", values: result.signal','key: "signal", name: "DEA", values: result.signal'))
# Domestic display abbreviation only; retain native identifier and algorithm.
content=p.read_text()
old='public var shortLabel: String { "BB '
new='public var shortLabel: String { "BOLL '
if content.count(old)!=1: raise RuntimeError("BOLL label mismatch")
p.write_text(content.replace(old,new))

# Use the existing native pane title position; selected bar or latest candle.
replace_candle("BaseLayer.swift","""        context.draw(
            ChartText.label(first.label, color: style.axisLabelColor, emphasized: true),
            at: CGPoint(x: pane.layout.plot.minX + 6, y: pane.layout.plot.minY + 4),
            anchor: .topLeading
        )""","""        var title = first.label
        if first.label.hasPrefix("MACD "),
           let diff = first.result.plot("macd"),
           let dea = first.result.plot("signal"),
           let histogram = first.result.plot("histogram") {
            let index = focusedCandleIndex ?? (frame.candles.count - 1)
            func value(_ values: [Double?]) -> String {
                guard values.indices.contains(index), let v=values[index],v.isFinite else {return "--"}
                return String(format: "%.2f", v)
            }
            title += "  DIFF: " + value(diff.values) + "  DEA: " + value(dea.values) + "  MACD柱: " + value(histogram.values)
        }
        context.draw(
            ChartText.label(title, color: style.axisLabelColor, emphasized: true),
            at: CGPoint(x: pane.layout.plot.minX + 6, y: pane.layout.plot.minY + 4),
            anchor: .topLeading
        )""")
# Allocate exactly the former time-axis height to existing indicator panes.
# Preserve the original main-pane height and pane spacing; no extra panes.
replace_candle("ChartFrame.swift","    var timeAxisHeight: CGFloat","    var timeAxisHeight: CGFloat\n    var reclaimedTimeAxisHeight: CGFloat = 0")
replace_candle("CandlestickChart.swift","                    timeAxisHeight: style.qihuiShowsTimeAxis ? timeAxisHeight : 0,","                    timeAxisHeight: style.qihuiShowsTimeAxis ? timeAxisHeight : 0,\n                    reclaimedTimeAxisHeight: style.qihuiShowsTimeAxis ? 0 : timeAxisHeight,")
replace_candle("ChartFrame.swift","        let allowed = contentHeight * metrics.maximumIndicatorPaneShare","""        let reclaimed = indicatorPaneHeights.isEmpty ? 0 : min(max(0, metrics.reclaimedTimeAxisHeight), contentHeight)
        let extraPerPane = indicatorPaneHeights.isEmpty ? 0 : reclaimed / CGFloat(indicatorPaneHeights.count)
        let allowed = (contentHeight - reclaimed) * metrics.maximumIndicatorPaneShare""")
replace_candle("ChartFrame.swift","            let height = max(0, entry.height * scale)","            let height = max(0, entry.height * scale + extraPerPane)")
PY

git -C "$dest/CandleKit" apply "$PWD/scripts/candlekit-pine-drawing.patch"

# K-line attached overlay retains native drawing and readouts but may not
# expand the price axis. Native indicators keep their existing behavior.
python3 - "$dest/CandleKit/Sources/CandleKit" <<'PY'
from pathlib import Path
import sys
root=Path(sys.argv[1])
def replace_exact(file, old, new):
    p=root/file
    s=p.read_text()
    if s.count(old)!=1:
        raise RuntimeError("Attached scale patch mismatch: "+file+" "+old)
    p.write_text(s.replace(old,new))
replace_exact("Configuration.swift","    public var nativeDrawing: NativeIndicatorDrawing? = nil","    public var nativeDrawing: NativeIndicatorDrawing? = nil\n    public var qihuiParticipatesInPriceAutoscale: Bool = true")
replace_exact("Configuration.swift","    var nativeDrawing: NativeIndicatorDrawing? = nil","    var nativeDrawing: NativeIndicatorDrawing? = nil\n    var qihuiParticipatesInPriceAutoscale: Bool = true")
replace_exact("CandleChartState.swift","                nativeDrawing:chartIndicator.nativeDrawing,","                nativeDrawing:chartIndicator.nativeDrawing,\n                qihuiParticipatesInPriceAutoscale:chartIndicator.qihuiParticipatesInPriceAutoscale,")
replace_exact("CandleChartState.swift","        for indicator in priceOverlays {","        for indicator in priceOverlays where indicator.qihuiParticipatesInPriceAutoscale {")
PY
