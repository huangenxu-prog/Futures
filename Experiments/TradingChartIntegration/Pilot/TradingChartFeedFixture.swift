import SwiftUI
import TradingChart

/// Test the real current DirectChartFeed contract, native update/prepend, and
/// exceptional internal-gap remapping. All prices here are synthetic.
@MainActor
struct TradingChartFeedFixture: View {
    @StateObject private var native = TradingChartFeedBinding(model: TradingChartModel(style: .candles))
    @State private var feed = DirectChartFeed<[MarketBar]>()
    @State private var report = "pending"
    @State private var started = false
    private let key = "synthetic:900"

    private func row(_ i: Int, change: Double = 0) -> MarketBar {
        let time = Int64(1_800_000_000) + Int64(i) * 900 + Int64(i / 12) * 3600
        let p = 5200 + Double(i % 31)
        let close = p + change
        return MarketBar(time: time, open: p, high: max(p, close) + 2,
            low: min(p, close) - 2, close: close, preSettlement: nil, volume: Int64(100+i))
    }
    private func initial() -> [MarketBar] {
        (50..<250).filter { $0 != 130 }.map { row($0) }
    }
    var body: some View {
        VStack {
            TradingChartView(model: native.model)
                .frame(maxHeight: .infinity)
            Text(verbatim: report).font(.caption2).accessibilityIdentifier("tc.feed.report")
            Button("Exercise feed lifecycle") { exercise() }.accessibilityIdentifier("tc.feed.exercise")
        }
        .padding(8)
        .onAppear {
            guard !started else { return }
            started = true
            native.attach(feed, key: key, period: 900, fallback: initial())
        }
        .onDisappear { native.detach() }
    }
    private func exercise() {
        let m = native.model
        let initialOK = native.rows.count == 199 && m.series.count == 199
        let oldFirst = native.axis.chartTime(for: row(50).time)
        let tail = initial().dropLast() + [row(249, change: 7)]
        feed.publish(key: key, snapshot: Array(tail), tailOnly: true)
        let tailOK = m.series.candles?.last?.close == row(249, change: 7).close &&
            native.rows.last == row(249, change: 7) && m.series.count == 199
        let prependOK = native.prepend((0..<50).map { row($0) }, key: key, before: row(50).time) &&
            native.rows.count == 249 && m.series.count == 249 &&
            native.axis.chartTime(for: row(50).time) == oldFirst
        feed.publish(key: key, snapshot: Array(tail) + [row(250)])
        let appendOK = native.rows.count == 250 && m.series.count == 250 &&
            native.rows.last?.time == row(250).time
        guard let anchor = native.axis.chartTime(for: row(85).time),
              let a = native.axis.chartTime(for: row(90).time),
              let b = native.axis.chartTime(for: row(150).time) else {
            report = "missing anchors"; return
        }
        m.scrollPosition = anchor
        let before = native.axis.nearestActual(for: m.scrollPosition)
        m.drawings = [ChartDrawing(kind: .trendLine, anchors: [
            ChartAnchor(time: a, price: 5200), ChartAnchor(time: b, price: 5210)
        ])]
        let originalID = m.drawings.first?.id
        feed.publish(key: key, snapshot: (50...250).map { row($0) })
        let drawing = m.drawings.first
        let moved = native.axis.chartTime(for: row(90).time) != a
        let drawingOK = drawing?.id == originalID && drawing?.anchors.count == 2 &&
            drawing?.anchors.first.flatMap { native.axis.actualTime(for: $0.time) } == row(90).time &&
            drawing?.anchors.last.flatMap { native.axis.actualTime(for: $0.time) } == row(150).time &&
            drawing?.anchors.first?.price == 5200 && drawing?.anchors.last?.price == 5210
        let scrollOK = before == native.axis.nearestActual(for: m.scrollPosition)
        let actualOK = native.rows.count == 251 && m.series.count == 251 &&
            zip(native.rows, m.series.candles ?? []).allSatisfy { pair in
                native.axis.actualTime(for: pair.1.time) == pair.0.time &&
                pair.1.open == pair.0.open && pair.1.high == pair.0.high &&
                pair.1.low == pair.0.low && pair.1.close == pair.0.close
            }
        // Detached owners cannot receive late publications.
        native.detach()
        feed.publish(key: key, snapshot: [row(251)])
        let detachOK = native.rows.count == 251
        report = "initial=\(initialOK) tail=\(tailOK) prepend=\(prependOK) append=\(appendOK) moved=\(moved) drawing=\(drawingOK) scroll=\(scrollOK) actual=\(actualOK) detach=\(detachOK)"
    }
}
