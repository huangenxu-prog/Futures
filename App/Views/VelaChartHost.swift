import SwiftUI
import WebKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

// UIKit still does all swipe recognition. This recognizer is a passive
// observer of the same touches; it must not cancel WebKit's pinch/pan input.
private final class VelaContractSwipeRecognizer: UISwipeGestureRecognizer {
    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        preventingGestureRecognizer is UIScreenEdgePanGestureRecognizer
    }
}

// Native edge navigation consults only this host-owned drawing interaction flag.
final class QihuiVelaWebView: WKWebView {
    var drawingOwnsInput = false
}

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
    private var market:PineChartSnapshot {.init(symbol:symbol,period:period,tick:priceTick,multiplier:contractMultiplier,bars:window)}
    private var payload:VelaPayload {
        let dark=scheme == .dark
        let mode=ThemeAppearancePreferences.resolve(ThemePalette.storedMode,light:!dark)
        let allowHistory = !isReplay && isInteractive && scene == .active
        let studies=settings.velaStudies(for:mode)
        return .init(symbol:symbol,timeframe:timeframe,bars:sourceKey==feedKey ? window : [],studies:studies,
            tick:priceTick,multiplier:contractMultiplier,dark:dark,hollow:candleAppearance.hollow,
            up:VelaColor.css(candleAppearance.up,dark:dark),
            down:VelaColor.css(candleAppearance.down,dark:dark),
            background:VelaColor.css(chartBackground,dark:dark),drawingToolbar:false,drawingPersistence:!isReplay,drawingDocument:isReplay ? nil : VelaDrawingStore.load(symbol),viewportProbe:viewportProbe,historyLimit:allowHistory ? 1 : 0,hostAttribution:true,drawingCommand:externalDrawingCommand ?? drawingCommand,compactDetail:!isReplay,downHollow:candleAppearance.downHollow,appearanceMode:mode,immersiveNavigation:immersiveControls != nil, paneWeights: immersiveControls == nil ? nil : VelaPanePreferences.load(studies), sourceRevision: isReplay ? nil : sourceRevision, sourceKey:feedKey, paneResizeEnabled:settings.paneResizeEnabled)
    }
    var body:some View {
        VStack(spacing:0) {
            VelaSurface(payload:payload,interactive:isInteractive || isReplay,
                onCrosshair:{if selectedCandleTime != $0 {selectedCandleTime=$0}},onError:{if error != $0 {error=$0}},
                onHistory:{before,count in try await older(before:before,count:count)},
                onSwipe:{direction in if isInteractive && !isReplay {onVerticalSwipe?(direction)}},
                onApplied:{bar,ms in
                    if appliedKey != feedKey {appliedKey=feedKey}
                    if let newest=window.last,newest.time==bar {
                        if isReplay {onReplayApplied?(newest,ms)}
                    }
                },onViewport:{from,to in testViewport="\(from),\(to)"},onBack:immersiveControls?.onBack,
                onInputProbe:{testInputProbe=$0})
                .frame(maxHeight:.infinity)
                .opacity(appliedKey==feedKey ? 1 : 0)
                .allowsHitTesting(appliedKey==feedKey)
            #if DEBUG
            // Expose the real Vela viewport to XCTest, not a second chart model.
            if viewportProbe {Text(testViewport).font(.system(size:8)).accessibilityIdentifier("vela.viewport").accessibilityValue(testInputProbe)}
            #endif
            if let error {Text(error).font(.caption2).foregroundStyle(MarketPalette.muted).lineLimit(2)}
            if immersiveControls == nil {
                toolbar.padding(.horizontal,6)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("classic.detail.toolbar")
            }
        }.background(chartBackground)
        .onAppear { if isInteractive || isReplay {attach()} else {accept(bars)} }
        .onChange(of:feedKey){_,_ in
            if isInteractive || isReplay {attach()}
            else {accept(bars)}
        }
        .onChange(of:isInteractive){_,active in
            if active {settings=ChartDisplaySettings.load();attach()}
            else {feed.detach(owner:owner)}
        }
        .onChange(of:scene){_,phase in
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
        // Vela owns history and its live window. Native retains only the SDK
        // transport baseline (replay retains its existing offline behavior).
        let next=isReplay ? KLineWindow.update(window,incoming:incoming,limit:ChartHistoryBudget.interactiveLimit) : incoming
        if isReplay && next == window {return}
        // The revision changes only on an authoritative full source frame.
        // This also protects a coalesced WebKit update from skipping a correction.
        sourceRevision=UUID()
        sourceKey=feedKey
        window=next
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
    @MainActor private func older(before:Int64,count:Int) async throws -> [VelaBar] {
        guard isInteractive,!isReplay,scene == .active,before>0,count>0 else{throw CancellationError()}
        let requested=min(10_000,count)
        // The upstream provider requests an exact exclusive boundary.
        // Do not merge into SwiftUI state or send a second full snapshot:
        // Vela's CachingDataFeed and orchestrator own the historical series.
        let page:[MarketBar]
        do {
            page=try await MarketDataService.fetchOlder(symbol:symbol,period:period,before:before,count:requested,depth:10_000)
        } catch MarketDataError.noData {
            return []
        }
        try Task.checkCancellation()
        guard isInteractive,scene == .active,
              KlineStartupMerge.validHTTPWindow(page,count:requested,before:before) else{throw MarketDataError.invalidResponse}
        DevicePerformanceCapture.shared.record("KLINE_HISTORY_PROVIDER symbol=\(symbol) period=\(period) before=\(before) returned=\(page.count)")
        return page.map(VelaBar.init)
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
                    toolEntry("行情概览", "chart.line.uptrend.xyaxis") { presented = false; controls.onOverview() }
                    toolEntry("期限结构", "chart.xyaxis.line") { presented = false; controls.onTerm() }
                    toolEntry("龙虎榜", "list.number") { presented = false; controls.onRanking() }
                    toolEntry("画线", "pencil") { drawingPage = true }
                        .disabled(!drawingEnabled)
                    toolEntry("合约切换", "calendar") { presented = false; controls.onContracts() }
                }
                .padding(.vertical, 8)
                .frame(width: 265)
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
                            row(tool.0, tool.1, tool.2)
                        }
                        Divider()
                        Text("多空测算 · 仅价差及盈亏比，不计算手数")
                            .font(.caption2).foregroundStyle(MarketPalette.muted).padding(12)
                        row("多空仓位测算（上多下空）","arrow.up.arrow.down","position")
                        Divider()
                        if immersive { row("编辑已有画线","cursorarrow.rays","edit") }
                        row(immersive ? "返回浏览" : "取消画线","cursorarrow","cancel")
                        row("橡皮擦","eraser","eraser")
                        row("撤销","arrow.uturn.backward","undo")
                        row("重做","arrow.uturn.forward","redo")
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
                .foregroundStyle(ImmersivePalette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).frame(minHeight: 48)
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
    // Legacy bridge field: zero disables live history; nonzero enables it.
    var historyLimit:Int = 0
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

    private func sameSettings(as other: VelaPayload) -> Bool {
        var lhs = self, rhs = other
        lhs.bars = []
        rhs.bars = []
        return lhs == rhs
    }

    func matches(_ other: VelaPayload) -> Bool {
        guard sourceRevision != nil else { return self == other }
        // A matching live source frame identifies the unchanged historical
        // prefix. Subsequent source events can only replace its last candle.
        return sameSettings(as: other) && bars.last == other.bars.last
    }

    // Only the forming candle changed; any settings or historical changes
    // must still travel through the full, authoritative snapshot path.
    func tailUpdate(after old: VelaPayload) -> VelaBar? {
        guard let bar = bars.last, let prior = old.bars.last, bar.time == prior.time,
              bar != prior, bars.count == old.bars.count else { return nil }
        // For live SDK frames, equality of the full-frame revision proves
        // the prefix is unchanged, including when WebKit coalesces ticks.
        // Preview/replay retain the existing explicit prefix comparison.
        if let sourceRevision {
            guard sourceRevision == old.sourceRevision else { return nil }
        } else {
            guard old.sourceRevision == nil,
                  bars.dropLast().elementsEqual(old.bars.dropLast()) else { return nil }
        }
        return sameSettings(as: old) ? VelaBar(bar) : nil
    }
}

