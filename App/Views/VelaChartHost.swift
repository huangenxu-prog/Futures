import SwiftUI
import TradingChart
import WebKit
import UIKit
/// Vela is the single live chart surface. Native code owns market transport,
/// contract identity, history budget and settings; the official renderer and
/// PineWorkerEngine own computation and drawing.
struct VelaChartHost: View {
    var backgroundStyle = MarketBackgroundStyle()
    let symbol:String
    let period:Int
    let bars:[MarketBar]
    let feed:DirectChartFeed<[MarketBar]>
    let feedKey:String
    let priceTick:Double?
    var contractMultiplier:Double?
    @Binding var showingIndicatorSettings:Bool
    @Binding var selectedCandleTime:Int64?
    var isReplay=false
    var onReplayApplied:((MarketBar,Double)->Void)?
    var onVerticalSwipe:((Int)->Void)?
    var onTradeSwipe:(()->Void)? = nil
    var isInteractive=true
    var immersiveControls: ImmersiveDetailControls? = nil
    var externalDrawingCommand: VelaDrawingCommand? = nil
    private var chartBackground: Color { immersiveControls == nil ? backgroundStyle.chart : ImmersivePalette.chart }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scene
    var candleAppearance=CandleAppearanceStyle()
    @State private var owner=UUID()
    @State private var window:[MarketBar]=[]
    @State private var sourceKey:String?
    @State private var appliedKey:String?
    // Convert candles only when data changes, not when a quote, crosshair,
    // menu or viewport-related SwiftUI update reevaluates the view body.
    @State private var sourceRevision=UUID()
    var externalSettings: Binding<ChartDisplaySettings>? = nil
    var renderer = "vela"
    @State private var localSettings=ChartDisplaySettings.load()
    private var settings: ChartDisplaySettings {
        get { externalSettings?.wrappedValue ?? localSettings }
        nonmutating set {
            if let externalSettings { externalSettings.wrappedValue = newValue }
            else { localSettings = newValue }
        }
    }
    @State private var error:String?
    @State private var testViewport=""
    @State private var testInputProbe=""
    @State private var drawingCommand:VelaDrawingCommand?
    @State private var confirmClearDrawings=false
    private var viewportProbe:Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test")
        #else
        return false
        #endif
    }
    private var timeframe:String {period==86400 ? "1D":period==604800 ? "1W":period==2592000 ? "1M":String(period/60)}
    // Live transport attaches directly to the WebView coordinator. Replay and
    // the existing synthetic menu stress fixture retain their separate path.
    private var directLive:Bool {
        #if DEBUG
        if viewportProbe && ProcessInfo.processInfo.arguments.contains("-menu-scroll-probe") { return false }
        #endif
        return !isReplay
    }
    private var market:PineChartSnapshot {.init(symbol:symbol,period:period,tick:priceTick,multiplier:contractMultiplier,bars:directLive ? bars : window)}
    private var payload:VelaPayload {
        let dark=scheme == .dark
        let mode=ThemeAppearancePreferences.resolve(ThemePalette.storedMode,light:!dark)
        let studies=settings.velaStudies(for:mode)
        return .init(symbol:symbol,timeframe:timeframe,bars:directLive ? bars : (sourceKey==feedKey ? window : []),studies:studies,
            tick:priceTick,multiplier:contractMultiplier,dark:dark,hollow:candleAppearance.hollow,
            up:VelaColor.css(candleAppearance.up,dark:dark),
            down:VelaColor.css(candleAppearance.down,dark:dark),
            background:VelaColor.css(chartBackground,dark:dark),drawingToolbar:false,drawingPersistence:!isReplay && renderer == "vela",drawingDocument:isReplay || renderer != "vela" ? nil : VelaDrawingStore.load(symbol),viewportProbe:viewportProbe,initialVisibleBars:isReplay ? 100 : 200,rememberLiveZoom:!isReplay,zoomActive:!isReplay && isInteractive,hostAttribution:true,drawingCommand:externalDrawingCommand ?? drawingCommand,compactDetail:!isReplay,downHollow:candleAppearance.downHollow,appearanceMode:mode,immersiveNavigation:immersiveControls != nil, paneWeights: immersiveControls == nil ? nil : VelaPanePreferences.load(studies), sourceRevision: isReplay ? nil : sourceRevision, sourceKey:feedKey, paneResizeEnabled:settings.paneResizeEnabled, detailGesturePaging:isInteractive && !isReplay && onVerticalSwipe != nil)
    }
    var body:some View {
        VStack(spacing:0) {
            VelaSurface(payload:payload,interactive:isInteractive || isReplay,
                onCrosshair:{if selectedCandleTime != $0 {selectedCandleTime=$0}},onError:{if error != $0 {error=$0}},
                onSwipe:{direction in if isInteractive && !isReplay {onVerticalSwipe?(direction)}},
                onApplied:{bar,ms in
                    if appliedKey != feedKey {appliedKey=feedKey}
                    if let newest=window.last,newest.time==bar {
                        if isReplay {onReplayApplied?(newest,ms)}
                    }
                },onTradeEntry:{if isInteractive && !isReplay {onTradeSwipe?()}},
                onIndicatorMenu:{if isInteractive && !isReplay {immersiveControls?.onIndicators?()}},onViewport:{from,to in testViewport="\(from),\(to)"},
                onInputProbe:{testInputProbe=$0},contractPaging:onVerticalSwipe != nil && !isReplay,
                sourceFeed:directLive ? feed : nil, sourceActive:directLive && isInteractive && scene == .active, renderer:renderer)
                .frame(maxHeight:.infinity)
                .opacity(appliedKey==feedKey ? 1 : 0)
                .allowsHitTesting(appliedKey==feedKey)
            #if DEBUG
                // XCTest starts inward pinches near the target corners. Give
                // it a central square clear of labels and system edges. Only
                // the underlying WebView receives touches. No layout change.
                .overlay {
                    if viewportProbe && ProcessInfo.processInfo.arguments.contains("-vela-input-diagnostics") {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .accessibilityElement(children: .ignore)
                            .accessibilityIdentifier("vela.pinch.interior")
                            .padding(40)
                            .allowsHitTesting(false)
                    }
                }
            #endif
            #if DEBUG
            // Expose the real Vela viewport to XCTest, not a second chart model.
            if viewportProbe {
                // Keep the diagnostic label from changing the plot's proposed
                // height as the first range arrives or its digits change.
                Text(testViewport)
                    .font(.system(size:8))
                    .lineLimit(1)
                    .frame(height:12)
                    .accessibilityIdentifier("vela.viewport")
                    .accessibilityValue(testInputProbe)
            }
            #endif
            if let error {Text(error).font(.caption2).foregroundStyle(MarketPalette.muted).lineLimit(2)}
            if immersiveControls == nil {
                toolbar.padding(.horizontal,6)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("classic.detail.toolbar")
            }
        }.background(chartBackground)
         .onAppear {
            guard !directLive else { return }
            if isInteractive || isReplay {attach()} else {accept(bars)}
        }
        .onChange(of:feedKey){_,_ in
            guard !directLive else { return }
            if isInteractive || isReplay {attach()}
            else {accept(bars)}
        }
        .onChange(of:isInteractive){_,active in
            if active {settings=ChartDisplaySettings.load();if !directLive {attach()}}
            else if !directLive {feed.detach(owner:owner)}
        }
        .onChange(of:scene){_,phase in
            guard !directLive else { return }
            if phase == .active && (isInteractive || isReplay){attach()}
            else{feed.detach(owner:owner)}
        }
        .onChange(of:settings){_,s in if externalSettings == nil { s.save() }}
        #if DEBUG
        .task(id: isInteractive) {
            // Deterministic chart refresh stress, simulator fixture only.
            // Exercise the same host window/payload state as a real tick.
            guard viewportProbe, isInteractive, !isReplay,
                  ProcessInfo.processInfo.arguments.contains("-menu-scroll-probe") else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
                guard !Task.isCancelled, let tail = window.last,
                      tail.volume < Int64.max else { continue }
                let changed = MarketBar(time: tail.time, open: tail.open,
                    high: tail.high, low: tail.low, close: tail.close,
                    preSettlement: tail.preSettlement, volume: tail.volume + 1,
                    openInterest: tail.openInterest, closeInterest: tail.closeInterest)
                replaceTail(changed)
            }
        }
        #endif
        .sheet(isPresented:$showingIndicatorSettings){
            IndicatorSettingsView(settings:settings,pineMarket:market,toolbarVisibilityOnly:immersiveControls != nil){settings=$0}
        }
        .onDisappear{feed.detach(owner:owner)}
        .confirmationDialog("清空当前合约画线？",isPresented:$confirmClearDrawings,titleVisibility:.visible){
            Button("清空画线",role:.destructive){chooseDrawing("clear")}
            Button("取消",role:.cancel){}
        }
    }
    @MainActor private func attach(){
        feed.attach(key:feedKey,owner:owner,fallback:bars,receiveTail:{acceptTail($0)}){incoming in accept(incoming)}
    }
    @MainActor private func accept(_ incoming:[MarketBar]){
        // The live transport validates order before publishing to this host.
        if isReplay && !zip(incoming,incoming.dropFirst()).allSatisfy({$0.0.time<$0.1.time}) {return}
        if incoming.isEmpty {
            appliedKey=nil
            window=[]
            sourceKey=nil
            return
        }
        // Vela owns history and its live window. Both live and deterministic
        // replay deliver complete authoritative transport snapshots.
        if isReplay && incoming == window {return}
        // The revision changes only on an authoritative full source frame.
        // This also protects a coalesced WebKit update from skipping a correction.
        sourceRevision=UUID()
        sourceKey=feedKey
        window=incoming
    }
    @MainActor private func acceptTail(_ incoming:[MarketBar]) {
        // Only the authoritative same-timestamp delta path calls this.
        // Historical corrections, initialization and rollover use accept.
        guard let tail=incoming.last,tail.time==window.last?.time else {accept(incoming);return}
        window=incoming
    }
    @MainActor private func replaceTail(_ tail:MarketBar) {
        guard window.last?.time==tail.time else{return}
        window[window.count-1]=tail
    }
    private func label(_ title:String,active:Bool)->some View {
        Text(title).font(.system(size:12,weight:active ? .semibold:.regular))
            .foregroundStyle(active ? MarketPalette.accent:MarketPalette.muted)
            .padding(.horizontal,6).frame(height:30).contentShape(Rectangle())
    }
    private var toolbar:some View {
        HStack(spacing:2) {
            ScrollView(.horizontal,showsIndicators:false){
                HStack(spacing:3){
                    ForEach(MovingAverageType.allCases.filter{settings.toolbarAverages.contains($0)}){type in
                        Button{settings.toggleAverageGroup(type)}label:{label(type.title,active:settings.activeAverages.contains(type))}.buttonStyle(.plain)
                    }
                    ForEach((ChartDisplaySettings.mainKinds+ChartDisplaySettings.subKinds).filter{settings.toolbarKinds.contains($0)}){kind in
                        Button{settings=settings.toggle(kind)}label:{label(kind.title,active:settings.enabled.contains(kind))}.buttonStyle(.plain)
                    }
                    ForEach(settings.formulas.filter{settings.toolbarFormulas.contains($0.id)}){f in
                        Button{if let i=settings.formulas.firstIndex(where:{$0.id==f.id}){settings.formulas[i].enabled.toggle()}}label:{label(f.name,active:f.enabled)}.buttonStyle(.plain)
                    }
                }
            }
            if !isReplay { Rectangle().fill(backgroundStyle.divider.opacity(0.55)).frame(width:0.5,height:18) }
            Button{showingIndicatorSettings=true}label:{Image(systemName:"slider.horizontal.3").font(.system(size:15)).foregroundStyle(MarketPalette.ink).frame(width:34,height:32)}.buttonStyle(.plain).accessibilityLabel("指标参数设置")
            if !isReplay { drawingMenu }

        }
    }
    private func chooseDrawing(_ action:String){drawingCommand = .init(action:action)}
    private var drawingMenu:some View {
        VelaDrawingPopover(
            immersive: immersiveControls != nil,
            chooseDrawing: chooseDrawing,
            confirmClear: { confirmClearDrawings = true },
            controls: immersiveControls
        )
    }
}

