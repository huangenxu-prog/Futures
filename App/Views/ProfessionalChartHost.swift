import SwiftUI

enum ChartEnginePreference {
    static let key = "qihui.chart.engine.v1"
    static let defaultValue = "vela"
    static func usesNative(_ stored: String) -> Bool {
        #if DEBUG
        return stored == "candlekit" || ProcessInfo.processInfo.arguments.contains("-candlekit-detail-probe")
        #else
        return false
        #endif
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
    var isInteractive = true
    var historyActive = true
    var immersiveControls: ImmersiveDetailControls? = nil
    var externalDrawingCommand: VelaDrawingCommand? = nil
    var externalSettings: Binding<ChartDisplaySettings>? = nil
    @AppStorage(ChartEnginePreference.key) private var engine = ChartEnginePreference.defaultValue
    var body:some View {
        #if DEBUG
        if !isReplay && ChartEnginePreference.usesNative(engine) {
            CandleKitDetailHost(backgroundStyle: backgroundStyle, symbol: symbol, period: period,
                bars: bars, feed: feed, feedKey: feedKey, priceTick: priceTick,
                contractMultiplier: contractMultiplier,
                showingIndicatorSettings: $showingIndicatorSettings,
                selectedCandleTime: $selectedCandleTime, isInteractive: isInteractive,
                historyActive: historyActive, immersive: immersiveControls != nil,
                externalSettings: externalSettings)
        } else {
            vela
        }
        #else
        vela
        #endif
    }
    private var vela: some View {
        VelaChartHost(backgroundStyle:backgroundStyle,symbol:symbol,period:period,bars:bars,feed:feed,
            feedKey:feedKey,priceTick:priceTick,contractMultiplier:contractMultiplier,
            showingIndicatorSettings:$showingIndicatorSettings,selectedCandleTime:$selectedCandleTime,
            isReplay:isReplay,onReplayApplied:onReplayApplied,onVerticalSwipe:onVerticalSwipe,isInteractive:isInteractive,historyActive:historyActive,immersiveControls: immersiveControls,externalDrawingCommand: externalDrawingCommand, externalSettings: externalSettings)
    }
}

enum QihuiToolbarTint {
    static func color(main:Bool,active:Bool)->Color {
        active ? MarketPalette.accent : MarketPalette.muted
    }
}
