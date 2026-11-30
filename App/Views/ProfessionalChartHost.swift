import SwiftUI

/// Select exactly one chart host, retaining the same quote feed and contract identity.
@available(iOS 17.0, *)
struct ProfessionalChartHost: View {
    var backgroundStyle = MarketBackgroundStyle()
    let symbol: String
    let period: Int
    let bars: [MarketBar]
    let feed: DirectChartFeed<[MarketBar]>
    let feedKey: String
    let priceTick: Double?
    var contractMultiplier: Double? = nil
    var previousSettlement: Double? = nil
    @Binding var showingIndicatorSettings: Bool
    @Binding var selectedCandleTime: Int64?
    var isReplay = false
    var onReplayApplied: ((MarketBar, Double) -> Void)? = nil
    var onVerticalSwipe: ((Int) -> Void)? = nil
    var isInteractive = true
    @AppStorage(QihuiChartEngine.storageKey) private var engineRaw=QihuiChartEngine.initial.rawValue
    var body:some View {
        if isReplay || QihuiChartEngine.resolve(engineRaw) == .tradingChart {
            TradingChartHost(backgroundStyle:backgroundStyle,symbol:symbol,period:period,bars:bars,feed:feed,feedKey:feedKey,priceTick:priceTick,contractMultiplier:contractMultiplier,previousSettlement:previousSettlement,showingIndicatorSettings:$showingIndicatorSettings,selectedCandleTime:$selectedCandleTime,isReplay:isReplay,onReplayApplied:onReplayApplied,onVerticalSwipe:onVerticalSwipe,isInteractive:isInteractive)
        } else {
            CandleKitChartHost(backgroundStyle:backgroundStyle,symbol:symbol,period:period,bars:bars,feed:feed,feedKey:feedKey,priceTick:priceTick,contractMultiplier:contractMultiplier,previousSettlement:previousSettlement,showingIndicatorSettings:$showingIndicatorSettings,selectedCandleTime:$selectedCandleTime,isReplay:isReplay,onReplayApplied:onReplayApplied,onVerticalSwipe:onVerticalSwipe,isInteractive:isInteractive)
        }
    }
}

enum QihuiToolbarTint {
    static func color(main:Bool,active:Bool)->Color {
        QihuiNativeChartSurface.color(main ? (active ? "#B5A17A":"#786D57") : (active ? "#83A9C7":"#536778"))
    }
}
