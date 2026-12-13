import SwiftUI
import CandleKit
import CandleKitCore

// Actual app-target integration probe. Only the explicit DEBUG entry selects
// this host until drawing/indicator parity and both device layouts are accepted.
@MainActor
struct CandleKitDetailHost: View {
    var backgroundStyle: MarketBackgroundStyle
    let symbol: String
    let period: Int
    let bars: [MarketBar]
    let feed: DirectChartFeed<[MarketBar]>
    let feedKey: String
    let priceTick: Double?
    let contractMultiplier: Double?
    @Binding var showingIndicatorSettings: Bool
    @Binding var selectedCandleTime: Int64?
    let isInteractive: Bool
    let historyActive: Bool
    let immersive: Bool
    var externalSettings: Binding<ChartDisplaySettings>?
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @StateObject private var native = SDKNativeFeed()
    @State private var chart = CandleChartState()
    @State private var localSettings = ChartDisplaySettings.load()
    @State private var historyTask: Task<Void, Never>?
    @State private var exhausted = false
    @State private var historyError: String?
    @State private var crosshairCandle: Candle?
    var candleAppearance = CandleAppearanceStyle()

    private var settings: ChartDisplaySettings { externalSettings?.wrappedValue ?? localSettings }
    private var mode: String { ThemeAppearancePreferences.resolve(ThemePalette.storedMode, light: scheme != .dark) }
    private var chartBackground: Color { immersive ? ImmersivePalette.chart : backgroundStyle.chart }
    private var active: Bool { isInteractive && scene == .active }
    private var selection: NativeStudySelection { NativeStudySelection(settings: settings, mode: mode) }
    private func swiftColor(_ hex: String) -> Color {
        guard let color = FormulaLineColor(hex: hex) else { return .secondary }
        return Color(red: color.red, green: color.green, blue: color.blue, opacity: color.opacity)
    }
    var body: some View {
        let studies = selection
        VStack(spacing: 0) {
            CandlestickChart(native.candles, state: chart)
                .candleChartStyle(CandleChartStyle(upColor: candleAppearance.up,
                    downColor: candleAppearance.down, hollowUpCandles: candleAppearance.hollow,
                    crosshairColor: Color(red: 154/255.0, green: 160/255.0, blue: 173/255.0).opacity(0.4),
                    crosshairDimOpacity: 0))
                .indicators(studies.studies.map { ChartIndicator($0.indicator, colors: $0.colors.map(swiftColor)) })
                .volumeVisible(studies.volumeVisible)
                .volumeProfile(studies.profile.map {
                    VolumeProfileStyle(bucketCount: $0.bucketCount,
                        maximumWidthShare: $0.maximumWidthShare, valueAreaShare: $0.valueAreaShare,
                        showsPointOfControl: $0.showsPointOfControl)
                })
                .headerVisible(false)
                .priceFractionDigits(MarketPricePrecision.tickDigits(priceTick))
                .onCrosshairChange { candle in
                    guard active else { return }
                    crosshairCandle = candle
                    selectedCandleTime = candle.map { Int64($0.time.timeIntervalSince1970.rounded()) }
                }
                .onReachOldestCandle { loadHistory() }
                .frame(maxHeight: .infinity)
                .allowsHitTesting(active)
                .accessibilityIdentifier("candlekit.detail.chart")
                .overlay(alignment: .topLeading) {
                    if active, let candle = crosshairCandle {
                        CandleKitDetailOHLC(candle: candle, period: period, dark: scheme == .dark)
                            .padding(.leading, 8).padding(.top, 28)
                            .allowsHitTesting(false)
                    }
                }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
                Text(verbatim: probe)
                    .font(.system(size: 8)).lineLimit(1).frame(height: 12)
                    .accessibilityIdentifier("candlekit.detail.viewport")
            }
            #endif
            if !studies.formulas.isEmpty {
                Text("CandleKit 试验：自定义指标绘制待接入").font(.caption2).foregroundStyle(MarketPalette.muted)
            }
            if let historyError { Text(historyError).font(.caption2).foregroundStyle(MarketPalette.muted) }
            if !immersive {
                Button { showingIndicatorSettings = true } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 34, height: 32)
                }.buttonStyle(.plain).accessibilityLabel("指标参数设置")
            }
        }
        .background(chartBackground)
        .onAppear { refreshFeed() }
        .onChange(of: feedKey) { _, _ in
            cancelHistory()
            exhausted = false
            historyError = nil
            clearCrosshair()
            chart = CandleChartState()
            refreshFeed()
        }
        .onChange(of: active) { _, _ in refreshFeed() }
        .onChange(of: historyActive) { _, enabled in if !enabled { cancelHistory() } }
        .onDisappear { cancelHistory(); native.detach(); clearCrosshair() }
        .sheet(isPresented: $showingIndicatorSettings) {
            IndicatorSettingsView(settings: settings, pineMarket: PineChartSnapshot(symbol: symbol,
                period: period, tick: priceTick, multiplier: contractMultiplier, bars: bars),
                toolbarVisibilityOnly: immersive) { updated in
                    if let externalSettings { externalSettings.wrappedValue = updated }
                    else { localSettings = updated; updated.save() }
                }
        }
    }
    private var probe: String {
        guard let range = chart.visibleDateRange else { return "count=\(native.candles.count)" }
        return "count=\(native.candles.count) \(Int64(range.lowerBound.timeIntervalSince1970)):\(Int64(range.upperBound.timeIntervalSince1970))"
    }
    private func refreshFeed() {
        if active { native.attach(feed, key: feedKey, fallback: bars) }
        else { cancelHistory(); native.detach(); clearCrosshair() }
    }
    private func clearCrosshair() {
        crosshairCandle = nil
        selectedCandleTime = nil
    }
    private func cancelHistory() {
        historyTask?.cancel()
        historyTask = nil
    }
    private func loadHistory() {
        guard active, historyActive, !exhausted, historyTask == nil,
            let first = native.candles.first else { return }
        #if DEBUG
        // The detail fixture is offline; never request actual market history.
        if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") { return }
        #endif
        let before = Int64(first.time.timeIntervalSince1970.rounded())
        let key = feedKey
        historyTask = Task { @MainActor in
            defer { if !Task.isCancelled { historyTask = nil } }
            do {
                let page = try await MarketDataService.fetchOlder(symbol: symbol, period: period,
                    before: before, count: 300, depth: 10_000)
                try Task.checkCancellation()
                guard native.key == key else { return }
                if page.isEmpty { exhausted = true }
                else { _ = native.prepend(page, key: key, before: before) }
                historyError = nil
            } catch MarketDataError.noData {
                if !Task.isCancelled && native.key == key { exhausted = true }
            } catch {
                if !Task.isCancelled && native.key == key { historyError = "历史行情暂不可用" }
            }
        }
    }
}


