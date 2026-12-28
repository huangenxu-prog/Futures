import SwiftUI
import UIKit

private struct QihuiLayoutKey: EnvironmentKey {
    static let defaultValue: QihuiLayoutProfile = .phonePortrait
}
extension EnvironmentValues {
    var qihuiLayout: QihuiLayoutProfile {
        get { self[QihuiLayoutKey.self] }
        set { self[QihuiLayoutKey.self] = newValue }
    }
}
private struct QihuiLayoutRoot: ViewModifier {
    @State private var viewport = CGSize.zero
    func body(content: Content) -> some View {
        content
            .environment(\.qihuiLayout, QihuiLayoutProfile.resolve(
                isPad: UIDevice.current.userInterfaceIdiom == .pad,
                width: viewport.width, height: viewport.height))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { viewport = $0 }
    }
}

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
            } else if ProcessInfo.processInfo.arguments.contains("-native-navigation-control") {
                NativeNavigationControlFixture()
            } else if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
                DetailPagerFixture().modifier(QihuiLayoutRoot())
            } else {
                ContentView().modifier(QihuiLayoutRoot()).modifier(PersonalCloudSyncHost())
            }
            #else
            ContentView().modifier(QihuiLayoutRoot()).modifier(PersonalCloudSyncHost())
            #endif
        }
    }
}
