import SwiftUI
import TradingChart

/// The interaction engine is supplied by TradingChart (MIT).
/// Qihui retains its own toolbar, quote strip, colors and TqSdk data source.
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var feedOwner = UUID()
    @AppStorage(CandleAppearance.hollowKey) private var hollowRising = true
    @AppStorage(CandleAppearance.upKey) private var candleUp = CandleAppearance.automatic
    @AppStorage(CandleAppearance.downKey) private var candleDown = CandleAppearance.automatic
    @AppStorage(CandleAppearance.dojiKey) private var candleDoji = CandleAppearance.automatic


    @State private var model: TradingChartModel = {
        let started = DevicePerformanceCapture.shared.beginTiming()
        defer { DevicePerformanceCapture.shared.endTiming("chart_init", started) }
        var configuration = TradingChartConfiguration()
        configuration.viewport.candleVisibleBars = 52
        configuration.viewport.minVisibleBars = 5
        // Keep the newest candle immediately before the price axis, like
        // a dense futures terminal. Preserve a fraction of one bar as breathing room.
        // With the large live-price badge disabled there is no badge-overhang
        // requirement forcing several extra bars of blank space.
        configuration.viewport.trailingPaddingBars = 0.7
        configuration.viewport.maxTrailingPaddingFraction = 0.04
        configuration.showsPriceBadge = false
        configuration.showsCurrentPriceLine = true
        configuration.paneHeight = 110
        configuration.maxLiveBarCount = nil
        configuration.showsLegend = true
        configuration.showsHighLowMarkers = true
        configuration.stylePicker = nil
        configuration.isDrawingEnabled = true
        configuration.isCrosshairEnabled = true
        configuration.isZoomEnabled = true
        configuration.historyPrefetchThreshold = .visibleWindows(1)
        // Build defaults before restoring the user's saved preferences.
        let chart = TradingChartModel(style: .candles, configuration: configuration)
        chart.indicators = ChartDisplaySettings.load().indicators()
        configuration.persistence = ChartPersistence(
            key: "qihui.chart.indicators-and-style",
            indicatorCatalog: [],
            persistsStyle: false,
            persistsIndicators: false
        )
        chart.configuration = configuration
        return chart
    }()

    @State private var displaySettings = ChartDisplaySettings.load()
    @State private var sessionAxis = TradingSessionAxis()
    @State private var drawingsRestored = false
    @State private var exhaustedHistoryBefore: Int64?
    @State private var historyTask: Task<Void, Never>?

    private var historyBudget: Int { ChartHistoryBudget.limit(period: period).bars }
    private var historyCutoff: Int64 {
        ChartHistoryBudget.cutoff(period: period, now: Int64(Date().timeIntervalSince1970))
    }
    private var remainingHistory: Int {
        ChartHistoryBudget.remaining(period: period, loaded: model.series.count)
    }

    private var interval: ChartInterval {
        ChartInterval(seconds: TimeInterval(period))
    }

    private var priceDigits: Int {
        MarketPricePrecision.digits(tick: priceTick,
            observations: Array(bars.suffix(200).flatMap { [$0.open, $0.high, $0.low, $0.close] }))
    }

    private var chartPriceFormatter: PriceFormatter {
        let digits = priceDigits
        return PriceFormatter { value, context in
            switch context {
            case .compact:
                return PriceFormatter.automatic.format(value, context: .compact)
            case .legend:
                // Keep EMA/MACD line values informative while trimming
                // unnecessary .00 from genuine integer futures prices.
                return MarketPricePrecision.format(value, digits: max(2, digits))
            case .axis, .badge, .crosshair:
                return MarketPricePrecision.format(value, digits: digits)
            }
        }
    }

    private var chartStrings: TradingChartStrings {
        var s = TradingChartStrings.localized(for: Locale(identifier: "zh-Hans"))
        s.time = "时间"
        s.open = "开盘"
        s.high = "最高"
        s.low = "最低"
        s.close = "收盘"
        s.price = "价格"
        s.change = "涨跌"
        s.changePercent = "涨跌幅"
        s.range = "振幅"
        s.volume = "成交量"
        s.lineStyle = "折线图"
        s.areaStyle = "面积图"
        s.candlesStyle = "K线图"
        s.chartStyle = "图表类型"
        s.scrollToLatest = "回到最新K线"
        s.loadingHistory = "正在加载历史K线"
        return s
    }

    private static func exchangeFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = format
        return formatter
    }

    private static let exchangeDayFormatter = exchangeFormatter("MM/dd")
    private static let exchangeMinuteFormatter = exchangeFormatter("MM/dd HH:mm")

    private var chartTimeFormatter: TimeFormatter {
        // The chart's X values are synthetic, while labels must always reflect
        // the original China futures exchange timestamps.
        let mapping = sessionAxis
        let daily = period >= 86_400
        return TimeFormatter { chartDate, _, context in
            guard let actual = mapping.nearestActual(for: chartDate) else { return "" }
            let formatter = context == .crosshair || !daily
                ? Self.exchangeMinuteFormatter : Self.exchangeDayFormatter
            return formatter.string(from: Date(timeIntervalSince1970: Double(actual)))
        }
    }

    private var theme: TradingChartTheme {
        var value = TradingChartTheme.standard
        value.bullish = MarketPalette.up
        value.bearish = MarketPalette.down
        value.grid = backgroundStyle.divider.opacity(0.55)
        value.axisLabel = MarketPalette.muted
        value.crosshair = MarketPalette.ink.opacity(0.65)
        value.line = MarketPalette.accent
        value.currentPriceLine = MarketPalette.accent.opacity(0.65)
        value.priceBadgeBackground = MarketPalette.accent
        value.priceBadgeText = .white
        // The old 64pt dedicated price-label column swallowed too much of
        // the iPhone chart; 32pt still fits numbers like 5,150 at axis font 9.
        // The price is already readable in the contract header and quote strip.
        value.axisFont = .system(size: 9, weight: .medium)
        value.yAxisLabelWidth = 32
        value.indicatorPalette = [MarketPalette.sma, MarketPalette.ema20,
                                  MarketPalette.ema50, MarketPalette.wma]
        value.paneSeparator = backgroundStyle.divider
        value.crosshairLabelBackground = backgroundStyle.raised
        value.crosshairLabelText = MarketPalette.ink
        value.tooltipBackground = backgroundStyle.raised.opacity(0.98)
        value.tooltipText = MarketPalette.ink
        value.legendText = MarketPalette.ink
        value.legendLabel = MarketPalette.muted
        value.candleCornerRadius = 0
        value.candleBodyWidthFactor = 0.75
        // Both styles remain in the native Swift Charts mark pipeline.
        value.hollowRisingCandles = hollowRising
        #if DEBUG
        if isReplay {
            value.hollowRisingCandles = !ProcessInfo.processInfo.arguments.contains("-qihui-native-candles")
        }
        #endif
        value.candleBullish = CandleAppearance.color(candleUp, fallback: MarketPalette.up)
        value.candleBearish = CandleAppearance.color(candleDown, fallback: MarketPalette.down)
        value.showsNeutralDoji = true
        value.dojiCandleColor = CandleAppearance.color(candleDoji, fallback: CandleAppearance.defaultDoji)
        return value
    }

    var body: some View {
        VStack(spacing: 0) {
            chartSurface
                .frame(maxHeight: .infinity)
            if let status = formulaStatus {
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(MarketPalette.muted)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
            }
            if displaySettings.toolbarKinds.contains(.intraday), displaySettings.enabled.contains(.intraday), !isReplay {
                IntradayPane(symbol:symbol,previousSettlement:previousSettlement,isActive:isInteractive)
                    .frame(height:120)
                    .id(symbol)
            }
            HStack(spacing: 6) {
                indicatorToolbar
                // Replaces the badge's historical-window jump action without
                // covering the last candle or reserving chart width for it.
                if !model.isAtLiveEdge {
                    Button {
                        model.scrollToLiveEdge()
                    } label: {
                        Image(systemName: "arrow.right.to.line.compact")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(MarketPalette.accent)
                            .frame(width: 28, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("回到最新K线")
                }
                if model.activeDrawingTool == .polyline {
                    Button("完成") { model.finishPolyline() }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(MarketPalette.accent)
                        .disabled(!model.canFinishPolyline)
                        .accessibilityLabel("完成折线")
                }
                drawingMenu
            }
            .padding(.horizontal, 6)
            .background(backgroundStyle.surface)
        }
        .tradingChartTheme(theme)
        .tradingChartTimeFormatter(chartTimeFormatter)
        .tradingChartPriceFormatter(chartPriceFormatter)
        .tradingChartStrings(chartStrings)
        .background(backgroundStyle.surface)
        .onAppear {
            let started = DevicePerformanceCapture.shared.beginTiming()
            defer { DevicePerformanceCapture.shared.endTiming("chart_appear", started, detail: "symbol=\(symbol) period=\(period) active=\(isInteractive)") }
            model.indicatorUpdateInterval = isReplay ? 0 : 5
            model.onVerticalSwipe = isReplay ? nil : onVerticalSwipe
            model.style = .candles
            model.indicators = displaySettings.indicators(darkAppearance: colorScheme == .dark)
            configureChart()
            if isInteractive || isReplay {
                attachChartFeed()
            } else if model.series.isEmpty {
                // Keep a static chart for the existing pager transition.
                synchronizeBars(incoming: bars)
            }
        }
        .onChange(of: isInteractive) { _, active in
            if active {
                let latest = ChartDisplaySettings.load()
                if displaySettings != latest { displaySettings = latest }
                configureChart()
                attachChartFeed()
            } else {
                if !isReplay { feed.detach(owner: feedOwner) }
                model.cancelDeferredIndicatorUpdate()
                historyTask?.cancel()
                historyTask = nil
                model.activeDrawingTool = nil
                configureChart()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.cancelDeferredIndicatorUpdate() }
            else if isInteractive && !isReplay { attachChartFeed() }
        }
        .onChange(of: colorScheme) { _, scheme in
            model.indicators = displaySettings.indicators(darkAppearance: scheme == .dark)
        }
        .onChange(of: displaySettings) { _, current in
            model.indicators = current.indicators(darkAppearance: colorScheme == .dark)
            current.save()
        }
        .sheet(isPresented: $showingIndicatorSettings) {
            IndicatorSettingsView(settings: displaySettings,
                previewBars: Array((model.series.candles ?? []).suffix(20_000)).map {
                    FormulaBar(open:$0.open,high:$0.high,low:$0.low,close:$0.close,
                               volume:$0.volume,openInterest:$0.openInterest,closeInterest:$0.closeInterest)
                }) { updated in
                displaySettings = updated
            }
        }
        .onDisappear {
            model.cancelDeferredIndicatorUpdate()
            feed.detach(owner: feedOwner)
            model.onEvent = nil
            model.onVerticalSwipe = nil
            historyTask?.cancel()
            historyTask = nil
            model.activeDrawingTool = nil
        }
    }

    // Migration-only integration path. The production default stays native
    // until indicator, drawing, paging and gesture parity has been accepted.
    @ViewBuilder private var chartSurface: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-qihui-klc-candidate") {
            KLineChartCandidate(
                symbol: symbol, period: period, bars: candidateBars,
                palette: .init(
                    dark: colorScheme == .dark, hollow: hollowRising,
                    up: KLineChartCandidate.cssColor(theme.candleBullish, dark: colorScheme == .dark),
                    down: KLineChartCandidate.cssColor(theme.candleBearish, dark: colorScheme == .dark),
                    doji: KLineChartCandidate.cssColor(theme.dojiCandleColor, dark: colorScheme == .dark),
                    background: KLineChartCandidate.cssColor(backgroundStyle.surface, dark: colorScheme == .dark)),
                precision: priceDigits, indicators: candidateIndicators,
                hasMoreHistory: isInteractive && !isReplay && model.hasMoreHistory,
                legacyDrawings: candidateLegacyDrawings,
                onCrosshair: { selectedCandleTime = $0 },
                onHistory: { before in
                    guard isInteractive, !isReplay, model.hasMoreHistory,
                          !model.isLoadingHistory, candidateBars.first?.time == before else {
                        return .init(bars: [], more: false)
                    }
                    await fetchOlderHistory()
                    guard !Task.isCancelled else { return .init(bars: [], more: false) }
                    return .init(bars: candidateBars.filter { $0.time < before }, more: model.hasMoreHistory)
                })
        } else {
            TradingChartView(model: model)
        }
        #else
        TradingChartView(model: model)
        #endif
    }

    // Temporary bridge to the existing historical window. Only actual
    // exchange timestamps cross the web boundary; KLineChart spaces bars.
    private var candidateBars: [MarketBar] {
        (model.series.candles ?? []).compactMap { bar in
            guard let time = sessionAxis.actualTime(for: bar.time) else { return nil }
            return MarketBar(time: time, open: bar.open, high: bar.high, low: bar.low,
                             close: bar.close, preSettlement: nil,
                             volume: Int64(exactly: bar.volume ?? 0) ?? 0,
                             openInterest: bar.openInterest, closeInterest: bar.closeInterest)
        }
    }

    // Read the original saved real timestamps without mutating the legacy store.
    private var candidateLegacyDrawings: [KLineChartCandidate.LegacyDrawing] {
        guard let data = UserDefaults.standard.data(forKey: drawingsStorageKey),
              let old = try? JSONDecoder().decode([ChartDrawing].self, from: data) else { return [] }
        return old.map { drawing in
            let color = drawing.style.color.map {
                String(format: "rgba(%d,%d,%d,%.4f)", Int(($0.red*255).rounded()),
                       Int(($0.green*255).rounded()), Int(($0.blue*255).rounded()), $0.opacity)
            }
            return .init(id: "legacy_" + drawing.id.uuidString, kind: drawing.kind.rawValue,
                         points: drawing.anchors.map {
                            .init(time: Int64($0.time.timeIntervalSince1970), value: $0.price, color: nil)
                         }, locked: drawing.isLocked, color: color, width: drawing.style.lineWidth, dash: drawing.style.dash)
        }
    }

    // Transfer the established calculation outputs, not JavaScript reimplementations.
    private var candidateIndicators: [KLineChartCandidate.Indicator] {
        let colors = theme.indicatorPalette.map { KLineChartCandidate.cssColor($0, dark: colorScheme == .dark) }
        var base = 0
        return model.indicators.compactMap { indicator in
            guard let output = model.output(for: indicator.id) else { return nil }
            func css(_ color: ChartColor?, slot: Int = 0) -> String {
                if let color {
                    return String(format: "rgba(%d,%d,%d,%.4f)", Int((color.red*255).rounded()),
                        Int((color.green*255).rounded()), Int((color.blue*255).rounded()), color.opacity)
                }
                return colors.isEmpty ? "#aaaaaa" : colors[(base + max(0, slot)) % colors.count]
            }
            var figures: [KLineChartCandidate.Figure] = []
            for line in output.lines {
                let points = line.values.compactMap { value -> KLineChartCandidate.Point? in
                    guard value.value.isFinite, let time = sessionAxis.actualTime(for: value.time) else { return nil }
                    return .init(time: time, value: value.value, color: nil)
                }
                figures.append(.init(name: line.name, kind: "line", color: css(line.style.color, slot: line.paletteSlot),
                                     width: line.style.width, dash: line.style.dash, baseline: 0, points: points))
            }
            let up = KLineChartCandidate.cssColor(MarketPalette.up, dark: colorScheme == .dark)
            let down = KLineChartCandidate.cssColor(MarketPalette.down, dark: colorScheme == .dark)
            let neutral = KLineChartCandidate.cssColor(CandleAppearance.defaultDoji, dark: colorScheme == .dark)
            for histogram in output.histograms {
                let points = histogram.bars.compactMap { bar -> KLineChartCandidate.Point? in
                    guard bar.value.isFinite, let time = sessionAxis.actualTime(for: bar.time) else { return nil }
                    let color = bar.color.map { css($0) } ?? (bar.tone == .positive ? up : bar.tone == .negative ? down : neutral)
                    return .init(time: time, value: bar.value, color: color)
                }
                figures.append(.init(name: histogram.name, kind: "bar", color: neutral,
                                     width: 1, dash: [], baseline: histogram.baseline, points: points))
            }
            for level in output.levels where level.value.isFinite {
                let points = candidateBars.map { KLineChartCandidate.Point(time: $0.time, value: level.value, color: nil) }
                figures.append(.init(name: "", kind: "line", color: css(level.color), width: 1,
                                     dash: level.dash, baseline: 0, points: points))
            }
            base += max(1, (output.lines.map(\.paletteSlot).max() ?? 0) + 1)
            return .init(id: indicator.id, name: indicator.displayName, overlay: indicator.placement == .overlay,
                         minimum: output.fixedRange?.lowerBound, maximum: output.fixedRange?.upperBound,
                         figures: figures)
        }
    }

    private var formulaStatus: String? {
        let messages = model.indicators.compactMap { indicator -> String? in
            guard indicator is QihuiFormulaIndicator,
                  let status = model.output(for: indicator.id)?.statusText else { return nil }
            return indicator.displayName + "：" + status
        }
        return messages.isEmpty ? nil : messages.joined(separator: "；")
    }

    private func indicatorLabel(_ title:String,active:Bool)->some View {
        Text(title).font(.system(size:12,weight:active ? .semibold : .regular))
            .foregroundStyle(active ? MarketPalette.accent : MarketPalette.muted)
            .padding(.horizontal,6).frame(height:30).contentShape(Rectangle())
    }
    private var indicatorToolbar: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(MovingAverageType.allCases.filter { displaySettings.toolbarAverages.contains($0) }) { type in
                        Button {
                            var updated=displaySettings
                            updated.toggleAverageGroup(type)
                            displaySettings=updated
                        } label: {
                            indicatorLabel(type.title,active:displaySettings.activeAverages.contains(type))
                        }.buttonStyle(.plain)
                        .contextMenu { Button("设置参数",systemImage:"slider.horizontal.3") { showingIndicatorSettings=true } }
                    }
                    ForEach((ChartDisplaySettings.mainKinds + ChartDisplaySettings.subKinds).filter { displaySettings.toolbarKinds.contains($0) }) { kind in
                        Button { displaySettings=displaySettings.toggle(kind) } label: {
                            indicatorLabel(kind.title,active:displaySettings.enabled.contains(kind))
                        }.buttonStyle(.plain)
                        .contextMenu { Button("设置参数",systemImage:"slider.horizontal.3") { showingIndicatorSettings=true } }
                    }
                    ForEach(displaySettings.formulas.filter { displaySettings.toolbarFormulas.contains($0.id) }) { formula in
                        Button {
                            var updated=displaySettings
                            if let i=updated.formulas.firstIndex(where:{$0.id==formula.id}) {
                                updated.formulas[i].enabled.toggle()
                                displaySettings=updated
                            }
                        } label: {
                            indicatorLabel(formula.name,active:formula.enabled)
                        }.buttonStyle(.plain)
                    }
                }
            }
            Button {
                showingIndicatorSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14))
                    .foregroundStyle(MarketPalette.ink)
                    .frame(width: 34, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("指标参数设置")
        }
    }

    private var drawingMenu: some View {
        Menu {
            Section("画线工具") {
                Button("水平线", systemImage: "minus") { choose(.horizontalLine) }
                Button("趋势线", systemImage: "chart.line.uptrend.xyaxis") { choose(.trendLine) }
                Button("折线", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { choose(.polyline) }
                Button("射线", systemImage: "arrow.up.right") { choose(.ray) }
                Button("水平射线",systemImage:"arrow.right") { choose(.horizontalRay) }
                Button("垂直线",systemImage:"line.diagonal") { choose(.verticalLine) }
                Button("矩形区域",systemImage:"rectangle") { choose(.rectangle) }
                Button("平行通道（三点）",systemImage:"line.3.horizontal") { choose(.parallelChannel) }
                Button("黄金分割",systemImage:"ruler") { choose(.fibonacci) }
                Button("价格测量",systemImage:"arrow.up.and.down") { choose(.priceMeasure) }
                Button("时间测量",systemImage:"arrow.left.and.right") { choose(.timeMeasure) }
            }
            if model.activeDrawingTool != nil {
                Button("取消画线", systemImage: "xmark") { model.activeDrawingTool = nil }
            }
            if model.selectedDrawingID != nil {
                Button("删除选中画线", systemImage: "trash", role: .destructive) {
                    model.deleteSelectedDrawing()
                }
            }
            if !model.drawings.isEmpty {
                Button("清空当前合约画线", systemImage: "trash.slash", role: .destructive) {
                    model.removeAllDrawings()
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: model.activeDrawingTool == nil ? "pencil.tip" : "pencil.tip.crop.circle.badge.plus")
                Text("画线")
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(model.activeDrawingTool == nil ? MarketPalette.ink : MarketPalette.accent)
            .padding(.horizontal, 5)
            .frame(height: 32)
        }
        .accessibilityLabel("图表画线工具")
    }

    private func choose(_ tool: DrawingKind) {
        model.activeDrawingTool = model.activeDrawingTool == tool ? nil : tool
    }

    @MainActor
    private func attachChartFeed() {
        let started = DevicePerformanceCapture.shared.beginTiming()
        defer { DevicePerformanceCapture.shared.endTiming("chart_attach", started, detail: "symbol=\(symbol) period=\(period)") }
        feed.attach(key: feedKey, owner: feedOwner, fallback: bars,
                    receiveTail: { incoming in
            synchronizeTail(incoming)
        }) { _, incoming in
            synchronizeBars(incoming: incoming)
        }
    }

    @MainActor
    private func configureChart() {
        model.onEvent = { event in
            switch event {
            case .crosshairChanged(let state):
                selectedCandleTime = state.flatMap { sessionAxis.actualTime(for: $0.time) }
            case .drawing:
                saveDrawings()
            case .approachedHistoryStart:
                guard isInteractive, !isReplay, historyTask == nil else { return }
                historyTask = Task { @MainActor in
                    await fetchOlderHistory()
                    historyTask = nil
                }
            default:
                break
            }
        }
    }

    /// Real SSE deltas replace or append a single candle, using the upstream
    /// API directly. No full-series comparison, history scan or quote synthesis.
    @MainActor
    private func synchronizeTail(_ incoming: [MarketBar]) {
        guard let last = incoming.last else { return }
        guard !model.series.isEmpty else {
            synchronizeBars(incoming: incoming)
            return
        }
        let started = ProcessInfo.processInfo.systemUptime
        if sessionAxis.chartTime(for: last.time) == nil {
            sessionAxis.register([last.time], period: period)
        }
        guard sessionAxis.chartTime(for: last.time) != nil,
              model.update(chartCandle(last), interval: interval) != .ignored else {
            synchronizeBars(incoming: incoming)
            return
        }
        model.currentPrice = last.close
        if DevicePerformanceCapture.shared.running {
            DevicePerformanceCapture.shared.record("chart_tail bars=\(incoming.count) model_ms=\((ProcessInfo.processInfo.systemUptime-started)*1000)")
        }
        KlineDiagnostics.chartUpdated(symbol: symbol, period: period, newest: last, started: started)
        if isReplay, model.series.candles?.last == chartCandle(last) {
            onReplayApplied?(last, (ProcessInfo.processInfo.systemUptime - started) * 1000)
        }
    }

    @MainActor
    private func synchronizeBars(incoming: [MarketBar]) {
        guard !incoming.isEmpty else { return }
        let modelStarted = ProcessInfo.processInfo.systemUptime
        defer {
            if DevicePerformanceCapture.shared.running {
                DevicePerformanceCapture.shared.record("chart_snapshot bars=\(incoming.count) model_ms=\((ProcessInfo.processInfo.systemUptime-modelStarted)*1000)")
            }
            KlineDiagnostics.chartUpdated(symbol: symbol, period: period, newest: incoming.last, started: modelStarted)
            if isReplay, let last = incoming.last,
               let plotted = model.series.candles?.last, plotted == chartCandle(last) {
                onReplayApplied?(last, (ProcessInfo.processInfo.systemUptime - modelStarted) * 1000)
            }
        }
        sessionAxis.register(incoming.map(\.time), period: period)
        if !drawingsRestored {
            restoreDrawings()
            drawingsRestored = true
        }
        // Let TradingChart itself normalize, prepend and compare series.
        // The authoritative SDK window replaces its overlap exactly.
        var desired = ChartSeries(candles: incoming.map(chartCandle), interval: interval)
        desired.prepend(model.series)
        if desired != model.series {
            if let last = desired.candles?.last, !model.series.isEmpty {
                var nativeUpdate = model.series
                let result = nativeUpdate.upsert(last, maxCount: nil)
                if result != .ignored && nativeUpdate == desired {
                    model.update(last, interval: interval)
                    model.currentPrice = incoming.last?.close
                    return
                }
            }
            model.setSeries(desired, scroll: model.series.isEmpty ? .liveEdge : .automatic)
            model.hasMoreHistory = !isReplay && remainingHistory > 0 && incoming[0].time > historyCutoff && exhaustedHistoryBefore != model.series.firstTime.flatMap { sessionAxis.actualTime(for: $0) }
        }
        model.currentPrice = incoming.last?.close
    }

    private func chartCandle(_ bar: MarketBar) -> Candle {
        Candle(time: sessionAxis.chartTime(for: bar.time)
                   ?? Date(timeIntervalSince1970: Double(bar.time)),
               open: bar.open, high: bar.high, low: bar.low, close: bar.close,
               volume: Double(bar.volume), openInterest: bar.openInterest,
                closeInterest: bar.closeInterest)
    }

    // Unlike chart indicator settings, drawing anchors must be stored with real
    // exchange timestamps. The chart uses synthetic, gap-free X coordinates.
    private var drawingsStorageKey: String {
        "qihui.real-time-drawings." + symbol + "." + String(period)
    }

    @MainActor
    private func saveDrawings() {
        let physical: [ChartDrawing] = model.drawings.compactMap { drawing in
            var copy = drawing
            let anchors = drawing.anchors.compactMap { anchor -> ChartAnchor? in
                guard let real = sessionAxis.nearestActual(for: anchor.time) else { return nil }
                return ChartAnchor(time: Date(timeIntervalSince1970: Double(real)), price: anchor.price)
            }
            guard anchors.count == drawing.anchors.count else { return nil }
            copy.anchors = anchors
            return copy
        }
        if let data = try? JSONEncoder().encode(physical) {
            UserDefaults.standard.set(data, forKey: drawingsStorageKey)
        }
    }

    @MainActor
    private func restoreDrawings() {
        guard let data = UserDefaults.standard.data(forKey: drawingsStorageKey),
              let saved = try? JSONDecoder().decode([ChartDrawing].self, from: data) else { return }
        model.drawings = saved.compactMap { drawing in
            var copy = drawing
            let anchors = drawing.anchors.compactMap { anchor -> ChartAnchor? in
                let real = Int64(anchor.time.timeIntervalSince1970)
                guard let mapped = sessionAxis.chartTime(for: real) else { return nil }
                return ChartAnchor(time: mapped, price: anchor.price)
            }
            guard anchors.count == drawing.anchors.count else { return nil }
            copy.anchors = anchors
            return copy
        }
    }

    @MainActor
    private func fetchOlderHistory() async {
        guard !model.isLoadingHistory, model.hasMoreHistory,
              let first = model.series.firstTime else { return }
        model.isLoadingHistory = true
        defer { model.isLoadingHistory = false }
        guard let before = sessionAxis.actualTime(for: first), before > historyCutoff, remainingHistory > 0 else {
            model.hasMoreHistory = false
            model.isLoadingHistory = false
            return
        }
        do {
            let requested = min(KlineStartupMerge.historyPageCount, remainingHistory)
            guard requested > 0 else { model.hasMoreHistory = false; return }
            let depth = min(8964, min(max(500, historyBudget + 300), max(500, model.series.count + requested)))
            let requestStarted = DevicePerformanceCapture.shared.beginTiming()
            let page: [MarketBar]
            do {
                page = try await MarketDataService.fetchOlder(
                    symbol: symbol, period: period, before: before,
                    count: max(5, requested), depth: depth
                )
                DevicePerformanceCapture.shared.endTiming("history_request", requestStarted, detail: "symbol=\(symbol) period=\(period) depth=\(depth) requested=\(requested) returned=\(page.count)")
            } catch {
                DevicePerformanceCapture.shared.endTiming("history_request", requestStarted, detail: "symbol=\(symbol) period=\(period) depth=\(depth) failed=true cancelled=\(Task.isCancelled)")
                throw error
            }
            try Task.checkCancellation()
            let older = Array(page.filter { $0.time >= historyCutoff }.suffix(min(requested, remainingHistory)))
            guard !older.isEmpty else {
                exhaustedHistoryBefore = before
                model.hasMoreHistory = false
                return
            }
            sessionAxis.register(older.map(\.time), period: period)
            model.prependHistory(ChartSeries(candles: older.map(chartCandle), interval: interval))
            if remainingHistory == 0 || older.count < page.count || older.count < requested {
                model.hasMoreHistory = false
            }
        } catch is CancellationError {
            model.isLoadingHistory = false
        } catch {
            // A legacy VPS gateway may not yet support paging. Stop repeated
            // retries rather than freezing the chart's working interactions.
            model.isLoadingHistory = false
            if !Task.isCancelled { model.hasMoreHistory = false }
        }
    }
}
