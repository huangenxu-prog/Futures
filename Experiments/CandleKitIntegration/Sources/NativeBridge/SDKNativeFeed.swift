import Foundation
import Combine
import CandleKitCore

/// The existing 3.0 feed is the only live data source. This is the display array
/// required by CandleKit's documented Live data / Loading history API:
/// https://github.com/LalanaChami/CandleKit/blob/834f5618578757da9095c6ed11bb91e20476cb4e/README.md#live-data
/// No secondary market cache, price synthesis, viewport or gesture logic.
@MainActor
final class SDKNativeFeed: ObservableObject {
    @Published private(set) var candles: [Candle] = []
    private let owner = UUID()
    private var feed: DirectChartFeed<[MarketBar]>?
    private(set) var key: String?

    func attach(_ source: DirectChartFeed<[MarketBar]>, key: String, fallback: [MarketBar]) {
        detach()
        if self.key != key {
            self.key = key
            candles = []
        }
        feed = source
        source.attach(key: key, owner: owner, fallback: fallback,
                      receiveTail: { [weak self] rows in
            guard let self, self.key == key else { return }
            if let last = rows.last, self.candles.last?.time == Date(timeIntervalSince1970: Double(last.time)) {
                self.candles[self.candles.count - 1] = Candle(sdkBar: last)
            } else {
                self.accept(rows)
            }
        }, receive: { [weak self] rows in
            guard let self, self.key == key else { return }
            self.accept(rows)
        })
    }

    func detach() {
        feed?.detach(owner: owner)
        feed = nil
    }

    // The existing transport validates identity, chronological order and OHLCV.
    // A rolling SDK snapshot is authoritative for its range. Keep the previously
    // displayed prefix only when its timestamp overlaps the current snapshot.
    // The chart owns all view anchoring for append, prepend and replacement.
    private func accept(_ rows: [MarketBar]) {
        guard let first = rows.first else { candles = []; return }
        let firstTime = Date(timeIntervalSince1970: Double(first.time))
        let incoming = rows.map(Candle.init(sdkBar:))
        if let previous = candles.last, let newest = incoming.last, newest.time < previous.time {
            return
        }
        if let start = candles.firstIndex(where: { $0.time == firstTime }) {
            candles.replaceSubrange(start..., with: incoming)
        } else {
            candles = incoming
        }
    }

    /// Only a validated exclusive page returned by the existing market service
    /// may enter this method. Identity and boundary protect asynchronous results.
    @discardableResult
    func prepend(_ page: [MarketBar], key: String, before: Int64) -> Bool {
        guard feed != nil, self.key == key,
              candles.first?.time == Date(timeIntervalSince1970: Double(before)),
              let last = page.last, last.time < before else { return false }
        candles.insert(contentsOf: page.map(Candle.init(sdkBar:)), at: 0)
        return true
    }
}
