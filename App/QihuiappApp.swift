import SwiftUI

@main
struct QihuiappApp: App {
    init() {
        // Explicit owner-approved reset: chart-only keys. Do not touch
        // watchlist, trade, strategy or account settings.
        let defaults=UserDefaults.standard
        if !defaults.bool(forKey:"qihui.klc.clean-start.v1") {
            let keys: Set<String> = ["qihui.chart.custom-indicator-settings.v2","qihui.chart.indicators-and-style",
                "qihui.chart.rising-hollow.v1","qihui.chart.candle-up-rgb.v1","qihui.chart.candle-down-rgb.v1","qihui.chart.candle-doji-rgb.v1"]
            for key in defaults.dictionaryRepresentation().keys where keys.contains(key) || key.hasPrefix("qihui.real-time-drawings.") || (key.hasPrefix("qihui.klc.native.") && !key.hasPrefix("qihui.klc.native.v2.")) {
                defaults.removeObject(forKey:key)
            }
            defaults.set(true,forKey:"qihui.klc.clean-start.v1")
        }
        ThemeAppearancePreferences.migrate(defaults:defaults)
    }
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-qihui-chart-replay") {
                ChartReplayView()
            } else if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
                DetailPagerFixture()
            } else {
                ContentView()
            }
            #else
            ContentView()
            #endif
        }
    }
}
