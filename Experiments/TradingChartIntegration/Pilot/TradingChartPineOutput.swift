import Foundation
import TradingChart

/// Output-only adapter. The Pine VM always sees original exchange timestamps;
/// only the already computed coordinates are translated to chart slots.
/// Unsupported visuals stay in the original frame and are reported, not faked.
struct TradingChartPineOutput: ChartIndicator {
    let id: String
    let displayName: String
    let placement: IndicatorPlacement
    let frame: PinePlotFrame
    let output: IndicatorOutput
    let unsupported: [String]
    let missingTimes: [Int64]
    private let mappedTimes: [Int64: Date]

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
        // Native signals can place text at the correct price. They do not
        // reproduce TradingView label backgrounds, pointer shapes or exact sizes.
        for label in projected.labels {
            guard let date = time(label.index) else { continue }
            result.signals.append(.init(time: date, value: label.value, text: label.text,
                color: color(label.textColor ?? label.color)))
            unsupported.insert("label exact visual styling")
        }
        for marker in projected.markers {
            guard let date = time(marker.index) else { continue }
            let glyph = (marker.shape ?? "").contains("xcross") ? "×" : "+"
            result.signals.append(.init(time: date, value: marker.value, text: glyph, color: color(marker.color)))
            unsupported.insert("marker exact visual styling")
        }
        result.signals.sort { $0.time < $1.time }
        if projected.gradients.contains(where: { !$0.strips.isEmpty }) { unsupported.insert("fill / gradient rendering") }
        if !projected.paintedCandles.isEmpty { unsupported.insert("plotcandle / barcolor rendering") }
        if !projected.tables.isEmpty { unsupported.insert("table rendering") }
        if !projected.glyphs.isEmpty { unsupported.insert("pane-relative glyphs") }
        if projected.circles.contains(where: { !$0.points.isEmpty }) { unsupported.insert("circle plots") }
        self.unsupported = unsupported.sorted()
        self.missingTimes = missing.sorted()
        output = result
    }

    func matches(axis: TradingSessionAxis) -> Bool {
        mappedTimes.allSatisfy { axis.chartTime(for: $0.key) == $0.value }
    }

    func calculate(_ input: IndicatorInput) -> IndicatorOutput {
        // The result was computed for the real data snapshot. No Pine execution,
        // price inference or synthetic time calculation in this native callback.
        output
    }
}
