import SwiftUI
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
    var isInteractive=true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scene
    @AppStorage(CandleAppearance.upKey) private var candleUp=CandleAppearance.automatic
    @AppStorage(CandleAppearance.downKey) private var candleDown=CandleAppearance.automatic
    @AppStorage(CandleAppearance.hollowKey) private var hollow=true
    @State private var owner=UUID()
    @State private var window:[MarketBar]=[]
    @State private var settings=ChartDisplaySettings.load()
    @State private var error:String?
    @State private var fetching=false
    @State private var exhausted=false
    private var timeframe:String {period==86400 ? "1D":period==604800 ? "1W":period==2592000 ? "1M":String(period/60)}
    private var market:PineChartSnapshot {.init(symbol:symbol,period:period,tick:priceTick,multiplier:contractMultiplier,bars:window)}
    private var payload:VelaPayload {
        let dark=scheme == .dark
        return .init(symbol:symbol,timeframe:timeframe,bars:window.map(VelaBar.init),studies:settings.velaStudies,
            tick:priceTick,multiplier:contractMultiplier,dark:dark,hollow:hollow,
            up:VelaColor.css(CandleAppearance.color(candleUp,fallback:MarketPalette.up),dark:dark),
            down:VelaColor.css(CandleAppearance.color(candleDown,fallback:MarketPalette.down),dark:dark),
            background:VelaColor.css(backgroundStyle.surface,dark:dark),drawingPersistence:!isReplay,drawingDocument:isReplay ? nil : VelaDrawingStore.load(symbol))
    }
    var body:some View {
        VStack(spacing:0) {
            VelaSurface(payload:payload,interactive:isInteractive || isReplay,
                onCrosshair:{selectedCandleTime=$0},onError:{error=$0},
                onHistory:{before,count in try await older(before:before,count:count)},
                onSwipe:{direction in if isInteractive && !isReplay {onVerticalSwipe?(direction)}},
                onApplied:{bar,ms in
                    if let newest=window.last,newest.time==bar {
                        if isReplay {onReplayApplied?(newest,ms)}
                    }
                }).frame(maxHeight:.infinity)
            if let error {Text(error).font(.caption2).foregroundStyle(MarketPalette.muted).lineLimit(2)}
            if settings.enabled.contains(.intraday) {
                Text("分时专用序列正在迁移").font(.caption2).foregroundStyle(MarketPalette.muted)
            }
            toolbar.padding(.horizontal,6)
        }.background(backgroundStyle.surface)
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
        .sheet(isPresented:$showingIndicatorSettings){
            IndicatorSettingsView(settings:settings,pineMarket:market){settings=$0}
        }
        .onDisappear{feed.detach(owner:owner)}
    }
    @MainActor private func attach(){
        feed.attach(key:feedKey,owner:owner,fallback:bars,receiveTail:{accept($0)}){_,incoming in accept(incoming)}
    }
    @MainActor private func accept(_ incoming:[MarketBar]){
        guard !incoming.isEmpty,zip(incoming,incoming.dropFirst()).allSatisfy({$0.0.time<$0.1.time}) else{return}
        window=KLineWindow.update(window,incoming:incoming,limit:ChartHistoryBudget.limit(period:period).bars)
    }
    @MainActor private func older(before:Int64,count:Int) async throws -> [VelaBar] {
        guard isInteractive,!isReplay,!fetching,!exhausted,
              let first=window.first?.time,before<=first else{return []}
        let remaining=ChartHistoryBudget.remaining(period:period,loaded:window.count)
        guard remaining>0 else{return []}
        let cutoff=ChartHistoryBudget.cutoff(period:period,now:Int64(Date().timeIntervalSince1970))
        guard before>cutoff else{return []}
        fetching=true;defer{fetching=false}
        let requested=min(300,min(max(5,count),remaining))
        let depth=min(8964,max(500,window.count+requested))
        let page=try await MarketDataService.fetchOlder(symbol:symbol,period:period,before:before,count:max(5,requested),depth:depth)
        try Task.checkCancellation()
        guard isInteractive,window.first?.time==first else{return []}
        let valid=Array(page.filter{$0.time>=cutoff && $0.time<before}.suffix(remaining))
        guard zip(valid,valid.dropFirst()).allSatisfy({$0.0.time<$0.1.time}) else{return []}
        exhausted=valid.count<requested
        window=valid+window
        return valid.map(VelaBar.init)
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
            Button{showingIndicatorSettings=true}label:{Image(systemName:"slider.horizontal.3").font(.system(size:14)).foregroundStyle(MarketPalette.ink).frame(width:34,height:32)}.buttonStyle(.plain).accessibilityLabel("指标参数设置")

        }
    }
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
    let bars:[VelaBar]
    let studies:[VelaStudy]
    let tick,multiplier:Double?
    let dark,hollow:Bool
    let up,down,background:String
    var drawingToolbar:Bool = true
    var drawingPersistence:Bool = false
    var drawingDocument:String? = nil
}

