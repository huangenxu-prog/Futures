import SwiftUI
import CandleKit
import CandleKitCore

@main
struct CandleKitPilotApp: App {
    var body: some Scene {
        WindowGroup {
            if ProcessInfo.processInfo.arguments.contains("-price-axis-fixture") {
                PriceAxisFixture()
            } else {
                NativeFeedFixture()
            }
        }
    }
}

/// Simulator-only driver. The production DirectChartFeed is reused verbatim;
/// OHLCV here is deterministic test data, never a live market claim.
@MainActor
private struct NativeFeedFixture: View {
    @StateObject private var native = SDKNativeFeed()
    @State private var feed = DirectChartFeed<[MarketBar]>()
    @State private var chart = CandleChartState()
    @State private var end = 199
    @State private var viewportProbe = ""
    @State private var drawingTool: DrawingTool?
    @State private var drawings: [Drawing] = []
    @State private var started = false
    @State private var settings = ChartDisplaySettings.load()
    private let key = "SHFE.rb2701:300"

    private func bar(_ index: Int, close: Double? = nil) -> MarketBar {
        let p = 3200 + Double(index % 30)
        return MarketBar(time: 1_700_000_000 + Int64(index) * 300,
                         open: p, high: p+10, low: p-10,
                         close: close ?? p+2, preSettlement: nil, volume: 10)
    }
    private var snapshot: [MarketBar] { (end-199...end).map { bar($0) } }

    private func swiftColor(_ hex: String) -> Color {
        guard let color = FormulaLineColor(hex: hex) else { return .secondary }
        return Color(red: color.red, green: color.green, blue: color.blue, opacity: color.opacity)
    }
    private var selection: NativeStudySelection {
        NativeStudySelection(settings: settings, mode: "dark")
    }
    var body: some View {
        let selection = self.selection
        VStack {
            Text("官方 CandleKit 实时接口验证")
            CandlestickChart(native.candles, state: chart)
                .candleChartStyle(CandleChartStyle(upColor: .red, downColor: .green, hollowUpCandles: true))
                .indicators(selection.studies.map { study in
                    ChartIndicator(study.indicator, colors: study.colors.map(swiftColor))
                })
                .volumeVisible(selection.volumeVisible)
                .volumeProfile(selection.profile.map {
                    VolumeProfileStyle(bucketCount: $0.bucketCount,
                        maximumWidthShare: $0.maximumWidthShare,
                        valueAreaShare: $0.valueAreaShare,
                        showsPointOfControl: $0.showsPointOfControl)
                })
                .priceFractionDigits(0)
                .drawings($drawings)
                .drawingTool($drawingTool)
                .onReachOldestCandle { history() }
                .frame(maxHeight: .infinity)
            Text(verbatim: "count=\(native.candles.count) last=\(Int(native.candles.last?.close ?? 0))")
                .accessibilityIdentifier("pilot.count")
            Text(viewportProbe).accessibilityIdentifier("pilot.viewport")
            HStack {
                Button("历史定位") {
                    _ = chart.scroll(to: Date(timeIntervalSince1970: Double(bar(130).time)))
                }.accessibilityIdentifier("pilot.anchor")
                Button("末根") {
                    var rows = snapshot
                    rows[rows.count-1] = bar(end, close: bar(end).open+8)
                    feed.publish(key: key, snapshot: rows, tailOnly: true)
                }.accessibilityIdentifier("pilot.tail")
                Button("新根") {
                    end += 1
                    feed.publish(key: key, snapshot: snapshot)
                }.accessibilityIdentifier("pilot.rollover")
                Button("历史") { history() }.accessibilityIdentifier("pilot.history")
            }.font(.caption)
            HStack {
                Button("缩小") { chart.setVisibleCandleCount(chart.visibleCandleCount + 15) }
                    .accessibilityIdentifier("pilot.zoomOut")
                Button("检查") {
                    if let range = chart.visibleDateRange {
                        viewportProbe = "\(Int64(range.lowerBound.timeIntervalSince1970)):\(Int64(range.upperBound.timeIntervalSince1970)):\(chart.visibleCandleCount)"
                    }
                }.accessibilityIdentifier("pilot.probe")
            }.font(.caption)
        }
        .padding()
        .onAppear {
            if !started {
                started = true
                feed.publish(key: key, snapshot: snapshot)
            }
            native.attach(feed, key: key, fallback: snapshot)
        }
        .onDisappear { native.detach() }
    }

    private func history() {
        guard let first = native.candles.first else { return }
        let before = Int64(first.time.timeIntervalSince1970)
        let index = Int((before-1_700_000_000)/300)
        _ = native.prepend((index-50..<index).map { bar($0) }, key: key, before: before)
    }
}
