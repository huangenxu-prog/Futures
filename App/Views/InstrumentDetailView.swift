import SwiftUI
import UIKit
import WebKit
import Combine

struct InstrumentDetailView: View {
    private var backgroundStyle = MarketBackgroundStyle()
    let instrument: FuturesInstrument
    let selectedContract: MarketDataService.ContractQuote?
    @State private var period = "15分"
    @AppStorage(QihuiInterfaceStyle.key) private var interfaceStyle = QihuiInterfaceStyle.defaultValue
    private var immersive: Bool { QihuiInterfaceStyle.isImmersive(interfaceStyle) }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.mainContracts) private var contracts
    @Environment(\.futuresCatalog) private var catalog
    @Environment(\.scenePhase) private var phase
    @Environment(\.qihuiThemeRevision) private var themeRevision
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var favorites: Favorites

    init(instrument: FuturesInstrument, selectedContract: MarketDataService.ContractQuote? = nil, sequence: [FuturesInstrument] = []) {
        self.instrument = instrument
        self.selectedContract = selectedContract
        // Keep the caller's sequence parameter for source compatibility.
        // Detail is now a single selected instrument, not a swipe pager.
    }

    var body: some View {
        DetailPager(revision: .init(period: period, identities: contracts.mapValues(\.identity), catalog: catalog,
                                    phase: phase, immersive: immersive, themeRevision: themeRevision, colorScheme: colorScheme)) {
            AnyView(InstrumentDetailPage(instrument: instrument,
                selectedContract: selectedContract,
                period: $period, isActive: true, goBack: { dismiss() }, immersive: immersive)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("detail.page." + instrument.id)
                .environment(\.mainContracts, contracts)
                .environment(\.futuresCatalog, catalog)
                .environment(\.scenePhase, phase)
                .environmentObject(favorites))
        }
        .id(instrument.id)
        .padding(.top, immersive ? -8 : 0)
        .background((immersive ? ImmersivePalette.chart : (ThemePalette.storedMode == "light" ? backgroundStyle.raised : backgroundStyle.surface)).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { NotificationCenter.default.post(name: .qihuiDetailVisibility, object: true) }
        .onDisappear { NotificationCenter.default.post(name: .qihuiDetailVisibility, object: false) }
    }
}

// Detail navigation is button-only. Scope system pop suppression to this
// controller's lifetime; do not modify the rest of the navigation stack.
private final class DetailPageController: UIPageViewController {
    private var active = false
    private weak var scopedNavigation: UINavigationController?
    private var savedGestures: [(recognizer: UIGestureRecognizer, enabled: Bool)] = []

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        active = true
        enforceNavigationPolicy()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        active = true
        // SwiftUI may finish configuring its navigation controller during
        // appearance. Reapply once, with the original values still saved.
        enforceNavigationPolicy()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        releaseNavigationPolicy()
    }

    func enforceNavigationPolicy() {
        guard active, let nav = navigationController else { return }
        if scopedNavigation !== nav {
            restoreGestures()
            scopedNavigation = nav
        }
        // Save each original state only once per appearance. No navigation
        // controller delegate, private API, or app-wide gesture setting.
        if #available(iOS 26.0, *) {
            suppress(nav.interactiveContentPopGestureRecognizer)
        }
        suppress(nav.interactivePopGestureRecognizer)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-nav-pop-diagnostics") {
            func status(_ gesture: UIGestureRecognizer?) -> String {
                guard let gesture else { return "absent" }
                return gesture.isEnabled ? "on" : "off"
            }
            var content = "unavailable"
            if #available(iOS 26.0, *) {
                content = status(nav.interactiveContentPopGestureRecognizer)
            }
            let value = "nav=present content=" + content + " edge=" + status(nav.interactivePopGestureRecognizer)
            view.accessibilityValue = value
            print("DETAIL_NAV_POLICY " + value)
        }
        #endif
    }

    private func suppress(_ gesture: UIGestureRecognizer?) {
        guard let gesture else { return }
        if !savedGestures.contains(where: { $0.recognizer === gesture }) {
            savedGestures.append((gesture, gesture.isEnabled))
        }
        if gesture.isEnabled { gesture.isEnabled = false }
    }

    private func restoreGestures() {
        for saved in savedGestures { saved.recognizer.isEnabled = saved.enabled }
        savedGestures.removeAll()
        scopedNavigation = nil
    }

    func releaseNavigationPolicy() {
        active = false
        restoreGestures()
    }
}