struct VelaSurface:UIViewRepresentable {
    let payload:VelaPayload
    let interactive:Bool
    let onCrosshair:(Int64?)->Void
    let onError:(String?)->Void
    let onHistory:(Int64,Int) async throws -> [VelaBar]
    let onSwipe:(Int)->Void
    let onApplied:(Int64,Double)->Void
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->WKWebView{
        let c=WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.userContentController.add(context.coordinator,name:"qihuiVela")
        let view=WKWebView(frame:.zero,configuration:c)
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
        view.configuration.userContentController.removeScriptMessageHandler(forName:"qihuiVela")
        view.stopLoading()
    }
    final class Coordinator:NSObject,WKNavigationDelegate,WKScriptMessageHandler {
        var parent:VelaSurface
        weak var web:WKWebView?
        var ready=false,busy=false,closed=false
        var sent:VelaPayload?
        init(_ parent:VelaSurface){self.parent=parent}
        func flush(){
            guard ready,!busy,!closed,let web else{return}
            if sent != parent.payload {
                let snapshot=parent.payload
                guard let data=try? JSONEncoder().encode(snapshot) else{return}
                sent=snapshot;busy=true
                let started=ProcessInfo.processInfo.systemUptime
                web.evaluateJavaScript("window.qihuiUpdate("+String(decoding:data,as:UTF8.self)+")"){[weak self] _,failure in
                    guard let self,!closed else{return}
                    busy=false
                    if let failure{parent.onError(failure.localizedDescription);sent=nil;return}
                    if let last=snapshot.bars.last {parent.onApplied(last.time/1000,(ProcessInfo.processInfo.systemUptime-started)*1000)}
                    flush()
                }
                return
            }

        }
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!){ready=true;flush()}
        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error){parent.onError(error.localizedDescription)}
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){parent.onError(error.localizedDescription)}
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView){ready=false;busy=false;sent=nil;webView.reload()}
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
            if action.request.url?.isFileURL==true {decisionHandler(.allow);return}
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated,let url=action.request.url,url.scheme=="https",url.host=="velacharts.dev"{UIApplication.shared.open(url)}
        }
        func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage){
            guard !closed,message.frameInfo.isMainFrame,let event=message.body as? [String:Any],let type=event["type"] as? String else{return}
            switch type {
            case "crosshair":parent.onCrosshair((event["time"] as? NSNumber).map{$0.int64Value/1000})
            case "error":parent.onError(event["message"] as? String)
            case "swipe":if parent.interactive,let n=event["direction"] as? Int {parent.onSwipe(n)}
            case "drawings":
                guard parent.interactive,parent.payload.drawingPersistence,
                      let symbol=event["symbol"] as? String,symbol==parent.payload.symbol,
                      let document=event["document"] as? String else{return}
                VelaDrawingStore.save(document,symbol:symbol)
            case "history":
                guard let id=event["id"] as? Int,let before=event["before"] as? NSNumber else{return}
                let count=max(5,min(300,event["count"] as? Int ?? 300))
                Task { @MainActor [weak self] in
                    guard let self,!closed else{return}
                    do {
                        let bars=try await parent.onHistory(before.int64Value/1000,count)
                        guard !closed,let data=try? JSONEncoder().encode(bars) else{return}
                        web?.evaluateJavaScript("window.qihuiHistory(\(id),"+String(decoding:data,as:UTF8.self)+",false)",completionHandler:nil)
                    }catch{web?.evaluateJavaScript("window.qihuiHistory(\(id),[],true)",completionHandler:nil)}
                }
            default:break
            }
        }
    }
}


/// Both parameter editors use the same Vela renderer/worker and real exchange
/// timestamps as the live chart. No market subscriptions or drawing toolbar in previews.
struct VelaIndicatorPreview: View {
    let market:PineChartSnapshot
    let studies:[VelaStudy]
    @Environment(\.colorScheme) private var scheme
    @AppStorage(CandleAppearance.upKey) private var up=CandleAppearance.automatic
    @AppStorage(CandleAppearance.downKey) private var down=CandleAppearance.automatic
    @AppStorage(CandleAppearance.hollowKey) private var hollow=true
    @State private var error:String?
    private var backgroundStyle=MarketBackgroundStyle()
    init(market:PineChartSnapshot,studies:[VelaStudy]){self.market=market;self.studies=studies}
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
        return .init(symbol:market.symbol,timeframe:timeframe,bars:market.bars.map(VelaBar.init),
            studies:studies,tick:market.tick,multiplier:market.multiplier,dark:dark,hollow:hollow,
            up:VelaColor.css(CandleAppearance.color(up,fallback:MarketPalette.up),dark:dark),
            down:VelaColor.css(CandleAppearance.color(down,fallback:MarketPalette.down),dark:dark),
            background:VelaColor.css(backgroundStyle.surface,dark:dark),drawingToolbar:false)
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