// Same compact OHLC information as Vela's existing detail inspector.
// This is presentation only: the official callback supplies the selected bar,
// including historical candles. No gesture recognizer, cursor or chart renderer.
private struct CandleKitDetailOHLC: View {
    let candle: Candle
    let period: Int
    let dark: Bool
    private var muted: Color {
        dark ? Color(red: 170/255.0, green: 179/255.0, blue: 193/255.0)
             : Color(red: 89/255.0, green: 101/255.0, blue: 117/255.0)
    }
    private var ink: Color {
        dark ? Color(red: 224/255.0, green: 228/255.0, blue: 234/255.0)
             : Color(red: 37/255.0, green: 43/255.0, blue: 53/255.0)
    }
    private var surface: Color {
        dark ? Color(red: 39/255.0, green: 43/255.0, blue: 51/255.0).opacity(0.85)
             : Color.white.opacity(0.90)
    }
    private var dateText: String {
        let daily = [86400, 604800, 2592000].contains(period)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: daily ? "UTC" : "Asia/Shanghai")
        formatter.dateFormat = daily ? "MM/dd" : "MM/dd HH:mm"
        return formatter.string(from: candle.time)
    }
    private func price(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.fractionLength(0...6)))
    }
    private func row(_ title: String, _ value: Double) -> some View {
        GridRow {
            Text(title).foregroundStyle(muted).gridColumnAlignment(.leading)
            Text(price(value)).foregroundStyle(ink).gridColumnAlignment(.trailing)
        }.frame(height: 21)
    }
    var body: some View {
        VStack(spacing: 0) {
            Text(dateText).font(.system(size: 10)).foregroundStyle(muted)
                .frame(height: 18)
            Grid(horizontalSpacing: 8, verticalSpacing: 0) {
                row("开", candle.open)
                row("高", candle.high)
                row("低", candle.low)
                row("收", candle.close)
            }.font(.system(size: 11)).monospacedDigit()
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(minWidth: 80)
        .background(surface, in: RoundedRectangle(cornerRadius: 5))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("candlekit.detail.ohlc")
    }
}
