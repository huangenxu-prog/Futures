import SwiftUI

enum ChartEnginePreference {
    static let key = "qihui.chart.engine.v1"
    static let defaultValue = "vela"
    static func selected(_ stored: String) -> String {
        "vela" // Migrate every former comparison preference to the sole production engine.
    }
    static func usesNative(_ stored: String) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-tradingchart-detail-probe") { return true }
        #endif
        return false // former native option retained for DEBUG regression/rollback
    }
}

/// Shared detail entry; retains the same quote feed and contract identity.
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
    @Binding var showingIndicatorSettings: Bool
    @Binding var selectedCandleTime: Int64?
    var isReplay = false
    var onReplayApplied: ((MarketBar, Double) -> Void)? = nil
    var onVerticalSwipe: ((Int) -> Void)? = nil
    var onTradeSwipe: (() -> Void)? = nil
    var isInteractive = true
    var historyActive = true
    var immersiveControls: ImmersiveDetailControls? = nil
    var externalDrawingCommand: VelaDrawingCommand? = nil
    var externalSettings: Binding<ChartDisplaySettings>? = nil
    var hideClassicToolbar = false
    var pineLiveQuote: VelaPineLiveQuote? = nil
    @AppStorage(ChartEnginePreference.key) private var engine = ChartEnginePreference.defaultValue
    var body:some View {
        if !isReplay && ChartEnginePreference.usesNative(engine) {
            TradingChartDetailHost(backgroundStyle: backgroundStyle, symbol: symbol, period: period,
                bars: bars, feed: feed, feedKey: feedKey, priceTick: priceTick,
                contractMultiplier: contractMultiplier,
                showingIndicatorSettings: $showingIndicatorSettings,
                selectedCandleTime: $selectedCandleTime, isInteractive: isInteractive,
                historyActive: historyActive, immersive: immersiveControls != nil,
                externalSettings: externalSettings, onVerticalSwipe: onVerticalSwipe,
                externalDrawingCommand: externalDrawingCommand, hideClassicToolbar: hideClassicToolbar)
                .id(feedKey)
        } else {
            vela.id(isReplay ? "vela" : ChartEnginePreference.selected(engine))
        }
    }
    private var vela: some View {
        VelaChartHost(backgroundStyle:backgroundStyle,symbol:symbol,period:period,bars:bars,feed:feed,
            feedKey:feedKey,priceTick:priceTick,contractMultiplier:contractMultiplier,
            showingIndicatorSettings:$showingIndicatorSettings,selectedCandleTime:$selectedCandleTime,
            isReplay:isReplay,onReplayApplied:onReplayApplied,onVerticalSwipe:onVerticalSwipe,onTradeSwipe:onTradeSwipe,isInteractive:isInteractive,immersiveControls: immersiveControls,externalDrawingCommand: externalDrawingCommand, externalSettings: externalSettings, renderer: isReplay ? "vela" : ChartEnginePreference.selected(engine), hideClassicToolbar: hideClassicToolbar, pineLiveQuote: pineLiveQuote)
    }
}

enum QihuiToolbarTint {
    static func color(main:Bool,active:Bool)->Color {
        active ? MarketPalette.accent : MarketPalette.muted
    }
}


enum ContractPageSwipe {
    static func direction(_ translation: CGPoint) -> Int? {
        // Keep the 100pt minimum; allow natural diagonal thumb swipes.
        // Horizontal and ambiguous diagonal pans remain chart gestures.
        guard abs(translation.y) >= 100, abs(translation.y) >= 1.6 * abs(translation.x) else { return nil }
        return translation.y < 0 ? 1 : -1
    }
}
