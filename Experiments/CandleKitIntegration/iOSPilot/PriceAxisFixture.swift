import SwiftUI
import CandleKit
import CandleKitCore

/// Synthetic stress fixture: steep, discontinuous price ranges, NOT actual SR2705 market data.
/// Compare the identical candles passed directly and through the production SDK feed adapter.
@MainActor
struct PriceAxisFixture: View {
    @StateObject private var native = SDKNativeFeed()
    @State private var feed = DirectChartFeed<[MarketBar]>()
    @State private var chart = CandleChartState()
    @State private var report = "pending"
    private let direct = ProcessInfo.processInfo.arguments.contains("-price-axis-direct")
    private let key = "synthetic:900"
    private let rows: [MarketBar] = (0..<360).map { i in
        let center: Double
        switch i {
        case 0..<80: center = 5390
        case 80..<160: center = 5250
        case 160..<240: center = 5140
        case 240..<300: center = 5310
        default: center = 5180
        }
        let open = center + Double(i % 19 - 9)
        let close = open + (i.isMultiple(of: 2) ? 4.0 : -4.0)
        return MarketBar(time: 1_700_000_000 + Int64(i) * 900, open: open,
            high: max(open, close) + Double(i % 7 + 2),
            low: min(open, close) - Double(i % 5 + 2), close: close,
            preSettlement: nil, volume: 100)
    }
    private var candles: [Candle] {
        direct ? rows.map { bar in
            Candle(time: Date(timeIntervalSince1970: Double(bar.time)), open: bar.open,
                high: bar.high, low: bar.low, close: bar.close, volume: Double(bar.volume))
        } : native.candles
    }

    var body: some View {
        VStack(spacing: 4) {
            CandlestickChart(candles, state: chart)
                .candleChartStyle(CandleChartStyle(upColor: .red, downColor: .cyan, hollowUpCandles: true))
                .volumeVisible(false)
                .priceFractionDigits(0)
                .frame(maxHeight: .infinity)
                .overlay(alignment: .center) {
                    Color.clear.frame(width: 120, height: 140)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("axis.plot")
                        .allowsHitTesting(false)
                }
            Text(verbatim: "count=\(candles.count)").accessibilityIdentifier("axis.count")
            Text(verbatim: report).font(.caption2).accessibilityIdentifier("axis.report")
            HStack {
                Button("Zoom") { chart.setVisibleCandleCount(150) }.accessibilityIdentifier("axis.zoom")
                Button("Older") {
                    _ = chart.scroll(to: Date(timeIntervalSince1970: Double(rows[110].time)))
                }.accessibilityIdentifier("axis.older")
                Button("Latest") { chart.scrollToLatest() }.accessibilityIdentifier("axis.latest")
            }
            HStack {
                Button("Manual") { chart.setManualPriceRange(5170...5190) }.accessibilityIdentifier("axis.manual")
                Button("Auto") { chart.resetPriceScale() }.accessibilityIdentifier("axis.auto")
                Button("Probe") { inspect() }.accessibilityIdentifier("axis.probe")
            }
        }
        .padding(8)
        .onAppear {
            if !direct {
                feed.publish(key: key, snapshot: rows)
                native.attach(feed, key: key, fallback: rows)
            }
        }
        .onDisappear { native.detach() }
    }

    private func inspect() {
        guard let dates = chart.visibleDateRange, let scale = chart.currentPriceRange else {
            report = "pending"
            return
        }
        let visible = candles.filter { dates.contains($0.time) }
        guard let low = visible.map(\.low).min(), let high = visible.map(\.high).max() else {
            report = "pending"
            return
        }
        let covered = scale.lowerBound <= low && scale.upperBound >= high
        let padded = scale.lowerBound < low && scale.upperBound > high
        let mode = chart.priceScaleMode == .automatic ? "auto" : "manual"
        report = "mode=\(mode) covered=\(covered) padded=\(padded) n=\(visible.count) low=\(low) high=\(high) axis=\(scale.lowerBound)...\(scale.upperBound)"
    }
}
