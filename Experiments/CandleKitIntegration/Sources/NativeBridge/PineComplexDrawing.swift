import Foundation

/// Only PineTS output objects which the locked CandleKit public IndicatorResult
/// cannot express. Preserve actual exchange time, values and style metadata;
/// the next UI layer must use CandleKit's own visible range and coordinates.
/// This is not a chart renderer, a Pine interpreter or an indicator algorithm.
struct PineComplexDrawing: Sendable {
    struct GradientSample: Sendable {
        let time: Int64
        let firstValue: Double
        let secondValue: Double
        let topValue: Double
        let bottomValue: Double
        let topColor: String
        let bottomColor: String
    }
    struct Gradient: Sendable {
        let id: String
        let anchors: [String]
        let samples: [GradientSample]
    }
    struct ColoredCandle: Sendable {
        let time: Int64
        let open: Double
        let high: Double
        let low: Double
        let close: Double
        let color: String
        let wick: String?
        let border: String?
    }
    struct PositionedLabel: Sendable {
        let time: Int64
        let value: Double
        let text: String
        let options: [String: PinePlotValue]
    }
    struct DynamicSeries: Sendable {
        let id: String
        let points: [PinePlotFrame.Point]
        let options: [String: PinePlotValue]
    }
    let gradients: [Gradient]
    let candlePlots: [String: [ColoredCandle]]
    let labels: [PositionedLabel]
    let absoluteShapes: [DynamicSeries]
    let dynamicPlots: [DynamicSeries]
    let tables: [PinePlotValue]
    let unsupported: [String]

    init(frame: PinePlotFrame, bars: [MarketBar]) {
        let timestamps = bars.map { $0.time * 1000 }
        let known = Set(timestamps)
        let entries = Dictionary(frame.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var gradients = [Gradient]()
        var candles = [String: [ColoredCandle]]()
        var labels = [PositionedLabel]()
        var shapes = [DynamicSeries]()
        var dynamic = [DynamicSeries]()
        var tables = [PinePlotValue]()
        var missing = Set<String>()
        for entry in frame.entries {
            let points = entry.points
            if entry.id == "__labels__" {
                for object in points.flatMap({ $0.value.items ?? [] }) {
                    guard object["_deleted"]?.bool != true else { continue }
                    guard let fields = object.fields,
                          let x = object["x"]?.number,
                          let y = object["y"]?.number,
                          let text = object["text"]?.text else {
                        missing.insert("label payload"); continue
                    }
                    let time: Int64?
                    if object["xloc"]?.text == "bt" {
                        time = Int64(exactly: x)
                    } else if let index = Int(exactly: x), timestamps.indices.contains(index) {
                        time = timestamps[index]
                    } else {
                        time = nil
                    }
                    guard let time, known.contains(time),
                          object["yloc"]?.text == nil || object["yloc"]?.text == "pr" else {
                        missing.insert("label coordinate"); continue
                    }
                    labels.append(.init(time: time, value: y, text: text, options: fields))
                }
                continue
            }
            if entry.id == "__tables__" {
                tables.append(contentsOf: points.flatMap { $0.value.items ?? [] })
                continue
            }
            if entry.isObjectCollection {
                if points.contains(where: { !($0.value.items ?? []).isEmpty }) {
                    missing.insert(entry.id)
                }
                continue
            }
            let display = entry.options["display"]?.text
            if display == "none" || display == "display_none" ||
                (display.map { $0 != "all" && !$0.contains("pane") } ?? false) { continue }
            if points.contains(where: { ($0.options["offset"]?.number ?? entry.options["offset"]?.number ?? 0) != 0 }) {
                missing.insert("plot offset"); continue
            }
            if entry.style == "fill", entry.options["gradient"]?.bool == true {
                let targets = entry.fillTargets
                guard targets.count == 2, let first = entries[targets[0]], let second = entries[targets[1]] else {
                    missing.insert("gradient anchor"); continue
                }
                func values(_ plot: PinePlotFrame.Entry) -> [Int64: Double] {
                    Dictionary(plot.points.compactMap { point in
                        point.value.number.map { (point.timestampMS, $0) }
                    }, uniquingKeysWith: { _, last in last })
                }
                let a = values(first), b = values(second)
                let samples = points.compactMap { point -> GradientSample? in
                    let time = point.timestampMS
                    guard known.contains(time), let av = a[time], let bv = b[time] else { return nil }
                    guard let top = point.options["top_value"]?.number,
                          let bottom = point.options["bottom_value"]?.number,
                          let topColor = point.options["top_color"]?.text,
                          let bottomColor = point.options["bottom_color"]?.text else {
                        missing.insert("gradient payload"); return nil
                    }
                    return .init(time: time, firstValue: av, secondValue: bv,
                                 topValue: top, bottomValue: bottom,
                                 topColor: topColor, bottomColor: bottomColor)
                }
                gradients.append(.init(id: entry.id, anchors: targets, samples: samples))
            } else if entry.style == "candle" {
                candles[entry.id] = points.compactMap { point in
                    guard known.contains(point.timestampMS),
                          let v = point.value.items, v.count == 4,
                          let open = v[0].number, let high = v[1].number,
                          let low = v[2].number, let close = v[3].number,
                          let color = point.color ?? entry.options["color"]?.text else { return nil }
                    return ColoredCandle(time: point.timestampMS, open: open, high: high,
                        low: low, close: close, color: color,
                        wick: point.options["wickcolor"]?.text, border: point.options["bordercolor"]?.text)
                }
            } else if entry.style == "shape" || entry.style == "char" {
                let valid = points.filter { $0.value.number != nil || $0.isSignal }
                let absolute = valid.filter {
                    known.contains($0.timestampMS) && $0.value.number != nil &&
                        ($0.location ?? entry.options["location"]?.text)?.lowercased() == "absolute"
                }
                if valid.count != absolute.count { missing.insert("nonabsolute shape") }
                shapes.append(.init(id: entry.id, points: absolute, options: entry.options))
            } else {
                let colors = Set(points.filter { $0.value.number != nil }.compactMap {
                    $0.color ?? entry.options["color"]?.text
                })
                if colors.count > 1 {
                    dynamic.append(.init(id: entry.id, points: points, options: entry.options))
                }
            }
        }
        self.gradients = gradients
        candlePlots = candles
        self.labels = labels
        absoluteShapes = shapes
        dynamicPlots = dynamic
        self.tables = tables
        unsupported = missing.sorted()
    }
}
