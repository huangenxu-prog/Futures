#if DEBUG
import SwiftUI

/// A three-row market with offline chart history for the simulator UI suite.
struct DetailPagerFixture: View {
    @StateObject private var favorites = Favorites()
    private static let catalog = FuturesInstrument.catalog.filter { ["DCE.m", "CZCE.SR", "SHFE.au"].contains($0.id) }
    @State private var quotes = Self.marketQuotes(tick: 0)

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

    private static func marketQuotes(tick: Int) -> [String: MarketDataService.MainContract] {
        Dictionary(uniqueKeysWithValues: Self.catalog.enumerated().map { index, item in
            let code = item.id + "2701"
            let price = 3000.0 + Double(tick == 0 ? 0 : (tick * (index + 1)) % 31)
            return (item.id, MarketDataService.MainContract(code: code, month: "2701",
                last: price, settlement: 2990, bid: price - 1, ask: price + 1, volume: 100 + Double(tick * (index + 1)), interest: nil,
                previousInterest: nil, bidVolume: nil, askVolume: nil, time: nil))
        })
    }

    var body: some View {
        LightMarketView()
            .environment(\.futuresCatalog, Self.catalog)
            .environment(\.mainContracts, quotes)
            .environmentObject(favorites)
            .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-test-light") ? .light : .dark)
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-home-menu-refresh-probe") else { return }
                var tick = 0
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard !Task.isCancelled else { return }
                    tick = tick % 30 + 1
                    quotes = Self.marketQuotes(tick: tick)
                }
            }
    }
}
// Independent system-navigation control. No QihuiPageStack, Vela,
// navigation delegate overrides, gesture modifiers or trading session.
struct NativeNavigationControlFixture: View {
    var body: some View {
        NavigationStack {
            NavigationLink("Native control: trade") {
                Form {
                    NavigationLink("Native control: settings") {
                        Form {
                            Text("Native control: destination")
                        }
                        .navigationTitle("Native settings")
                        .navigationBarTitleDisplayMode(.inline)
                    }
                }
                .navigationTitle("Native trade")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
            }
            .navigationTitle("Native home")
            .toolbar(ProcessInfo.processInfo.arguments.contains("-native-control-hidden-root") ? .hidden : .visible, for: .navigationBar)
        }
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
