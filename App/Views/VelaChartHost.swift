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
    var lightweightPreview = false
    var isReplay=false
    var onReplayApplied:((MarketBar,Double)->Void)?
    var onVerticalSwipe:((Int)->Void)?
    var isInteractive=true
    var historyActive=true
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
        let allowHistory = !isReplay && isInteractive && historyActive && scene == .active
        var studies=settings.velaStudies(for:mode)
        #if DEBUG
        if lightweightPreview && viewportProbe && ProcessInfo.processInfo.arguments.contains("-lightweight-formula-probe") {
            studies=[VelaStudy(id:"preview.ema",title:"EMA test",
                source:ProcessInfo.processInfo.environment["QIHUI_TEST_PINE_SOURCE"] ?? "//@version=6\nindicator(\"EMA\",overlay=true)\nplot(ta.ema(close,5),color=color.yellow)",
                placement:"overlay")]
        }
        #endif
        return .init(symbol:symbol,timeframe:timeframe,bars:sourceKey==feedKey ? window : [],studies:studies,
            tick:lightweightPreview && viewportProbe ? (priceTick ?? 1) : priceTick,multiplier:contractMultiplier,dark:dark,hollow:candleAppearance.hollow,
            up:VelaColor.css(candleAppearance.up,dark:dark),
            down:VelaColor.css(candleAppearance.down,dark:dark),
            background:VelaColor.css(chartBackground,dark:dark),drawingToolbar:false,drawingPersistence:!isReplay && !lightweightPreview,drawingDocument:isReplay || lightweightPreview ? nil : VelaDrawingStore.load(symbol),viewportProbe:viewportProbe,historyLimit:allowHistory ? 1 : 0,hostAttribution:true,drawingCommand:externalDrawingCommand ?? drawingCommand,compactDetail:!isReplay,downHollow:candleAppearance.downHollow,appearanceMode:mode,immersiveNavigation:immersiveControls != nil, paneWeights: immersiveControls == nil ? nil : VelaPanePreferences.load(studies), sourceRevision: isReplay ? nil : sourceRevision, sourceKey:feedKey, paneResizeEnabled:settings.paneResizeEnabled)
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
                },onViewport:{from,to in testViewport="\(from),\(to)"},
                onInputProbe:{testInputProbe=$0},contractPaging:onVerticalSwipe != nil && !isReplay, lightweightPreview:lightweightPreview)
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
    @MainActor private func older(before:Int64,count:Int) async throws -> [VelaBar] {
        guard isInteractive,historyActive,!isReplay,scene == .active,before>0,count>0 else{throw CancellationError()}
        // The network adapter owns the SDK per-request maximum and validates
        // the returned identity, exclusive boundary, order and candle values.
        // The upstream provider requests an exact exclusive boundary.
        // Do not merge into SwiftUI state or send a second full snapshot:
        // Vela's CachingDataFeed and orchestrator own the historical series.
        // [待审计·非小Q依据] 固定depth=10000是当前滚动窗口可达性策略，
        // 不等于每页需要10000根；验证按需替代不会误判历史结束或丢失旧边界。
        let page:[MarketBar]
        do {
            page=try await MarketDataService.fetchOlder(symbol:symbol,period:period,before:before,count:count,depth:10_000)
        } catch MarketDataError.noData {
            return []
        }
        try Task.checkCancellation()
        guard isInteractive,historyActive,scene == .active else{throw CancellationError()}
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
        // prefix. Subsequent source events can only replace its last candle.
        // A changed tail cannot match. Avoid comparing all chart settings
        // here only to compare them again in tailUpdate for the same tick.
        return bars.last == other.bars.last && sameSettings(as: other)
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
    var onInputProbe:((String)->Void)? = nil
    var externalCrosshairTime:Int64? = nil
    var contractPaging: Bool = false
    var lightweightPreview: Bool = false
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->WKWebView{
        let creationStarted=DevicePerformanceCapture.shared.beginTiming()
        let c=WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.userContentController.add(context.coordinator,name:"qihuiVela")
        #if DEBUG
        // Read-only device input evidence, opt-in for the failing regression.
        // No event cancellation, synthetic touches, or renderer configuration.
        if !lightweightPreview && payload.viewportProbe && ProcessInfo.processInfo.arguments.contains("-vela-input-diagnostics") {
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
        view.accessibilityIdentifier = lightweightPreview ? "lightweight.chart.surface" : "vela.chart.surface"
        view.isOpaque=false
        view.backgroundColor = .clear
        context.coordinator.web=view
        context.coordinator.installContractSwipes(on: view)
        DevicePerformanceCapture.shared.endTiming("vela_webview_create",creationStarted,detail:"symbol=\(payload.symbol) timeframe=\(payload.timeframe) interactive=\(interactive)")
        if let page=Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:lightweightPreview ? "ChartAssets/Lightweight" : "ChartAssets/Vela"){
            context.coordinator.documentLoadStarted=DevicePerformanceCapture.shared.beginTiming()
            view.loadFileURL(page,allowingReadAccessTo:page.deletingLastPathComponent())
        }else{DispatchQueue.main.async{onError(lightweightPreview ? "Lightweight Charts 资源缺失" : "Vela 资源缺失")}}
        return view
    }
    func updateUIView(_ view:WKWebView,context:Context){
        context.coordinator.updateParent(self)
        context.coordinator.updateContractSwipes()
        context.coordinator.flush()
        context.coordinator.updateLinkedCrosshair()
    }
    static func dismantleUIView(_ view:WKWebView,coordinator:Coordinator){
        coordinator.closed=true
        coordinator.cancelHistory()
        coordinator.cancelLightweightStudies()
        coordinator.removeContractSwipes()
        view.configuration.userContentController.removeScriptMessageHandler(forName:"qihuiVela")
        view.stopLoading()
    }
    final class Coordinator:NSObject,WKNavigationDelegate,WKScriptMessageHandler,UIGestureRecognizerDelegate {
        var parent:VelaSurface
        weak var web:WKWebView?
        var ready=false,closed=false
        // Opt-in capture of the initial local document load; never gates readiness.
        var documentLoadStarted:Double?
        // Last submitted transport snapshot, not an acknowledgement baseline.
        var sent:VelaPayload?
        private var pageEpoch=UUID()
        private var retried=false
        private var linkedCrosshairSent:Int64? = nil
        // Own only the native tasks currently serving this WebView. Swift
        // cancellation propagates to URLSession.data(for:); Vela still owns
        // pagination and its historical cache.
        private var historyTasks: [Int: Task<Void, Never>] = [:]
        private var lightweightTask: Task<Void, Never>?
        private var lightweightPending: VelaPayload?
        private var lightweightGeneration = UUID()
        private var lightweightOlder: [MarketBar] = []
        init(_ parent:VelaSurface){self.parent=parent}

        func updateParent(_ next: VelaSurface) {
            let old=parent.payload, new=next.payload
            let invalidated = old.symbol != new.symbol || old.timeframe != new.timeframe ||
                old.sourceKey != new.sourceKey || (!old.bars.isEmpty && new.bars.isEmpty) ||
                (old.historyLimit > 0 && new.historyLimit <= 0) ||
                (parent.interactive && !next.interactive)
            parent=next
            if invalidated { cancelHistory(); cancelLightweightStudies(); lightweightOlder = [] }
        }

        func cancelHistory() {
            for task in historyTasks.values { task.cancel() }
            historyTasks.removeAll()
        }

        // Observe the app's contract page turn alongside the chart's native gestures.
        private var contractPan: UIPanGestureRecognizer?
        func installContractSwipes(on view: WKWebView) {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(contractPanned(_:)))
            recognizer.maximumNumberOfTouches = 1
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
            contractPan = recognizer
            updateContractSwipes()
        }
        func updateContractSwipes() {
            let enabled = parent.interactive && parent.contractPaging && !closed
            if let contractPan, contractPan.isEnabled != enabled { contractPan.isEnabled = enabled }
        }
        func removeContractSwipes() {
            if let contractPan { web?.removeGestureRecognizer(contractPan) }
            contractPan = nil
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
        @objc private func contractPanned(_ recognizer: UIPanGestureRecognizer) {
            guard recognizer.state == .ended, ready, !closed, parent.interactive, parent.contractPaging,
                  let direction = ContractPageSwipe.direction(recognizer.translation(in: recognizer.view)) else { return }
            parent.onSwipe(direction)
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
            guard ready,!closed,let web,sent?.matches(parent.payload) != true else{return}
            let snapshot=parent.payload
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
            sent=snapshot
            if parent.lightweightPreview { queueLightweightStudies(snapshot) }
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
                    if sent?.matches(snapshot) == true {
                        parent.onError(nil)
                        if snapshot.linkedSelection { updateLinkedCrosshair(force:true) }
                    }
                    if parent.payload.symbol==snapshot.symbol,parent.payload.timeframe==snapshot.timeframe,
                       parent.payload.sourceKey==snapshot.sourceKey,
                       let last=snapshot.bars.last {
                        DevicePerformanceCapture.shared.endTiming("vela_first_nonempty_apply",firstApplyStarted,detail:"symbol=\(snapshot.symbol) timeframe=\(snapshot.timeframe) bars=\(snapshot.bars.count)")
                        parent.onApplied(last.time,(ProcessInfo.processInfo.systemUptime-started)*1000)
                    }
                }
            })
        }
        func cancelLightweightStudies() {
            lightweightGeneration = UUID()
            lightweightTask?.cancel(); lightweightTask = nil; lightweightPending = nil
        }
        func queueLightweightStudies(_ snapshot: VelaPayload) {
            guard parent.lightweightPreview, parent.interactive, !closed else { return }
            lightweightPending = snapshot
            guard lightweightTask == nil else { return }
            let generation = lightweightGeneration
            lightweightTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer { if lightweightGeneration == generation { lightweightTask = nil } }
                while !Task.isCancelled, lightweightGeneration == generation, let pending = lightweightPending {
                    lightweightPending = nil
                    let first = pending.bars.first?.time ?? Int64.min
                    let rows = Array((lightweightOlder.filter { $0.time < first } + pending.bars).suffix(8964))
                    let results = await LightweightPreviewStudies.evaluate(pending, rows:rows)
                    guard !Task.isCancelled, lightweightGeneration == generation,
                          parent.payload.sourceKey == pending.sourceKey, let web else { return }
                    guard let bytes = try? JSONEncoder().encode(results) else { continue }
                    web.callAsyncJavaScript("return window.qihuiLightweightStudies(identity, revision, last, JSON.parse(json));",
                        arguments:["identity":[pending.symbol,pending.timeframe],
                            "revision":pending.sourceRevision?.uuidString ?? "",
                            "last":pending.bars.last?.time ?? 0,
                            "json":String(decoding:bytes,as:UTF8.self)],in:nil,in:.page,completionHandler:nil)
                }
            }
        }

        func recoverApplication(_ message:String){
            cancelHistory()
            cancelLightweightStudies()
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
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView){documentLoadStarted=nil;cancelHistory();cancelLightweightStudies();pageEpoch=UUID();ready=false;sent=nil;retried=false;webView.reload()}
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
            case "history":
                guard let id=event["id"] as? Int,let before=event["before"] as? NSNumber else{return}
                guard parent.payload.historyLimit>0,parent.interactive,
                      (event["symbol"] as? String)==parent.payload.symbol,
                      (event["timeframe"] as? String)==parent.payload.timeframe,
                      (event["sourceKey"] as? String)==parent.payload.sourceKey else{
                    web?.evaluateJavaScript("window.qihuiHistory(\(id),[],true)",completionHandler:nil)
                    return
                }
                guard let requested=event["count"] as? Int,requested>0 else{
                    web?.evaluateJavaScript("window.qihuiHistory(\(id),[],true)",completionHandler:nil)
                    return
                }
                let count=min(10_000,requested)
                guard historyTasks[id] == nil else { return }
                let symbol=parent.payload.symbol,timeframe=parent.payload.timeframe
                let sourceKey=parent.payload.sourceKey,epoch=pageEpoch
                let request=parent.onHistory
                historyTasks[id]=Task { @MainActor [weak self] in
                    guard let self else{return}
                    defer { if pageEpoch == epoch { historyTasks.removeValue(forKey:id) } }
                    do {
                        try Task.checkCancellation()
                        guard !closed,pageEpoch==epoch else{return}
                        let bars=try await request(before.int64Value/1000,count)
                        try Task.checkCancellation()
                        guard !closed,pageEpoch==epoch else{return}
                        guard parent.payload.symbol==symbol,parent.payload.timeframe==timeframe,
                              parent.payload.sourceKey==sourceKey,parent.payload.historyLimit>0,
                              parent.interactive else{throw CancellationError()}
                        let data=try JSONEncoder().encode(bars)
                        if parent.lightweightPreview, let first = parent.payload.bars.first?.time {
                            let page = bars.filter { $0.time / 1000 < first }.map { b in
                                MarketBar(time:b.time / 1000, open:b.open, high:b.high, low:b.low, close:b.close, preSettlement:nil, volume:b.volume, openInterest:b.openInterest, closeInterest:b.closeInterest)
                            }
                            lightweightOlder = Dictionary((lightweightOlder + page).map { ($0.time,$0) }, uniquingKeysWith: { _, latest in latest }).values.sorted { $0.time < $1.time }
                            queueLightweightStudies(parent.payload)
                        }
                        web?.evaluateJavaScript("window.qihuiHistory(\(id),"+String(decoding:data,as:UTF8.self)+",false)",completionHandler:nil)
                    }catch{
                        // A cancelled request is a failure, not source genesis.
                        // Never settle a reused request ID in a reloaded document.
                        guard !closed,pageEpoch==epoch else{return}
                        web?.evaluateJavaScript("window.qihuiHistory(\(id),[],true)",completionHandler:nil)
                    }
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
