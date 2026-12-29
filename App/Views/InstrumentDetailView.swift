import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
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
    @State private var nativeEdgeBackReady = false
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
        DetailPager(pages: pages, initial: instrument,
                    revision: .init(period: period, identities: contracts.mapValues(\.identity), catalog: catalog,
                                    phase: phase, immersive: immersive, themeRevision: themeRevision, colorScheme: colorScheme,
                                    covered: showDetailDestination, layout: layout),
                    reportNativeReturn: { nativeEdgeBackReady = $0 }) { item, active, turnPage in
            // Page identity distinguishes fixed months; the detail itself still receives
            // the real product and exact SDK symbol, never the composite favorite ID.
            let delivery = Favorites.Delivery(id: item.id)
            let product = delivery.map { FuturesInstrument(id: $0.product, name: item.name, exchange: item.exchange) } ?? item
            let exact = (item.id == instrument.id ? selectedContract : nil) ?? delivery?.identity
            return AnyView(InstrumentDetailPage(instrument: product,
                selectedContract: exact,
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
        .ignoresSafeArea(.container, edges: layout.detailExtendsBottom ? .bottom : [])
        .background((immersive ? ImmersivePalette.chart : (ThemePalette.storedMode == "light" ? backgroundStyle.raised : backgroundStyle.surface)).ignoresSafeArea())
        // Keep the existing narrow fallback only when the system interactive
        // edge is unavailable. Never install a competing gesture alongside it.
        .overlay(alignment: .leading) {
            if !showDetailDestination && !nativeEdgeBackReady {
                Color.clear
                    .frame(width: 20)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 24, coordinateSpace: .local)
                        .onEnded { value in
                            let delta = value.translation
                            if delta.width >= 35 && delta.width >= 1.6 * abs(delta.height) {
                                dismiss()
                            }
                        })
                    .accessibilityHidden(true)
            }
        }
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


// Owner-authorized page return for hidden navigation bars; UIKit recognizes
// the physical left edge. No global navigation delegate or chart input override.
@MainActor
struct QihuiPageEdgeBack: UIGestureRecognizerRepresentable {
    var enabled = true
    let onBack: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let recognizer = UIScreenEdgePanGestureRecognizer()
        recognizer.edges = .left
        recognizer.maximumNumberOfTouches = 1
        recognizer.isEnabled = enabled
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIGestureRecognizerType, context: Context) {
        if recognizer.isEnabled != enabled { recognizer.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        if enabled && recognizer.state == .ended { onBack() }
    }
}

// BEGIN OWNER-APPROVED DETAIL NATIVE RETURN 2026-12-23
// The existing pager remains the content controller. UIKit owns the interactive
// pop animator and its finish/cancel decision; no navigation-controller delegate
// or full-content gesture is changed. Only this visible detail borrows the
// system edge recognizer, and restores the previous policy on departure.
@MainActor
private final class DetailNativeReturnPager: UIPageViewController, UIGestureRecognizerDelegate {
    var reportAvailability: ((Bool) -> Void)?
    private var availability = false
    private var policyEnabled = true
    private var visible = false
    private weak var owner: UIViewController?
    private weak var navigation: UINavigationController?
    private weak var edge: UIGestureRecognizer?
    private weak var previousDelegate: (any UIGestureRecognizerDelegate)?
    private var previousEnabled = false
    // When the former 20pt fallback was hidden, WKWebView could receive
    // the same physical edge contact as UIKit's ancestor pop recognizer.
    // Reserve exactly that existing strip with a transparent native sibling,
    // not another gesture recognizer. Interior chart touches keep their owner.
    private let returnEdgeShield = UIView(frame: .zero)
    private let returnEdgeWidth: CGFloat = 20

    private func layoutReturnEdgeShield() {
        guard returnEdgeShield.superview === view else { return }
        returnEdgeShield.frame = CGRect(x: view.bounds.minX, y: view.bounds.minY,
                                        width: min(returnEdgeWidth, view.bounds.width),
                                        height: view.bounds.height)
        if view.subviews.last !== returnEdgeShield { view.bringSubviewToFront(returnEdgeShield) }
    }

    private func installReturnEdgeShield() {
        if returnEdgeShield.superview !== view {
            returnEdgeShield.backgroundColor = .clear
            returnEdgeShield.isOpaque = false
            returnEdgeShield.isUserInteractionEnabled = true
            returnEdgeShield.isAccessibilityElement = false
            returnEdgeShield.accessibilityElementsHidden = true
            view.addSubview(returnEdgeShield)
        }
        layoutReturnEdgeShield()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutReturnEdgeShield()
    }

    func configureReturn(enabled: Bool, report: @escaping (Bool) -> Void) {
        reportAvailability = report
        policyEnabled = enabled
        if visible && enabled { installIfPossible() }
        else if !enabled { restore() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        visible = true
        installIfPossible()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // An interactive pop is still reversible. Do not change the recognizer
        // or cancel the active transition during the swipe.
        if edge?.state != .began && edge?.state != .changed &&
            transitionCoordinator?.isInteractive != true {
            restore()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        visible = false
        restore()
    }

    func detachReturnPolicy() {
        visible = false
        restore(notify: false)
        reportAvailability = nil
    }

    private func containingTop(_ nav: UINavigationController) -> UIViewController? {
        guard let top = nav.topViewController else { return nil }
        var current: UIViewController? = self
        while let candidate = current {
            if candidate === top { return top }
            current = candidate.parent
        }
        return nil
    }

    private func installIfPossible() {
        // A SwiftUI update while the native pop is interactive must never
        // dismantle the recognizer or mutate its delegate mid-transition.
        if edge?.state == .began || edge?.state == .changed ||
            navigation?.transitionCoordinator?.isInteractive == true { return }
        guard visible, policyEnabled, let nav = navigationController,
              nav.viewControllers.count > 1, let top = containingTop(nav),
              let gesture = nav.interactivePopGestureRecognizer else {
            restore()
            return
        }
        if edge === gesture && gesture.delegate === self {
            // SwiftUI may update the hidden bar policy. Re-enable only while
            // the current detail still owns the idle system edge recognizer.
            if gesture.state == .possible && !gesture.isEnabled { gesture.isEnabled = true }
            if gesture.isEnabled { installReturnEdgeShield() }
            else { returnEdgeShield.removeFromSuperview() }
            publishAvailability(gesture.isEnabled)
            return
        }
        restore()
        owner = top
        navigation = nav
        edge = gesture
        previousDelegate = gesture.delegate
        previousEnabled = gesture.isEnabled
        gesture.delegate = self
        gesture.isEnabled = true
        installReturnEdgeShield()
        #if DEBUG
        if diagnosticsEnabled {
            gesture.addTarget(self, action: #selector(observeNativeReturn(_:)))
            if !((view.accessibilityValue ?? "").contains("cancelled")) {
                view.accessibilityValue = "native-return:ready"
            }
        }
        #endif
        publishAvailability(true)
    }

    private func restore(notify: Bool = true) {
        returnEdgeShield.removeFromSuperview()
        if let gesture = edge {
            #if DEBUG
            gesture.removeTarget(self, action: #selector(observeNativeReturn(_:)))
            #endif
            if gesture.delegate === self {
                gesture.delegate = previousDelegate
                // The previous value belongs to this detail. Do not overwrite
                // a newly revealed/pushed controller's current UIKit policy.
                if navigation?.topViewController === owner || navigation?.viewControllers.count == 1 {
                    gesture.isEnabled = previousEnabled
                }
            }
        }
        edge = nil
        owner = nil
        navigation = nil
        previousDelegate = nil
        if notify { publishAvailability(false) } else { availability = false }
    }

    private func publishAvailability(_ value: Bool) {
        guard availability != value else { return }
        availability = value
        // updateUIViewController can be called while SwiftUI is rendering.
        // Defer only this tiny availability state, not gesture/animation updates.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.availability == value else { return }
            self.reportAvailability?(value)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === edge, visible, policyEnabled else { return false }
        // Accept the native return only from the isolated strip within the
        // pager. A chart-interior touch must never trigger this recognizer.
        let inPager = view.bounds.contains(touch.location(in: view))
        let isolated = touch.view === returnEdgeShield
        #if DEBUG
        if diagnosticsEnabled { lastEdgeTouchIsolated = isolated }
        #endif
        return !inPager || isolated
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === edge, visible, policyEnabled,
              let nav = navigation, let owner, nav.topViewController === owner,
              nav.viewControllers.count > 1, nav.transitionCoordinator == nil,
              nav.presentedViewController == nil, owner.presentedViewController == nil,
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              pan.numberOfTouches == 1 else { return false }
        let velocity = pan.velocity(in: nav.view)
        return velocity.x > 0 && velocity.x >= 1.6 * abs(velocity.y)
    }

    #if DEBUG
    private var observedTransition = false
    private var sawInteractiveProgress = false
    private var lastEdgeTouchIsolated = false
    private var diagnosticsEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-native-return-probe")
    }

    @objc private func observeNativeReturn(_ gesture: UIGestureRecognizer) {
        guard diagnosticsEnabled else { return }
        if gesture.state == .began {
            observedTransition = false
            sawInteractiveProgress = false
        }
        guard let context = navigation?.transitionCoordinator, context.isInteractive else { return }
        if context.percentComplete > 0.01 && context.percentComplete < 0.95 {
            sawInteractiveProgress = true
        }
        if !observedTransition {
            observedTransition = true
            context.animate(alongsideTransition: nil) { [weak self] result in
                guard let self else { return }
                let outcome = result.isCancelled ? "cancelled" : "finished"
                let progress = self.sawInteractiveProgress
                let isolated = self.lastEdgeTouchIsolated
                self.view.accessibilityValue = "native-return:\(outcome);progress=\(progress);isolated=\(isolated)"
                print("DETAIL_NATIVE_RETURN \(outcome) progress=\(progress) isolated=\(isolated)")
            }
        }
    }
    #endif
}
// END OWNER-APPROVED DETAIL NATIVE RETURN 2026-12-23

// Owner 2026-12-29: keep the existing UIKit page scroll, but never admit a
// chart touch until Vela itself has said that the contact began on an unclaimed
// plot (not an axis, divider, drawing, control or other overlay). The gate has
// no animation/action and never cancels WebKit's touches. Its only dependent
// recognizer is the existing native page pan.
@MainActor
final class DetailPlotPagingGate: UIGestureRecognizer {
    private weak var touch: UITouch?
    private weak var web: WKWebView?
    private var start = CGPoint.zero
    private var webStart = CGPoint.zero
    private var startTime: TimeInterval = 0
    private var plotApproved = false
    private var vertical = false
    private let slop: CGFloat = 8

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    private func block() { if state == .possible { state = .recognized } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible, touch == nil, touches.count == 1,
              let contact = touches.first, let view else { block(); return }
        var candidate = contact.view
        while candidate != nil && !(candidate is WKWebView) { candidate = candidate?.superview }
        guard let chart = candidate as? WKWebView else { block(); return }
        touch = contact
        web = chart
        start = contact.location(in: view)
        webStart = contact.location(in: chart)
        startTime = contact.timestamp
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible, let contact = touch, touches.contains(contact), let view else { return }
        if vertical { return }
        let point = contact.location(in: view)
        let dx = point.x - start.x, dy = point.y - start.y
        guard hypot(dx, dy) > slop else { return }
        // A resting finger belongs to Vela's long-press crosshair, even if it
        // subsequently moves vertically. Direction cannot change owners mid-pan.
        guard contact.timestamp - startTime < 0.30, abs(dy) >= 1.6 * abs(dx) else { block(); return }
        vertical = true
        admitIfReady()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { block() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { block() }
    override func reset() {
        super.reset()
        touch = nil
        web = nil
        plotApproved = false
        vertical = false
        startTime = 0
    }

    private func admitIfReady() {
        // Failing this gating recognizer releases exactly the UIKit page pan.
        if state == .possible, plotApproved, vertical { state = .failed }
    }

    static func approve(webView: WKWebView, x: CGFloat, y: CGFloat) {
        guard x.isFinite, y.isFinite else { return }
        var ancestor: UIView? = webView
        while let current = ancestor {
            if let gate = current.gestureRecognizers?.compactMap({ $0 as? DetailPlotPagingGate }).first {
                guard gate.state == .possible, gate.web === webView, gate.touch != nil,
                      hypot(x - gate.webStart.x, y - gate.webStart.y) <= 16,
                      ProcessInfo.processInfo.systemUptime - gate.startTime < 0.30 else { return }
                gate.plotApproved = true
                gate.admitIfReady()
                return
            }
            ancestor = current.superview
        }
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
    let revision: Revision
    let reportNativeReturn: (Bool) -> Void
    let content: (FuturesInstrument, Bool, @escaping (Int) -> Void) -> AnyView

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> DetailNativeReturnPager {
        let pager = DetailNativeReturnPager(transitionStyle: .scroll, navigationOrientation: .vertical)
        pager.configureReturn(enabled: !revision.covered, report: reportNativeReturn)
        pager.view.clipsToBounds = true
        pager.view.accessibilityIdentifier = "detail.viewport"
        for scroll in pager.view.subviews.compactMap({ $0 as? UIScrollView }) {
            scroll.contentInsetAdjustmentBehavior = .never
        }
        let coordinator = context.coordinator
        coordinator.pager = pager
        pager.delegate = coordinator
        pager.setViewControllers([coordinator.host(for: initial)], direction: .forward, animated: false)
        coordinator.keepNeighbors()
        if pages.count > 1 {
            // UIKit drives the actual interactive scroll and snap/cancel. The
            // gate is installed once, before enabling the gesture data source.
            if let scroll = pager.view.subviews.compactMap({ $0 as? UIScrollView }).first {
                let gate = DetailPlotPagingGate(target: nil, action: nil)
                gate.cancelsTouchesInView = false
                gate.delaysTouchesBegan = false
                gate.delaysTouchesEnded = false
                pager.view.addGestureRecognizer(gate)
                scroll.panGestureRecognizer.maximumNumberOfTouches = 1
                scroll.panGestureRecognizer.require(toFail: gate)
                pager.dataSource = coordinator
            }
        }
        #if DEBUG
        pager.view.accessibilityValue = "pages=" + String(pages.count)
        #endif
        return pager
    }

    func updateUIViewController(_ pager: DetailNativeReturnPager, context: Context) {
        pager.configureReturn(enabled: !revision.covered, report: reportNativeReturn)
        let previous = context.coordinator.parent.revision
        context.coordinator.parent = self
        // Retain the latest closure for a page transition, but avoid resetting
        // all three hosting controllers on an unrelated quote tick.
        if previous != revision {
            context.coordinator.refresh()
        }
    }

    static func dismantleUIViewController(_ pager: DetailNativeReturnPager, coordinator: Coordinator) {
        pager.detachReturnPolicy()
    }

    @MainActor final class Coordinator: NSObject, UIPageViewControllerDelegate, UIPageViewControllerDataSource {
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

        // UIKit recognizes vertical swipes; the coordinator only changes contracts.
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
            keepNeighbors(refreshRetained: true)
            DevicePerformanceCapture.shared.endSwipe(diagnosticTransition, kind: "transition")
        }

        func keepNeighbors(refreshRetained: Bool = false) {
            guard let center = parent.pages.firstIndex(where: { $0.id == activeID }) else {
                if refreshRetained { refresh() }
                return
            }
            // Keep the same three-controller limit, including across the list seam.
            var retainedIDs = Set<String>()
            let neighbors = [-1, 0, 1].map { parent.pages[wrappedIndex(center, offset: $0)] }
                .filter { retainedIDs.insert($0.id).inserted }
            let ids = Set(neighbors.map(\.id))
            hosts = hosts.filter { ids.contains($0.key) }
            // The departing far neighbor is already inactive. Do not replace
            // its SwiftUI root (and update its WebView) just before eviction.
            // Refresh only retained controllers, then create any missing one.
            if refreshRetained { refresh() }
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

        // Callers supply a valid page index and offset -1, 0 or +1.
        private func wrappedIndex(_ index: Int, offset: Int) -> Int {
            let count = parent.pages.count
            return (index + offset + count) % count
        }

        private func neighbor(of controller: UIViewController, offset: Int) -> UIViewController? {
            guard parent.pages.count > 1, offset == -1 || offset == 1,
                  let id = hosts.first(where: { $0.value === controller })?.key,
                  let index = parent.pages.firstIndex(where: { $0.id == id }) else { return nil }
            return host(for: parent.pages[wrappedIndex(index, offset: offset)])
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerBefore viewController: UIViewController) -> UIViewController? {
            neighbor(of: viewController, offset: -1)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerAfter viewController: UIViewController) -> UIViewController? {
            neighbor(of: viewController, offset: 1)
        }

        func pageViewController(_ pager: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
            transitioning = true
            DevicePerformanceCapture.shared.beginSwipe(diagnosticTransition, kind: "native")
        }

        func pageViewController(_ pager: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            if completed {
                finishTransition()
            } else {
                // A cancelled native gesture must not refresh/rebuild the active
                // chart or its viewport. UIKit has already returned to the page.
                transitioning = false
                DevicePerformanceCapture.shared.endSwipe(diagnosticTransition, kind: "native_cancelled")
            }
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
    @AppStorage(ChartEnginePreference.key) private var chartEngine = ChartEnginePreference.defaultValue
    @State private var showNoChartIndicators = false
    @State private var showQuickIndicators = false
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
    @State private var liveKlineReady = false
    // [项目设计·用户2026-12-25明确授权] 仅显示现有行情流的重连状态；不改变重试或行情路径。
    @State private var quoteReconnecting = false
    @State private var klineReconnecting = false
    private var showReconnectNotice: Bool {
        isActive && networkActive && scenePhase == .active && (quoteReconnecting || klineReconnecting)
    }
    private var reconnectNotice: some View {
        Text("重连中").font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.orange)
            .lineLimit(1)
            .accessibilityIdentifier("detail.reconnecting")
    }
    @State private var chartFeed = DirectChartFeed<[MarketBar]>()
    private var rawBars: [MarketBar] { chartFeed.current(key: chartKey)?.snapshot ?? [] }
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
    private var favoriteID: String {
        guard let contract = selectedContract else { return instrument.id }
        return Favorites.Delivery(product: instrument.id, code: contract.code, month: contract.month).id
    }
    private var chartKey: String { chartSymbol + "/" + (chartDelivery ?? "") + "/" + period }
    @State private var displayedKey = ""
    @State private var streamRun = UUID()

    @AppStorage("qihui.change.basis.v1") private var changeBasis = "settlement"
    private var displayMainQuote: MarketDataService.MainContract? {
        if selectedContract != nil { return nil }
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
        return MarketLastDisplay.value(quote:latestQuote)
    }
    private var periodSeconds: Int { QihuiPeriods.seconds[period] ?? 900 }
    var body: some View {
        detailLiveContent
        .onChange(of: idleIndicatorSettings) { _, value in if value.isValid { value.save() } }
        .sheet(isPresented: $showNoChartIndicators) {
            IndicatorSettingsView(settings: idleIndicatorSettings, toolbarVisibilityOnly: true,
                nativeOnly: ChartEnginePreference.usesNative(chartEngine)) { idleIndicatorSettings = $0 }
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
            else { idleIndicatorSettings = ChartDisplaySettings.load() }
        }
    }

    // Split only the opaque SwiftUI expression; no layout or task changes.
    private var detailChartContent: some View {
        VStack(spacing: 0) {
                if immersive {
                    immersiveHeader
                } else {
                    classicHeader
                }
                let chartReady = !rawBars.isEmpty && displayedKey == chartKey
                ZStack {
                    if chartReady || hasMountedChart {
                        ProfessionalChartHost(
                            symbol: chartSymbol, period: periodSeconds, bars: chartReady ? rawBars : [],
                            feed: chartFeed, feedKey: chartKey,
                            priceTick: selectedContract?.priceTick ?? currentPriceTick,
                            contractMultiplier: selectedContract?.volumeMultiple ?? currentVolumeMultiple,
                            showingIndicatorSettings: $showChartIndicatorSettings,
                            selectedCandleTime: $selectedCandleTime,
                            onVerticalSwipe: turnPage,
                            // Existing navigation callback; the price-axis swipe is the detail trade entry.
                            onTradeSwipe: {
                                if isActive && networkActive && chartReady { openTrade() }
                            },
                            isInteractive: isActive,
                            historyActive: networkActive,
                            immersiveControls: immersive ? immersiveControls : nil,
                            externalDrawingCommand: headerDrawingKey == chartKey ? headerDrawingCommand : nil,
                            externalSettings: $idleIndicatorSettings,
                            hideClassicToolbar: !immersive,
                            pineLiveQuote: chartReady ? pineLiveQuote : nil
                        )
                        .frame(maxHeight: .infinity)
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
                // Owner 2026-12-23: hide the floating capsule, retaining the
                // previous implementation for an easy rollback if requested.
                /*
                .overlay(alignment: .bottomLeading) {
                    if immersive && !layout.isLandscape {
                        detailActions
                            .padding(.leading, 12)
                            .padding(.bottom, 36)
                    }
                }
                */
                // The price-axis intent presents from the former lower indicator
                // button position, not the unrelated top-right tools popover.
                // Transparent anchor is not a button and cannot consume touches.
                .overlay(alignment: .bottomLeading) {
                    if immersive {
                        Color.clear
                            .frame(width: 44, height: 44)
                            .allowsHitTesting(false)
                            .popover(isPresented: $showQuickIndicators, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
                                ImmersiveIndicatorMenu(settings: $idleIndicatorSettings, openSettings: {
                                    showQuickIndicators = false
                                    openIndicatorEditor()
                                })
                                .presentationCompactAdaptation(.popover)
                            }
                            .padding(.leading, 60)
                            .padding(.bottom, 36)
                    }
                }
                if !immersive {
                    classicQuotePanel
                }
        }
        .background(immersive ? ImmersivePalette.chart : (ThemePalette.storedMode == "light" ? backgroundStyle.raised : backgroundStyle.surface))
        .toolbar(.hidden, for: .navigationBar)
    }

    private var detailQuoteContent: some View {
        detailChartContent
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
                    applyExactQuote(contract, symbol: symbol, delivery: delivery, metadataOnly: selectedContract != nil)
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
            guard !Task.isCancelled else { return }
            quoteReconnecting = false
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
    }

    private var detailLiveContent: some View {
        detailQuoteContent
        .task(id: chartKey + (scenePhase == .active ? "/foreground" : "/paused") + (networkActive ? "/live" : "/inactive") + (isActive ? "/selected" : "/neighbor")) {
            guard !Task.isCancelled else { return }
            // Preserve the existing transport snapshot and mounted chart when
            // a retained page becomes inactive or reconnects. Only a different
            // contract/delivery/period may invalidate this page's snapshot.
            let run = UUID()
            streamRun = run
            klineReconnecting = false
            displayedKey = chartKey
            liveKlineReady = false
            chartFeed.prepare(key: chartKey, empty: [])
            selectedCandleTime = nil
            loadError = nil
            loading = networkActive && scenePhase == .active && rawBars.isEmpty
            guard networkActive, scenePhase == .active, chartDelivery != nil else { return }
            let symbol = chartSymbol
            let seconds = periodSeconds
            let key = chartKey
            var retryDelay = 1.0
            while !Task.isCancelled && streamRun == run {
                // Each connection needs its own authoritative full baseline.
                // Retained bars are for display only until that baseline arrives.
                liveKlineReady = false
                // The SDK gateway may send a full window or a same-candle correction.
                do {
                    // [用户明确授权 2026-12-17] Main Vela requests one native
                    // 1500-row window; the independent DEBUG native chart is unchanged.
                    try await MarketDataService.streamCandles(symbol: symbol, period: seconds, count: ChartEnginePreference.usesNative(chartEngine) ? KlineStartupMerge.initialCount : 1500) { event in
                        guard !Task.isCancelled, streamRun == run,
                              chartKey == key, chartSymbol == symbol, periodSeconds == seconds else { return }
                        if applyLiveCandle(event) {
                            retryDelay = 1
                            if klineReconnecting { klineReconnecting = false }
                        }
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
                guard !Task.isCancelled, streamRun == run, chartKey == key else { return }
                liveKlineReady = false
                if !klineReconnecting { klineReconnecting = true }
                do { try await Task.sleep(for: .seconds(retryDelay + Double.random(in: 0...0.5))) } catch { return }
                retryDelay = min(30, retryDelay * 2)
            }
        }
    }
    @MainActor
    private func applyExactQuote(_ contract: MarketDataService.ContractQuote, symbol: String, delivery: String?, metadataOnly: Bool = false) {
        guard !Task.isCancelled, chartSymbol == symbol, chartDelivery == delivery,
              contract.code == symbol, contract.month == delivery else { return }
        // Metadata can arrive before the first live quote. Retain the same
        // metadata path independently of the ordering of quote snapshots.
        if let tick = contract.priceTick, tick.isFinite, tick > 0 { currentPriceTick = tick }
        if let multiple = contract.volumeMultiple, multiple.isFinite, multiple > 0 { currentVolumeMultiple = multiple }
        // Independent metadata requests never replace the pinned quote stream.
        if metadataOnly { return }
        statisticsQuote = contract
        if selectedContract?.code == symbol, selectedContract?.month == delivery {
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
            // The scoped gateway stream owns the current main quote. Do not
            // override its snapshot with a page-local timestamp heuristic.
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
                    if quoteReconnecting, board[product] != nil { quoteReconnecting = false }
                }
            } catch {
                guard !Task.isCancelled, selectedContract == nil else { return }
                if !quoteReconnecting { quoteReconnecting = true }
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
                    if quoteReconnecting, contract.code == symbol, contract.month == delivery { quoteReconnecting = false }
                }
            } catch {
                guard !Task.isCancelled, selectedContract?.code == symbol, selectedContract?.month == delivery else { return }
                if !quoteReconnecting { quoteReconnecting = true }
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
            guard !rows.isEmpty else { return false }
            // An identical SDK resynchronization must not reset the mounted
            // chart or its indicator state. A changed window is authoritative.
            chartFeed.publishFullIfChanged(key: chartKey, snapshot: rows)
        } else if let bar = event.bar, event.bars == nil,
                  let prior = rawBars.last, prior.time <= bar.time {
            // [用户明确授权] The same existing transport window follows SDK
            // tail replacements and new-bar events. No history or second feed.
            var rows = rawBars
            if prior.time == bar.time {
                rows[rows.count - 1] = bar
            } else {
                rows.append(bar)
                let depth = ChartEnginePreference.usesNative(chartEngine) ? KlineStartupMerge.initialCount : 1500
                if rows.count > depth { rows.removeFirst() }
            }
            chartFeed.publish(key: chartKey, snapshot: rows, tailOnly: true)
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
            isFavorite: favorites.entries.contains(favoriteID),
            contractReady: selectedContract != nil || quote != nil,
            onFavorite: { favorites.toggle(favoriteID) },
            onOverview: { openOverview() },
            onTerm: { openAnalysis(.term) },
            onRanking: { openAnalysis(.ranking) },
            onContracts: { openContracts() },
            onOptions: { openOptions() },
            onTrade: { openTrade() },
            onBack: { goBack() },
            onIndicators: { if isActive && networkActive { showQuickIndicators = true } })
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

    // Former capsule entry retained in comments; restore its two call sites
    // only upon owner request. No live overlay or hit-testing remains.
    /*
    private var detailActions: some View {
        DetailActionCapsule(settings: $idleIndicatorSettings,
            contractReady: immersiveControls.contractReady,
            openIndicatorSettings: openIndicatorEditor,
            openTrade: openTrade, leadingAnchor: !layout.isLandscape)
    }
    */
    private func openIndicatorEditor() {
        if !rawBars.isEmpty && displayedKey == chartKey { showChartIndicatorSettings = true }
        else { showNoChartIndicators = true }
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
                    Button { favorites.toggle(favoriteID) } label: {
                        Image(systemName: favorites.entries.contains(favoriteID) ? "star.fill" : "star")
                            .font(.system(size: 13, weight: .regular))
                            .frame(minWidth: 32).frame(height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(favorites.entries.contains(favoriteID) ? "移出自选" : "加入自选")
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
                    if showReconnectNotice {
                        Spacer(minLength: 0)
                        reconnectNotice
                    }
                }.foregroundStyle(changeColor).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // if layout.isLandscape { detailActions } // owner disabled capsule
            VelaDrawingPopover(immersive: true, chooseDrawing: chooseHeaderDrawing,
                confirmClear: { confirmHeaderClear = true }, controls: immersiveControls,
                drawingEnabled: !rawBars.isEmpty && displayedKey == chartKey,
                nativeDrawing: ChartEnginePreference.usesNative(chartEngine))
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

    // [项目设计·2026-12-27 用户定稿] 经典详情仅移动既有控件与原始行情字段。
    // Vela、PineTS、交易导航及行情订阅不变；四套主题继续共享。
    @State private var classicIndicatorMenuPresented = false

    private var classicHeader: some View {
        HStack(spacing: 2) {
            Button { goBack() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 19, weight: .medium))
                    .frame(width: 30, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail.back")
            Button { openContracts() } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(instrument.name + (selectedContract?.month ?? quote?.month ?? ""))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(MarketPalette.detailContractName)
                    Text(immersivePeriodLabel(period))
                        .font(.system(size: 12))
                        .foregroundStyle(MarketPalette.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换合约月份，" + instrument.name + (selectedContract?.month ?? quote?.month ?? ""))
            .accessibilityIdentifier("detail.contract." + instrument.id)
            Button { favorites.toggle(favoriteID) } label: {
                classicIcon(favorites.entries.contains(favoriteID) ? "star.fill" : "star",
                            tint: favorites.entries.contains(favoriteID) ? MarketPalette.accent : MarketPalette.ink)
            }.buttonStyle(.plain)
                .accessibilityLabel(favorites.entries.contains(favoriteID) ? "移出自选" : "加入自选")
                .accessibilityIdentifier("detail.favorite")
            Menu {
                ForEach(periods, id: \.self) { item in
                    Button {
                        period = item
                    } label: {
                        if item == period { Label(immersivePeriodLabel(item), systemImage: "checkmark") }
                        else { Text(immersivePeriodLabel(item)) }
                    }
                }
                Button("周期排序") { showPeriodOrder = true }
            } label: {
                classicIcon("clock")
            }
            .accessibilityLabel("选择周期")
            .accessibilityValue(immersivePeriodLabel(period))
            Button { classicIndicatorMenuPresented = true } label: {
                classicIcon("chart.line.uptrend.xyaxis")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("指标")
            .accessibilityIdentifier("classic.detail.indicators")
            .popover(isPresented: $classicIndicatorMenuPresented, arrowEdge: .top) {
                ImmersiveIndicatorMenu(settings: $idleIndicatorSettings, openSettings: {
                    classicIndicatorMenuPresented = false
                    openIndicatorEditor()
                })
                .presentationCompactAdaptation(.popover)
            }
            VelaDrawingPopover(immersive: false, chooseDrawing: chooseHeaderDrawing,
                confirmClear: { confirmHeaderClear = true }, controls: immersiveControls,
                drawingEnabled: !rawBars.isEmpty && displayedKey == chartKey,
                nativeDrawing: ChartEnginePreference.usesNative(chartEngine), classicDetailMenu: true)
                .frame(width: 39, height: 44)
        }
        .foregroundStyle(MarketPalette.ink)
        .padding(.horizontal, 4)
        .frame(height: layout.detailHeaderHeight)
        .overlay(alignment: .bottom) {
            Rectangle().fill(backgroundStyle.divider.opacity(0.42)).frame(height: 0.5)
        }
    }

    private func classicIcon(_ symbol: String, tint: Color = MarketPalette.ink) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .regular))
            .foregroundStyle(tint)
            .frame(width: 39, height: 44)
            .contentShape(Rectangle())
    }

    // Owner 2026-12-29: opt-in third-party Pine live quote inputs only.
    // Reuse the same current-contract quote values as the existing classic footer.
    private var pineLiveQuote: VelaPineLiveQuote? {
        guard idleIndicatorSettings.formulas.contains(where: {
            $0.enabled && $0.pine == true && idleIndicatorSettings.toolbarFormulas.contains($0.id) &&
            $0.source.contains("QIHUI_LIVE_")
        }) else { return nil }
        let exact = statisticsQuote?.code == chartSymbol && statisticsQuote?.month == chartDelivery ? statisticsQuote : nil
        let main = displayMainQuote
        let interest = selectedContract == nil ? main?.interest : exact?.interest ?? selectedContract?.interest
        let change = selectedContract == nil ? main?.interestChange : exact?.interestChange ?? selectedContract?.interestChange
        let volume = selectedContract == nil ? main?.volume : exact?.volume ?? selectedContract?.volume
        return VelaPineLiveQuote(sourceKey: chartKey, volume: volume, interest: interest, interestChange: change)
    }

    private var classicQuotePanel: some View {
        let exact = statisticsQuote?.code == chartSymbol && statisticsQuote?.month == chartDelivery ? statisticsQuote : nil
        let main = displayMainQuote
        let interest = selectedContract == nil ? main?.interest : exact?.interest ?? selectedContract?.interest
        let interestChange = selectedContract == nil ? main?.interestChange : exact?.interestChange ?? selectedContract?.interestChange
        let volume = selectedContract == nil ? main?.volume : exact?.volume ?? selectedContract?.volume
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                classicQuoteRow("卖盘", price: contractQuote(quote?.ask, selectedContract?.ask),
                    quantity: integerQuote(selectedContract == nil ? quote?.askVolume : selectedContract?.askVolume))
                quoteSeparator
                classicQuoteRow("买盘", price: contractQuote(quote?.bid, selectedContract?.bid),
                    quantity: integerQuote(selectedContract == nil ? quote?.bidVolume : selectedContract?.bidVolume))
                quoteSeparator
                classicQuoteRow("持仓量", price: integerQuote(interest),
                    quantity: signedQuote(interestChange), quantityTint: quoteAppearance.movement(interestChange))
            }
            .frame(maxWidth: .infinity)
            Rectangle().fill(backgroundStyle.classicQuoteDivider).frame(width: 0.5)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 2) {
                    Text(currentLast?.formatted() ?? "--")
                        .font(.system(size: 32, weight: .regular))
                        .foregroundStyle(changeColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .accessibilityIdentifier("detail.last")
                    if showReconnectNotice { reconnectNotice }
                    Spacer(minLength: 0)
                }
                .frame(height: 48)
                HStack(spacing: 4) {
                    Text(signedQuote(displayedChange) + "/" + changeText)
                        .foregroundStyle(changeColor)
                    Spacer(minLength: 0)
                    Text(integerQuote(volume)).foregroundStyle(MarketPalette.ink)
                        .accessibilityLabel("成交量 " + integerQuote(volume))
                }
                .font(.system(size: 14))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(height: 24)
                // Owner's iPhone screenshot (2026-12-27): only the bottom-right
                // volume collides with the physical screen corner. Keep the
                // other rows, vertical position and quote values unchanged.
                .padding(.trailing, layout.detailExtendsBottom ? 12 : 0)
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 74)
        .overlay(alignment: .top) { quoteSeparator }
        .overlay(alignment: .bottom) { quoteSeparator }
        .padding(.bottom, layout.detailExtendsBottom ? 12 : 0)
        .background(backgroundStyle.surface)
    }

    private func classicQuoteRow(_ label: String, price: String, quantity: String, quantityTint: Color = MarketPalette.ink) -> some View {
        HStack(spacing: 3) {
            Text(label).foregroundStyle(MarketPalette.ink).fixedSize()
            Spacer(minLength: 0)
            Text(price).foregroundStyle(MarketPalette.ink)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text(quantity).foregroundStyle(quantityTint)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 14))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 4)
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }

    private func integerQuote(_ value: Double?) -> String {
        guard let value, value.isFinite && value >= 0 else { return "--" }
        return value.formatted(.number.grouping(.never).precision(.fractionLength(0)))
    }

    private func signedQuote(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--" }
        return (value > 0 ? "+" : "") + value.formatted(.number.grouping(.never))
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

    private func contractQuote(_ mainValue: Double?, _ otherValue: Double?) -> String {
        (selectedContract == nil ? mainValue : otherValue)?.formatted() ?? "--"
    }

    private var quoteSeparator: some View {
        Rectangle().fill(backgroundStyle.classicQuoteDivider).frame(height: 0.5)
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
