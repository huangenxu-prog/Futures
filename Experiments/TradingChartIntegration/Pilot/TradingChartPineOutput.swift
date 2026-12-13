import Foundation
import SwiftUI
import TradingChart

/// Output-only adapter. The Pine VM always sees original exchange timestamps;
/// only the already computed coordinates are translated to chart slots.
/// Unsupported visuals stay in the original frame and are reported, not faked.
struct TradingChartPineOutput: TradingChartCustomVisualIndicator {
    let id: String
    let displayName: String
    let placement: IndicatorPlacement
    let frame: PinePlotFrame
    let output: IndicatorOutput
    let unsupported: [String]
    let missingTimes: [Int64]
    private let mappedTimes: [Int64: Date]
    private let dates: [Date]
    private let projection: NativePineVisualProjection
    private let paints: [Date: TradingChartCandlePaint]
    var hasCustomVisuals: Bool { !projection.gradients.isEmpty || !projection.labels.isEmpty || !projection.markers.isEmpty || !projection.tables.isEmpty || !projection.glyphs.isEmpty || !projection.circles.isEmpty }

    init(formula: FormulaDefinition, frame: PinePlotFrame, rows: [MarketBar],
         axis: TradingSessionAxis, revision: UUID = UUID()) {
        id = "pine." + formula.id.uuidString + "." + revision.uuidString
        displayName = formula.name
        placement = formula.resolvedPlacement == .pane ? .pane : .overlay
        self.frame = frame
        mappedTimes = Dictionary(rows.compactMap { row in axis.chartTime(for: row.time).map { (row.time, $0) } }, uniquingKeysWith: { _, latest in latest })
        let projected = NativePineVisualProjection(frame: frame,
            timestampsMS: rows.map { $0.time * 1000 },
            candleValues: rows.map { [$0.open, $0.high, $0.low, $0.close] })
        projection = projected
        dates = rows.compactMap { axis.chartTime(for: $0.time) }
        var unsupported = Set(projected.unsupported)
        var missing = Set(projected.unmatchedTimestamps)
        func time(_ index: Int) -> Date? {
            guard rows.indices.contains(index) else { return nil }
            let actual = rows[index].time
            guard let date = axis.chartTime(for: actual) else {
                missing.insert(actual * 1000); return nil
            }
            return date
        }
        func color(_ hex: String?) -> ChartColor? {
            guard let hex else { return nil }
            guard let value = ChartColor(hex: hex) else {
                unsupported.insert("color encoding"); return nil
            }
            return value
        }
        func value(_ p: NativePineVisualProjection.Point) -> IndicatorValue? {
            time(p.index).map { IndicatorValue(time: $0, value: p.value) }
        }
        var result = IndicatorOutput()
        if formula.resolvedPlacement == .attached { unsupported.insert("attached independent scale") }

        // The native segment interface clips to the visible window and contributes
        // real price extents. Group by actual per-segment color; do not join gaps.
        for line in projected.lines {
            guard !line.stepped else { unsupported.insert("stepped line: " + line.title); continue }
            var groups: [IndicatorLineStyle: [IndicatorSegment]] = [:]
            var order: [IndicatorLineStyle] = []
            for segment in line.segments {
                guard let start = value(segment.first), let end = value(segment.last) else { continue }
                let style = IndicatorLineStyle(color: color(segment.last.color),
                    width: line.width, dash: line.dash)
                if groups[style] == nil { order.append(style) }
                groups[style, default: []].append(.init(start: start, end: end))
            }
            for style in order {
                result.segmentSeries.append(.init(segments: groups[style] ?? [], style: style))
            }
            // Legend uses every original defined sample, including warm-up gaps.
            if let entry = frame.entries.first(where: { $0.id == line.id }) {
                let values = entry.points.compactMap { point -> IndicatorValue? in
                    guard let number = point.value.number, point.timestampMS % 1000 == 0 else { return nil }
                    let actual = point.timestampMS / 1000
                    guard let date = axis.chartTime(for: actual) else {
                        missing.insert(point.timestampMS); return nil
                    }
                    return .init(time: date, value: number)
                }.sorted { $0.time < $1.time }
                if !values.isEmpty && line.segments.isEmpty {
                    unsupported.insert("isolated line sample: " + line.title)
                }
                result.legendValues.append(.init(id: line.id, name: line.title, values: values))
            }
        }
        for (i, histogram) in projected.histograms.enumerated() {
            if histogram.width != 1 { unsupported.insert("histogram exact width: " + histogram.title) }
            let bars = histogram.points.compactMap { p -> HistogramBar? in
                guard let date = time(p.index) else { return nil }
                return .init(time: date, value: p.value, tone: p.value >= histogram.baseline ? .positive : .negative,
                             color: color(p.color))
            }.sorted { $0.time < $1.time }
            result.histograms.append(.init(id: "hist.\(i)", name: histogram.title,
                bars: bars, baseline: histogram.baseline))
        }
        for (i, level) in projected.levels.enumerated() {
            result.levels.append(.init(id: "level.\(i)", value: level.value, color: color(level.color)))
        }
        // Transparent native scale anchors: the existing native valueRange
        // still controls price scaling; the exact visuals use supplied geometry.
        let transparent = ChartColor(red:0,green:0,blue:0,opacity:0)
        for label in projected.labels {
            guard let date = time(label.index) else { continue }
            result.signals.append(.init(time:date,value:label.value,text:label.text,color:transparent))
        }
        for marker in projected.markers {
            guard let date = time(marker.index) else { continue }
            result.signals.append(.init(time:date,value:marker.value,text:"",color:transparent))
        }
        for circle in projected.circles {
            for point in circle.points {
                guard let date = time(point.index) else { continue }
                result.signals.append(.init(time:date,value:point.value,text:"",color:transparent))
            }
        }
        result.signals.sort { $0.time < $1.time }
        for gradient in projected.gradients where !gradient.strips.isEmpty {
            var top: [Date:Double] = [:], bottom: [Date:Double] = [:]
            for strip in gradient.strips {
                for sample in [strip.first,strip.last] {
                    guard let date = time(sample.index) else { continue }
                    top[date] = max(sample.top,sample.bottom)
                    bottom[date] = min(sample.top,sample.bottom)
                    _ = color(sample.topColor); _ = color(sample.bottomColor)
                }
            }
            result.bands.append(.init(id:gradient.id,
                upper:top.map { .init(time:$0.key,value:$0.value) }.sorted { $0.time < $1.time },
                lower:bottom.map { .init(time:$0.key,value:$0.value) }.sorted { $0.time < $1.time },
                fill:transparent,fillOpacity:0))
        }
        // Recolor original candles using native Swift Charts marks, not
        // a second candle layer. Refuse synthetic OHLC plotcandle variants.
        var paintMap: [Date:TradingChartCandlePaint] = [:]
        for painted in projected.paintedCandles {
            guard placement == .overlay, rows.indices.contains(painted.index), let date = time(painted.index) else {
                unsupported.insert("custom candle placement"); continue
            }
            let row = rows[painted.index]
            guard row.open == painted.open, row.high == painted.high, row.low == painted.low, row.close == painted.close else {
                unsupported.insert("synthetic plotcandle OHLC"); continue
            }
            let body = color(painted.bodyColor), wick = color(painted.wickColor), border = color(painted.borderColor)
            if row.close <= row.open, let border, border != body {
                unsupported.insert("separate solid candle border")
            }
            paintMap[date] = .init(body:body,wick:wick,border:border)
        }
        paints = paintMap
        self.unsupported = unsupported.sorted()
        self.missingTimes = missing.sorted()
        output = result
    }

    func matches(axis: TradingSessionAxis) -> Bool {
        mappedTimes.allSatisfy { axis.chartTime(for: $0.key) == $0.value }
    }

    func candlePaint(for candle: Candle) -> TradingChartCandlePaint? {
        paints[candle.time]
    }
    func drawCustomVisuals(in context: GraphicsContext, size: CGSize,
        visible: ClosedRange<Date>, foreground: Bool,
        x: (Date) -> CGFloat, y: (Double) -> CGFloat, palette: [Color]) {
        guard dates.count == mappedTimes.count, missingTimes.isEmpty else { return }
        TradingChartPineExtraRenderer(projection:projection,dates:dates,palette:palette)
            .draw(context,size:size,visible:visible,foreground:foreground,dateX:x,y:y)
    }
    var visualCounts: String {
        "tables=\(projection.tables.count) gradients=\(projection.gradients.filter { !$0.strips.isEmpty }.count) candles=\(paints.count) labels=\(projection.labels.count) markers=\(projection.markers.count)"
    }

    func calculate(_ input: IndicatorInput) -> IndicatorOutput {
        // The result was computed for the real data snapshot. No Pine execution,
        // price inference or synthetic time calculation in this native callback.
        output
    }
}