// Own presentation independently of incoming chart bars.
struct VelaDrawingPopover: View {
    let immersive: Bool
    let chooseDrawing: (String) -> Void
    let confirmClear: () -> Void
    var controls: ImmersiveDetailControls? = nil
    var drawingEnabled = true
    var nativeDrawing = false

    static let nativeTools: [String: DrawingKind] = [
        "hline": .horizontalLine, "trendline": .trendLine, "ray": .ray,
        "vline": .verticalLine, "box": .rectangle, "parallelchannel": .parallelChannel,
        "fibretracement": .fibonacci, "polyline": .polyline, "datepricerange": .priceMeasure
    ]

    @State private var presented = false
    @State private var drawingPage = false
    private let tools: [(String, String, String)] = [
        ("水平线","minus","hline"), ("趋势线","chart.line.uptrend.xyaxis","trendline"),
        ("折线","point.topleft.down.to.point.bottomright.curvepath","polyline"),
        ("射线","arrow.up.right","ray"), ("垂直线","line.vertical","vline"),
        ("矩形","rectangle","box"), ("平行通道","line.diagonal","parallelchannel"),
        ("价格区间测量","ruler","datepricerange"), ("黄金分割","line.horizontal.3","fibretracement"),
        ("文字标注","textformat","text")
    ]