struct VelaSurface:UIViewRepresentable {
    let payload:VelaPayload
    let interactive:Bool
    let onCrosshair:(Int64?)->Void
    let onError:(String?)->Void
    let onHistory:(Int64,Int) async throws -> [VelaBar]
    let onSwipe:(Int)->Void
    let onApplied:(Int64,Double)->Void
    var onViewport:((Int64,Int64)->Void)? = nil
    var onBack:(()->Void)? = nil
    var onInputProbe:((String)->Void)? = nil
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->WKWebView{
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
                let trace = null, history = [];
                const flags = {capture:true, passive:true};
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
                    if (!trace) return;
                    const snapshot={...trace, remaining:touches.size};
                    window.webkit.messageHandlers.qihuiVela.postMessage({
                        type:"inputProbe", detail:JSON.stringify([...history,snapshot])
                    });
                };
                window.addEventListener("pointerdown", e => {
                    if (e.pointerType !== "touch") return;
                    if (e.isPrimary && touches.size) {
                        publish(); touches.clear(); trace=null;
                    }
                    if (!touches.size) trace={downs:0,maxContacts:0,regions:[],
                        targets:[],ends:[],firstDistance:null};
                    touches.set(e.pointerId,{x:e.clientX,y:e.clientY});
                    trace.downs++;
                    trace.maxContacts=Math.max(trace.maxContacts,touches.size);
                    trace.targets.push(e.target?.tagName ?? "?");
                    distance();
                },flags);
                window.addEventListener("pointermove",e=>{
                    if (!touches.has(e.pointerId)) return;
                    touches.set(e.pointerId,{x:e.clientX,y:e.clientY});
                    distance();
                },flags);
                window.addEventListener("qihui-input-region",e=>{
                    if (trace && trace.regions.length<12) trace.regions.push(String(e.detail));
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
        let view=QihuiVelaWebView(frame:.zero,configuration:c)
        view.navigationDelegate=context.coordinator
        view.scrollView.isScrollEnabled=false
        // Immersive SwiftUI already owns the system safe-area policy. Do not
        // let WKWebView reserve that bottom inset again inside its plot.
        if payload.immersiveNavigation {
            view.scrollView.contentInsetAdjustmentBehavior = .never
            view.scrollView.contentInset = .zero
        }
        view.accessibilityIdentifier = "vela.chart.surface"
        view.isOpaque=false
        view.backgroundColor = .clear
        context.coordinator.web=view
        context.coordinator.installContractSwipes(on: view)
        if let page=Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"ChartAssets/Vela"){
            view.loadFileURL(page,allowingReadAccessTo:page.deletingLastPathComponent())
        }else{DispatchQueue.main.async{onError("Vela 资源缺失")}}
        return view
    }
    func updateUIView(_ view:WKWebView,context:Context){
        context.coordinator.parent=self
        context.coordinator.updateContractSwipes()
        context.coordinator.flush()
    }
    static func dismantleUIView(_ view:WKWebView,coordinator:Coordinator){
        coordinator.closed=true
        coordinator.removeContractSwipes()
        view.configuration.userContentController.removeScriptMessageHandler(forName:"qihuiVela")
        view.stopLoading()
    }
    final class Coordinator:NSObject,WKNavigationDelegate,WKScriptMessageHandler,UIGestureRecognizerDelegate {
        var parent:VelaSurface
        weak var web:WKWebView?
        var ready=false,closed=false
        // Last submitted transport snapshot, not an acknowledgement baseline.
        var sent:VelaPayload?
        private var pageEpoch=UUID()
        private var retried=false
        init(_ parent:VelaSurface){self.parent=parent}

