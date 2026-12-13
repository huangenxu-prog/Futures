import SwiftUI
import UIKit
import WebKit
import Combine
import Charts

struct InstrumentDetailView: View {
    @Environment(\.qihuiLayout) private var layout
    private var backgroundStyle = MarketBackgroundStyle()
    let instrument: FuturesInstrument
    let selectedContract: MarketDataService.ContractQuote?
    private let pages: [FuturesInstrument]
    @State private var detailDestination: AnyView?
    @State private var showDetailDestination = false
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
        var seen = Set<String>()
        let unique = sequence.filter { seen.insert($0.id).inserted }
        pages = seen.contains(instrument.id) ? unique : [instrument]
    }

    var body: some View {
        DetailPager(pages: immersive ? pages : [instrument], initial: instrument,
                    suppressSystemPop: !showDetailDestination,
                    revision: .init(period: period, identities: contracts.mapValues(\.identity), catalog: catalog,
                                    phase: phase, immersive: immersive, themeRevision: themeRevision, colorScheme: colorScheme,
                                    covered: showDetailDestination, layout: layout)) { item, active, turnPage in
            AnyView(InstrumentDetailPage(instrument: item,
                selectedContract: item.id == instrument.id ? selectedContract : nil,
                period: $period, isActive: active, networkActive: active && !showDetailDestination,
                goBack: { dismiss() }, immersive: immersive,
                turnPage: turnPage, openPage: { page in
                    detailDestination = page
                    showDetailDestination = true
                }, closePage: { showDetailDestination = false })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("detail.page." + item.id)
                .environment(\.mainContracts, contracts)
                .environment(\.futuresCatalog, catalog)
                .environment(\.scenePhase, phase)
                .environment(\.qihuiLayout, layout)
                .environmentObject(favorites))
        }
        .id(instrument.id)
        .padding(.top, immersive ? layout.detailTop : 0)
        .ignoresSafeArea(.container, edges: immersive && layout.detailExtendsBottom ? .bottom : [])
        .background((immersive ? ImmersivePalette.chart : (ThemePalette.storedMode == "light" ? backgroundStyle.raised : backgroundStyle.surface)).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showDetailDestination) {
            if let detailDestination {
                detailDestination
                    .toolbar(.visible, for: .navigationBar)
                    .environment(\.qihuiInPageStack, true)
                    .environment(\.mainContracts, contracts)
                    .environment(\.futuresCatalog, catalog)
                    .environmentObject(favorites)
            }
        }
        .onAppear { NotificationCenter.default.post(name: .qihuiDetailVisibility, object: true) }
        .onDisappear { NotificationCenter.default.post(name: .qihuiDetailVisibility, object: false) }
    }
}