    var body: some View {
        Button { drawingPage = false; presented = true } label: {
            if immersive {
                Image(systemName: controls == nil ? "pencil" : "ellipsis").font(.system(size: 19, weight: .regular))
                    .foregroundStyle(ImmersivePalette.ink)
                    .frame(maxWidth: .infinity).frame(height: controls == nil ? 48 : 42).contentShape(Rectangle())
            } else {
                Image(systemName:"pencil").font(.system(size:16,weight:.medium))
                    .foregroundStyle(MarketPalette.ink).frame(width:30,height:32).contentShape(Rectangle())
            }
        }.buttonStyle(.plain).accessibilityLabel(controls == nil ? "图表画线工具" : "图表工具")
        .popover(isPresented: $presented, arrowEdge: controls == nil ? .bottom : .top) {
            if let controls, !drawingPage {
                VStack(spacing: 0) {
                    toolEntry("期权", "square.2.layers.3d") { presented = false; controls.onOptions() }
                        .disabled(!controls.contractReady)
                    toolEntry("行情概览", "chart.line.uptrend.xyaxis") { presented = false; controls.onOverview() }
                    toolEntry("期限结构", "chart.xyaxis.line") { presented = false; controls.onTerm() }
                    toolEntry("龙虎榜", "list.number") { presented = false; controls.onRanking() }
                    toolEntry("画线", "pencil") { drawingPage = true }
                        .disabled(!drawingEnabled)
                    toolEntry("合约切换", "calendar") { presented = false; controls.onContracts() }
                }
                .padding(.vertical, 6)
                .frame(width: 190)
                .presentationCompactAdaptation(.popover)
            } else {
            VStack(alignment: .leading, spacing: 0) {
                if controls != nil {
                    Button { drawingPage = false } label: {
                        Label("返回工具", systemImage: "chevron.left")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                }
                Text("画线工具").font(.caption).foregroundStyle(MarketPalette.muted).padding(12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(tools.indices, id: \.self) { index in
                            let tool = tools[index]
                            if !nativeDrawing || Self.nativeTools[tool.2] != nil { row(tool.0, tool.1, tool.2) }
                        }
                        if !nativeDrawing {
                            Divider()
                            Text("多空测算 · 仅价差及盈亏比，不计算手数")
                                .font(.caption2).foregroundStyle(MarketPalette.muted).padding(12)
                            row("多空仓位测算（上多下空）","arrow.up.arrow.down","position")
                        }
                        Divider()
                        if immersive { row("编辑已有画线","cursorarrow.rays","edit") }
                        row(immersive ? "返回浏览" : "取消画线","cursorarrow","cancel")
                        row("橡皮擦","eraser","eraser")
                        if !nativeDrawing {
                            row("撤销","arrow.uturn.backward","undo")
                            row("重做","arrow.uturn.forward","redo")
                        }
                        Button(role: .destructive) {
                            presented = false
                            confirmClear()
                        } label: {
                            Label("清空当前合约画线", systemImage: "trash.slash")
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        }.buttonStyle(.plain)
                    }
                }.frame(height: 310).accessibilityIdentifier("drawing.menu.scroll")
            }.frame(width: 265).presentationCompactAdaptation(.popover)
            }
        }
    }

