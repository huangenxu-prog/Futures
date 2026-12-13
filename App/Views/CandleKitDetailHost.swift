import SwiftUI
import Combine
import CandleKit
import CandleKitCore

// App-target native chart preview. DEBUG selection only until device acceptance.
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
    @State private var formulaFrames: [UUID: CandleKitPinePlotAdapter] = [:]
    @State private var formulaIssues: [UUID: String] = [:]
    @State private var formulaFrameContext: FormulaContext?

    private struct FormulaContext: Equatable {
        let key: String
        let formulas: [FormulaDefinition]
        let tick: Double?
        let multiplier: Double?
        let active: Bool
    }
    var candleAppearance = CandleAppearanceStyle()

    private var settings: ChartDisplaySettings { externalSettings?.wrappedValue ?? localSettings }
    private var mode: String { ThemeAppearancePreferences.resolve(ThemePalette.storedMode, light: scheme != .dark) }
    private var chartBackground: Color { immersive ? ImmersivePalette.chart : backgroundStyle.chart }
    private var active: Bool { isInteractive && scene == .active }
    private var selection: NativeStudySelection { NativeStudySelection(settings: settings, mode: mode) }
    private var formulaContext: FormulaContext {
        var formulas = selection.formulas
        var tick = priceTick
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-candlekit-formula-probe") && ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
            tick = tick ?? 1 // deterministic offline fixture metadata only
            formulas = [FormulaDefinition(id: UUID(uuidString: "30000000-0000-0000-0000-000000000001")!,
                name: "LINE1", source: "//@version=6\nindicator(\"LINE1\", overlay=true)\nplot(ta.ema(close, 5), title=\"LINE1\", color=color.yellow)",
                enabled: true, pine: true)]
        }
        #endif
        return FormulaContext(key: feedKey, formulas: formulas, tick: tick,
            multiplier: contractMultiplier, active: active)
    }
    private func formulaIndicators(_ context: FormulaContext) -> [ChartIndicator] {
        guard formulaFrameContext == context else { return [] }
        return context.formulas.compactMap { formula in
            guard let adapter = formulaFrames[formula.id] else { return nil }
            let colors = adapter.plotColors.enumerated().map { index, value in
                value.map(swiftColor) ?? CandleChartStyle.standard.indicatorPalette[index % CandleChartStyle.standard.indicatorPalette.count]
            }
            return ChartIndicator(adapter, colors: colors)
        }
    }
    private func swiftColor(_ hex: String) -> Color {
        guard let color = FormulaLineColor(hex: hex) else { return .secondary }
        return Color(red: color.red, green: color.green, blue: color.blue, opacity: color.opacity)
    }
    var body: some View {
        let studies = selection
        let context = formulaContext
        VStack(spacing: 0) {
            CandlestickChart(native.candles, state: chart)
                .candleChartStyle(CandleChartStyle(upColor: candleAppearance.up,
                    downColor: candleAppearance.down, hollowUpCandles: candleAppearance.hollow))
                .indicators(studies.studies.map { ChartIndicator($0.indicator, colors: $0.colors.map(swiftColor)) } + formulaIndicators(context))
                .volumeVisible(studies.volumeVisible)
                .volumeProfile(studies.profile.map {
                    VolumeProfileStyle(bucketCount: $0.bucketCount,
                        maximumWidthShare: $0.maximumWidthShare, valueAreaShare: $0.valueAreaShare,
                        showsPointOfControl: $0.showsPointOfControl)
                })
                .priceFractionDigits(MarketPricePrecision.tickDigits(priceTick))
                .onCrosshairChange { candle in
                    guard active else { return }
                    selectedCandleTime = candle.map { Int64($0.time.timeIntervalSince1970.rounded()) }
                }
                .onReachOldestCandle { loadHistory() }
                .frame(maxHeight: .infinity)
                .allowsHitTesting(active)
                .accessibilityIdentifier("candlekit.detail.chart")
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
                Text(verbatim: probe)
                    .font(.system(size: 8)).lineLimit(1).frame(height: 12)
                    .accessibilityIdentifier("candlekit.detail.viewport")
            }
            #endif
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-candlekit-formula-probe") {
                Text(verbatim: "pine=\(formulaIndicators(context).count)")
                    .font(.system(size: 8)).accessibilityIdentifier("candlekit.detail.pine")
            }
            #endif
            if formulaFrameContext == context {
                ForEach(context.formulas) { formula in
                    if let issue = formulaIssues[formula.id] {
                        Text("\(formula.name)：\(issue)").font(.caption2).foregroundStyle(MarketPalette.muted)
                            .lineLimit(1)
                    }
                }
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
        .task(id: context) { await followFormulas(context) }
        .onChange(of: feedKey) { _, _ in
            cancelHistory()
            exhausted = false
            historyError = nil
            selectedCandleTime = nil
            chart = CandleChartState()
            refreshFeed()
        }
        .onChange(of: active) { _, _ in refreshFeed() }
        .onChange(of: historyActive) { _, enabled in if !enabled { cancelHistory() } }
        .onDisappear { cancelHistory(); native.detach() }
        .sheet(isPresented: $showingIndicatorSettings) {
            IndicatorSettingsView(settings: settings, pineMarket: PineChartSnapshot(symbol: symbol,
                period: period, tick: priceTick, multiplier: contractMultiplier, bars: bars),
                toolbarVisibilityOnly: immersive, nativeOnly: true) { updated in
                    if let externalSettings { externalSettings.wrappedValue = updated }
                    else { localSettings = updated; updated.save() }
                }
        }
    }
    // One view-scoped consumer of the native display array. AsyncStream keeps
    // only the most recent pending array while the existing PineTS worker runs.
    // No independent market feed, polling, indicator math or drawing engine.
    private func followFormulas(_ context: FormulaContext) async {
        guard !Task.isCancelled else { return }
        formulaFrameContext = context
        formulaFrames = [:]
        formulaIssues = [:]
        guard context.active, !context.formulas.isEmpty else { return }
        let (stream, continuation) = AsyncStream<[Candle]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let subscription = native.$candles.sink { _ = continuation.yield($0) }
        defer { subscription.cancel(); continuation.finish() }
        var last: [Candle]?
        for await candles in stream {
            guard !Task.isCancelled else { return }
            guard native.key == context.key, candles != last else { continue }
            last = candles
            guard !candles.isEmpty else {
                formulaFrames = [:]; formulaIssues = [:]
                continue
            }
            // Preserve the official runtime's existing input bound. Do not
            // truncate the history silently (recursive indicators may differ).
            guard candles.count <= 8964 else {
                formulaFrames = [:]
                formulaIssues = Dictionary(uniqueKeysWithValues: context.formulas.map { ($0.id, "历史数据超限") })
                continue
            }
            let rows = candles.compactMap { candle -> MarketBar? in
                guard let time = Int64(exactly: candle.time.timeIntervalSince1970),
                      let volume = Int64(exactly: candle.volume) else { return nil }
                return MarketBar(time: time, open: candle.open, high: candle.high,
                    low: candle.low, close: candle.close, preSettlement: nil, volume: volume)
            }
            guard rows.count == candles.count else {
                formulaFrames = [:]
                formulaIssues = Dictionary(uniqueKeysWithValues: context.formulas.map { ($0.id, "行情格式无效") })
                continue
            }
            let market = PineChartSnapshot(symbol: symbol, period: period, tick: context.tick,
                multiplier: context.multiplier, bars: rows)
            var frames: [UUID: CandleKitPinePlotAdapter] = [:]
            var issues: [UUID: String] = [:]
            for formula in context.formulas {
                guard !Task.isCancelled else { return }
                do {
                    let output = try await PineFormulaRuntime.shared.evaluate(market.request(for: formula))
                    try Task.checkCancellation()
                    let adapter = CandleKitPinePlotAdapter(formula: formula, frame: output)
                    // Never show a partially rendered strategy as if complete.
                    if adapter.unsupported.isEmpty { frames[formula.id] = adapter }
                    else { issues[formula.id] = "当前引擎不支持部分绘图类型" }
                } catch is CancellationError { return }
                catch { issues[formula.id] = error.localizedDescription }
            }
            guard !Task.isCancelled, native.key == context.key,
                  formulaFrameContext == context else { return }
            formulaFrames = frames
            formulaIssues = issues
        }
    }
    private var probe: String {
        guard let range = chart.visibleDateRange else { return "count=\(native.candles.count)" }
        return "count=\(native.candles.count) \(Int64(range.lowerBound.timeIntervalSince1970)):\(Int64(range.upperBound.timeIntervalSince1970))"
    }
    private func refreshFeed() {
        if active { native.attach(feed, key: feedKey, fallback: bars) }
        else { cancelHistory(); native.detach() }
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
