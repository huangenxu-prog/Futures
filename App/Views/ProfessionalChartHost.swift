import SwiftUI

enum ChartEnginePreference {
    static let key = "qihui.chart.engine.v1"
    static let defaultValue = "vela"
    static func usesLightweight(_ stored: String) -> Bool { stored == "lightweight" || stored == "tradingchart" || stored == "candlekit" }
    static func usesNative(_ stored: String) -> Bool { false }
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
    var body:some View { vela }
    private var vela: some View {
        VelaChartHost(backgroundStyle:backgroundStyle,symbol:symbol,period:period,bars:bars,feed:feed,
            feedKey:feedKey,priceTick:priceTick,contractMultiplier:contractMultiplier,
            showingIndicatorSettings:$showingIndicatorSettings,selectedCandleTime:$selectedCandleTime,
            lightweightPreview:!isReplay && ChartEnginePreference.usesLightweight(engine),isReplay:isReplay,onReplayApplied:onReplayApplied,onVerticalSwipe:onVerticalSwipe,isInteractive:isInteractive,historyActive:historyActive,immersiveControls: immersiveControls,externalDrawingCommand: externalDrawingCommand, externalSettings: externalSettings)
            .id(!isReplay && ChartEnginePreference.usesLightweight(engine) ? "lightweight" : "vela")
    }
}

enum QihuiToolbarTint {
    static func color(main:Bool,active:Bool)->Color {
        active ? MarketPalette.accent : MarketPalette.muted
    }
}


enum ContractPageSwipe {
    static func direction(_ translation: CGPoint) -> Int? {
        // Existing paging regression specifies a 100pt minimum. Require at
        // least 2:1 vertical movement so ordinary diagonal chart pans stay put.
        guard abs(translation.y) >= 100, abs(translation.y) >= 2 * abs(translation.x) else { return nil }
        return translation.y < 0 ? 1 : -1
    }
}