    private func toolEntry(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 15))
                .foregroundStyle(ImmersivePalette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func row(_ title: String, _ icon: String, _ action: String) -> some View {
        Button {
            presented = false
            chooseDrawing(action)
        } label: {
            Label(title, systemImage: icon)
                .foregroundStyle(MarketPalette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct VelaDrawingCommand:Codable,Equatable {
    var id=UUID()
    let action:String
}

struct VelaBar:Codable,Equatable {
    let time:Int64
    let open,high,low,close:Double
    let volume:Int64
    let openInterest,closeInterest:Double?
    init(_ b:MarketBar){
        time=b.time*1000;open=b.open;high=b.high;low=b.low;close=b.close;volume=b.volume
        openInterest=b.openInterest.flatMap{$0.isFinite && $0>=0 ? $0:nil}
        closeInterest=b.closeInterest.flatMap{$0.isFinite && $0>=0 ? $0:nil}
    }
}
@propertyWrapper
struct VelaBarEncoding: Encodable, Equatable {
    var wrappedValue: [MarketBar]

    func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        for bar in wrappedValue {
            try container.encode(VelaBar(bar))
        }
    }
}

struct VelaPayload:Encodable,Equatable {
    let symbol,timeframe:String
    @VelaBarEncoding var bars:[MarketBar]
    let studies:[VelaStudy]
    let tick,multiplier:Double?
    let dark,hollow:Bool
    let up,down,background:String
    var drawingToolbar:Bool = true
    var drawingPersistence:Bool = false
    var drawingDocument:String? = nil
    var viewportProbe:Bool = false
    // [用户明确授权 2026-12-15] Visible bars independent of SDK depth.
    var initialVisibleBars:Int = 100
    var rememberLiveZoom:Bool = false
    var zoomActive:Bool = false
    var hostAttribution:Bool = false
    var drawingCommand:VelaDrawingCommand? = nil
    var compactDetail:Bool = false
    var downHollow:Bool? = nil
    var appearanceMode:String? = nil
    var immersiveNavigation:Bool = false
    var paneWeights:[Double]? = nil
    // Transport identity, not an independently maintained historical series.
    var sourceRevision:UUID? = nil
    var sourceKey:String? = nil
    var paneResizeEnabled:Bool = true
    var detailGesturePaging:Bool = false
    var linkedSelection:Bool = false

    private func sameSettings(as other: VelaPayload) -> Bool {
        var lhs = self, rhs = other
        lhs.bars = []
        rhs.bars = []
        return lhs == rhs
    }

    func matches(_ other: VelaPayload) -> Bool {
        guard sourceRevision != nil else { return self == other }
        // A matching live source frame identifies the unchanged historical
        // prefix. Subsequent SDK events replace or append the tail candle.
        // A changed tail cannot match. Avoid comparing all chart settings
        // here only to compare them again in tailUpdate for the same tick.
        return bars.last == other.bars.last && sameSettings(as: other)
    }

    // For a live revision, the last bar and settings are enough to track
    // a submitted frame. Do not retain another complete candle window.
    var submitted: VelaPayload {
        guard sourceRevision != nil else { return self }
        var record = self
        record.bars = bars.last.map { [$0] } ?? []
        return record
    }

    // The transport revision is unchanged for each SDK tail event,
    // including a newly opened bar. An already submitted previous tail
    // is the baseline; replay keeps its original prefix check.
    func tailUpdate(after old: VelaPayload) -> VelaBar? {
        guard let bar = bars.last, let prior = old.bars.last,
              bar.time >= prior.time, bar != prior else { return nil }
        if let sourceRevision {
            guard sourceRevision == old.sourceRevision else { return nil }
            if bar.time > prior.time {
                guard bars.dropLast().last?.time == prior.time else { return nil }
            }
        } else {
            guard bar.time == prior.time, old.sourceRevision == nil, bars.count == old.bars.count,
                  bars.dropLast().elementsEqual(old.bars.dropLast()) else { return nil }
        }
        return sameSettings(as: old) ? VelaBar(bar) : nil
    }
}


#if DEBUG
// Isolated experiment: public UIKit push animator, scoped to one actual
// SwiftUI navigationDestination. No changes to Vela's scripts or data.
@MainActor
private final class PriceAxisLeftExperiment: NSObject, UIGestureRecognizerDelegate,
    UINavigationControllerDelegate, UIViewControllerAnimatedTransitioning {
    weak var web: WKWebView?
    weak var nav: UINavigationController?
    weak var owner: UIViewController?
    var previous: (any UINavigationControllerDelegate)?
    var driver: UIPercentDrivenInteractiveTransition?
    var allowed: () -> Bool = { false }
    var open: () -> Void = {}
    var claimedAt: TimeInterval = 0
    var duplicates = 0
    var requests = 0
    var progress: CGFloat = 0
    var moved = false
    var ended: Bool?
    var attached = false
    var report = ""
    weak var destinationView: UIView?
    weak var gesture: UIPanGestureRecognizer?

    init(web: WKWebView) {
        self.web = web
        super.init()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delegate = self
        web.addGestureRecognizer(pan)
        gesture = pan
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard allowed(), driver == nil, let web else { return false }
        let p = touch.location(in: web)
        return p.x >= web.bounds.width - 24 && p.y >= 0 && p.y < web.bounds.height - 30
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let web, allowed() else { return false }
        let v = pan.velocity(in: web)
        return v.x < 0 && -v.x > 1.6 * abs(v.y)
    }

    func navigation() -> UINavigationController? {
        var responder: UIResponder? = web
        while let r = responder {
            if let c = r as? UIViewController, let n = c.navigationController { return n }
            responder = r.next
        }
        return nil
    }

    func duplicateBridge() -> Bool {
        guard driver != nil || CACurrentMediaTime() - claimedAt < 1 else { return false }
        duplicates += 1
        print("LEFT_DUPLICATE_BRIDGE count=\(duplicates)")
        return true
    }

    @objc func handle(_ pan: UIPanGestureRecognizer) {
        guard let web else { return }
        switch pan.state {
        case .began:
            guard let n = navigation(), n.transitionCoordinator == nil, let top = n.topViewController, allowed() else { return }
            nav = n; owner = top; previous = n.delegate
            progress = 0; duplicates = 0; moved = false; ended = nil; attached = false
            requests += 1; claimedAt = CACurrentMediaTime()
            driver = UIPercentDrivenInteractiveTransition()
            n.delegate = self
            open()
            print("LEFT_BEGIN actual SwiftUI route requests=\(requests)")
            DispatchQueue.main.asyncAfter(deadline: .now()+1.5) { [weak self] in
                guard let self, self.driver != nil, !self.attached else { return }
                self.complete(cancelled: true, reason: "route-not-interactive")
            }
        case .changed:
            guard let driver else { return }
            if let v = destinationView?.layer.presentation(),
               attached, v.frame.minX > 2, v.frame.minX < web.bounds.width - 2,
               driver.percentComplete > 0 && driver.percentComplete < 0.99 { moved = true }
            progress = min(0.99, max(0, -pan.translation(in: web).x / max(1, web.bounds.width)))
            if attached { driver.update(progress) }
        case .ended, .cancelled, .failed:
            guard let driver else { return }
            let finish = pan.state == .ended && progress > 0.42
            ended = finish
            if attached { if finish { driver.finish() } else { driver.cancel() } }
        default: break
        }
    }

    func navigationController(_ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController, to toVC: UIViewController) -> (any UIViewControllerAnimatedTransitioning)? {
        if operation == .push && fromVC === owner && driver != nil { return self }
        return previous?.navigationController?(navigationController, animationControllerFor: operation, from: fromVC, to: toVC)
    }
    func navigationController(_ navigationController: UINavigationController,
        interactionControllerFor animationController: any UIViewControllerAnimatedTransitioning) -> (any UIViewControllerInteractiveTransitioning)? {
        if animationController === self { return driver }
        return previous?.navigationController?(navigationController, interactionControllerFor: animationController)
    }
    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        previous?.navigationController?(navigationController, willShow: viewController, animated: animated)
    }
    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        previous?.navigationController?(navigationController, didShow: viewController, animated: animated)
    }
    func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval { 0.30 }
    func animateTransition(using context: any UIViewControllerContextTransitioning) {
        guard let to = context.view(forKey: .to), let from = context.view(forKey: .from),
              let toVC = context.viewController(forKey: .to) else {
            context.completeTransition(false); complete(cancelled: true, reason: "missing-view"); return
        }
        let frame = context.finalFrame(for: toVC)
        let width = context.containerView.bounds.width
        to.frame = frame.offsetBy(dx: width, dy: 0)
        destinationView = to
        context.containerView.addSubview(to)
        attached = context.isInteractive
        UIView.animate(withDuration: transitionDuration(using: context), animations: {
            to.frame = frame
            from.transform = CGAffineTransform(translationX: -width * 0.22, y: 0)
        }, completion: { _ in
            let cancelled = context.transitionWasCancelled
            from.transform = .identity
            if cancelled { to.removeFromSuperview() }
            context.completeTransition(!cancelled)
            self.complete(cancelled: cancelled, reason: self.attached ? "native" : "noninteractive")
        })
        // Defer until UIKit has installed the percentage driver.
        if attached {
            DispatchQueue.main.async { [weak self] in
                guard let self, let driver = self.driver else { return }
                driver.update(self.progress)
                if let finish = self.ended { if finish { driver.finish() } else { driver.cancel() } }
            }
        }
    }
    func complete(cancelled: Bool, reason: String) {
        let value = "left:\(cancelled ? "cancelled" : "finished");interactive=\(attached);progress=\(moved);requests=\(requests);duplicates=\(duplicates);reason=\(reason)"
        print("LEFT_RESULT \(value)")
        if let n = nav, n.delegate === self { n.delegate = previous }
        previous = nil; driver = nil; destinationView = nil
        claimedAt = CACurrentMediaTime()
        NotificationCenter.default.post(name: Notification.Name("qihui.priceAxisLeftExperiment"), object: nil,
            userInfo: ["result": value, "cancelled": cancelled])
    }
}
#endif

struct VelaSurface:UIViewRepresentable {
    let payload:VelaPayload
    let interactive:Bool
    let onCrosshair:(Int64?)->Void
    let onError:(String?)->Void
    let onSwipe:(Int)->Void
    let onApplied:(Int64,Double)->Void
    var onTradeEntry:(()->Void)? = nil
    var onIndicatorMenu:(()->Void)? = nil
    var onViewport:((Int64,Int64)->Void)? = nil
    var onInputProbe:((String)->Void)? = nil
    var externalCrosshairTime:Int64? = nil
    var contractPaging:Bool = false
    var sourceFeed:DirectChartFeed<[MarketBar]>? = nil
    var sourceActive:Bool = false
    var renderer = "vela"
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->WKWebView{
        let creationStarted=DevicePerformanceCapture.shared.beginTiming()
        let c=WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.userContentController.add(context.coordinator,name:"qihuiVela")
        #if DEBUG
        // Read-only device input evidence, opt-in for the failing regression.
        // No event cancellation, synthetic touches, or renderer configuration.
        if payload.viewportProbe && ProcessInfo.processInfo.arguments.contains("-vela-input-diagnostics") {
            let source = #"""
            (() => {
                const touches = new Map();
                let trace = null, history = [], touchHistory = [], sequence = 0;
                const flags = {capture:true, passive:true};
                const targetInfo = target => {
                    const r=target?.getBoundingClientRect?.();
                    return {tag:target?.tagName ?? "?",id:target?.id ?? "",
                        className:typeof target?.className==="string" ? target.className : "",
                        pane:target?.closest?.("[data-vela-pane]")?.getAttribute("data-vela-pane") ?? null,
                        bounds:r ? [r.x,r.y,r.width,r.height].map(Math.round) : null};
                };
                // Read-only DEBUG evidence from WebKit's TouchEvent stream,
                // independently of its PointerEvent conversion. Keep the
                // latest 8 event records only (diagnostic memory, not input policy).
                for (const type of ["touchstart","touchend","touchcancel"]) {
                    window.addEventListener(type,e=>{
                        touchHistory=[...touchHistory,{type,stamp:e.timeStamp,
                            active:e.touches.length,changed:[...e.changedTouches].map(t=>({
                                id:t.identifier,x:Math.round(t.clientX),y:Math.round(t.clientY),
                                target:targetInfo(t.target)
                            }))}].slice(-8);
                        if(type!=="touchstart") publish();
                    },flags);
                }
                const distance = () => {
                    if (touches.size !== 2 || !trace) return;
                    const [a,b] = [...touches.values()];
                    const d = Math.round(Math.hypot(a.x-b.x,a.y-b.y));
                    if (trace.firstDistance === null) trace.firstDistance=d;
                    trace.minDistance=Math.min(trace.minDistance ?? d,d);
                    trace.maxDistance=Math.max(trace.maxDistance ?? d,d);
                    trace.lastDistance=d;
                };
                const publish = () => {
                    const pointerHistory=trace ? [...history,{...trace,remaining:touches.size}] : history;
                    window.webkit.messageHandlers.qihuiVela.postMessage({
                        type:"inputProbe", detail:JSON.stringify({sequence,
                            viewport:[innerWidth,innerHeight],pointerHistory,touchHistory})
                    });
                };
                window.addEventListener("pointerdown", e => {
                    if (e.pointerType !== "touch") return;
                    if (e.isPrimary && touches.size) {
                        publish(); touches.clear(); trace=null;
                    }
                    if (!touches.size) trace={sequence:++sequence,start:e.timeStamp,
                        downs:0,maxContacts:0,targets:[],contacts:[],ends:[],firstDistance:null};
                    touches.set(e.pointerId,{x:e.clientX,y:e.clientY});
                    trace.downs++;
                    trace.maxContacts=Math.max(trace.maxContacts,touches.size);
                    trace.targets.push(e.target?.tagName ?? "?");
                    trace.contacts.push({id:e.pointerId,x:Math.round(e.clientX),y:Math.round(e.clientY),
                        primary:e.isPrimary,target:targetInfo(e.target),stamp:e.timeStamp});
                    distance();
                },flags);
                window.addEventListener("pointermove",e=>{
                    if (!touches.has(e.pointerId)) return;
                    touches.set(e.pointerId,{x:e.clientX,y:e.clientY});
                    distance();
                },flags);
                for (const kind of ["pointerup","pointercancel"]) {
                    window.addEventListener(kind,e=>{
                        if (!touches.has(e.pointerId) || !trace) return;
                        touches.set(e.pointerId,{x:e.clientX,y:e.clientY});
                        distance(); touches.delete(e.pointerId);
                        trace.ends.push(kind);
                        publish();
                        if (!touches.size) {
                            history=[...history,{...trace,remaining:0}].slice(-3);
                            trace=null;
                        }
                    },flags);
                }
            })();
            """#
            c.userContentController.addUserScript(WKUserScript(source:source,
                injectionTime:.atDocumentEnd,forMainFrameOnly:true))
        }
        #endif
        let view=WKWebView(frame:.zero,configuration:c)
        view.navigationDelegate=context.coordinator
        view.scrollView.isScrollEnabled=false
        // Immersive SwiftUI already owns the system safe-area policy. Do not
        // let WKWebView reserve that bottom inset again inside its plot.
        if payload.immersiveNavigation {
            view.scrollView.contentInsetAdjustmentBehavior = .never
            view.scrollView.contentInset = .zero
        }
        view.accessibilityIdentifier = renderer + ".chart.surface"
        view.isOpaque=false
        view.backgroundColor = .clear
        context.coordinator.web=view
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-price-axis-left-experiment") {
            context.coordinator.installLeftExperiment(view)
        }
        #endif
        context.coordinator.updateSource()
        DevicePerformanceCapture.shared.endTiming("vela_webview_create",creationStarted,detail:"symbol=\(payload.symbol) timeframe=\(payload.timeframe) interactive=\(interactive)")
        if let page=Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"ChartAssets/Vela"){
            context.coordinator.documentLoadStarted=DevicePerformanceCapture.shared.beginTiming()
            view.loadFileURL(page,allowingReadAccessTo:page.deletingLastPathComponent())
        }else{DispatchQueue.main.async{onError("Vela 资源缺失")}}
        return view
    }
    func updateUIView(_ view:WKWebView,context:Context){
        context.coordinator.updateParent(self)
        context.coordinator.updateSource()
        context.coordinator.flush()
        context.coordinator.updateLinkedCrosshair()
    }
    static func dismantleUIView(_ view:WKWebView,coordinator:Coordinator){
        coordinator.closed=true
        coordinator.detachSource()
        view.configuration.userContentController.removeScriptMessageHandler(forName:"qihuiVela")
        view.stopLoading()
    }
    final class Coordinator:NSObject,WKNavigationDelegate,WKScriptMessageHandler {
        var parent:VelaSurface
        #if DEBUG
        private var leftExperiment: PriceAxisLeftExperiment?
        func installLeftExperiment(_ web: WKWebView) {
            let exp = PriceAxisLeftExperiment(web: web)
            exp.allowed = { [weak self] in
                guard let self, ready, parent.interactive, parent.contractPaging, parent.payload.detailGesturePaging,
                      parent.payload.sourceKey != nil, parent.payload.sourceKey == sent?.sourceKey else { return false }
                return parent.onTradeEntry != nil
            }
            exp.open = { [weak self] in self?.parent.onTradeEntry?() }
            leftExperiment = exp
        }
        #endif
        weak var web:WKWebView?
        var ready=false,closed=false
        // Opt-in capture of the initial local document load; never gates readiness.
        var documentLoadStarted:Double?
        // Last submitted transport snapshot, not an acknowledgement baseline.
        var sent:VelaPayload?
        private var pageEpoch=UUID()
        private var retried=false
        private var linkedCrosshairSent:Int64? = nil
        // Keep only the existing authoritative transport window for initial
        // install/recovery. Vela owns the chart history and live-bar merging.
        private let sourceOwner=UUID()
        private var attachedFeed:DirectChartFeed<[MarketBar]>?
        private var attachedKey:String?

        func detachSource(){
            attachedFeed?.detach(owner:sourceOwner)
            attachedFeed=nil;attachedKey=nil
        }
        func updateSource(){
            guard !closed,parent.sourceActive,let feed=parent.sourceFeed,
                  let key=parent.payload.sourceKey else {detachSource();return}
            if attachedFeed === feed,attachedKey == key {return}
            detachSource()
            attachedFeed=feed;attachedKey=key
            feed.attach(key:key,owner:sourceOwner,fallback:parent.payload.bars,
                receive:{[weak self] _ in
                    guard let self,!closed,attachedKey==key,parent.payload.sourceKey==key else{return}
                    flush()
                })
        }
        private var sourcePayload:VelaPayload {
            var p=parent.payload
            if let key=p.sourceKey,let frame=parent.sourceFeed?.current(key:key) {
                p.bars=frame.snapshot;p.sourceRevision=frame.revision
            }
            // Resolve only on market entry/reactivation. A saved zoom must not
            // turn ordinary same-market ticks into full historical submissions.
            if p.rememberLiveZoom {
                if let previous=sent,previous.sourceKey==p.sourceKey,
                   previous.symbol==p.symbol,previous.timeframe==p.timeframe,
                   !p.zoomActive || previous.zoomActive {
                    p.initialVisibleBars=previous.initialVisibleBars
                }else{
                    p.initialVisibleBars=VelaZoomPreferences.load()
                }
            }
            return p
        }
        init(_ parent:VelaSurface){self.parent=parent}

        func updateParent(_ next: VelaSurface) {
            parent=next
        }

        // Official renderer ghost cursor, independent of the candle payload.
        // Native timestamps stay in seconds; Vela's public port uses milliseconds.
        func updateLinkedCrosshair(force:Bool=false){
            guard ready,!closed,parent.payload.linkedSelection,let web,
                  force || linkedCrosshairSent != parent.externalCrosshairTime else{return}
            linkedCrosshairSent=parent.externalCrosshairTime
            let time:Any=parent.externalCrosshairTime.map { NSNumber(value:$0*1000) as Any } ?? NSNull()
            web.callAsyncJavaScript("return await window.qihuiExternalCrosshair(time);",arguments:["time":time],in:nil,in:.page,completionHandler:nil)
        }
        func flush(){
            guard ready,!closed,let web else{return}
            let snapshot=sourcePayload
            guard sent?.matches(snapshot) != true else{return}
            // Measure a first nonempty submission for a document/source, including
            // encoding and WebKit acknowledgement, not GPU presentation.
            let firstSubmission = !snapshot.bars.isEmpty && (sent?.bars.isEmpty != false ||
                sent?.sourceKey != snapshot.sourceKey || sent?.symbol != snapshot.symbol ||
                sent?.timeframe != snapshot.timeframe)
            let firstApplyStarted=firstSubmission ? DevicePerformanceCapture.shared.beginTiming() : nil
            let tail=sent.flatMap { snapshot.tailUpdate(after:$0) }
            let data=tail == nil ? (try? JSONEncoder().encode(snapshot)) : (try? JSONEncoder().encode(tail!))
            guard let data else{parent.onError("行情图表数据编码失败");return}
            let body:String
            var args:[String:Any]=["json":String(decoding:data,as:UTF8.self)]
            if tail != nil {
                body="return await window.qihuiUpdateTail(identity, JSON.parse(json));"
                args["identity"]=[snapshot.symbol,snapshot.timeframe]
            }else{
                body="return await window.qihuiUpdate(JSON.parse(json));"
            }
            let record=snapshot.submitted
            let barCount=snapshot.bars.count
            sent=record
            let epoch=pageEpoch
            let started=ProcessInfo.processInfo.systemUptime
            // Native WebKit async API; no acknowledgement gate.
            web.callAsyncJavaScript(body,arguments:args,in:nil,in:.page,completionHandler:{[weak self] result in
                guard let self,!closed,pageEpoch==epoch else{return}
                switch result{
                case .failure(let error):
                    recoverApplication(error.localizedDescription)
                case .success:
                    retried=false
                    if sent?.matches(record) == true {
                        parent.onError(nil)
                        if record.linkedSelection { updateLinkedCrosshair(force:true) }
                    }
                    if parent.payload.symbol==record.symbol,parent.payload.timeframe==record.timeframe,
                       parent.payload.sourceKey==record.sourceKey,
                       let last=record.bars.last {
                        DevicePerformanceCapture.shared.endTiming("vela_first_nonempty_apply",firstApplyStarted,detail:"symbol=\(record.symbol) timeframe=\(record.timeframe) bars=\(barCount)")
                        parent.onApplied(last.time,(ProcessInfo.processInfo.systemUptime-started)*1000)
                    }
                }
            })
        }
        func recoverApplication(_ message:String){
            pageEpoch=UUID();sent=nil
            parent.onError(message)
            guard !retried,!closed else{return}
            retried=true;ready=false;web?.reload()
        }
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){
            DevicePerformanceCapture.shared.endTiming("vela_initial_document_load",documentLoadStarted,detail:"symbol=\(parent.payload.symbol) timeframe=\(parent.payload.timeframe)")
            documentLoadStarted=nil
            ready=true;flush()
        }
        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){documentLoadStarted=nil;parent.onError(error.localizedDescription)}
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){documentLoadStarted=nil;parent.onError(error.localizedDescription)}
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView){documentLoadStarted=nil;pageEpoch=UUID();ready=false;sent=nil;retried=false;webView.reload()}
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
            if action.request.url?.isFileURL==true {decisionHandler(.allow);return}
            decisionHandler(.cancel)
            // External attribution is available via the dedicated native link.
        }
        func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage){
            guard !closed,message.frameInfo.isMainFrame,let event=message.body as? [String:Any],let type=event["type"] as? String else{return}
            switch type {
            case "crosshair":
                let time = (event["time"] as? NSNumber).map{$0.int64Value/1000}
                parent.onCrosshair(time)
            case "viewport":
                guard parent.payload.viewportProbe,
                      let from=event["from"] as? NSNumber,let to=event["to"] as? NSNumber,
                      from.int64Value<to.int64Value else{return}
                parent.onViewport?(from.int64Value,to.int64Value)
            #if DEBUG
            case "inputProbe":
                if parent.payload.viewportProbe, let detail=event["detail"] as? String {
                    parent.onInputProbe?(detail)
                }
            #endif
            case "error":parent.onError(event["message"] as? String)
            case "contractPage":
                guard ready, parent.interactive, parent.contractPaging, parent.payload.detailGesturePaging,
                      event["symbol"] as? String == parent.payload.symbol,
                      event["timeframe"] as? String == parent.payload.timeframe,
                      let direction = event["direction"] as? Int, direction == 1 || direction == -1 else { return }
                parent.onSwipe(direction)
            case "tradeEntry":
                #if DEBUG
                if leftExperiment?.duplicateBridge() == true { return }
                #endif
                guard ready, parent.interactive, parent.contractPaging, parent.payload.detailGesturePaging,
                      let key=parent.payload.sourceKey, key==sent?.sourceKey,
                      event["sourceKey"] as? String == key,
                      event["symbol"] as? String == parent.payload.symbol,
                      event["timeframe"] as? String == parent.payload.timeframe else { return }
                parent.onTradeEntry?()
            case "indicatorMenu":
                guard ready, parent.interactive, parent.payload.immersiveNavigation,
                      let key=parent.payload.sourceKey, key==sent?.sourceKey,
                      event["sourceKey"] as? String == key,
                      event["symbol"] as? String == parent.payload.symbol,
                      event["timeframe"] as? String == parent.payload.timeframe else { return }
                parent.onIndicatorMenu?()
            case "liveZoom":
                guard ready,parent.interactive,parent.payload.rememberLiveZoom,parent.payload.zoomActive,
                      let key=parent.payload.sourceKey,key==sent?.sourceKey,
                      event["sourceKey"] as? String == key,
                      event["symbol"] as? String == parent.payload.symbol,
                      event["timeframe"] as? String == parent.payload.timeframe,
                      let count=event["count"] as? Int else{return}
                VelaZoomPreferences.save(count)
            case "paneWeights":
                if parent.interactive, parent.payload.immersiveNavigation,
                   event["symbol"] as? String == parent.payload.symbol,
                   let weights = event["weights"] as? [Double] {
                    VelaPanePreferences.save(weights, studies: parent.payload.studies)
                }
            case "drawings":
                guard parent.interactive,parent.payload.drawingPersistence,
                      let symbol=event["symbol"] as? String,symbol==parent.payload.symbol,
                      let document=event["document"] as? String else{return}
                VelaDrawingStore.save(document,symbol:symbol)
            default:break
            }
        }
    }
}


/// Parameter editors use the same official Vela native / user Pine rendering path
/// and real exchange timestamps as the live chart.
struct VelaIndicatorPreview: View {
    let market:PineChartSnapshot
    let studies:[VelaStudy]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scene
    private var candleAppearance=CandleAppearanceStyle()
    @State private var error:String?
    private var backgroundStyle=MarketBackgroundStyle()
    init(market:PineChartSnapshot,studies:[VelaStudy]){
        self.market=market;self.studies=studies
    }
    private var timeframe:String {
        switch market.period {
        case 86400:return "1D"
        case 604800:return "1W"
        case 2592000:return "1M"
        default:return String(market.period/60)
        }
    }
    private var payload:VelaPayload {
        let dark=scheme == .dark
        return .init(symbol:market.symbol,timeframe:timeframe,bars:market.bars,
            studies:studies,tick:market.tick,multiplier:market.multiplier,dark:dark,hollow:candleAppearance.hollow,
            up:VelaColor.css(candleAppearance.up,dark:dark),
            down:VelaColor.css(candleAppearance.down,dark:dark),
            background:VelaColor.css(backgroundStyle.chart,dark:dark),drawingToolbar:false,hostAttribution:true,downHollow:candleAppearance.downHollow,appearanceMode:ThemeAppearancePreferences.resolve(ThemePalette.storedMode,light:!dark))
    }
    var body:some View {
        VStack(spacing:4) {
            VelaSurface(payload:payload,interactive:false,onCrosshair:{_ in},onError:{error=$0},
                onSwipe:{_ in},onApplied:{_,_ in})
            if let error {Text(error).font(.caption2).foregroundStyle(MarketPalette.muted).lineLimit(2)}
        }
        .onChange(of:studies){_,_ in error=nil}
    }
}


/// Color conversion only; Vela owns all painting.
enum VelaColor {
    static func css(_ color:Color?,dark:Bool)->String {
        let resolved=UIColor(color ?? .white).resolvedColor(with:UITraitCollection(userInterfaceStyle:dark ? .dark:.light))
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        guard resolved.getRed(&r,green:&g,blue:&b,alpha:&a) else{return "#ffffff"}
        return String(format:"#%02x%02x%02x",Int((r*255).rounded()),Int((g*255).rounded()),Int((b*255).rounded()))
    }
}


/// Store Vela's own versioned JSON, by exchange-qualified contract (not period).
/// The preview and replay surfaces never write to the user's drawing document.
private enum VelaDrawingStore {
    static let prefix="qihui.vela.drawings.v1."
    static func load(_ symbol:String)->String? {
        UserDefaults.standard.string(forKey:prefix+symbol)
    }
    static func save(_ document:String,symbol:String) {
        guard !symbol.isEmpty,document.utf8.count<=1_048_576,
              let data=document.data(using:.utf8),
              (try? JSONSerialization.jsonObject(with:data)) is [String:Any] else{return}
        UserDefaults.standard.set(document,forKey:prefix+symbol)
    }
}


// One horizontal zoom preference for active live detail charts only.
private enum VelaZoomPreferences {
    private static let key="qihui.vela.live.visible-bars.v1"
    static func load()->Int {
        let value=UserDefaults.standard.integer(forKey:key)
        // [用户明确授权 2026-12-17] Match the 1500-bar live window; keep valid older zoom preferences.
        return value >= 2 ? min(value, 1500) : 200
    }
    static func save(_ value:Int) {
        guard (2...1500).contains(value),value != load() else{return}
        UserDefaults.standard.set(value,forKey:key)
    }
}

private enum VelaPanePreferences {
    private static func key(_ studies: [VelaStudy]) -> String {
        "qihui.vela.pane.weights.v1." + studies.filter { $0.placement == "pane" }.map(\.id).joined(separator: "|")
    }
    static func load(_ studies: [VelaStudy]) -> [Double]? {
        UserDefaults.standard.array(forKey: key(studies)) as? [Double]
    }
    static func save(_ weights: [Double], studies: [VelaStudy]) {
        guard weights.count > 1, weights.allSatisfy({ $0.isFinite && $0 > 0 }) else { return }
        UserDefaults.standard.set(weights, forKey: key(studies))
    }
}
