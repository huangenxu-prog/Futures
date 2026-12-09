import SwiftUI
import WebKit
import UIKit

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
    // Convert candles only when data changes, not when a quote, crosshair,
    // menu or viewport-related SwiftUI update reevaluates the view body.
    @State private var renderWindow:[VelaBar]=[]
    @State private var sourceRevision=UUID()
    @State private var settings=ChartDisplaySettings.load()
    @State private var error:String?
    @State private var testViewport=""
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
        let allowSecondary = !isReplay && isInteractive && scene == .active
        let studies=settings.velaStudies(for:mode).filter {
            period >= 86400 || allowSecondary || $0.id != ChartIndicatorKind.pivotPoints.rawValue
        }
        return .init(symbol:symbol,timeframe:timeframe,bars:renderWindow,studies:studies,
            tick:priceTick,multiplier:contractMultiplier,dark:dark,hollow:candleAppearance.hollow,
            up:VelaColor.css(candleAppearance.up,dark:dark),
            down:VelaColor.css(candleAppearance.down,dark:dark),
            background:VelaColor.css(chartBackground,dark:dark),drawingToolbar:false,drawingPersistence:!isReplay,drawingDocument:isReplay ? nil : VelaDrawingStore.load(symbol),secondaryHistory:allowSecondary,viewportProbe:viewportProbe,historyLimit:allowSecondary ? ChartHistoryBudget.interactiveLimit : 0,hostAttribution:true,drawingCommand:externalDrawingCommand ?? drawingCommand,compactDetail:!isReplay,downHollow:candleAppearance.downHollow,appearanceMode:mode,immersiveNavigation:immersiveControls != nil, paneWeights: immersiveControls == nil ? nil : VelaPanePreferences.load(studies), sourceRevision: isReplay ? nil : sourceRevision)
    }
    var body:some View {
        VStack(spacing:0) {
            VelaSurface(payload:payload,interactive:isInteractive || isReplay,
                onCrosshair:{if selectedCandleTime != $0 {selectedCandleTime=$0}},onError:{if error != $0 {error=$0}},
                onHistory:{before,count in try await older(before:before,count:count)},
                onSwipe:{direction in if isInteractive && !isReplay {onVerticalSwipe?(direction)}},
                onApplied:{bar,ms in
                    if let newest=window.last,newest.time==bar {
                        if isReplay {onReplayApplied?(newest,ms)}
                    }
                },onViewport:{from,to in testViewport="\(from),\(to)"},onBack:immersiveControls?.onBack).frame(maxHeight:.infinity)
            #if DEBUG
            // Expose the real Vela viewport to XCTest, not a second chart model.
            if viewportProbe {Text(testViewport).font(.system(size:8)).accessibilityIdentifier("vela.viewport")}
            #endif
            if let error {Text(error).font(.caption2).foregroundStyle(MarketPalette.muted).lineLimit(2)}
            if let controls = immersiveControls {
                controls.toolbar {
                    ImmersiveIndicatorMenu(settings: $settings, controls: controls) { showingIndicatorSettings = true }
                }
            } else {
                toolbar.padding(.horizontal,6)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("classic.detail.toolbar")
            }
        }.background(chartBackground)
        .onAppear { if isInteractive || isReplay {attach()} else {accept(bars)} }
        .onChange(of:isInteractive){_,active in
            if active {settings=ChartDisplaySettings.load();attach()}
            else {feed.detach(owner:owner)}
        }
        .onChange(of:scene){_,phase in
            if phase == .active && (isInteractive || isReplay){attach()}
            else{feed.detach(owner:owner)}
        }
        .onChange(of:settings){_,s in s.save()}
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
        feed.attach(key:feedKey,owner:owner,fallback:bars,receiveTail:{acceptTail($0)}){_,incoming in accept(incoming)}
    }
    @MainActor private func accept(_ incoming:[MarketBar]){
        guard !incoming.isEmpty,zip(incoming,incoming.dropFirst()).allSatisfy({$0.0.time<$0.1.time}) else{return}
        // Vela owns history and its live window. Native retains only the SDK
        // transport baseline (replay retains its existing offline behavior).
        let next=isReplay ? KLineWindow.update(window,incoming:incoming,limit:ChartHistoryBudget.interactiveLimit) : incoming
        guard next != window else {return}
        // The revision changes only on an authoritative full source frame.
        // This also protects a coalesced WebKit update from skipping a correction.
        sourceRevision=UUID()
        window=next
        renderWindow=next.map(VelaBar.init)
    }
    @MainActor private func acceptTail(_ incoming:[MarketBar]) {
        // Only the authoritative same-timestamp delta path calls this.
        // Historical corrections, initialization and rollover use accept.
        guard let tail=incoming.last,tail.time==window.last?.time,
              renderWindow.count==window.count,!renderWindow.isEmpty else {accept(incoming);return}
        replaceTail(tail)
    }
    @MainActor private func replaceTail(_ tail:MarketBar) {
        guard let prior=window.last,prior.time==tail.time,prior != tail,
              renderWindow.count==window.count,!renderWindow.isEmpty else{return}
        window[window.count-1]=tail
        renderWindow[renderWindow.count-1]=VelaBar(tail)
    }
    @MainActor private func older(before:Int64,count:Int) async throws -> [VelaBar] {
        guard isInteractive,!isReplay,scene == .active,before>0,count>0 else{throw CancellationError()}
        let requested=min(ChartHistoryBudget.interactiveLimit,count)
        // The upstream provider requests an exact exclusive boundary.
        // Do not merge into SwiftUI state or send a second full snapshot:
        // Vela's CachingDataFeed and orchestrator own the historical series.
        let page:[MarketBar]
        do {
            page=try await MarketDataService.fetchOlder(symbol:symbol,period:period,before:before,count:requested,depth:ChartHistoryBudget.interactiveLimit)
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
    let closeInterest:Double?
    init(_ b:MarketBar){
        time=b.time*1000;open=b.open;high=b.high;low=b.low;close=b.close;volume=b.volume
        closeInterest=b.closeInterest.flatMap{$0.isFinite && $0>=0 ? $0:nil}
    }
}
struct VelaPayload:Codable,Equatable {
    let symbol,timeframe:String
    var bars:[VelaBar]
    let studies:[VelaStudy]
    let tick,multiplier:Double?
    let dark,hollow:Bool
    let up,down,background:String
    var drawingToolbar:Bool = true
    var drawingPersistence:Bool = false
    var drawingDocument:String? = nil
    var secondaryHistory:Bool = false
    var viewportProbe:Bool = false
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
        var a = self, b = old
        a.bars = []; b.bars = []
        return a == b ? bar : nil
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
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->WKWebView{
        let c=WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.userContentController.add(context.coordinator,name:"qihuiVela")
        let view=QihuiVelaWebView(frame:.zero,configuration:c)
        view.navigationDelegate=context.coordinator
        view.scrollView.isScrollEnabled=false
        view.isOpaque=false
        view.backgroundColor = .clear
        context.coordinator.web=view
        if let page=Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"ChartAssets/Vela"){
            view.loadFileURL(page,allowingReadAccessTo:page.deletingLastPathComponent())
        }else{DispatchQueue.main.async{onError("Vela 资源缺失")}}
        return view
    }
    func updateUIView(_ view:WKWebView,context:Context){
        context.coordinator.parent=self
        context.coordinator.flush()
    }
    static func dismantleUIView(_ view:WKWebView,coordinator:Coordinator){
        coordinator.closed=true
        coordinator.cancelSecondary()
        view.configuration.userContentController.removeScriptMessageHandler(forName:"qihuiVela")
        view.stopLoading()
    }
    final class Coordinator:NSObject,WKNavigationDelegate,WKScriptMessageHandler {
        var parent:VelaSurface
        weak var web:WKWebView?
        var ready=false,busy=false,closed=false
        var sent:VelaPayload?
        private var applicationID=UUID()
        private var applicationTimeout:Task<Void,Never>?
        private var startedAt:Double=0
        private var retried=false
        private var secondaryTasks:[Int:Task<Void,Never>]=[:]
        private var secondaryStreams:[Int:Task<Void,Never>]=[:]
        func cancelSecondary(){
            for task in secondaryTasks.values{task.cancel()}
            secondaryTasks.removeAll()
            for task in secondaryStreams.values{task.cancel()}
            secondaryStreams.removeAll()
        }
        init(_ parent:VelaSurface){self.parent=parent}
        func flush(){
            guard ready,!busy,!closed,let web else{return}
            if sent != parent.payload {
                let snapshot=parent.payload
                let tail = sent.flatMap { snapshot.tailUpdate(after: $0) }
                let data = tail == nil ? (try? JSONEncoder().encode(snapshot)) : (try? JSONEncoder().encode(tail!))
                guard let data else {
                    parent.onError("行情图表数据编码失败");return
                }
                if let sent, sent.symbol != snapshot.symbol || sent.timeframe != snapshot.timeframe || !snapshot.secondaryHistory {cancelSecondary()}
                sent=snapshot;busy=true
                let id=UUID();applicationID=id
                startedAt=ProcessInfo.processInfo.systemUptime
                // Keep the plain JSON script bridge. JS acknowledges completion
                // explicitly; a rejected or parked initialization cannot block forever.
                applicationTimeout?.cancel()
                applicationTimeout=Task { @MainActor [weak self] in
                    do{try await Task.sleep(for:.seconds(20))}catch{return}
                    guard let self,!closed,busy,applicationID==id else{return}
                    recoverApplication("图表初始化超时")
                }
                let call: String
                if tail != nil {
                    let identity = [snapshot.symbol, snapshot.timeframe]
                    guard let encodedIdentity = try? JSONEncoder().encode(identity) else { recoverApplication("图表标识编码失败"); return }
                    call = "window.qihuiAcceptTail("+String(decoding:encodedIdentity,as:UTF8.self)+","+String(decoding:data,as:UTF8.self)+",\""+id.uuidString+"\")"
                } else {
                    call = "window.qihuiAccept("+String(decoding:data,as:UTF8.self)+",\""+id.uuidString+"\")"
                }
                web.evaluateJavaScript(call){[weak self] _,failure in
                    guard let self,!closed,applicationID==id,busy else{return}
                    if let failure{recoverApplication(failure.localizedDescription)}
                }
                return
            }

        }
        func recoverApplication(_ message:String){
            applicationTimeout?.cancel();applicationTimeout=nil
            applicationID=UUID();busy=false;sent=nil
            parent.onError(message)
            guard !retried,!closed else{return}
            retried=true;ready=false;cancelSecondary();web?.reload()
        }
        private func replySecondary(_ id:Int,rows:[VelaBar],failed:Bool){
            guard let data=try? JSONEncoder().encode(rows) else{return}
            web?.evaluateJavaScript("window.qihuiSecondaryHistory(\(id),"+String(decoding:data,as:UTF8.self)+",\(failed))",completionHandler:nil)
        }
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){ready=true;flush()}
        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){parent.onError(error.localizedDescription)}
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){parent.onError(error.localizedDescription)}
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView){cancelSecondary();applicationTimeout?.cancel();applicationID=UUID();ready=false;busy=false;sent=nil;retried=false;webView.reload()}
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
            if action.request.url?.isFileURL==true {decisionHandler(.allow);return}
            decisionHandler(.cancel)
            // External attribution is available via the dedicated native link.
        }
        func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage){
            guard !closed,message.frameInfo.isMainFrame,let event=message.body as? [String:Any],let type=event["type"] as? String else{return}
            switch type {
            case "applied":
                guard busy,event["id"] as? String==applicationID.uuidString,let snapshot=sent else{return}
                if event["ok"] as? Bool != true {
                    recoverApplication(event["message"] as? String ?? "图表应用失败");return
                }
                applicationTimeout?.cancel();applicationTimeout=nil;busy=false;retried=false
                parent.onError(nil)
                if parent.payload.symbol==snapshot.symbol,parent.payload.timeframe==snapshot.timeframe,
                   let last=snapshot.bars.last {
                    parent.onApplied(last.time/1000,(ProcessInfo.processInfo.systemUptime-startedAt)*1000)
                }
                flush()
            case "crosshair":parent.onCrosshair((event["time"] as? NSNumber).map{$0.int64Value/1000})
            case "viewport":
                guard parent.payload.viewportProbe,
                      let from=event["from"] as? NSNumber,let to=event["to"] as? NSNumber,
                      from.int64Value<to.int64Value else{return}
                parent.onViewport?(from.int64Value,to.int64Value)
            case "error":parent.onError(event["message"] as? String)
            case "pageSwipeProbe":
                #if DEBUG
                if parent.payload.viewportProbe { print("PAGE_SWIPE_PROBE interactive=\(parent.interactive) \(event)") }
                #endif
            case "swipe":
                if parent.interactive, parent.payload.immersiveNavigation,
                   event["symbol"] as? String == parent.payload.symbol,
                   let n = event["direction"] as? Int, abs(n) == 1 { parent.onSwipe(n) }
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
            case "secondarySubscribe":
                guard let id=event["id"] as? Int,
                      let symbol=event["symbol"] as? String,
                      let timeframe=event["timeframe"] as? String,
                      let period=VelaSecondaryHistory.period(timeframe),
                      parent.payload.secondaryHistory,symbol==parent.payload.symbol,
                      timeframe != parent.payload.timeframe,
                      secondaryStreams.count<4,secondaryStreams[id]==nil else{return}
                let mainTimeframe=parent.payload.timeframe
                secondaryStreams[id]=Task { @MainActor [weak self] in
                    var previous:[MarketBar]=[]
                    var delay=1.0
                    while !Task.isCancelled {
                        do{
                            try await MarketDataService.streamCandles(symbol:symbol,period:period,count:KlineStartupMerge.secondaryCount){[weak self] event in
                                guard let self,!closed,!Task.isCancelled,secondaryStreams[id] != nil,
                                      parent.payload.secondaryHistory,parent.payload.symbol==symbol,
                                      parent.payload.timeframe==mainTimeframe,event.symbol==symbol,
                                      let rows=KlineStreamWindow.resolve(full:event.bars,tail:event.bar,previous:previous,timestamp:{$0.time}) else{return}
                                let prior=Dictionary(uniqueKeysWithValues:previous.map{($0.time,$0)})
                                let tail=previous.last?.time
                                let changed=tail == nil ? Array(rows.suffix(1)) : rows.filter{row in
                                    if let before=prior[row.time]{return before != row}
                                    return row.time > (tail ?? 0)
                                }
                                previous=rows;delay=1
                                guard !changed.isEmpty,let data=try? JSONEncoder().encode(changed.map(VelaBar.init)) else{return}
                                web?.evaluateJavaScript("window.qihuiSecondaryBars(\(id),"+String(decoding:data,as:UTF8.self)+")",completionHandler:nil)
                            }
                        }catch is CancellationError{return}
                        catch{if Task.isCancelled{return}}
                        do{try await Task.sleep(for:.seconds(delay))}catch{return}
                        delay=min(30,delay*2)
                    }
                }
            case "secondaryUnsubscribe":
                if let id=event["id"] as? Int{secondaryStreams.removeValue(forKey:id)?.cancel()}
            case "secondaryHistory":
                guard let id=event["id"] as? Int else{return}
                let symbol=event["symbol"] as? String ?? ""
                let timeframe=event["timeframe"] as? String ?? ""
                let period=VelaSecondaryHistory.period(timeframe)
                let from=(event["from"] as? NSNumber)?.int64Value
                let to=(event["to"] as? NSNumber)?.int64Value
                let count=max(1,min(1200,event["count"] as? Int ?? 500))
                guard parent.payload.secondaryHistory,symbol==parent.payload.symbol,
                      let period,secondaryTasks.count<4,secondaryTasks[id]==nil,
                      VelaSecondaryHistory.validRange(from:from,to:to) else{
                    replySecondary(id,rows:[],failed:true);return
                }
                let mainTimeframe=parent.payload.timeframe
                secondaryTasks[id]=Task { @MainActor [weak self] in
                    guard let self,!closed else{return}
                    defer{secondaryTasks.removeValue(forKey:id)}
                    do{
                        let bars=try await VelaSecondaryHistory.fetch(symbol:symbol,period:period,from:from,to:to,count:count)
                        try Task.checkCancellation()
                        guard !closed,parent.payload.secondaryHistory,parent.payload.symbol==symbol,
                              parent.payload.timeframe==mainTimeframe else{return}
                        replySecondary(id,rows:bars,failed:false)
                    }catch{
                        if !Task.isCancelled && !closed{replySecondary(id,rows:[],failed:true)}
                    }
                }
            case "history":
                guard let id=event["id"] as? Int,let before=event["before"] as? NSNumber else{return}
                guard parent.payload.historyLimit>0,parent.interactive else{
                    web?.evaluateJavaScript("window.qihuiHistory(\(id),[],true)",completionHandler:nil)
                    return
                }
                let count=max(1,min(ChartHistoryBudget.interactiveLimit,event["count"] as? Int ?? KlineStartupMerge.historyPageCount))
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


/// Both parameter editors use the same Vela renderer/worker and real exchange
/// timestamps as the live chart. Only the built-in Pivot preview opts into secondary history.
struct VelaIndicatorPreview: View {
    let market:PineChartSnapshot
    let studies:[VelaStudy]
    let allowSecondaryHistory:Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scene
    private var candleAppearance=CandleAppearanceStyle()
    @State private var error:String?
    private var backgroundStyle=MarketBackgroundStyle()
    init(market:PineChartSnapshot,studies:[VelaStudy],allowSecondaryHistory:Bool=false){
        self.market=market;self.studies=studies;self.allowSecondaryHistory=allowSecondaryHistory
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
        let secondary=allowSecondaryHistory && scene == .active
        let visibleStudies=studies.filter { !allowSecondaryHistory || secondary || $0.id != ChartIndicatorKind.pivotPoints.rawValue }
        return .init(symbol:market.symbol,timeframe:timeframe,bars:market.bars.map(VelaBar.init),
            studies:visibleStudies,tick:market.tick,multiplier:market.multiplier,dark:dark,hollow:candleAppearance.hollow,
            up:VelaColor.css(candleAppearance.up,dark:dark),
            down:VelaColor.css(candleAppearance.down,dark:dark),
            background:VelaColor.css(backgroundStyle.chart,dark:dark),drawingToolbar:false,secondaryHistory:secondary,hostAttribution:true,downHollow:candleAppearance.downHollow)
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


/// Read-only secondary-series transport. No client aggregation and no
/// substitution of the primary timeframe. Historical replay is deliberately
/// excluded so a request cannot leak present-day data into replay.
private enum VelaSecondaryHistory {
    static func period(_ timeframe:String)->Int? {
        switch timeframe {
        case "1":return 60
        case "3":return 180
        case "5":return 300
        case "10":return 600
        case "15":return 900
        case "30":return 1800
        case "60":return 3600
        case "120":return 7200
        case "D","1D":return 86400
        case "W","1W":return 604800
        case "M","1M":return 2592000
        default:return nil
        }
    }
    static func validRange(from:Int64?,to:Int64?)->Bool {
        let maxTime:Int64=4_102_444_800_000
        guard [from,to].compactMap({$0}).allSatisfy({$0>0 && $0<=maxTime}) else{return false}
        return from==nil || to==nil || from!<=to!
    }
    static func fetch(symbol:String,period:Int,from:Int64?,to:Int64?,count:Int) async throws->[VelaBar] {
        let now=Int64(Date().timeIntervalSince1970)
        let upper=min(now,to.map{$0/1000} ?? now)
        let lower=from.map{($0+999)/1000} ?? 0
        var rows:[MarketBar]
        if upper<now-Int64(period) {
            rows=try await MarketDataService.fetchOlder(symbol:symbol,period:period,before:upper+1,count:min(300,max(5,count)),depth:8964)
        }else{
            rows=try await MarketDataService.fetch(symbol:symbol,period:period,count:min(500,max(5,count)),requirePeriod:true)
        }
        guard zip(rows,rows.dropFirst()).allSatisfy({$0.0.time<$0.1.time}) else{throw MarketDataError.invalidResponse}
        for _ in 0..<4 {
            try Task.checkCancellation()
            let selected=rows.filter{$0.time>=lower && $0.time<=upper}
            guard selected.count<count,let first=rows.first?.time,first>lower else{break}
            let page=try await MarketDataService.fetchOlder(symbol:symbol,period:period,before:first,
                count:min(300,max(5,count-selected.count)),depth:8964)
            guard !page.isEmpty else{break}
            rows=page+rows
        }
        return rows.filter{$0.time>=lower && $0.time<=upper}.suffix(count).map(VelaBar.init)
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