// Scope the native edge pop policy to detail. Interior chart touches stay in Vela.
private final class DetailPageController: UIPageViewController, UIGestureRecognizerDelegate {
    private var active = false
    private var suppressSystemPop = true
    private var nativeEdgeReturn = false
    private weak var scopedNavigation: UINavigationController?
    private weak var scopedDetailRoot: UIViewController?
    private var savedEdgeMaximumTouches: Int?
    private var savedGestures: [(recognizer: UIGestureRecognizer, enabled: Bool)] = []
    private weak var edgeRecognizer: UIGestureRecognizer?
    private weak var originalEdgeDelegate: UIGestureRecognizerDelegate?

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

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        active = false
        // A pushed analysis/trade/option page is still inside the detail stack.
        // Keep the native edge recognizer scoped to that stack until detail exits.
        if nativeEdgeReturn, let nav = scopedNavigation, let root = scopedDetailRoot,
           nav.viewControllers.contains(where: { $0 === root }) {
            enforceNavigationPolicy()
        } else {
            releaseNavigationPolicy()
        }
    }

    func setSystemPopSuppressed(_ suppressed: Bool, nativeEdgeReturn: Bool) {
        if self.nativeEdgeReturn != nativeEdgeReturn { restoreGestures() }
        self.nativeEdgeReturn = nativeEdgeReturn
        suppressSystemPop = suppressed
        if suppressed || nativeEdgeReturn { enforceNavigationPolicy() }
        else { restoreGestures() }
    }

    func enforceNavigationPolicy() {
        guard let nav = navigationController ?? scopedNavigation else { return }
        if scopedNavigation !== nav {
            restoreGestures()
            scopedNavigation = nav
        }
        if active, let top = nav.topViewController, view.isDescendant(of: top.view) {
            scopedDetailRoot = top
        }
        if nativeEdgeReturn {
            guard let root = scopedDetailRoot,
                  nav.viewControllers.contains(where: { $0 === root }) else { return }
        } else {
            guard active, suppressSystemPop else { return }
        }
        // Keep UIKit edge return for detail AND its pushed destinations.
        // Do not enable the competing full-content return recognizer.
        if #available(iOS 26.0, *) {
            suppress(nav.interactiveContentPopGestureRecognizer)
        }
        if !nativeEdgeReturn {
            suppress(nav.interactivePopGestureRecognizer)
        } else if let edge = nav.interactivePopGestureRecognizer {
            if edgeRecognizer !== edge {
                edgeRecognizer = edge
                originalEdgeDelegate = edge.delegate
                savedGestures.append((edge, edge.isEnabled))
                if let pan = edge as? UIPanGestureRecognizer {
                    savedEdgeMaximumTouches = pan.maximumNumberOfTouches
                }
            }
            edge.delegate = self
            if let pan = edge as? UIPanGestureRecognizer { pan.maximumNumberOfTouches = 1 }
            edge.isEnabled = true
        }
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

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // A pushed destination may detach the chart pager from its window.
        // The native recognizer stays on the navigation container, so use its
        // live coordinate space for every page in the scoped detail stack.
        guard gestureRecognizer === edgeRecognizer, let nav = scopedNavigation,
              let root = scopedDetailRoot, nav.viewControllers.contains(where: { $0 === root }),
              let window = gestureRecognizer.view?.window else { return false }
        let x = touch.location(in: window).x - window.bounds.minX
        return x >= 0 && x <= 24
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === edgeRecognizer, nativeEdgeReturn,
              let nav = scopedNavigation, nav.viewControllers.count > 1,
              nav.transitionCoordinator == nil, let root = scopedDetailRoot,
              nav.viewControllers.contains(where: { $0 === root }) else { return false }
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: gestureRecognizer.view ?? nav.view)
        return v.x > abs(v.y)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === edgeRecognizer, otherGestureRecognizer is UIPanGestureRecognizer,
              let child = otherGestureRecognizer.view,
              let top = scopedNavigation?.topViewController?.view else { return false }
        return child === top || child.isDescendant(of: top)
    }

    private func restoreGestures() {
        if let edge = edgeRecognizer, edge.delegate === self {
            edge.delegate = originalEdgeDelegate
            if let pan = edge as? UIPanGestureRecognizer, let maximum = savedEdgeMaximumTouches {
                pan.maximumNumberOfTouches = maximum
            }
        }
        edgeRecognizer = nil
        originalEdgeDelegate = nil
        savedEdgeMaximumTouches = nil
        scopedDetailRoot = nil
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
        let covered: Bool
        let layout: QihuiLayoutProfile
    }
    let pages: [FuturesInstrument]
    let initial: FuturesInstrument
    let suppressSystemPop: Bool
    let revision: Revision
    let content: (FuturesInstrument, Bool, @escaping (Int) -> Void) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pager = DetailPageController(transitionStyle: .scroll, navigationOrientation: .vertical)
        pager.setSystemPopSuppressed(suppressSystemPop, nativeEdgeReturn: revision.immersive)
        pager.view.clipsToBounds = true
        pager.view.accessibilityIdentifier = "detail.viewport"
        for scroll in pager.view.subviews.compactMap({ $0 as? UIScrollView }) {
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.panGestureRecognizer.maximumNumberOfTouches = 1
            scroll.isDirectionalLockEnabled = true
            // Disable the ungated system scroll pan; programmatic animated
            // page turns still use the existing UIPageViewController.
            scroll.alwaysBounceVertical = false
            scroll.panGestureRecognizer.isEnabled = false
        }
        let coordinator = context.coordinator
        // No competing pager pan: UIKit's chart swipe requests the existing animated page turn.
        coordinator.pager = pager
        // nil dataSource disables UIKit's uncontrolled interactive paging.
        // The coordinator still owns adjacent pages and animated turns.
        pager.dataSource = nil
        pager.delegate = coordinator
        pager.setViewControllers([coordinator.host(for: initial)], direction: .forward, animated: false)
        coordinator.keepNeighbors()
        #if DEBUG
        pager.view.accessibilityValue = "pages=" + String(pages.count)
        #endif
        return pager
    }

    func updateUIViewController(_ pager: UIPageViewController, context: Context) {
        let previous = context.coordinator.parent.revision
        context.coordinator.parent = self
        // Retain the latest closure for a page transition, but avoid resetting
        // all three hosting controllers on an unrelated quote tick.
        // Destination visibility changes independently of market revisions.
        // Retain native edge return across the detail navigation stack.
        (pager as? DetailPageController)?.setSystemPopSuppressed(suppressSystemPop, nativeEdgeReturn: revision.immersive)
        if previous != revision {
            context.coordinator.refresh()
        }
    }

    static func dismantleUIViewController(_ pager: UIPageViewController, coordinator: Coordinator) {
        (pager as? DetailPageController)?.releaseNavigationPolicy()
    }

    @MainActor final class Coordinator: NSObject, UIPageViewControllerDelegate {
        var parent: DetailPager
        weak var pager: UIPageViewController?
        private var transitioning = false
        private let diagnosticTransition = UUID()
        var activeID: String
        private var hosts: [String: UIHostingController<AnyView>] = [:]

        init(_ parent: DetailPager) {
            self.parent = parent
            activeID = parent.initial.id
        }

        func host(for item: FuturesInstrument) -> UIHostingController<AnyView> {
            if let existing = hosts[item.id] { return existing }
            let started = DevicePerformanceCapture.shared.beginTiming()
            defer { DevicePerformanceCapture.shared.endTiming("pager_host_create", started, detail: "page=\(item.id)") }
            let host = UIHostingController(rootView: root(for: item))
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            host.view.accessibilityElementsHidden = item.id != activeID
            hosts[item.id] = host
            return host
        }

        private func root(for item: FuturesInstrument) -> AnyView {
            parent.content(item, item.id == activeID) { [weak self] offset in
                self?.turnPage(from: item.id, offset: offset)
            }
        }

        // UIKit recognizes vertical swipes; Vela reports only input ownership.
        private func turnPage(from id: String, offset: Int) {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
                print("PAGE_TURN_REQUEST from=\(id) active=\(activeID) offset=\(offset) transitioning=\(transitioning)")
            }
            #endif
            guard !transitioning, id == activeID, let pager, let visible = pager.viewControllers?.first,
                  let next = neighbor(of: visible, offset: offset) else { return }
            transitioning = true
            DevicePerformanceCapture.shared.beginSwipe(diagnosticTransition, kind: "programmatic")
            pager.setViewControllers([next], direction: offset > 0 ? .forward : .reverse, animated: true) { [weak self] _ in
                self?.finishTransition()
            }
        }

        private func finishTransition() {
            transitioning = false
            guard let visible = pager?.viewControllers?.first,
                  let id = hosts.first(where: { $0.value === visible })?.key else {
                DevicePerformanceCapture.shared.endSwipe(diagnosticTransition, kind: "transition_no_visible")
                return
            }
            activeID = id
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") { print("PAGE_TURN_DONE active=\(id)") }
            #endif
            refresh()
            keepNeighbors()
            DevicePerformanceCapture.shared.endSwipe(diagnosticTransition, kind: "transition")
        }

        func keepNeighbors() {
            guard let center = parent.pages.firstIndex(where: { $0.id == activeID }) else { return }
            let neighbors = parent.pages[max(0, center - 1)...min(parent.pages.count - 1, center + 1)]
            let ids = Set(neighbors.map(\.id))
            hosts = hosts.filter { ids.contains($0.key) }
            for item in neighbors { _ = host(for: item) }
        }

        func refresh() {
            let started = DevicePerformanceCapture.shared.beginTiming()
            defer { DevicePerformanceCapture.shared.endTiming("pager_refresh", started, detail: "hosts=\(hosts.count) transitioning=\(transitioning)") }
            for (id, host) in hosts {
                guard let item = parent.pages.first(where: { $0.id == id }) else { continue }
                host.rootView = root(for: item)
                host.view.accessibilityElementsHidden = id != activeID
            }
        }

        private func neighbor(of controller: UIViewController, offset: Int) -> UIViewController? {
            guard let id = hosts.first(where: { $0.value === controller })?.key,
                  let index = parent.pages.firstIndex(where: { $0.id == id }),
                  parent.pages.indices.contains(index + offset) else { return nil }
            return host(for: parent.pages[index + offset])
        }

        func pageViewController(_ pager: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
            transitioning = true
            DevicePerformanceCapture.shared.beginSwipe(diagnosticTransition, kind: "native")
        }

        func pageViewController(_ pager: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            finishTransition()
        }
    }
}

