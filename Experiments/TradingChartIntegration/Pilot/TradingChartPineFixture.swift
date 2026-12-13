import SwiftUI
import TradingChart

@MainActor
struct TradingChartPineFixture: View {
    @State private var axis = TradingSessionAxis()
    @State private var model = TradingChartModel(style: .candles)
    @State private var status = "pending"
    @State private var running = false
    private let rows: [MarketBar] = (0..<1200).map { i in
        let close = ((100 + 0.025 * Double(i) + 8 * sin(Double(i) * 0.23) + 2 * sin(Double(i) * 0.61)) * 100).rounded() / 100
        let open = ((close + 0.4 * cos(Double(i))) * 100).rounded() / 100
        let time = Int64(1_700_000_000) + Int64(i) * 1800 + Int64(i / 24) * 3600 + Int64(i / 120) * 86400
        return MarketBar(time: time, open: open, high: close + 1, low: close - 1,
            close: close, preSettlement: nil, volume: Int64(100 + i))
    }
    private var theme: TradingChartTheme {
        var result = TradingChartTheme.standard
        result.candleBullish = .red
        result.candleBearish = .green
        result.hollowRisingCandles = true
        return result
    }
    private var formatter: TimeFormatter {
        let mapping = axis
        return TimeFormatter { date, _, _ in
            guard let real = mapping.nearestActual(for: date) else { return "" }
            let f = DateFormatter()
            f.timeZone = TimeZone(identifier: "Asia/Shanghai")
            f.dateFormat = "MM/dd HH:mm"
            return f.string(from: Date(timeIntervalSince1970: Double(real)))
        }
    }
    var body: some View {
        VStack {
            TradingChartView(model: model)
                .tradingChartTheme(theme)
                .tradingChartTimeFormatter(formatter)
                .frame(maxHeight: .infinity)
            Text(verbatim: status).font(.caption2).accessibilityIdentifier("tc.pine.status")
            HStack {
                Button("EMA + histogram") { Task { await run(brt: false) } }.accessibilityIdentifier("tc.pine.basic")
                Button("BRT") { Task { await run(brt: true) } }.accessibilityIdentifier("tc.pine.brt")
            }.disabled(running)
        }
        .padding(8)
        .onAppear {
            axis.register(rows.map(\.time), period: 1800)
            let candles = rows.compactMap { row -> Candle? in
                guard let date = axis.chartTime(for: row.time) else { return nil }
                return Candle(time: date, open: row.open, high: row.high, low: row.low,
                    close: row.close, volume: Double(row.volume))
            }
            model.setSeries(ChartSeries(candles: candles, interval: ChartInterval(seconds: 1800)), scroll: .liveEdge)
        }
    }
    private func run(brt: Bool) async {
        guard !running else { return }
        running = true
        status = "running"
        defer { running = false }
        do {
            guard let resources = Bundle.main.resourceURL else { throw PineRuntimeFailure(message: "resources missing") }
            let source: String
            if brt {
                source = try String(contentsOf: resources.appendingPathComponent("PineResources/uptrick-brt.pine"), encoding: .utf8)
            } else {
                source = """
                //@version=6
                indicator("Native projection", overlay=false)
                v=ta.ema(close,20)
                plot(v,title="EMA20",color=color.yellow)
                plot(close-v,title="Hist",style=plot.style_histogram,color=close>=v?color.red:color.green)
                """
            }
            let formula = FormulaDefinition(name: brt ? "BRT" : "Basic", source: source, overlay: brt)
            let market = PineChartSnapshot(symbol: "SHFE.rb2701", period: 1800, tick: 0.01, multiplier: 10, bars: rows)
            let request = try market.request(for: formula)
            let runtime = PineFormulaRuntime(assetDirectory: resources.appendingPathComponent("PineResources"))
            let frame = try await runtime.evaluate(request)
            let mapped = TradingChartPineOutput(formula: formula, frame: frame, rows: rows, axis: axis)
            model.indicators = [mapped]
            // Verify the exact computed sample values and physical timestamps
            // against the real Pine output, not against a second implementation.
            let title = brt ? "Band Center" : "EMA20"
            let sourcePoints = frame.entry(title)?.points ?? []
            let expected = Dictionary(sourcePoints.compactMap { p -> (Int64, Double)? in
                p.value.number.map { (p.timestampMS, $0) }
            }, uniquingKeysWith: { _, latest in latest })
            let rendered = model.output(for: mapped.id)
            let values = rendered?.legendValues.first(where: { $0.name == title })?.values ?? []
            let exact = !expected.isEmpty && values.count == expected.count && values.allSatisfy { v in
                guard let actual = axis.actualTime(for: v.time) else { return false }
                return expected[actual * 1000] == v.value
            }
            let realTime = request.bars.map(\.openTime) == rows.map { $0.time * 1000 }
            let segments = rendered?.segmentSeries.reduce(0) { $0 + $1.segments.count } ?? 0
            let hist = rendered?.histograms.flatMap(\.bars) ?? []
            let histogramExpected = Dictionary((frame.entry("Hist")?.points ?? []).compactMap { p -> (Int64, PinePlotFrame.Point)? in
                p.value.number == nil ? nil : (p.timestampMS, p)
            }, uniquingKeysWith: { _, latest in latest })
            let histogramExact = !histogramExpected.isEmpty && hist.count == histogramExpected.count && hist.allSatisfy { bar in
                guard let actual = axis.actualTime(for: bar.time), let p = histogramExpected[actual * 1000] else { return false }
                return p.value.number == bar.value && (p.color.flatMap { ChartColor(hex: $0) }) == bar.color
            }
            let signals = rendered?.signals.count ?? 0
            let colors = Set(rendered?.segmentSeries.compactMap { $0.style.color } ?? []).count
            let pending = mapped.unsupported.joined(separator: ",")
            status = "done exact=\(exact) realTime=\(realTime) missing=\(mapped.missingTimes.count) segments=\(segments) colors=\(colors) histExact=\(histogramExact) signals=\(signals) \(mapped.visualCounts) pending=\(pending)"
        } catch { status = "error: " + error.localizedDescription }
    }
}