private struct DetailPager: UIViewControllerRepresentable {
    // Root controllers depend on structure and contract identities, not every market tick.
    // Quotes continue through the existing native Combine notification publisher.
    struct Revision: Equatable {
        let period: String
        let identities: [String: MarketDataService.MainContract]
        let catalog: [FuturesInstrument]
        let phase: ScenePhase
        let immersive: Bool
        let themeRevision: Int
        let colorScheme: ColorScheme
    }
    let revision: Revision
    let content: () -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        // Preserve the existing safe-area and chart layout, but mount one
        // host only. No custom pan/edge recognizers, no adjacent hosts and
        // no page data source means no user-driven page transitions.
        let pager = DetailPageController(transitionStyle: .scroll, navigationOrientation: .vertical)
        pager.view.clipsToBounds = true
        pager.view.accessibilityIdentifier = "detail.viewport"
        for scroll in pager.view.subviews.compactMap({ $0 as? UIScrollView }) {
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.alwaysBounceVertical = false
            scroll.panGestureRecognizer.isEnabled = false
            scroll.isScrollEnabled = false
        }
        let host = UIHostingController(rootView: content())
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        context.coordinator.host = host
        pager.dataSource = nil
        pager.setViewControllers([host], direction: .forward, animated: false)
        #if DEBUG
        pager.view.accessibilityValue = "pages=1"
        #endif
        return pager
    }

    func updateUIViewController(_ pager: UIPageViewController, context: Context) {
        let previous = context.coordinator.parent.revision
        context.coordinator.parent = self
        (pager as? DetailPageController)?.enforceNavigationPolicy()
        // Preserve the active host and avoid root refresh on ordinary ticks.
        if previous != revision {
            context.coordinator.host?.rootView = content()
        }
    }

    static func dismantleUIViewController(_ pager: UIPageViewController, coordinator: Coordinator) {
        (pager as? DetailPageController)?.releaseNavigationPolicy()
        coordinator.host = nil
    }

    @MainActor final class Coordinator {
        var parent: DetailPager
        var host: UIHostingController<AnyView>?
        init(_ parent: DetailPager) { self.parent = parent }
    }
}

private struct InstrumentDetailPage: View {
    private var backgroundStyle = MarketBackgroundStyle()
    @Environment(\.mainContracts) private var contracts
    @EnvironmentObject private var favorites: Favorites
    @State private var showOptions = false
    @State private var analysisDestination: TermStructureView.Destination?
    @State private var fullTradeContract: PaperContract?
    @State private var showStatistics = false
    @State private var showNoChartIndicators = false
    @State private var idleIndicatorSettings = ChartDisplaySettings.load()
    private let immersive: Bool
    @State private var showContracts = false
    @State private var showChartIndicatorSettings = false
    private let instrument: FuturesInstrument
    private let isActive: Bool
    let goBack: () -> Void
    @Binding private var period: String
    @State private var selectedContract: MarketDataService.ContractQuote?

    init(instrument: FuturesInstrument, selectedContract: MarketDataService.ContractQuote?, period: Binding<String>, isActive: Bool, goBack: @escaping () -> Void, immersive: Bool) {
        self.instrument = instrument
        self.goBack = goBack
        self.immersive = immersive
        self.isActive = isActive
        _period = period
        _selectedContract = State(initialValue: selectedContract)
    }

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("qihui.chart.period-order.v1") private var storedPeriodOrder = ""
    @State private var showPeriodOrder = false
    @State private var rawBars: [MarketBar] = []
    @State private var liveKlineReady = false
    private var chartCacheKey: String? {
        guard let delivery = chartDelivery, !delivery.isEmpty, chartSymbol != instrument.id else { return nil }
        return MarketDataService.configuredHost + "/" + chartKey
    }
    @State private var chartFeed = DirectChartFeed<[MarketBar]>()
    @State private var liveQuote: MarketDataService.MainContract?
    @State private var selectedCandleTime: Int64? = nil
    @State private var loadError: String? = nil
    @State private var loading = false
    @State private var statisticsQuote: MarketDataService.ContractQuote?
    @State private var currentPriceTick: Double?
    @State private var currentVolumeMultiple: Double?
    @AppStorage("qihui.chart.period-hidden.v1") private var hiddenPeriods = "3分,10分,120分"
    private var periods: [String] { QihuiPeriods.visible(storedPeriodOrder, hidden: hiddenPeriods) }
    private func periodLabel(_ item: String) -> String { QihuiPeriods.labels[item] ?? item }
    private var quote: MarketDataService.MainContract? { liveQuote ?? contracts[instrument.id] }
    private var chartSymbol: String { selectedContract?.code ?? quote?.code ?? instrument.id }
    private var chartDelivery: String? { selectedContract?.month ?? quote?.month }
    private var chartKey: String { chartSymbol + "/" + (chartDelivery ?? "") + "/" + period }
    @State private var displayedKey = ""
    @State private var streamRun = UUID()

