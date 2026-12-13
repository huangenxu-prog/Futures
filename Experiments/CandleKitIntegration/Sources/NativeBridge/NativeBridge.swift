import Foundation
import CandleKitCore

// Candidate for the current 3.0 feed: preserve exchange timestamps and SDK
// OHLCV, let CandleKit own series indexing, viewport and built-in math.
extension Candle {
    init(sdkBar bar: MarketBar) {
        self.init(time: Date(timeIntervalSince1970: Double(bar.time)),
                  open: bar.open, high: bar.high, low: bar.low,
                  close: bar.close, volume: Double(bar.volume))
    }
}

// Official Indicator conformance, not a Pine interpreter or a chart engine.
// Unimplemented drawing semantics are reported, never approximated silently.
// This pilot is not yet a production indicator or settings route.
struct CandleKitPinePlotAdapter: Indicator {
    static let identifier = "qihui.pine.native"
    static let displayName = "Pine"
    static let category: IndicatorCategory = .other
    var parameters: [IndicatorParameter]
    let shortLabel: String
    let pane: IndicatorPane
    struct Series: Sendable {
        let key: String
        let title: String
        let values: [Int64: Double]
        let style: IndicatorPlotStyle
        let color: String?
    }
    let series: [Series]
    let levels: [IndicatorLevel]
    let unsupported: [String]

    init(formula: FormulaDefinition, frame: PinePlotFrame, revision: UUID = UUID(), customDrawing: Bool = false) {
        // CandleKit's own IndicatorCache keys results by descriptor identity.
        // A new completed output needs a new revision even on identical bars.
        // Keep the adapter instance stable between actual frame publications.
        let identity = formula.id.uuidString
        let version = revision.uuidString
        parameters = [
            .init(key: "formula", name: "Formula", kind: .choice(options: [identity]), value: .choice(identity)),
            .init(key: "frame", name: "Frame", kind: .choice(options: [version]), value: .choice(version))
        ]
        shortLabel = formula.name
        pane = formula.resolvedPlacement == .pane ? .separate() : .price
        var mapped = [Series]()
        var reference = [IndicatorLevel]()
        var missing = Set<String>()
        if formula.resolvedPlacement == .attached {
            missing.insert("attached autoscale")
        }
        for entry in frame.entries {
            let points = entry.points
            if entry.isObjectCollection {
                if points.contains(where: { !($0.value.items ?? []).isEmpty }) {
                    missing.insert(entry.id)
                }
                continue
            }
            let display = entry.options["display"]?.text
            if display == "none" || display == "display_none" { continue }
            let hidden = display.map { $0 != "all" && !$0.contains("pane") } ?? false
            if entry.style == "hline" && !hidden {
                if let v = points.first?.value.number {
                    reference.append(IndicatorLevel(value: v, label: entry.title))
                    if !customDrawing && entry.options["color"]?.text != nil {
                        missing.insert("hline color")
                    }
                }
                continue
            }
            if points.contains(where: { ($0.options["offset"]?.number ?? entry.options["offset"]?.number ?? 0) != 0 }) {
                missing.insert("plot offset")
                continue
            }
            let style: IndicatorPlotStyle
            let width = entry.options["linewidth"]?.number ?? 1
            let dash: [Double]?
            switch entry.options["linestyle"]?.text {
            case nil, "solid", "linestyle_solid": dash = nil
            case "dashed", "linestyle_dashed": dash = [5, 3]
            case "dotted", "linestyle_dotted": dash = [1, 3]
            default: dash = nil; if !hidden { missing.insert("plot linestyle") }
            }
            if hidden {
                style = .hidden
            } else {
                switch entry.style {
                case "style_line", "style_linebr": style = .line(width: width, dash: dash)
                case "style_stepline", "style_steplinebr": style = .steppedLine(width: width)
                case "style_histogram", "style_columns":
                    style = .histogram(baseline: entry.options["histbase"]?.number ?? 0)
                case "style_circles": style = .points(radius: width)
                default:
                    missing.insert(entry.style)
                    continue
                }
            }
            let values = points.compactMap { point -> (Int64, Double)? in
                guard let value = point.value.number else { return nil }
                return (point.timestampMS, value)
            }
            let colors = Set(points.filter { $0.value.number != nil }.compactMap {
                $0.color ?? entry.options["color"]?.text
            })
            if !customDrawing && !hidden && colors.count > 1 {
                missing.insert("dynamic plot color")
                continue
            }
            mapped.append(Series(key: entry.id, title: entry.title,
                values: Dictionary(values, uniquingKeysWith: { _, latest in latest }),
                style: style, color: colors.first ?? entry.options["color"]?.text))
        }
        series = mapped
        levels = reference
        unsupported = missing.sorted()
    }

    // Colors remain Pine output metadata for the future UI palette adapter;
    // the core has no Color type. No formula execution in compute().
    var plotColors: [String?] { series.map(\.color) }
    func compute(_ candles: [Candle]) -> IndicatorResult {
        let times = candles.map { Int64(($0.time.timeIntervalSince1970 * 1000).rounded()) }
        return IndicatorResult(plots: series.enumerated().map { index, item in
            IndicatorPlot(key: item.key, name: item.title,
                values: times.map { item.values[$0] }, style: item.style,
                colorRole: .series(index))
        }, levels: levels)
    }
}
