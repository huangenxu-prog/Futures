import SwiftUI
import TradingChart

@main
struct TradingChartPilotApp: App {
    var body: some Scene {
        WindowGroup {
            if ProcessInfo.processInfo.arguments.contains("-tradingchart-pine") {
                TradingChartPineFixture()
            } else {
                TradingChartFixture()
            }
        }
    }
}

/// Deterministic synthetic bars with session gaps, not historical exchange quotations.
@MainActor
struct TradingChartFixture: View {
    @State private var axis = TradingSessionAxis()
    @State private var feed = DirectChartFeed<[MarketBar]>()
    @State private var owner = UUID()
    @State private var model: TradingChartModel = {
        var config = TradingChartConfiguration()
        config.viewport.candleVisibleBars = 52
        config.viewport.minVisibleBars = 5
        config.viewport.trailingPaddingBars = 0.7
        config.viewport.maxTrailingPaddingFraction = 0.04
        config.showsPriceBadge = false
        config.showsCurrentPriceLine = true
        config.showsLegend = true
        config.isDrawingEnabled = true
        config.isCrosshairEnabled = true
        config.isZoomEnabled = true
        let m = TradingChartModel(style: .candles, configuration: config)
        m.indicators = [MACD()]
        return m
    }()
    @State private var report = "pending"
    @State private var initialized = false
    @State private var narrow = false
    private let step = 900
    private let key = "synthetic:900"

    private func row(_ i: Int) -> MarketBar {
        let epoch = Int64(1_800_000_000)
        let timestamp = epoch + Int64(i) * 900 + Int64(i / 12) * 3600 + Int64(i / 60) * 86400
        let centers = [5390.0, 5250, 5140, 5310, 5180]
        let p = centers[min(4, max(0, i / 60))] + Double(i % 13)
        let close = p + (i.isMultiple(of: 2) ? 4.0 : -4.0)
        return MarketBar(time: timestamp, open: p, high: max(p, close) + 7,
            low: min(p, close) - 5, close: close, preSettlement: nil, volume: 100)
    }
    private func candle(_ row: MarketBar) -> Candle {
        Candle(time: axis.chartTime(for: row.time)!, open: row.open, high: row.high,
            low: row.low, close: row.close, volume: Double(row.volume))
    }
    private var theme: TradingChartTheme {
        var value = TradingChartTheme.standard
        value.candleBullish = .red
        value.candleBearish = .green
        value.hollowRisingCandles = true
        value.candleBodyWidthFactor = 0.75
        value.candleCornerRadius = 0
        return value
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
                .tradingChartStrings(TradingChartStrings.localized(for: Locale(identifier: "zh-Hans")))
                .padding(.horizontal, narrow ? 42 : 0)
                .frame(maxHeight: .infinity)
            Text(verbatim: "count=\(model.series.count)").accessibilityIdentifier("tc.count")
            Text(verbatim: report).font(.caption2).accessibilityIdentifier("tc.report")
            Button("Resize") { narrow.toggle() }.accessibilityIdentifier("tc.resize")
            HStack {
                Button("Zoom") { model.zoom(by: 0.4, anchor: .liveEdge) }.accessibilityIdentifier("tc.zoom")
                Button("Older") {
                    if let date = axis.chartTime(for: row(105).time) { model.scrollPosition = date }
                }.accessibilityIdentifier("tc.older")
                Button("Latest") { model.scrollToLiveEdge() }.accessibilityIdentifier("tc.latest")
                Button("Prepend") {
                    let rows = (0..<60).map(row)
                    axis.register(rows.map(\.time), period: step)
                    model.prependHistory(ChartSeries(candles: rows.map(candle), interval: ChartInterval(seconds: 900)))
                }.accessibilityIdentifier("tc.prepend")
                Button("Probe") { inspect() }.accessibilityIdentifier("tc.probe")
            }.font(.caption)
        }
        .padding(8)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            let rows = (60..<300).map(row)
            feed.attach(key: key, owner: owner, fallback: rows) { incoming in
                axis.register(incoming.map(\.time), period: step)
                model.setSeries(ChartSeries(candles: incoming.map(candle), interval: ChartInterval(seconds: 900)), scroll: .liveEdge)
            }
        }
        .onDisappear { feed.detach(owner: owner) }
    }
    private func inspect() {
        let all = model.series.candles ?? []
        let slots = zip(all, all.dropFirst()).allSatisfy { pair in
            pair.1.time.timeIntervalSince(pair.0.time) == Double(step)
        }
        let reversible = all.allSatisfy { c in
            guard let real = axis.actualTime(for: c.time) else { return false }
            return axis.chartTime(for: real) == c.time
        }
        let window = model.visibleTimeRange
        let visible = all.filter { window.contains($0.time) }
        guard let high = visible.map(\.high).max(), let low = visible.map(\.low).min(),
              let end = model.series.lastTime else {
            report = "pending"
            return
        }
        // Public core-domain calculation; UI screenshots are separate evidence.
        let domain = ViewportMath.yDomain(series: model.series, style: .candles,
            visibleRange: window, currentPrice: nil, xDomainUpperBound: end,
            additionalRanges: [], configuration: model.configuration.viewport)
        let covered = domain.lowerBound <= low && domain.upperBound >= high
        report = "slots=\(slots) reversible=\(reversible) covered=\(covered) n=\(visible.count) low=\(low) high=\(high) anchor=\(Int64(window.lowerBound.timeIntervalSince1970))"
    }
}