    @AppStorage("qihui.change.basis.v1") private var changeBasis = "settlement"
    private var displayMainQuote: MarketDataService.MainContract? {
        if let selectedContract { return selectedContract.preferredMainDisplay(quote, basis: changeBasis) }
        return quote?.code == chartSymbol ? quote : nil
    }
    private var displayedChange: Double? {
        if let main = displayMainQuote { return main.change(basis: changeBasis) }
        return selectedContract?.change(basis: changeBasis)
    }
    private var quoteAppearance = QuoteAppearanceStyle()
    private var changeColor: Color { quoteAppearance.movement(displayedChange) }
    private var changeText: String {
        if let main = displayMainQuote { return main.changePercent(basis: changeBasis) }
        return selectedContract?.changePercent(basis: changeBasis) ?? "--"
    }
    private var currentLast: Double? {
        let latestQuote = displayMainQuote?.last ?? selectedContract?.last
        return MarketLastDisplay.value(quote:latestQuote,candle:liveKlineReady && displayedKey==chartKey ? rawBars.last?.close:nil)
    }
    private var periodSeconds: Int { QihuiPeriods.seconds[period] ?? 900 }
    var body: some View {
        VStack(spacing: immersive ? 0 : 2) {
                if immersive {
                    immersiveHeader
                } else {
                    topBar
                    priceSummary
                    marketStatistics
                    periodRow
                }
                if loading && rawBars.isEmpty {
                    Spacer()
                    ProgressView("正在获取行情")
                    Spacer()
                } else if let loadError, rawBars.isEmpty {
                    Spacer()
                    Text(loadError).font(.caption).foregroundStyle(.orange)
                    Spacer()
                } else if !rawBars.isEmpty && displayedKey == chartKey {
                    ProfessionalChartHost(
                        symbol: chartSymbol, period: periodSeconds, bars: rawBars,
                        feed: chartFeed, feedKey: chartKey,
                        priceTick: selectedContract?.priceTick ?? currentPriceTick,
                        contractMultiplier: selectedContract?.volumeMultiple ?? currentVolumeMultiple,
                        previousSettlement: selectedContract == nil ? quote?.settlement : selectedContract?.settlement,
                        showingIndicatorSettings: $showChartIndicatorSettings,
                        selectedCandleTime: $selectedCandleTime,
                        isInteractive: isActive,
                        immersiveControls: immersive ? immersiveControls : nil
                    )
                    .id(chartKey)
                    .frame(maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        if !liveKlineReady {
                            Text("历史行情 · 等待实时更新").font(.caption2)
                                .foregroundStyle(.orange).padding(4)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                                .allowsHitTesting(false)
                        }
                    }
                } else {
                    Spacer()
                }
                if immersive && (rawBars.isEmpty || displayedKey != chartKey) {
                    immersiveControls.toolbar {
                        ImmersiveIndicatorMenu(settings: $idleIndicatorSettings, controls: immersiveControls) {
                            idleIndicatorSettings = ChartDisplaySettings.load()
                            showNoChartIndicators = true
                        }
                        .onAppear { idleIndicatorSettings = ChartDisplaySettings.load() }
                        .onChange(of: idleIndicatorSettings) { _, value in if value.isValid { value.save() } }
                    } drawing: {
                        VelaDrawingPopover(immersive: true, chooseDrawing: { _ in }, confirmClear: {},
                                           controls: immersiveControls, drawingEnabled: false)
                    }
                }
        }
        .padding(.horizontal, immersive ? 0 : 3)
        .background(immersive ? ImmersivePalette.chart : (ThemePalette.storedMode == "light" ? backgroundStyle.raised : backgroundStyle.surface))
        .toolbar(.hidden, for: .navigationBar)
        .task(id: chartSymbol + "/" + (selectedContract?.month ?? quote?.month ?? "") + (isActive ? "/active" : "/preview") + (scenePhase == .active ? "/foreground" : "/paused")) {
            guard isActive, scenePhase == .active else { return }
            let symbol = chartSymbol
            let delivery = selectedContract?.month ?? quote?.month
            if statisticsQuote?.code != symbol || statisticsQuote?.month != delivery {
                statisticsQuote = nil
            }
            currentPriceTick = selectedContract?.priceTick ?? statisticsQuote?.priceTick
            currentVolumeMultiple = selectedContract?.volumeMultiple ?? statisticsQuote?.volumeMultiple
            repeat {
                // Static exchange metadata is available from the verified
                // contract directory even when the live quote is unavailable.
                if currentPriceTick == nil || currentVolumeMultiple == nil,
                   let rows = try? await MarketDataService.listedContracts(for: instrument.id),
                   let meta = rows.first(where: { $0.code == symbol && $0.month == delivery }) {
                    guard !Task.isCancelled, chartSymbol == symbol,
                          (selectedContract?.month ?? quote?.month) == delivery else { return }
                    if let tick = meta.priceTick, tick.isFinite, tick > 0 { currentPriceTick = tick }
                    if let multiple = meta.volumeMultiple, multiple.isFinite, multiple > 0 { currentVolumeMultiple = multiple }
                }
                if let contract = try? await MarketDataService.contractQuote(symbol: symbol) {
                    guard !Task.isCancelled, chartSymbol == symbol,
                          (selectedContract?.month ?? quote?.month) == delivery else { return }
                    applyExactQuote(contract, symbol: symbol, delivery: delivery)
                }
                // The main board does not supply tick/multiplier metadata.
                // Retry missing metadata rather than permanently losing it
                // when an exact quote or the directory is briefly unavailable.
                guard !Task.isCancelled, chartSymbol == symbol,
                      (selectedContract?.month ?? quote?.month) == delivery else { return }
                guard currentPriceTick == nil || currentVolumeMultiple == nil else { return }
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            } while !Task.isCancelled
        }
        .task(id: "\(selectedContract?.code ?? "")/\(selectedContract?.month ?? "")/\(scenePhase)/\(isActive)") {
            guard isActive, scenePhase == .active, let pinned = selectedContract else { return }
            await followPinnedQuote(symbol: pinned.code, delivery: pinned.month)
        }
        .task(id: chartKey + (scenePhase == .active ? "/foreground" : "/paused") + (isActive ? "/live" : "/inactive")) {
            guard !Task.isCancelled else { return }
            // Apple's memory cache may paint completed historical candles
            // immediately. A fresh SDK full frame is still required before
            // any data is treated as live; cached bars cannot seed a delta.
            let run = UUID()
            streamRun = run
            displayedKey = chartKey
            liveKlineReady = false
            let preview = chartCacheKey.flatMap { CompletedKlineCache.shared.preview(key: $0) } ?? []
            rawBars = isActive && scenePhase == .active ? preview : []
            chartFeed.publish(key: chartKey, snapshot: rawBars)
            selectedCandleTime = nil
            loadError = nil
            loading = isActive && scenePhase == .active
            guard isActive, scenePhase == .active else { return }
            let symbol = chartSymbol
            let seconds = periodSeconds
            let key = chartKey
            var retryDelay = 1.0
            while !Task.isCancelled && streamRun == run {
                // The SDK gateway may send a full window or a same-candle correction.
                do {
                    try await MarketDataService.streamCandles(symbol: symbol, period: seconds, count: KlineStartupMerge.initialCount) { event in
                        guard !Task.isCancelled, streamRun == run,
                              chartKey == key, chartSymbol == symbol, periodSeconds == seconds else { return }
                        if applyLiveCandle(event) { retryDelay = 1 }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, streamRun == run, chartKey == key else { return }
                    liveKlineReady = false
                    if rawBars.isEmpty {
                        loadError = error.localizedDescription
                        loading = false
                    }
                }
                do { try await Task.sleep(for: .seconds(retryDelay + Double.random(in: 0...0.5))) } catch { return }
                retryDelay = min(30, retryDelay * 2)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .qihuiLiveQuotes)
            .compactMap { ($0.object as? [String: MarketDataService.MainContract])?[instrument.id] }
            .removeDuplicates()) { incoming in
            guard isActive, scenePhase == .active, incoming != liveQuote else { return }
            // A navigation destination may have captured an older environment
            // dictionary. Consume the actual shared live feed directly.
            liveQuote = incoming
            recordQuoteKlineDifference(source:"quote")
        }
        .fullScreenCover(item: $fullTradeContract) { contract in
            TradingCenterView(favoriteIDs: favorites.ids, mainCodes: contracts.mapValues(\.code),
                              initialContract: contract)
                .environment(\.qihuiInPageStack, false)
        }
        .sheet(isPresented: $showNoChartIndicators) {
            IndicatorSettingsView(settings: ChartDisplaySettings.load(), toolbarVisibilityOnly: true) { idleIndicatorSettings = $0 }
                .environment(\.qihuiInPageStack, false)
        }
        .fullScreenCover(item: $analysisDestination) { destination in
            TermStructureView(symbol: chartSymbol, name: instrument.name, product: instrument.id, destination: destination)
        }
        .fullScreenCover(isPresented: $showOptions) {
            OptionChainView(code: chartSymbol, underlyingLast: currentLast,underlyingName:instrument.name, productID: instrument.id)
        }
        .sheet(isPresented: $showContracts) {
            ContractListView(instrument: instrument, currentCode: chartSymbol) { contract in
                if contract.code != chartSymbol || contract.month != chartDelivery {
                    selectedContract = contract
                    currentPriceTick = contract.priceTick
                    currentVolumeMultiple = contract.volumeMultiple
                    // The chart-key task reads the new contract cache off the main actor.
                }
                showContracts = false
            }
        }
        .sheet(isPresented: $showPeriodOrder) {
            PeriodOrderView(order: periods, label: periodLabel) { updated in
                storedPeriodOrder = updated.joined(separator: ",")
                hiddenPeriods = QihuiPeriods.all.filter { !updated.contains($0) }.joined(separator: ",")
                if !updated.contains(period) { period = updated.first ?? "15分" }
            }
        }
        .onChange(of: isActive) { _, active in
            // A newly activated host receives the latest board snapshot in its
            // root. Clear an old page-local quote on deactivation, so its next
            // activation cannot prefer a stale contract over the fresh board.
            if !active { selectedCandleTime = nil; liveQuote = nil }
        }
    }
    @MainActor
    private func applyExactQuote(_ contract: MarketDataService.ContractQuote, symbol: String, delivery: String?) {
        guard !Task.isCancelled, chartSymbol == symbol, chartDelivery == delivery,
              contract.code == symbol, contract.month == delivery else { return }
        // Metadata can arrive before the first live quote. Retain the same
        // metadata path independently of the ordering of quote snapshots.
        if let tick = contract.priceTick, tick.isFinite, tick > 0 { currentPriceTick = tick }
        if let multiple = contract.volumeMultiple, multiple.isFinite, multiple > 0 { currentVolumeMultiple = multiple }
        let previous = statisticsQuote.flatMap { $0.code == symbol && $0.month == delivery ? $0.time : nil }
            ?? selectedContract.flatMap { $0.code == symbol && $0.month == delivery ? $0.time : nil }
        // Do not allow a late HTTP response to roll back a newer SSE quote.
        if let previous {
            guard let incoming = contract.time, incoming >= previous else { return }
        }
        statisticsQuote = contract
        if selectedContract?.code == symbol, selectedContract?.month == delivery,
           contract.time != nil, contract.last?.isFinite == true {
            selectedContract = contract
        }
    }

    @MainActor
    private func followPinnedQuote(symbol: String, delivery: String) async {
        var retry = TradeReconnectBackoff()
        while !Task.isCancelled && selectedContract?.code == symbol && selectedContract?.month == delivery {
            retry.begin()
            do {
                try await MarketDataService.streamContractQuote(symbol: symbol) { contract in
                    guard !Task.isCancelled, selectedContract?.code == symbol, selectedContract?.month == delivery else { return }
                    retry.delivered()
                    applyExactQuote(contract, symbol: symbol, delivery: delivery)
                }
            } catch {
                guard !Task.isCancelled, selectedContract?.code == symbol, selectedContract?.month == delivery else { return }
                // Retain the existing exact HTTP path as a recovery snapshot.
                if let contract = try? await MarketDataService.contractQuote(symbol: symbol) {
                    applyExactQuote(contract, symbol: symbol, delivery: delivery)
                }
                do { try await Task.sleep(for: .seconds(retry.failureDelay())) } catch { return }
            }
        }
    }

    @MainActor
    @discardableResult
    private func applyLiveCandle(_ event: MarketDataService.CandlePush) -> Bool {
        guard event.symbol == chartSymbol, displayedKey == chartKey else { return false }
        let applyStarted = ProcessInfo.processInfo.systemUptime
        guard liveKlineReady || event.bars != nil else { return false }
        let prior = liveKlineReady ? rawBars : []
        guard let updated=KlineStreamWindow.resolve(full:event.bars,tail:event.bar,previous:prior,timestamp:{$0.time}) else {
            DevicePerformanceCapture.shared.record("KLINE_REJECT symbol=\(event.symbol) period=\(periodSeconds) full=\(event.bars?.count ?? 0) delta=\(event.bar?.time ?? 0) previous=\(rawBars.last?.time ?? 0)")
            return false
        }
        let changed = rawBars != updated
        liveKlineReady = true
        if event.bars != nil, let cacheKey = chartCacheKey {
            CompletedKlineCache.shared.store(key: cacheKey, authoritative: updated)
        }
        if changed {
            rawBars = updated
            chartFeed.publish(key: chartKey, snapshot: updated, tailOnly: event.bar != nil)
        }
        KlineDiagnostics.record(event, period: periodSeconds, newest: updated.last, started: applyStarted)
        recordQuoteKlineDifference(source:"candle")
        loadError = nil
        loading = false
        return true
    }

    @MainActor private func recordQuoteKlineDifference(source:String) {
        guard DevicePerformanceCapture.shared.running,displayedKey==chartKey,
              selectedContract==nil,let q=quote,q.code==chartSymbol,
              let last=q.last,let bar=rawBars.last else{return}
        DevicePerformanceCapture.shared.record("QUOTE_KLINE source=\(source) symbol=\(chartSymbol) period=\(periodSeconds) quote_time=\(q.time ?? "unknown") quote_last=\(last) bar_start=\(bar.time) candle_close=\(bar.close)")
    }

    private var immersiveControls: ImmersiveDetailControls {
        ImmersiveDetailControls(
            contractLabel: ImmersivePalette.contractLabel(symbol: chartSymbol, month: selectedContract?.month ?? quote?.month),
            isFavorite: favorites.ids.contains(instrument.id),
            contractReady: selectedContract != nil || quote != nil,
            onFavorite: { favorites.toggle(instrument.id) },
            onTerm: { analysisDestination = .term },
            onRanking: { analysisDestination = .ranking },
            onContracts: { showContracts = true },
            onOptions: { showOptions = true },
            onTrade: { openTrade() },
            onBack: { goBack() })
    }

    private func immersivePeriodLabel(_ item: String) -> String {
        switch item {
        case "60分": return "1小时"
        case "120分": return "2小时"
        case "日线": return "日"
        case "周线": return "周"
        default: return item
        }
    }

    private var immersiveHeader: some View {
        // The optional quote facts occupy the right side of the SAME fixed
        // header. Toggling them must never move the plot or create a third row.
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Button { goBack() } label: {
                        HStack(spacing: 6) {
                            ExchangeLetterBadge(instrument: instrument, size: 20)
                            Text(instrument.name + (selectedContract?.month ?? quote?.month ?? ""))
                                .font(.system(size: 15, weight: .regular))
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(height: 22)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回首页，" + instrument.name + (selectedContract?.month ?? quote?.month ?? ""))
                    .accessibilityIdentifier("detail.contract." + instrument.id)
                    Rectangle().fill(ImmersivePalette.divider).frame(width: 0.5, height: 14)
                    ImmersivePeriodMenu(period: $period, items: QihuiPeriods.all, titleFor: immersivePeriodLabel)
                    Button { favorites.toggle(instrument.id) } label: {
                        Image(systemName: favorites.ids.contains(instrument.id) ? "star.fill" : "star")
                            .font(.system(size: 13, weight: .regular))
                            .frame(minWidth: 32).frame(height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(favorites.ids.contains(instrument.id) ? "移出自选" : "加入自选")
                    .accessibilityIdentifier("detail.favorite")
                    Spacer(minLength: 0)
                }
                .foregroundStyle(ImmersivePalette.ink)
                .accessibilityAction(named: "返回") { goBack() }
                HStack(spacing: 5) {
                    Text(currentLast?.formatted() ?? "--").font(.system(size: 16, weight: .regular))
                        .accessibilityIdentifier("detail.last")
                    Text(displayedChange.map { ($0 > 0 ? "+" : "") + $0.formatted() } ?? "--")
                        .font(.system(size: 14, weight: .regular))
                    Text("(" + changeText + ")").font(.system(size: 14, weight: .regular))
                }.foregroundStyle(changeColor).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 3) {
                immersiveStatistics
                    .opacity(showStatistics ? 1 : 0)
                    .accessibilityHidden(!showStatistics)
                Button { showStatistics.toggle() } label: {
                    Image(systemName: showStatistics ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .regular))
                        .foregroundStyle(ImmersivePalette.ink)
                        .frame(width: 22, height: 44)
                        .contentShape(Rectangle())
                }.accessibilityLabel(showStatistics ? "收起行情明细" : "展开行情明细")
            }.frame(width: 115)
        }
        .buttonStyle(.plain)
        .frame(height: 46)
        .padding(.horizontal, 12)
        // Container identifiers propagate to child controls on iOS 26.
        // Preserve the individual button identifiers.
    }

    private var immersiveStatistics: some View {
        let exact = statisticsQuote?.code == chartSymbol && statisticsQuote?.month == chartDelivery ? statisticsQuote : nil
        let current = quote?.code == chartSymbol ? quote : nil
        let interest = selectedContract == nil ? current?.interest : exact?.interest ?? selectedContract?.interest
        let added = selectedContract == nil ? current?.interestChange : exact?.interestChange ?? selectedContract?.interestChange
        let volume = selectedContract == nil ? current?.volume : exact?.volume ?? selectedContract?.volume
        return VStack(spacing: 1) {
            immersiveStatistic("持仓", CompactMarketQuantity.format(interest))
            immersiveStatistic("成交", CompactMarketQuantity.format(volume))
            immersiveStatistic("增仓", added?.formatted() ?? "--")
        }
        .font(.system(size: 10.5, weight: .regular))
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func immersiveStatistic(_ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(ImmersivePalette.muted).fixedSize()
            Spacer(minLength: 0)
            Text(value).foregroundStyle(ImmersivePalette.ink)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Button { goBack() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 28, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail.back")
            Button { showContracts = true } label: {
                HStack(spacing: 6) {
                    Text(instrument.name + (selectedContract?.month ?? quote?.month ?? ""))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(MarketPalette.detailContractName)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Text(selectedContract?.code ?? quote?.code ?? (instrument.id + " 主连"))
                        .font(.system(size: 11))
                        .foregroundStyle(MarketPalette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换合约月份")
            .accessibilityIdentifier("detail.contract." + instrument.id)
            Spacer(minLength: 2)
            headerAction("期权") { showOptions = true }
            headerAction("下单") { openTrade() }
            Button { favorites.toggle(instrument.id) } label: {
                Image(systemName: favorites.ids.contains(instrument.id) ? "star.fill" : "star")
                    .font(.system(size: 12))
                    .foregroundStyle(favorites.ids.contains(instrument.id) ? MarketPalette.accent : MarketPalette.muted)
                    .frame(width: 23, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorites.ids.contains(instrument.id) ? "移出自选" : "加入自选")
        }
        .foregroundStyle(MarketPalette.ink)
        .padding(.horizontal, 7)
        .frame(height: 34)
    }

    private func headerAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(MarketPalette.ink)
                .fixedSize()
                .frame(minWidth: 44, minHeight: 25)
                .overlay {
                    Capsule().strokeBorder(MarketPalette.muted.opacity(0.65), lineWidth: 1)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(selectedContract == nil && quote == nil)
    }

    private var priceSummary: some View {
        HStack(alignment: .center, spacing: 7) {
            Text(currentLast?.formatted() ?? "--")
                .accessibilityIdentifier("detail.last")
                .font(.system(size: 29, weight: .semibold, design: .rounded))
                .foregroundStyle(changeColor)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .layoutPriority(1)
            VStack(alignment: .leading, spacing: 3) {
                Text(changeText)
                Text(displayedChange.map { ($0 > 0 ? "+" : "") + $0.formatted() } ?? "--")
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(changeColor)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            Button { analysisDestination = .combined } label: {
                Image(systemName: "chart.xyaxis.line").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(MarketPalette.muted).frame(width: 30, height: 40)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("期限结构")
            Spacer(minLength: 0)
            VStack(spacing: 4) {
                bookQuote("卖1", price: contractQuote(quote?.ask, selectedContract?.ask),
                          quantity: selectedContract == nil ? quote?.askVolume : selectedContract?.askVolume)
                bookQuote("买1", price: contractQuote(quote?.bid, selectedContract?.bid),
                          quantity: selectedContract == nil ? quote?.bidVolume : selectedContract?.bidVolume)
            }
            .frame(width: 132)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 45)
    }

    private var marketStatistics: some View {
        let exact = statisticsQuote?.code == chartSymbol && statisticsQuote?.month == chartDelivery ? statisticsQuote : nil
        let main = quote?.code == chartSymbol ? quote : nil
        let current = selectedContract == nil ? main : nil
        let change = selectedContract == nil ? current?.interestChange : exact?.interestChange ?? selectedContract?.interestChange
        return GeometryReader { geometry in
            HStack(spacing: 0) {
                    Group {
                        smallQuote("成交", CompactMarketQuantity.format(selectedContract == nil ? current?.volume : exact?.volume ?? selectedContract?.volume), MarketPalette.ink)
                        smallQuote("持仓", CompactMarketQuantity.format(selectedContract == nil ? current?.interest : exact?.interest ?? selectedContract?.interest), MarketPalette.ink)
                        smallQuote("增仓", change?.formatted() ?? "--", MarketPalette.ink)
                        smallQuote("今开", (selectedContract == nil ? current?.opening : exact?.opening ?? selectedContract?.opening)?.formatted() ?? "--", MarketPalette.ink)
                    }
                    .frame(width: max(0, (geometry.size.width - 20) / 4), alignment: .center)
                    .clipped()
                }
            .frame(width: max(0, geometry.size.width - 20))
            .clipped()
            .padding(.horizontal, 10)
        }
        .frame(height: 24)
    }

    private var periodRow: some View {
        HStack(spacing: 3) {
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
            ForEach(periods, id: \.self) { item in
                Button { period = item } label: {
                    Text(periodLabel(item))
                        .font(.system(size: 13, weight: period == item ? .semibold : .medium))
                        .foregroundStyle(period == item ? MarketPalette.periodInk : MarketPalette.muted)
                        .frame(minWidth: 44)
                        .frame(height: 29)
                        .background(period == item ? MarketPalette.periodFill : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(period == item ? .isSelected : [])
            }
            }
            }
            actions
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .overlay(alignment: .top) { quoteSeparator }
        .overlay(alignment: .bottom) { quoteSeparator }
    }

    private func openTrade() {
        let snapshot = selectedContract == nil ? quote : nil
        let chartLast = liveKlineReady && displayedKey == chartKey ? rawBars.last?.close : nil
        let contract = PaperContract(
            symbol:chartSymbol,name:instrument.name,
            tick:selectedContract?.priceTick ?? currentPriceTick,
            multiplier:selectedContract?.volumeMultiple ?? currentVolumeMultiple,
            last:selectedContract?.last ?? snapshot?.last ?? chartLast,
            bid:selectedContract?.bid ?? snapshot?.bid,
            ask:selectedContract?.ask ?? snapshot?.ask)
        guard contract.isConcreteFuture else { return }
        fullTradeContract = contract
    }

    private var actions: some View {
        Menu {
            Button("周期排序") { showPeriodOrder = true }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(MarketPalette.ink)
                .frame(width: 32, height: 29)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("合约菜单")
    }

    private func contractQuote(_ mainValue: Double?, _ otherValue: Double?) -> String {
        (selectedContract == nil ? mainValue : otherValue)?.formatted() ?? "--"
    }

    private var quoteSeparator: some View {
        Rectangle().fill(backgroundStyle.divider.opacity(0.42)).frame(height: 0.5)
    }

    private func smallQuote(_ label: String, _ value: String, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(MarketPalette.muted)
            Text(value).foregroundStyle(tint)
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }

    private func bookQuote(_ label: String, price: String, quantity: Double?) -> some View {
        let size = quantity.flatMap { value in
            value.isFinite && value >= 0
                ? value.formatted(.number.precision(.fractionLength(0))) : nil
        } ?? "--"
        return HStack(spacing: 4) {
            Text(label)
                .foregroundStyle(MarketPalette.muted)
                .fixedSize()
            Text(price)
                .foregroundStyle(MarketPalette.ink)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text(size + (size == "--" ? "" : "手"))
                .foregroundStyle(MarketPalette.muted)
                .frame(width: 43, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .combine)
    }

}


/// Only a confirmed bar timestamp anchors the timer. Do not invent a new
/// candle during exchange breaks or show calendar-day/week countdowns.
private struct CandleCountdownView: View {
    let barStart: Int64?
    let period: Int
    let running: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(label(at: context.date))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(MarketPalette.countdown)
                .frame(minWidth: 48)
                .lineLimit(1)
                .accessibilityLabel("当前K线剩余时间")
        }
    }

    private func label(at date: Date) -> String {
        guard running, period > 0, period < 86400, let barStart else { return "" }
        let remaining = Double(barStart) + Double(period) - date.timeIntervalSince1970
        guard remaining > 0, remaining <= Double(period) else { return "" }
        let seconds = Int(remaining.rounded(.up))
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

enum QihuiPeriods {
    static let all = ["1分","3分","5分","10分","15分","30分","60分","120分","日线","周线"]
    static let defaults = ["1分","5分","15分","30分","60分","日线","周线"]
    static let labels = ["1分":"1m","3分":"3m","5分":"5m","10分":"10m","15分":"15m","30分":"30m","60分":"1h","120分":"2h","日线":"日","周线":"周"]
    static let seconds = ["1分":60,"3分":180,"5分":300,"10分":600,"15分":900,"30分":1800,"60分":3600,"120分":7200,"日线":86400,"周线":604800]
    static func visible(_ stored: String, hidden: String) -> [String] {
        var result: [String] = []
        let excluded = Set(hidden.split(separator: ",").map(String.init))
        for item in stored.split(separator: ",").map(String.init) + defaults + all {
            if all.contains(item), !excluded.contains(item), !result.contains(item) { result.append(item) }
        }
        return result.isEmpty ? defaults : result
    }
}

struct PeriodOrderView: View {
    @Environment(\.qihuiInPageStack) private var inPageStack
    @Environment(\.dismiss) private var dismiss
    private var backgroundStyle = MarketBackgroundStyle()
    @State var order: [String]
    let label: (String) -> String
    let onSave: ([String]) -> Void

    init(order: [String], label: @escaping (String) -> String, onSave: @escaping ([String]) -> Void) {
        _order = State(initialValue: order)
        self.label = label
        self.onSave = onSave
    }

    var body: some View {
        QihuiPageStack {
            List {
                ForEach(order, id: \.self) { item in
                    HStack {
                        Text(label(item))
                        Spacer()
                        Button { if order.count > 1 { order.removeAll { $0 == item } } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).disabled(order.count <= 1)
                    }
                }
                .onMove { source, destination in
                    order.move(fromOffsets: source, toOffset: destination)
                }
                Section("未显示周期") {
                    ForEach(QihuiPeriods.all.filter { !order.contains($0) }, id: \.self) { item in
                        Button { order.append(item) } label: { Label(label(item), systemImage: "plus.circle") }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(backgroundStyle.raised.ignoresSafeArea())
            .environment(\.editMode, .constant(.active))
            .navigationTitle("周期排序")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of:order) { _,updated in if !updated.isEmpty { onSave(updated) } }
            .toolbar {
                if !inPageStack {
                    ToolbarItem(placement:.cancellationAction) { Button("关闭") { dismiss() } }
                }
            }
        }
    }
}
