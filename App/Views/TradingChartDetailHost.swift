import SwiftUI
import Combine
import TradingChart

@MainActor
struct TradingChartDetailHost: View {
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
    var hideClassicToolbar = false
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @AppStorage(ThemePalette.revisionKey) private var themeRevision = 0
    @StateObject private var native = TradingChartFeedBinding(model: Self.makeModel())
    @State private var localSettings = ChartDisplaySettings.load()
    @State private var historyTask: Task<Void, Never>?
    @State private var historyIssue: String?
    @State private var issues: [UUID:String] = [:]
    @State private var confirmClear = false
    @State private var restored = false
    @State private var savedDrawings: [ChartDrawing] = []
    @State private var frames: [UUID:TradingChartPineOutput] = [:]
    @State private var frameContext: FormulaContext?
    var candleAppearance = CandleAppearanceStyle()

    private struct FormulaContext: Equatable {
        let key: String
        let active: Bool
        let tick, multiplier: Double?
        let formulas: [FormulaDefinition]
    }

    private static func makeModel() -> TradingChartModel {
        var c = TradingChartConfiguration()
        c.viewport.candleVisibleBars = 52
        c.viewport.minVisibleBars = 5
        c.viewport.trailingPaddingBars = 0.7
        c.viewport.maxTrailingPaddingFraction = 0.04
        c.showsPriceBadge = false
        c.showsCurrentPriceLine = true
        c.showsLegend = true
        c.showsHighLowMarkers = true
        c.stylePicker = nil
        c.isDrawingEnabled = true
        c.isCrosshairEnabled = true
        c.isZoomEnabled = true
        c.paneHeight = 110
        c.historyPrefetchThreshold = .visibleWindows(1)
        c.maxLiveBarCount = nil
        return TradingChartModel(style: .candles, configuration: c)
    }
    private var model: TradingChartModel { native.model }
    private var settings: ChartDisplaySettings { externalSettings?.wrappedValue ?? localSettings }
    private var mode: String {
        _ = themeRevision
        return ThemeAppearancePreferences.resolve(ThemePalette.storedMode, light: scheme != .dark)
    }
    private var active: Bool { isInteractive && scene == .active }
    private var selection: TradingChartNativeStudies { .init(settings: settings, mode: mode) }
    private var context: FormulaContext {
        var formulas = selection.formulas
        var tick = priceTick
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-tradingchart-formula-probe") && ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
            tick = tick ?? 1
            let source = ProcessInfo.processInfo.environment["QIHUI_TEST_PINE_SOURCE"] ??
                "//@version=6\nindicator(\"LINE1\", overlay=true)\nplot(ta.ema(close,5),title=\"LINE1\",color=color.yellow)"
            formulas = [FormulaDefinition(id: UUID(uuidString:"30000000-0000-0000-0000-000000000001")!,
                name:"Pine test", source:source, enabled:true, pine:true)]
        }
        #endif
        return .init(key:feedKey, active:active, tick:tick, multiplier:contractMultiplier, formulas:formulas)
    }
    private var theme: TradingChartTheme {
        var t = TradingChartTheme.standard
        t.bullish = candleAppearance.up; t.bearish = candleAppearance.down
        t.candleBullish = candleAppearance.up; t.candleBearish = candleAppearance.down
        t.hollowRisingCandles = candleAppearance.hollow
        t.showsNeutralDoji = true; t.dojiCandleColor = .white
        t.candleCornerRadius = 0; t.candleBodyWidthFactor = 0.75
        t.grid = mode == "wenhua" ? Color(red: 37.0 / 255, green: 21.0 / 255, blue: 21.0 / 255) : backgroundStyle.divider.opacity(0.25)
        t.axisLabel = MarketPalette.muted; t.axisFont = .system(size:9, weight:.medium); t.yAxisLabelWidth = 42
        t.crosshair = MarketPalette.ink.opacity(0.65); t.line = MarketPalette.accent
        t.currentPriceLine = MarketPalette.accent.opacity(0.65)
        t.paneSeparator = backgroundStyle.divider
        t.crosshairLabelBackground = backgroundStyle.raised; t.crosshairLabelText = MarketPalette.ink
        t.tooltipBackground = backgroundStyle.raised; t.tooltipText = MarketPalette.ink
        t.legendText = MarketPalette.ink; t.legendLabel = MarketPalette.muted
        return t
    }
    private var timeFormatter: TimeFormatter {
        let mapping = native.axis, daily = period >= 86400
        return TimeFormatter { date, _, context in
            guard let real = mapping.nearestActual(for:date) else { return "" }
            let f = DateFormatter()
            f.timeZone = TimeZone(identifier:"Asia/Shanghai")
            f.dateFormat = context == .crosshair || !daily ? "MM/dd HH:mm" : "MM/dd"
            return f.string(from:Date(timeIntervalSince1970:Double(real)))
        }
    }
    private var priceFormatter: PriceFormatter {
        let digits = MarketPricePrecision.digits(tick:priceTick, observations:[])
        return PriceFormatter { value, context in
            switch context {
            case .compact: return PriceFormatter.automatic.format(value,context:.compact)
            case .legend: return MarketPricePrecision.format(value,digits:max(2,digits))
            case .axis,.badge,.crosshair: return MarketPricePrecision.format(value,digits:digits)
            }
        }
    }
    var body: some View {
        let current = context
        VStack(spacing:0) {
            TradingChartView(model:model)
                .tradingChartTheme(theme)
                .tradingChartTimeFormatter(timeFormatter)
                .tradingChartPriceFormatter(priceFormatter)
                .tradingChartStrings(TradingChartStrings.localized(for:Locale(identifier:"zh-Hans")))
                .frame(maxHeight:.infinity).allowsHitTesting(active)
                .accessibilityIdentifier("tradingchart.detail.chart")
                #if DEBUG
                .overlay {
                    if ProcessInfo.processInfo.arguments.contains("-tradingchart-gesture-probe") {
                        Color.clear.frame(width:156,height:140).accessibilityElement(children:.ignore)
                            .accessibilityIdentifier("tradingchart.detail.plot.interior").allowsHitTesting(false)
                    }
                }
                #endif
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
                Text(verbatim:"count=\(native.rows.count) \(Int64(model.visibleTimeRange.lowerBound.timeIntervalSince1970)):\(Int64(model.visibleTimeRange.upperBound.timeIntervalSince1970))")
                    .font(.system(size:8)).lineLimit(1).frame(height:12).accessibilityIdentifier("tradingchart.detail.viewport")
            }
            if ProcessInfo.processInfo.arguments.contains("-tradingchart-formula-probe") {
                Text(verbatim:"pine=\(model.indicators.filter { $0 is TradingChartPineOutput }.count)")
                    .font(.system(size:8)).accessibilityIdentifier("tradingchart.detail.pine")
                Text(verbatim:frames.values.map { $0.visualCounts + " pending=" + $0.unsupported.joined(separator:",") }.sorted().joined(separator:";"))
                    .font(.system(size:8)).lineLimit(1).accessibilityIdentifier("tradingchart.detail.visual")
            }
            #endif
            if frameContext == current {
                ForEach(current.formulas) { f in
                    if let issue = issues[f.id] { Text("\(f.name)：\(issue)").font(.caption2).foregroundStyle(MarketPalette.muted).lineLimit(1) }
                }
            }
            if let historyIssue { Text(historyIssue).font(.caption2).foregroundStyle(MarketPalette.muted) }
            if model.activeDrawingTool == .polyline {
                Button("完成折线") { model.finishPolyline() }.disabled(!model.canFinishPolyline)
                    .font(.caption).foregroundStyle(MarketPalette.accent)
            }
            if !immersive && !hideClassicToolbar { toolbar }
        }
        .background(immersive ? ImmersivePalette.chart : backgroundStyle.chart)
        .onAppear { refresh() }
        .onChange(of:active) { _,_ in refresh() }
        .onChange(of:native.rows) { _,rows in if !rows.isEmpty { restoreDrawings() } }
        .onChange(of:settings) { _,_ in installIndicators() }
        .onChange(of:mode) { _,_ in installIndicators() }
        .onChange(of:themeRevision) { _,_ in installIndicators() }
        .onChange(of:historyActive) { _,enabled in if !enabled { cancelHistory() } }
        .onChange(of:externalDrawingCommand) { _,command in if let command { applyDrawing(command.action) } }
        .onDisappear { stop() }
        .task(id:current) { await followFormulas(current) }
        .confirmationDialog("清空当前合约画线",isPresented:$confirmClear,titleVisibility:.visible) {
            Button("清空",role:.destructive) { applyDrawing("clear") }
        }
        .sheet(isPresented:$showingIndicatorSettings) {
            IndicatorSettingsView(settings:settings,pineMarket:PineChartSnapshot(symbol:symbol,period:period,
                tick:priceTick,multiplier:contractMultiplier,bars:native.rows),toolbarVisibilityOnly:immersive,nativeOnly:true) { updated in
                    updateSettings { $0 = updated }
                }
        }
    }
    private func updateSettings(_ change:(inout ChartDisplaySettings)->Void) {
        var s = settings; change(&s)
        if let externalSettings { externalSettings.wrappedValue = s }
        else { localSettings = s; s.save() }
    }
    private func installIndicators() {
        var list = selection.indicators
        if frameContext == context {
            for f in context.formulas {
                if let output = frames[f.id], output.matches(axis:native.axis) { list.append(output) }
            }
        }
        model.indicators = list
    }
    private func followFormulas(_ current:FormulaContext) async {
        guard !Task.isCancelled else { return }
        frameContext = current; frames = [:]; issues = [:]; installIndicators()
        guard current.active,!current.formulas.isEmpty else { return }
        let (stream,continuation) = AsyncStream<[MarketBar]>.makeStream(bufferingPolicy:.bufferingNewest(1))
        let sub = native.$rows.sink { _ = continuation.yield($0) }
        defer { sub.cancel(); continuation.finish() }
        var last:[MarketBar]?
        for await rows in stream {
            guard !Task.isCancelled else { return }
            guard native.key == current.key, rows != last else { continue }
            last = rows
            guard !rows.isEmpty,rows.count <= 8964 else {
                frames = [:]; issues = rows.isEmpty ? [:] : Dictionary(uniqueKeysWithValues:current.formulas.map { ($0.id,"历史数据超限") }); installIndicators(); continue
            }
            let axis = native.axis
            let market = PineChartSnapshot(symbol:symbol,period:period,tick:current.tick,multiplier:current.multiplier,bars:rows)
            var next:[UUID:TradingChartPineOutput] = [:], problems:[UUID:String] = [:]
            for f in current.formulas {
                do {
                    try Task.checkCancellation()
                    let frame = try await PineFormulaRuntime.shared.evaluate(market.request(for:f))
                    let output = TradingChartPineOutput(formula:f,frame:frame,rows:rows,axis:axis)
                    guard output.missingTimes.isEmpty, output.matches(axis:native.axis) else { problems[f.id] = "等待最新时间坐标"; continue }
                    if !output.unsupported.isEmpty { problems[f.id] = "部分绘图尚未支持：" + output.unsupported.joined(separator:"、") }
                    next[f.id] = output
                } catch is CancellationError { return }
                catch { problems[f.id] = error.localizedDescription }
            }
            guard !Task.isCancelled,native.key == current.key,frameContext == current else { return }
            frames = next; issues = problems; installIndicators()
        }
    }
    private var toolbar:some View {
        HStack(spacing:2) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:3) {
                    ForEach(MovingAverageType.allCases.filter { settings.toolbarAverages.contains($0) && TradingChartNativeStudies.supports($0) }) { type in
                        Button { updateSettings { $0.toggleAverageGroup(type) } } label: { label(type.title,settings.activeAverages.contains(type)) }.buttonStyle(.plain)
                    }
                    ForEach((ChartDisplaySettings.mainKinds+ChartDisplaySettings.subKinds).filter { settings.toolbarKinds.contains($0) && TradingChartNativeStudies.supports($0) }) { kind in
                        Button { updateSettings { $0 = $0.toggle(kind) } } label: { label(kind.title,settings.enabled.contains(kind)) }.buttonStyle(.plain)
                    }
                    ForEach(settings.formulas.filter { settings.toolbarFormulas.contains($0.id) }) { f in
                        Button { updateSettings { s in if let i=s.formulas.firstIndex(where:{$0.id==f.id}) { s.formulas[i].enabled.toggle() } } } label: { label(f.name,f.enabled) }.buttonStyle(.plain)
                    }
                }
            }
            Rectangle().fill(backgroundStyle.divider.opacity(0.55)).frame(width:0.5,height:18)
            Button { showingIndicatorSettings=true } label: {
                Image(systemName:"slider.horizontal.3").font(.system(size:15)).foregroundStyle(MarketPalette.ink).frame(width:34,height:32)
            }.buttonStyle(.plain).accessibilityLabel("指标参数设置")
            VelaDrawingPopover(immersive:false,chooseDrawing:applyDrawing,confirmClear:{ confirmClear=true },nativeDrawing:true)
        }.padding(.horizontal,6).accessibilityElement(children:.contain).accessibilityIdentifier("classic.detail.toolbar")
    }
    private func label(_ title:String,_ enabled:Bool)->some View {
        Text(title).font(.system(size:12,weight:enabled ? .semibold:.regular)).foregroundStyle(enabled ? MarketPalette.accent:MarketPalette.muted)
            .padding(.horizontal,6).frame(height:30).contentShape(Rectangle())
    }
    private func refresh() {
        guard active else { stop(); return }
        if externalSettings == nil { localSettings = ChartDisplaySettings.load() }
        model.onEvent = { event in
            switch event {
            case .crosshairChanged(let state): selectedCandleTime = state.flatMap { native.axis.actualTime(for:$0.time) }
            case .drawing(let event): saveEvent(event)
            case .approachedHistoryStart: loadHistory()
            default: break
            }
        }
        model.onVerticalSwipe = { direction in
            guard model.activeDrawingTool == nil,model.crosshairTime == nil else { return }
            onVerticalSwipe?(direction)
        }
        model.hasMoreHistory = true
        native.attach(feed,key:feedKey,period:period,fallback:bars)
        restoreDrawings(); installIndicators()
    }
    private func stop() {
        cancelHistory(); native.detach(); model.onEvent=nil; model.onVerticalSwipe=nil
        model.cancelDeferredIndicatorUpdate(); model.activeDrawingTool=nil
    }
    private func cancelHistory() { historyTask?.cancel(); historyTask=nil; model.isLoadingHistory=false }
    private func loadHistory() {
        guard active,historyActive,historyTask==nil,model.hasMoreHistory,let before=native.rows.first?.time else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") { return }
        #endif
        let key=feedKey
        model.isLoadingHistory=true
        historyTask=Task { @MainActor in
            defer { if !Task.isCancelled { historyTask=nil; model.isLoadingHistory=false } }
            do {
                let page=try await MarketDataService.fetchOlder(symbol:symbol,period:period,before:before,count:300,depth:10_000)
                try Task.checkCancellation()
                guard native.key==key else { return }
                if page.isEmpty { model.hasMoreHistory=false }
                else if !native.prepend(page,key:key,before:before) { historyIssue="历史行情窗口已更新"; return }
                historyIssue=nil
            } catch MarketDataError.noData {
                if !Task.isCancelled && native.key==key { model.hasMoreHistory=false }
            } catch {
                if !Task.isCancelled && native.key==key { historyIssue="历史行情暂不可用"; model.hasMoreHistory=false }
            }
        }
    }
    private var drawingKey:String { "qihui.real-time-drawings."+symbol+"."+String(period) }
    private func restoreDrawings() {
        guard native.key==feedKey,!native.rows.isEmpty else { return }
        if !restored {
            savedDrawings=UserDefaults.standard.data(forKey:drawingKey).flatMap { try? JSONDecoder().decode([ChartDrawing].self,from:$0) } ?? []
            restored=true
        }
        let mapped=savedDrawings.compactMap { drawing -> ChartDrawing? in
            var copy=drawing
            let anchors=drawing.anchors.compactMap { a -> ChartAnchor? in
                guard let t=native.axis.chartTime(for:Int64(a.time.timeIntervalSince1970.rounded())) else { return nil }
                return ChartAnchor(time:t,price:a.price)
            }
            guard anchors.count==drawing.anchors.count else { return nil }
            copy.anchors=anchors; return copy
        }
        if model.drawings != mapped { model.drawings=mapped }
    }
    private func persist() {
        guard restored,let data=try? JSONEncoder().encode(savedDrawings) else { return }
        UserDefaults.standard.set(data,forKey:drawingKey)
    }
    private func saveEvent(_ event:DrawingEvent) {
        guard restored,native.key==feedKey else { return }
        switch event {
        case .added(let drawing),.changed(let drawing):
            var copy=drawing
            let anchors=drawing.anchors.compactMap { a -> ChartAnchor? in
                guard let t=native.axis.nearestActual(for:a.time) else { return nil }
                return ChartAnchor(time:Date(timeIntervalSince1970:Double(t)),price:a.price)
            }
            guard anchors.count==drawing.anchors.count else { return }
            copy.anchors=anchors
            if let i=savedDrawings.firstIndex(where:{$0.id==copy.id}) { savedDrawings[i]=copy } else { savedDrawings.append(copy) }
        case .removed(let id): savedDrawings.removeAll{$0.id==id}
        case .selectionChanged: return
        }
        persist()
    }
    private func applyDrawing(_ action:String) {
        switch action {
        case "cancel","edit": model.activeDrawingTool=nil
        case "clear": model.activeDrawingTool=nil; model.removeAllDrawings(); savedDrawings=[]; persist()
        case "eraser": model.deleteSelectedDrawing()
        default: model.activeDrawingTool=VelaDrawingPopover.nativeTools[action]
        }
    }
}