        // UIKit alone recognizes vertical swipes. Vela receives its original
        // touches, and its actual input region can veto navigation.
        private var contractSwipes: [UISwipeGestureRecognizer] = []
        private var swipeOrigins: [ObjectIdentifier: CGPoint] = [:]
        func installContractSwipes(on view: WKWebView) {
            for direction in [UISwipeGestureRecognizer.Direction.up, .down] {
                let recognizer = VelaContractSwipeRecognizer(target: self, action: #selector(contractSwiped(_:)))
                recognizer.direction = direction
                recognizer.numberOfTouchesRequired = 1
                recognizer.cancelsTouchesInView = false
                recognizer.delaysTouchesBegan = false
                recognizer.delaysTouchesEnded = false
                recognizer.delegate = self
                view.addGestureRecognizer(recognizer)
                contractSwipes.append(recognizer)
            }
            updateContractSwipes()
        }
        func updateContractSwipes() {
            let enabled = parent.interactive && parent.payload.immersiveNavigation && !closed
            for recognizer in contractSwipes where recognizer.isEnabled != enabled {
                recognizer.isEnabled = enabled
            }
            if !enabled { swipeOrigins.removeAll() }
        }
        func removeContractSwipes() {
            for recognizer in contractSwipes {
                recognizer.delegate = nil
                web?.removeGestureRecognizer(recognizer)
            }
            contractSwipes.removeAll()
            swipeOrigins.removeAll()
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard contractSwipes.contains(where: { $0 === gestureRecognizer }),
                  let view = web as? QihuiVelaWebView, let window = view.window,
                  parent.interactive, parent.payload.immersiveNavigation, !view.drawingOwnsInput,
                  touch.location(in: window).x - window.bounds.minX > 24 else { return false }
            swipeOrigins[ObjectIdentifier(gestureRecognizer)] = touch.location(in: view)
            return true
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            contractSwipes.contains(where: { $0 === gestureRecognizer }) &&
                !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
        }
        @objc private func contractSwiped(_ recognizer: UISwipeGestureRecognizer) {
            guard recognizer.state == .recognized, let web,
                  ready, !closed, parent.interactive, parent.payload.immersiveNavigation,
                  let origin = swipeOrigins.removeValue(forKey: ObjectIdentifier(recognizer)) else { return }
            let epoch = pageEpoch
            let symbol = parent.payload.symbol, timeframe = parent.payload.timeframe
            let sourceKey = parent.payload.sourceKey
            let direction = recognizer.direction == .up ? 1 : -1
            // Ownership arbitration only. If UIKit recognizes first, wait for
            // the renderer's pointer-up rather than cancel its native gesture.
            web.callAsyncJavaScript(
                "return await window.qihuiNativeSwipe(symbol, timeframe, x, y);",
                arguments: ["symbol": symbol, "timeframe": timeframe, "x": Double(origin.x), "y": Double(origin.y)],
                in: nil, in: .page, completionHandler: { [weak self] result in
                    guard let self, !closed, pageEpoch == epoch, parent.interactive,
                          parent.payload.immersiveNavigation, parent.payload.symbol == symbol,
                          parent.payload.timeframe == timeframe, parent.payload.sourceKey == sourceKey,
                          case .success(let value) = result, (value as? Bool) == true else { return }
                    parent.onSwipe(direction)
                })
        }
        func flush(){
            guard ready,!closed,let web,sent?.matches(parent.payload) != true else{return}
            let snapshot=parent.payload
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
            sent=snapshot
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
                    if sent?.matches(snapshot) == true {parent.onError(nil)}
                    if parent.payload.symbol==snapshot.symbol,parent.payload.timeframe==snapshot.timeframe,
                       parent.payload.sourceKey==snapshot.sourceKey,
                       let last=snapshot.bars.last {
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
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){ready=true;flush()}
        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){parent.onError(error.localizedDescription)}
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){parent.onError(error.localizedDescription)}
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView){pageEpoch=UUID();ready=false;sent=nil;retried=false;webView.reload()}
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
            if action.request.url?.isFileURL==true {decisionHandler(.allow);return}
            decisionHandler(.cancel)
            // External attribution is available via the dedicated native link.
        }
        func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage){
            guard !closed,message.frameInfo.isMainFrame,let event=message.body as? [String:Any],let type=event["type"] as? String else{return}
            switch type {
            case "crosshair":parent.onCrosshair((event["time"] as? NSNumber).map{$0.int64Value/1000})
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
            case "back":
                if parent.interactive, parent.payload.immersiveNavigation,
                   event["symbol"] as? String == parent.payload.symbol { parent.onBack?() }
            case "paneWeights":
                if parent.interactive, parent.payload.immersiveNavigation,
                   event["symbol"] as? String == parent.payload.symbol,
                   let weights = event["weights"] as? [Double] {
                    VelaPanePreferences.save(weights, studies: parent.payload.studies)
                }
            case "drawingInput":
                if let view=web as? QihuiVelaWebView {view.drawingOwnsInput=event["active"] as? Bool ?? false}
            case "drawings":
                guard parent.interactive,parent.payload.drawingPersistence,
                      let symbol=event["symbol"] as? String,symbol==parent.payload.symbol,
                      let document=event["document"] as? String else{return}
                VelaDrawingStore.save(document,symbol:symbol)
            case "history":
                guard let id=event["id"] as? Int,let before=event["before"] as? NSNumber else{return}
                guard parent.payload.historyLimit>0,parent.interactive else{
                    web?.evaluateJavaScript("window.qihuiHistory(\(id),[],true)",completionHandler:nil)
                    return
                }
                guard let requested=event["count"] as? Int,requested>0 else{
                    web?.evaluateJavaScript("window.qihuiHistory(\(id),[],true)",completionHandler:nil)
                    return
                }
                let count=min(10_000,requested)
                let symbol=parent.payload.symbol,timeframe=parent.payload.timeframe
                Task { @MainActor [weak self] in
                    guard let self,!closed else{return}
                    do {
                        let bars=try await parent.onHistory(before.int64Value/1000,count)
                        guard !closed,parent.payload.symbol==symbol,parent.payload.timeframe==timeframe,
                              let data=try? JSONEncoder().encode(bars) else{return}
                        web?.evaluateJavaScript("window.qihuiHistory(\(id),"+String(decoding:data,as:UTF8.self)+",false)",completionHandler:nil)
                    }catch{web?.evaluateJavaScript("window.qihuiHistory(\(id),[],true)",completionHandler:nil)}
                }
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
            background:VelaColor.css(backgroundStyle.chart,dark:dark),drawingToolbar:false,hostAttribution:true,downHollow:candleAppearance.downHollow)
    }
    var body:some View {
        VStack(spacing:4) {
            VelaSurface(payload:payload,interactive:false,onCrosshair:{_ in},onError:{error=$0},
                onHistory:{_,_ in []},onSwipe:{_ in},onApplied:{_,_ in})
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