private struct InstrumentDetailPage: View {
    @Environment(\.qihuiLayout) private var layout
    private var backgroundStyle = MarketBackgroundStyle()
    @Environment(\.mainContracts) private var contracts
    @EnvironmentObject private var favorites: Favorites
    @State private var headerDrawingCommand: VelaDrawingCommand?
    @State private var headerDrawingKey = ""
    @State private var confirmHeaderClear = false
    @State private var showNoChartIndicators = false
    @State private var idleIndicatorSettings = ChartDisplaySettings.load()
    private let immersive: Bool
    @State private var showChartIndicatorSettings = false
    private let instrument: FuturesInstrument
    private let isActive: Bool
    private let networkActive: Bool
    let goBack: () -> Void
    let turnPage: (Int) -> Void
    let openPage: (AnyView) -> Void
    let closePage: () -> Void
    @Binding private var period: String
    @State private var selectedContract: MarketDataService.ContractQuote?

    init(instrument: FuturesInstrument, selectedContract: MarketDataService.ContractQuote?, period: Binding<String>, isActive: Bool, networkActive: Bool, goBack: @escaping () -> Void, immersive: Bool, turnPage: @escaping (Int) -> Void, openPage: @escaping (AnyView) -> Void, closePage: @escaping () -> Void) {
        self.instrument = instrument
        self.goBack = goBack
        self.turnPage = turnPage
        self.openPage = openPage
        self.closePage = closePage
        self.immersive = immersive
        self.isActive = isActive
        self.networkActive = networkActive
        _period = period
        _selectedContract = State(initialValue: selectedContract)
    }

    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("qihui.chart.period-order.v1") private var storedPeriodOrder = ""
    @State private var showPeriodOrder = false
    @State private var rawBars: [MarketBar] = []
    @State private var liveKlineReady = false
    @State private var chartFeed = DirectChartFeed<[MarketBar]>()
    @State private var hasMountedChart = false
    @State private var liveQuote: MarketDataService.MainContract?
    @State private var receivedMainQuote = false
    @State private var selectedCandleTime: Int64? = nil
    @State private var loadError: String? = nil
    @State private var loading = false
    @State private var statisticsQuote: MarketDataService.ContractQuote?
    @State private var currentPriceTick: Double?
    @State private var currentVolumeMultiple: Double?
    @AppStorage("qihui.chart.period-hidden.v1") private var hiddenPeriods = "3分,10分,120分"
    private var periods: [String] { QihuiPeriods.visible(storedPeriodOrder, hidden: hiddenPeriods) }
    private func periodLabel(_ item: String) -> String { QihuiPeriods.labels[item] ?? item }
    private var quote: MarketDataService.MainContract? { receivedMainQuote ? liveQuote : contracts[instrument.id] }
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
                let chartReady = !rawBars.isEmpty && displayedKey == chartKey
                ZStack {
                    if chartReady || hasMountedChart {
                        ProfessionalChartHost(
                            symbol: chartSymbol, period: periodSeconds, bars: chartReady ? rawBars : [],
                            feed: chartFeed, feedKey: chartKey,
                            priceTick: selectedContract?.priceTick ?? currentPriceTick,
                            contractMultiplier: selectedContract?.volumeMultiple ?? currentVolumeMultiple,
                            previousSettlement: selectedContract == nil ? quote?.settlement : selectedContract?.settlement,
                            showingIndicatorSettings: $showChartIndicatorSettings,
                            selectedCandleTime: $selectedCandleTime,
                            onVerticalSwipe: immersive ? turnPage : nil,
                            isInteractive: isActive,
                            immersiveControls: immersive ? immersiveControls : nil,
                            externalDrawingCommand: immersive && headerDrawingKey == chartKey ? headerDrawingCommand : nil,
                            externalSettings: immersive ? $idleIndicatorSettings : nil
                        )
                        .frame(maxHeight: .infinity)
                        .overlay(alignment: .topTrailing) {
                            if chartReady && !liveKlineReady {
                                Text("历史行情 · 等待实时更新").font(.caption2)
                                    .foregroundStyle(.orange).padding(4)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                                    .allowsHitTesting(false)
                            }
                        }
                        .opacity(chartReady ? 1 : 0)
                        .allowsHitTesting(chartReady)
                        .accessibilityHidden(!chartReady)
                        .onAppear { hasMountedChart = true }
                    }
                    if !chartReady && loading && rawBars.isEmpty {
                        ProgressView("正在获取行情")
                    } else if !chartReady, let loadError, rawBars.isEmpty {
                        Text(loadError).font(.caption).foregroundStyle(.orange)
                    }
                }
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottomTrailing) {
                    if immersive && !layout.isLandscape {
                        detailActions
                            .padding(.trailing, 48)
                        // The chart extends below the home indicator; only the
                        // interactive capsule stays above the system gesture strip.
                        .padding(.bottom, 36)
                    }
                }
        }
        .padding(.horizontal, immersive ? 0 : 3)
        .background(immersive ? ImmersivePalette.chart : (ThemePalette.storedMode == "light" ? backgroundStyle.raised : backgroundStyle.surface))
        .toolbar(.hidden, for: .navigationBar)
        .task(id: chartSymbol + "/" + (selectedContract?.month ?? quote?.month ?? "") + (networkActive ? "/active" : "/preview") + (scenePhase == .active ? "/foreground" : "/paused")) {
            guard networkActive, scenePhase == .active, chartDelivery != nil else { return }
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
        .task(id: "\(instrument.id)/\(selectedContract?.code ?? "")/\(selectedContract?.month ?? "")/\(scenePhase)/\(networkActive)") {
            guard networkActive, scenePhase == .active else { return }
            if let pinned = selectedContract {
                await followPinnedQuote(symbol: pinned.code, delivery: pinned.month)
            } else {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") { return }
                #endif
                await followMainQuote()
            }
        }
        .task(id: chartKey + (scenePhase == .active ? "/foreground" : "/paused") + (networkActive ? "/live" : "/inactive") + (isActive ? "/selected" : "/neighbor")) {
            guard !Task.isCancelled else { return }
            // A pushed child owns its own data. Preserve the hidden chart
            // while cancelling its networking, rather than rebuilding it now.
            if isActive && !networkActive { return }
            // Start from the SDK source. No separate iOS historical preview
            // cache: Vela alone owns the displayed historical series.
            let run = UUID()
            streamRun = run
            displayedKey = chartKey
            liveKlineReady = false
            rawBars = []
            chartFeed.publish(key: chartKey, snapshot: rawBars)
            selectedCandleTime = nil
            loadError = nil
            loading = networkActive && scenePhase == .active
            guard networkActive, scenePhase == .active, chartDelivery != nil else { return }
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
        .onChange(of: idleIndicatorSettings) { _, value in if value.isValid { value.save() } }
        .sheet(isPresented: $showNoChartIndicators) {
            IndicatorSettingsView(settings: idleIndicatorSettings, toolbarVisibilityOnly: true) { idleIndicatorSettings = $0 }
                .environment(\.qihuiInPageStack, false)
        }
        .confirmationDialog("清空当前合约画线？", isPresented: $confirmHeaderClear, titleVisibility: .visible) {
            Button("清空画线", role: .destructive) { chooseHeaderDrawing("clear") }
            Button("取消", role: .cancel) {}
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
            if !active { selectedCandleTime = nil; liveQuote = nil; receivedMainQuote = false }
            else if immersive { idleIndicatorSettings = ChartDisplaySettings.load() }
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
    private func followMainQuote() async {
        let product = instrument.id
        var retry = TradeReconnectBackoff()
        func apply(_ board: [String: MarketDataService.MainContract]) {
            guard !Task.isCancelled, selectedContract == nil else { return }
            let incoming = board[product]
            if let old = quote, let new = incoming,
               old.code == new.code, old.month == new.month,
               let oldTime = old.time, let newTime = new.time, newTime < oldTime { return }
            receivedMainQuote = true
            liveQuote = incoming
            if incoming != nil { recordQuoteKlineDifference(source: "quote") }
        }
        while !Task.isCancelled && selectedContract == nil {
            retry.begin()
            do {
                try await MarketDataService.streamQuotes(products: [product]) { board in
                    guard !Task.isCancelled, selectedContract == nil else { return }
                    retry.delivered()
                    apply(board)
                }
            } catch {
                guard !Task.isCancelled, selectedContract == nil else { return }
                if let board = try? await MarketDataService.selectedProductQuotes([product]) {
                    apply(board)
                }
                do { try await Task.sleep(for: .seconds(retry.failureDelay())) } catch { return }
            }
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
        // MarketDataService has already validated source identity, fields and
        // order. Keep only its transport snapshot, never a chart history.
        if let rows = event.bars, event.bar == nil {
            guard !rows.isEmpty,
                  !liveKlineReady || (rawBars.last.map { rows.last!.time >= $0.time } ?? true) else { return false }
            rawBars = rows
            chartFeed.publish(key: chartKey, snapshot: rows)
        } else if let bar = event.bar, event.bars == nil,
                  let prior = rawBars.last, prior.time == bar.time {
            // Explicit SDK delta: no reconstruction or validation of the
            // unchanged window. The unchanged prefix is a wire contract.
            rawBars[rawBars.count - 1] = bar
            chartFeed.publish(key: chartKey, snapshot: rawBars, tailOnly: true)
        } else { return false }
        liveKlineReady = true
        KlineDiagnostics.record(event, period: periodSeconds, newest: rawBars.last, started: applyStarted)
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
            onOverview: { openOverview() },
            onTerm: { openAnalysis(.term) },
            onRanking: { openAnalysis(.ranking) },
            onContracts: { openContracts() },
            onOptions: { openOptions() },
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

    private var detailActions: some View {
        DetailActionCapsule(settings: $idleIndicatorSettings,
            contractReady: immersiveControls.contractReady,
            openIndicatorSettings: {
                if !rawBars.isEmpty && displayedKey == chartKey { showChartIndicatorSettings = true }
                else { showNoChartIndicators = true }
            },
            openOptions: openOptions, openTrade: openTrade)
    }

    private var immersiveHeader: some View {
        // Single header tools entry, independent of quote ticks.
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
            if layout.isLandscape { detailActions }
            VelaDrawingPopover(immersive: true, chooseDrawing: chooseHeaderDrawing,
                confirmClear: { confirmHeaderClear = true }, controls: immersiveControls,
                drawingEnabled: !rawBars.isEmpty && displayedKey == chartKey)
                .frame(width: 42, height: 42)
                .immersiveGlass()
        }
        .buttonStyle(.plain)
        .frame(height: layout.detailHeaderHeight)
        .padding(.horizontal, 12)
        // Container identifiers propagate to child controls on iOS 26.
        // Preserve the individual button identifiers.
    }

    private func chooseHeaderDrawing(_ action: String) {
        headerDrawingKey = chartKey
        headerDrawingCommand = .init(action: action)
    }
    private func openAnalysis(_ destination: TermStructureView.Destination) {
        openPage(AnyView(TermStructureView(symbol: chartSymbol, name: instrument.name, product: instrument.id, destination: destination)))
    }
    private func openOptions() {
        openPage(AnyView(OptionChainView(code: chartSymbol, underlyingLast: currentLast, underlyingName: instrument.name, productID: instrument.id)))
    }
    private func openContracts() {
        openPage(AnyView(ContractListView(instrument: instrument, currentCode: chartSymbol) { contract in
            if contract.code != chartSymbol || contract.month != chartDelivery {
                selectedContract = contract
                currentPriceTick = contract.priceTick
                currentVolumeMultiple = contract.volumeMultiple
                headerDrawingCommand = nil
            }
            closePage()
        }))
    }
    private func openOverview() {
        let exact = statisticsQuote?.code == chartSymbol && statisticsQuote?.month == chartDelivery ? statisticsQuote : nil
        openPage(AnyView(DetailMarketOverview(symbol: chartSymbol, name: instrument.name,
            exchange: instrument.exchange, month: chartDelivery ?? "", initial: exact ?? selectedContract,
            board: displayMainQuote, priceTick: currentPriceTick, volumeMultiple: currentVolumeMultiple)))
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
            Button { openContracts() } label: {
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
            headerAction("期权") { openOptions() }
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
            Button { openAnalysis(.combined) } label: {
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
        openPage(AnyView(TradingCenterView(favoriteIDs: favorites.ids, mainCodes: contracts.mapValues(\.code),
            initialContract: contract, nativeDetailNavigation: true)))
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

private struct DetailMarketOverview: View {
    @Environment(\.dismiss) private var dismiss
    let symbol: String
    let name: String
    let exchange: String
    let month: String
    let initial: MarketDataService.ContractQuote?
    let board: MarketDataService.MainContract?
    let priceTick: Double?
    let volumeMultiple: Double?
    @State private var live: MarketDataService.ContractQuote?
    @State private var bars: [MarketBar] = []
    @State private var averages: [Double?] = []
    @State private var sessionComplete: Bool?
    @State private var chartStatus = "正在获取分时"
    @State private var quoteStatus = "正在获取行情"
    @AppStorage("qihui.change.basis.v1") private var basis = "settlement"
    @Environment(\.scenePhase) private var scene
    private var exact: MarketDataService.ContractQuote? {
        live ?? (initial?.code == symbol && initial?.month == month ? initial : nil)
    }
    private var main: MarketDataService.MainContract? {
        guard exact == nil, board?.code == symbol, board?.month == month else { return nil }
        return board
    }
    private func row(_ title: String, _ value: Double?) -> some View {
        LabeledContent(title, value: value.flatMap { $0.isFinite ? $0.formatted() : nil } ?? "--").monospacedDigit()
    }
    private func metric(_ title: String, _ value: String, color: Color = MarketPalette.ink) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(MarketPalette.muted)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 2)
            Text(value)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .accessibilityElement(children: .combine)
    }
    private func metric(_ title: String, _ value: Double?, color: Color = MarketPalette.ink) -> some View {
        metric(title, value.flatMap { $0.isFinite ? $0.formatted() : nil } ?? "--", color: color)
    }
    private func metricPair<L: View, R: View>(_ left: L, _ right: R) -> some View {
        HStack(spacing: 12) {
            left.frame(maxWidth: .infinity)
            right.frame(maxWidth: .infinity)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
    }
    private var minuteChart: some View {
        VStack(alignment: .leading, spacing: 10) {
            if bars.isEmpty {
                Text(chartStatus).foregroundStyle(MarketPalette.muted)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                Chart {
                    ForEach(bars.indices, id: \.self) { i in
                        LineMark(x: .value("分钟", i), y: .value("价格", bars[i].close), series: .value("曲线", "分时"))
                            .foregroundStyle(MarketPalette.accent)
                        if averages.indices.contains(i), let average = averages[i], average.isFinite {
                            LineMark(x: .value("分钟", i), y: .value("价格", average), series: .value("曲线", "均价"))
                                .foregroundStyle(Color.orange)
                        }
                    }
                }.chartYScale(domain: .automatic(includesZero: false))
                    .chartXAxis(.hidden).frame(height: 180)
                Chart(bars.indices, id: \.self) { i in
                    BarMark(x: .value("分钟", i), y: .value("成交量", bars[i].volume))
                        .foregroundStyle(MarketPalette.muted)
                }.chartXAxis(.hidden).frame(height: 65)
                HStack {
                    Text(Date(timeIntervalSince1970: Double(bars.first?.time ?? 0)), style: .time)
                    Spacer()
                    Text(Date(timeIntervalSince1970: Double(bars.last?.time ?? 0)), style: .time)
                }.font(.caption2).foregroundStyle(MarketPalette.muted)
                    .environment(\.timeZone, TimeZone(identifier: "Asia/Shanghai") ?? .current)
                Text(averages.contains(where: { $0 != nil }) ? "分时价格 · 橙线：SDK均价" : "分时价格 · 均价暂不可用")
                    .font(.caption2).foregroundStyle(MarketPalette.muted)
                if sessionComplete != true { Text("当前交易日覆盖可能不完整").font(.caption2).foregroundStyle(.orange) }
                if !chartStatus.isEmpty { Text(chartStatus).font(.caption2).foregroundStyle(.orange) }
            }
        }
    }
    var body: some View {
        List {
            Section("分时走势") { minuteChart }
            Section("行情数据") {
                if !quoteStatus.isEmpty { Text(quoteStatus).font(.caption).foregroundStyle(MarketPalette.muted) }
                let change = exact?.change(basis: basis) ?? main?.change(basis: basis)
                let changeColor = MarketPalette.movement(change)
                metricPair(metric("最新价", exact?.last ?? main?.last),
                           metric("昨结", exact?.settlement ?? main?.settlement))
                metricPair(metric("涨跌", change, color: changeColor),
                           metric("涨跌幅", exact?.changePercent(basis: basis) ?? main?.changePercent(basis: basis) ?? "--", color: changeColor))
                metricPair(metric("今开", exact?.opening ?? main?.opening),
                           metric("最高", exact?.highest ?? main?.highest))
                metricPair(metric("最低", exact?.lowest ?? main?.lowest),
                           metric("成交量", exact?.volume ?? main?.volume))
                metricPair(metric("持仓量", exact?.interest ?? main?.interest),
                           metric("日增仓", exact?.interestChange ?? main?.interestChange))
                metricPair(metric("买一", exact?.bid ?? main?.bid),
                           metric("卖一", exact?.ask ?? main?.ask))
                metricPair(metric("买一量", exact?.bidVolume ?? main?.bidVolume),
                           metric("卖一量", exact?.askVolume ?? main?.askVolume))
                metricPair(metric("涨停价", exact?.upperLimit),
                           metric("跌停价", exact?.lowerLimit))
                LabeledContent("行情时间", value: (exact?.time ?? main?.time ?? "--").replacingOccurrences(
                    of: #"(?<=\d{2}:\d{2}:\d{2})\.\d+"#, with: "", options: .regularExpression))
            }
            Section("合约资料") {
                LabeledContent("交易所", value: ImmersivePalette.exchangeName(exchange))
                LabeledContent("合约代码", value: symbol)
                LabeledContent("交割月份", value: month.isEmpty ? "--" : month)
                row("最小变动价位", exact?.priceTick ?? priceTick)
                row("合约乘数", exact?.volumeMultiple ?? volumeMultiple)
            }
        }.navigationTitle(name + month + " · 行情概览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .background(CalendarEdgeReturn(prioritizesPageEdge: UIDevice.current.userInterfaceIdiom == .phone) { dismiss() })
            .task(id: scene) {
                guard scene == .active else { return }
                while !Task.isCancelled {
                    do {
                        try await MarketDataService.streamCandles(symbol: symbol, period: 60, count: 1000, intraday: true) { event in
                            guard !Task.isCancelled, let received = event.bars, let start = event.session_start else { return }
                            let selected = received.indices.filter { received[$0].time >= start }
                            bars = selected.map { received[$0] }
                            averages = selected.map { i in
                                guard let a = event.averages, a.count == received.count else { return nil }
                                return a[i]
                            }
                            sessionComplete = event.session_complete
                            chartStatus = bars.isEmpty ? "暂无本交易日分时" : ""
                        }
                    } catch {
                        if Task.isCancelled { return }
                        chartStatus = bars.isEmpty ? "分时暂不可用，正在重试" : "分时连接中断 · 保留最后快照"
                    }
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                }
            }
            .task(id: scene) {
                guard scene == .active else { return }
                while !Task.isCancelled {
                    do {
                        try await MarketDataService.streamContractQuote(symbol: symbol) { value in
                            guard !Task.isCancelled, value.code == symbol, value.month == month else { return }
                            if let previous = exact?.time, (value.time ?? "") < previous { return }
                            live = value
                            quoteStatus = value.time == nil ? "行情时间不可用" : ""
                        }
                    } catch {
                        if Task.isCancelled { return }
                        quoteStatus = "行情连接中断 · 保留最后快照"
                    }
                    do { try await Task.sleep(for: .seconds(3)) } catch { return }
                }
            }
    }
}
