#if DEBUG
import SwiftUI

/// A three-row market with offline chart history for the simulator UI suite.
struct DetailPagerFixture: View {
    @StateObject private var favorites = Favorites()
    private static let catalog = FuturesInstrument.catalog.filter { ["DCE.m", "CZCE.SR", "SHFE.au"].contains($0.id) }
    private let quotes: [String: MarketDataService.MainContract]

    static func candles(period: Int, count: Int) -> [MarketBar] {
        (0..<count).map { i in
            let price = 3000 + Double(i % 37)
            return MarketBar(time: 1_735_700_400 + Int64(i * period), open: price, high: price + 4,
                             low: price - 2, close: price + 2, preSettlement: nil, volume: Int64(100 + i))
        }
    }

    static func delivery(product: String, month: String, price: Double,
                         stamp: String = "2026-12-08 10:00:01") -> MarketDataService.ContractQuote {
        .init(code: product + month, month: month, last: price, settlement: 3000,
              bid: price-1, ask: price+1, volume: 100, interest: 200, priceTick: 1,
              volumeMultiple: 10, bidVolume: 3, askVolume: 4, time: stamp)
    }

    init() {
        quotes = Dictionary(uniqueKeysWithValues: Self.catalog.map { item in
            let code = item.id + "2701"
            return (item.id, MarketDataService.MainContract(code: code, month: "2701",
                last: 3000, settlement: 2990, bid: 2999, ask: 3001, volume: 100, interest: nil,
                previousInterest: nil, bidVolume: nil, askVolume: nil, time: nil))
        })
    }

    var body: some View {
        LightMarketView()
            .environment(\.futuresCatalog, Self.catalog)
            .environment(\.mainContracts, quotes)
            .environmentObject(favorites)
            .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-test-light") ? .light : .dark)
    }
}
actor PinnedQuoteTestFeed {
    static let shared = PinnedQuoteTestFeed()
    private var attempts: [String: Int] = [:]
    func next(_ symbol: String) -> Int {
        attempts[symbol, default: 0] += 1
        return attempts[symbol]!
    }
}
#endif
