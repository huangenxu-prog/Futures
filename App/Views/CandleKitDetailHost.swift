import SwiftUI
import Combine
import UIKit
import CandleKit
import CandleKitCore

// The native chart owns the viewport, studies, drawings and chart gestures.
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
    var onVerticalSwipe: ((Int) -> Void)?
    var externalDrawingCommand: VelaDrawingCommand?
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @StateObject private var native = SDKNativeFeed()
    @State private var chart = CandleChartState()
    @State private var localSettings = ChartDisplaySettings.load()
    @State private var historyTask: Task<Void, Never>?
    @State private var exhausted = false
    @State private var historyError: String?
    @State private var formulaFrames: [UUID: FormulaFrame] = [:]
    @State private var drawings: [Drawing] = []
    @State private var drawingTool: DrawingTool?
    @State private var selectedDrawing: UUID?
    @State private var confirmClear = false

    private struct FormulaFrame {
        let adapter: CandleKitPinePlotAdapter
        let visual: NativePineVisualProjection?
        let firstTime: Date?
        let count: Int
    }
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
            let source = ProcessInfo.processInfo.environment["QIHUI_TEST_PINE_SOURCE"]
                ?? "//@version=6\nindicator(\"LINE1\", overlay=true)\nplot(ta.ema(close, 5), title=\"LINE1\", color=color.yellow)"
            formulas = [FormulaDefinition(id: UUID(uuidString: "30000000-0000-0000-0000-000000000001")!,
                name: "Pine test", source: source,
                enabled: true, pine: true)]
        }
        #endif
        return FormulaContext(key: feedKey, formulas: formulas, tick: tick,
            multiplier: contractMultiplier, active: active)
    }
    private func formulaIndicators(_ context: FormulaContext) -> [ChartIndicator] {
        guard formulaFrameContext == context else { return [] }
        return context.formulas.compactMap { formula in
            guard let frame = formulaFrames[formula.id] else { return nil }
            let palette = CandleChartStyle.standard.indicatorPalette
            let colors = frame.adapter.plotColors.enumerated().map { index, value in
                value.map(swiftColor) ?? palette[index % palette.count]
            }
            var indicator = ChartIndicator(frame.adapter, colors: colors)
            if let visual = frame.visual {
                // Historical prepends change the chart's indices. Skip the
                // old visual until Pine publishes the frame for the new window.
                guard frame.firstTime == native.candles.first?.time, native.candles.count >= frame.count else { return nil }
                let renderer = NativePineCanvasRenderer(projection: visual, palette: palette,
                    displayScale: displayScale, bodyWidthRatio: CandleChartStyle.standard.bodyWidthRatio,
                    hollowUp: candleAppearance.hollow)
                indicator.customDrawing = { context, range, bounds, spacing, x, y in
                    renderer.draw(context, range: range, bounds: bounds, spacing: spacing, x: x, y: y)
                }
            }
            return indicator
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
            chartView(studies: studies, context: context)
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
                if let visual = context.formulas.first.flatMap({ formulaFrames[$0.id]?.visual }) {
                    Text(verbatim: "tables=\(visual.tables.count) gradients=\(visual.gradients.count) candles=\(visual.paintedCandles.count)")
                        .font(.system(size: 8)).accessibilityIdentifier("candlekit.detail.visual")
                }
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
                indicatorToolbar
            }
        }
        .background(chartBackground)
        .onAppear { refreshFeed(); loadDrawingDocument() }
        .onChange(of: externalDrawingCommand) { _, command in
            if let command { applyDrawing(command.action) }
        }
        .onChange(of: drawings) { _, value in
            guard let data = try? JSONEncoder().encode(value) else { return }
            UserDefaults.standard.set(data, forKey: drawingDocumentKey)
        }
        .confirmationDialog("清空当前合约画线", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { applyDrawing("clear") }
        }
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
                    updateSettings { $0 = updated }
                }
        }
    }

    private func chartView(studies: NativeStudySelection, context: FormulaContext) -> some View {
        let nativeStudies = studies.studies.map { study in
            ChartIndicator(study.indicator, colors: study.colors.map(swiftColor))
        }
        let indicators = nativeStudies + formulaIndicators(context)
        let pagePan = NativeContractPagePan(
            enabled: active && drawingTool == nil && onVerticalSwipe != nil,
            onEnd: handlePagePan
        )
        return CandlestickChart(native.candles, state: chart)
            .candleChartStyle(CandleChartStyle(upColor: candleAppearance.up,
                downColor: candleAppearance.down, hollowUpCandles: candleAppearance.hollow))
            .indicators(indicators)
            .volumeVisible(studies.volumeVisible)
            .volumeProfile(studies.profile.map {
                VolumeProfileStyle(bucketCount: $0.bucketCount,
                    maximumWidthShare: $0.maximumWidthShare, valueAreaShare: $0.valueAreaShare,
                    showsPointOfControl: $0.showsPointOfControl)
            })
            .priceFractionDigits(MarketPricePrecision.tickDigits(priceTick))
            .drawings($drawings)
            .drawingTool($drawingTool)
            .selectedDrawing($selectedDrawing)
            .onCrosshairChange { candle in
                guard active else { return }
                selectedCandleTime = candle.map { Int64($0.time.timeIntervalSince1970.rounded()) }
            }
            .onReachOldestCandle { loadHistory() }
            .frame(maxHeight: .infinity)
            .gesture(pagePan)
            .allowsHitTesting(active)
            .accessibilityIdentifier("candlekit.detail.chart")
            #if DEBUG
            .overlay {
                if ProcessInfo.processInfo.arguments.contains("-candlekit-gesture-probe") {
                    // XCTest targets the plot interior. The chart accessibility node
                    // above is the official OHLC header and is outside the plot.
                    Color.clear.frame(width: 156, height: 140)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("candlekit.detail.plot.interior")
                        .allowsHitTesting(false)
                }
            }
            #endif
    }

    private func handlePagePan(_ translation: CGPoint) {
        guard active, drawingTool == nil, selectedCandleTime == nil,
              let direction = ContractPageSwipe.direction(translation) else { return }
        onVerticalSwipe?(direction)
    }

    private var indicatorToolbar: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(MovingAverageType.allCases.filter {
                        settings.toolbarAverages.contains($0) && NativeStudySelection.supports($0)
                    }) { type in
                        Button { updateSettings { $0.toggleAverageGroup(type) } } label: {
                            studyLabel(type.title, enabled: settings.activeAverages.contains(type))
                        }.buttonStyle(.plain)
                    }
                    ForEach((ChartDisplaySettings.mainKinds + ChartDisplaySettings.subKinds).filter {
                        settings.toolbarKinds.contains($0) && NativeStudySelection.supports($0, settings: settings)
                    }) { kind in
                        Button { updateSettings { $0 = $0.toggle(kind) } } label: {
                            studyLabel(kind.title, enabled: settings.enabled.contains(kind))
                        }.buttonStyle(.plain)
                    }
                    ForEach(settings.formulas.filter { settings.toolbarFormulas.contains($0.id) }) { formula in
                        Button {
                            updateSettings {
                                if let index = $0.formulas.firstIndex(where: { $0.id == formula.id }) {
                                    $0.formulas[index].enabled.toggle()
                                }
                            }
                        } label: {
                            studyLabel(formula.name, enabled: formula.enabled)
                        }.buttonStyle(.plain)
                    }
                }
            }
            Rectangle().fill(backgroundStyle.divider.opacity(0.55)).frame(width: 0.5, height: 18)
            Button { showingIndicatorSettings = true } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 15))
                    .foregroundStyle(MarketPalette.ink).frame(width: 34, height: 32)
            }.buttonStyle(.plain).accessibilityLabel("指标参数设置")
            VelaDrawingPopover(immersive: false, chooseDrawing: applyDrawing,
                confirmClear: { confirmClear = true }, nativeDrawing: true)
        }.padding(.horizontal, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("classic.detail.toolbar")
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
            var frames: [UUID: FormulaFrame] = [:]
            var issues: [UUID: String] = [:]
            for formula in context.formulas {
                guard !Task.isCancelled else { return }
                do {
                    let output = try await PineFormulaRuntime.shared.evaluate(market.request(for: formula))
                    try Task.checkCancellation()
                    let adapter = CandleKitPinePlotAdapter(formula: formula, frame: output)
                    let visual: NativePineVisualProjection?
                    let scaleAdapter: CandleKitPinePlotAdapter
                    if adapter.unsupported.isEmpty {
                        visual = nil
                        scaleAdapter = adapter
                    } else {
                        let projected = NativePineVisualProjection(frame: output,
                            timestampsMS: rows.map { $0.time * 1000 },
                            candleValues: rows.map { [$0.open, $0.high, $0.low, $0.close] })
                        // The ordinary attached/independent axes are distinct in the saved
                        // formula settings. CandleKit cannot represent an attached custom axis.
                        guard formula.resolvedPlacement != .attached,
                              projected.unsupported.isEmpty, projected.unmatchedTimestamps.isEmpty else {
                            issues[formula.id] = "当前引擎不支持部分绘图类型"
                            continue
                        }
                        visual = projected
                        scaleAdapter = CandleKitPinePlotAdapter(formula: formula, frame: output, customDrawing: true)
                    }
                    frames[formula.id] = FormulaFrame(adapter: scaleAdapter, visual: visual,
                        firstTime: candles.first?.time, count: candles.count)
                } catch is CancellationError { return }
                catch { issues[formula.id] = error.localizedDescription }
            }
            guard !Task.isCancelled, native.key == context.key,
                  formulaFrameContext == context else { return }
            formulaFrames = frames
            formulaIssues = issues
        }
    }
    private func updateSettings(_ update: (inout ChartDisplaySettings) -> Void) {
        var updated = settings
        update(&updated)
        if let externalSettings { externalSettings.wrappedValue = updated }
        else { localSettings = updated; updated.save() }
    }

    private func studyLabel(_ title: String, enabled: Bool) -> some View {
        Text(title).font(.system(size: 12, weight: enabled ? .semibold : .regular))
            .foregroundStyle(enabled ? MarketPalette.accent : MarketPalette.muted)
            .padding(.horizontal, 6).frame(height: 30).contentShape(Rectangle())
    }

    private var drawingDocumentKey: String { "qihui.candlekit.drawings.v1." + symbol }
    private func loadDrawingDocument() {
        drawingTool = nil
        selectedDrawing = nil
        drawings = UserDefaults.standard.data(forKey: drawingDocumentKey)
            .flatMap { try? JSONDecoder().decode([Drawing].self, from: $0) } ?? []
    }
    private func applyDrawing(_ action: String) {
        switch action {
        case "cancel", "edit": drawingTool = nil
        case "clear": drawings.removeAll(); drawingTool = nil; selectedDrawing = nil
        case "eraser":
            if let selectedDrawing { drawings.removeAll { $0.id == selectedDrawing } }
            selectedDrawing = nil
        default: drawingTool = VelaDrawingPopover.nativeTools[action]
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


private struct NativeContractPagePan: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let onEnd: (CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.cancelsTouchesInView = false
        recognizer.isEnabled = enabled
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.isEnabled != enabled { recognizer.isEnabled = enabled }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.state == .ended { onEnd(recognizer.translation(in: recognizer.view)) }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
    }
}
