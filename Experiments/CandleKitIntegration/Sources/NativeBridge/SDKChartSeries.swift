import Foundation
import CandleKitCore

/// A single presentation array for the selected native chart. SDK snapshots
/// are authoritative over their actual range; previously displayed history is
/// retained only across exact timestamp overlap. No time synthesis, candle
/// calculation, secondary quote cache, or viewport/gesture implementation.
struct SDKChartSeries: Sendable {
    private(set) var candles: [Candle] = []

    mutating func replaceSource(_ snapshot: [MarketBar]) {
        candles = snapshot.map(Candle.init(sdkBar:))
    }

    /// The 3.0 transport publishes an ordered, validated full snapshot for
    /// rollover and corrections. Preserve only the already displayed prefix
    /// outside its range, so CandleKit's official SeriesChange sees an append
    /// rather than a replacement when the SDK rolling window drops a bar.
    /// No overlap => no proven continuity; use the SDK snapshot as received.
    mutating func acceptSnapshot(_ snapshot: [MarketBar]) {
        guard let first = snapshot.first else { candles = []; return }
        let firstTime = Date(timeIntervalSince1970: Double(first.time))
        let incoming = snapshot.map(Candle.init(sdkBar:))
        // The parent already rejects stale live frames. Do not mutate a chart
        // for an older full frame if this adapter is invoked independently.
        if let old = candles.last, let last = incoming.last, last.time < old.time { return }
        if let overlap = candles.firstIndex(where: { $0.time == firstTime }) {
            candles.replaceSubrange(overlap..., with: incoming)
        } else {
            candles = incoming
        }
    }

    /// Current DirectChartFeed.receiveTail is only an explicit same-timestamp
    /// authoritative delta; a mismatched identity requires a full baseline.
    @discardableResult
    mutating func acceptTail(_ bar: MarketBar) -> Bool {
        let candle = Candle(sdkBar: bar)
        guard candles.last?.time == candle.time else { return false }
        candles[candles.count - 1] = candle
        return true
    }

    /// MarketDataService verifies returned identity, exclusive upper bound,
    /// order and OHLCV. The caller captures source key and requested boundary.
    /// A response for a replaced chart or already extended boundary is ignored.
    @discardableResult
    mutating func prependHistory(_ page: [MarketBar], before: Int64) -> Bool {
        let boundary = Date(timeIntervalSince1970: Double(before))
        guard candles.first?.time == boundary, let last = page.last,
              last.time < before else { return false }
        candles.insert(contentsOf: page.map(Candle.init(sdkBar:)), at: 0)
        return true
    }
}
