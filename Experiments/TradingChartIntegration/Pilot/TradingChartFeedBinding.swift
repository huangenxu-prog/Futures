import Foundation
import Combine
import TradingChart

/// One display window with original SDK timestamps for PineTS and the native
/// TradingChart series. DirectChartFeed remains the only live data publisher.
@MainActor
final class TradingChartFeedBinding: ObservableObject {
    @Published private(set) var rows: [MarketBar] = []
    private(set) var axis = TradingSessionAxis()
    private(set) var key: String?
    let model: TradingChartModel
    private var period = 0
    private var feed: DirectChartFeed<[MarketBar]>?
    private let owner = UUID()

    init(model: TradingChartModel) {
        self.model = model
        var configuration = model.configuration
        configuration.maxLiveBarCount = nil
        model.configuration = configuration
    }
    func attach(_ source: DirectChartFeed<[MarketBar]>, key: String, period: Int, fallback: [MarketBar]) {
        detach()
        guard period > 0 else { return }
        if self.key != key || self.period != period {
            self.key = key
            self.period = period
            axis = TradingSessionAxis()
            rows = []
            model.crosshairTime = nil
            model.drawings = []
            model.setSeries(ChartSeries(candles: [], interval: interval), scroll: .liveEdge)
        }
        feed = source
        source.attach(key: key, owner: owner, fallback: fallback,
            receiveTail: { [weak self] incoming in
                guard let self, self.key == key, self.period == period else { return }
                self.acceptTail(incoming)
            }, receive: { [weak self] incoming in
                guard let self, self.key == key, self.period == period else { return }
                self.accept(incoming)
            })
    }

    func detach() {
        feed?.detach(owner: owner)
        feed = nil
    }
    private var interval: ChartInterval { ChartInterval(seconds: Double(period)) }

    private func valid(_ bar: MarketBar) -> Bool {
        bar.time > 0 && bar.time < Int64.max / 1000 &&
        [bar.open, bar.high, bar.low, bar.close].allSatisfy(\.isFinite) &&
        bar.high >= max(bar.open, bar.close) && bar.low <= min(bar.open, bar.close) &&
        bar.volume >= 0
    }
    private func valid(_ input: [MarketBar]) -> Bool {
        input.allSatisfy { valid($0) } &&
        zip(input, input.dropFirst()).allSatisfy { $0.0.time < $0.1.time }
    }
    private func candle(_ bar: MarketBar, axis: TradingSessionAxis) -> Candle? {
        guard let date = axis.chartTime(for: bar.time) else { return nil }
        return Candle(time: date, open: bar.open, high: bar.high, low: bar.low,
            close: bar.close, volume: Double(bar.volume), openInterest: bar.openInterest,
            closeInterest: bar.closeInterest)
    }
    private func acceptTail(_ incoming: [MarketBar]) {
        guard let last = incoming.last, valid(last) else { return }
        guard rows.last?.time == last.time, let c = candle(last, axis: axis) else {
            accept(incoming)
            return
        }
        guard rows.last != last else { return }
        guard model.update(c, interval: interval) != .ignored else { accept(incoming); return }
        model.currentPrice = last.close
        rows[rows.count - 1] = last
    }
    private func accept(_ incoming: [MarketBar]) {
        guard !incoming.isEmpty, valid(incoming), let first = incoming.first,
              let last = incoming.last else { return }
        if let old = rows.last, last.time < old.time { return }
        let overlaps = rows.first.map { $0.time <= last.time } == true &&
                       rows.last.map { first.time <= $0.time } == true
        let desired = overlaps ? Array(rows.prefix { $0.time < first.time }) + incoming : incoming
        guard desired != rows else { return }
        let oldAxis = axis
        var next = overlaps ? axis : TradingSessionAxis()
        // If authoritative replacement removes a slot, rebuild rather than
        // leave an artificial gap in the display timeline.
        let desiredTimes = Set(desired.map(\.time))
        if !rows.isEmpty && overlaps && rows.contains(where: { !desiredTimes.contains($0.time) }) {
            next = TradingSessionAxis()
        }
        next.register(desired.map(\.time), period: period)
        let candles = desired.compactMap { candle($0, axis: next) }
        guard candles.count == desired.count else { return }
        let moved = overlaps && rows.contains { row in
            desiredTimes.contains(row.time) && oldAxis.chartTime(for: row.time) != next.chartTime(for: row.time)
        }
        let oldScroll = model.scrollPosition
        let oldCrosshair = model.crosshairTime
        let wasAtLiveEdge = model.isAtLiveEdge
        let oldDrawings = model.drawings
        func remap(_ date: Date) -> Date? {
            guard let real = oldAxis.nearestActual(for: date),
                  let oldSlot = oldAxis.chartTime(for: real),
                  let newSlot = next.chartTime(for: real) else { return nil }
            return newSlot.addingTimeInterval(date.timeIntervalSince(oldSlot))
        }
        // Existing Pine outputs carry old virtual coordinates. Drop only those
        // outputs on remapping; the host must reproject the next real snapshot.
        if moved || !overlaps {
            model.indicators = model.indicators.filter { !($0 is TradingChartPineOutput) }
        }
        axis = next
        let series = ChartSeries(candles: candles, interval: interval)
        if moved {
            model.setSeries(series, scroll: wasAtLiveEdge ? .liveEdge : .preserve)
            if !wasAtLiveEdge, let date = remap(oldScroll) { model.scrollPosition = date }
            model.crosshairTime = oldCrosshair.flatMap(remap)
            model.drawings = oldDrawings.compactMap { drawing in
                var copy = drawing
                let anchors = drawing.anchors.compactMap { anchor -> ChartAnchor? in
                    remap(anchor.time).map { ChartAnchor(time: $0, price: anchor.price) }
                }
                guard anchors.count == drawing.anchors.count else { return nil }
                copy.anchors = anchors
                return copy
            }
        } else if !overlaps {
            model.crosshairTime = nil
            model.drawings = []
            model.setSeries(series, scroll: .liveEdge)
        } else {
            model.setSeries(series, scroll: .automatic)
        }
        model.currentPrice = desired.last?.close
        rows = desired
    }

    @discardableResult
    func prepend(_ older: [MarketBar], key: String, before: Int64) -> Bool {
        guard feed != nil, self.key == key, rows.first?.time == before,
              !older.isEmpty, valid(older), let last = older.last, last.time < before else { return false }
        var next = axis
        next.register(older.map(\.time), period: period)
        let candles = older.compactMap { candle($0, axis: next) }
        guard candles.count == older.count else { return false }
        axis = next
        model.prependHistory(ChartSeries(candles: candles, interval: interval))
        rows.insert(contentsOf: older, at: 0)
        return true
    }
}
