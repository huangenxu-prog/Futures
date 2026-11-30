import SwiftUI
import CandleKit

/// One authoritative market window, two mutually exclusive native renderers.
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



    @AppStorage(QihuiChartEngine.storageKey) private var engineRaw=QihuiChartEngine.initial.rawValue
    @AppStorage("qihui.native-chart.native.main") private var nativeMain=1
    @AppStorage("qihui.native-chart.native.sub") private var nativeSub=3
    @AppStorage("qihui.native-chart.candle.indicators") private var candleIndicatorRaw="ma,macd"
    @AppStorage("qihui.native-chart.candle.volume") private var candleVolume=true
    @AppStorage("qihui.native-chart.native.custom-sub") private var nativeCustomSub=""
    @AppStorage("qihui.native-chart.native.parameters.v1") private var nativeParameterData=Data()
    @AppStorage("qihui.native-chart.candle.parameters.v1") private var candleParameterData=Data()
    @AppStorage("qihui.native-chart.native.palette.v1") private var nativePaletteData=Data()
    @AppStorage("qihui.native-chart.candle.palette.v1") private var candlePaletteData=Data()
    @State private var showingEngineParameters=false
    private var indicatorColors:[String] { QihuiNativePreferences.palette(engine == .nativeKLine ? nativePaletteData:candlePaletteData) }
    @State private var nativeTool=0
    @State private var nativeCommand=0
    @State private var candleDrawings:[Drawing]=[]
    private var candleDrawingKey:String {"qihui.native-chart.candle.drawings.v1."+symbol+"."+String(period)}
    @State private var candleTool:DrawingTool?
    @State private var candleSelected:UUID?
    @State private var outputRevision=0
    private var engine:QihuiChartEngine { QihuiChartEngine(rawValue:engineRaw) ?? .initial }
    private var selectedNativeIndicators:Set<String> { Set(candleIndicatorRaw.split(separator:",").map(String.init)) }
    private var selectedFormulas:[FormulaDefinition] { displaySettings.formulas.filter{displaySettings.toolbarFormulas.contains($0.id)} }
    private var nativeFormulas:[KLineIndicatorData.Indicator] {
        guard engine == .nativeKLine else{return []}
        return output.indicators.filter{$0.id.hasPrefix("formula:") && ($0.overlay || $0.id==nativeCustomSub)}
    }
    private var candleIndicators:[ChartIndicator] {
        guard engine == .candleKit else{return []}
        let parameters=QihuiNativePreferences.candle(candleParameterData)
        let built:[ChartIndicator]=IndicatorCatalog.full.entries.filter{selectedNativeIndicators.contains($0.identifier)}.map{ChartIndicator($0.makeIndicator(parameters:parameters[$0.identifier] ?? [:]))}
        let custom=output.indicators.filter{$0.id.hasPrefix("formula:")}.map {
            ChartIndicator(QihuiCandleFormula(data:$0,revision:outputRevision),colors:$0.figures.map{QihuiNativeChartSurface.color($0.color)})
        }
        return built+custom
    }
    @State private var displaySettings=ChartDisplaySettings.load()
    @State private var window:[MarketBar]=[]
    @State private var exhausted=false
    @State private var loading=false
    @State private var output=KLineIndicatorData.Result()
    @State private var calculation:Task<Void,Never>?
    @State private var calculationID=UUID()
    @State private var dirty=false
    private var palette:KLineChartCandidate.Palette {
        let dark=colorScheme == .dark
        return .init(dark:dark,hollow:hollowRising,
          up:KLineChartCandidate.cssColor(CandleAppearance.color(candleUp,fallback:MarketPalette.up),dark:dark),
          down:KLineChartCandidate.cssColor(CandleAppearance.color(candleDown,fallback:MarketPalette.down),dark:dark),
          doji:KLineChartCandidate.cssColor(CandleAppearance.color(candleDoji,fallback:CandleAppearance.defaultDoji),dark:dark),
          background:KLineChartCandidate.cssColor(backgroundStyle.surface,dark:dark))
    }
    private var cutoff:Int64 {ChartHistoryBudget.cutoff(period:period,now:Int64(Date().timeIntervalSince1970))}
    private var remaining:Int {ChartHistoryBudget.remaining(period:period,loaded:window.count)}
    private var more:Bool {isInteractive && !isReplay && !exhausted && remaining>0 && (window.first?.time ?? 0)>cutoff}
    private var priceDigits:Int {
        MarketPricePrecision.digits(tick:priceTick,observations:Array(window.suffix(200).flatMap{[$0.open,$0.high,$0.low,$0.close]}))
    }
    var body:some View {
        VStack(spacing:0) {
            if isReplay {
                KLineChartCandidate(symbol:symbol,period:period,bars:window,palette:palette,precision:priceDigits,
                    indicators:output.indicators,nativeIndicators:KLineIndicatorData.native(displaySettings),
                    hasMoreHistory:more,preview:false,onCrosshair:{selectedCandleTime=$0},
                    onHistory:{before in await older(before)}).frame(maxHeight:.infinity)
            } else {
                QihuiNativeChartSurface(engine:engine,symbol:symbol,period:period,bars:window,palette:palette,
                    precision:priceDigits,main:nativeMain,sub:nativeSub,nativeTool:nativeTool,nativeCommand:nativeCommand,nativeDrawingKey:"qihui.native-chart.native.drawings.v1."+symbol+"."+String(period),
                    nativeFormulas:nativeFormulas,nativeParameters:QihuiNativePreferences.values(nativeParameterData),indicatorColors:indicatorColors,candleIndicators:candleIndicators,candleVolume:candleVolume,more:more,
                    onCrosshair:{selectedCandleTime=$0},onHistory:{before in _ = await older(before)},
                    candleDrawings:$candleDrawings,candleTool:$candleTool,candleSelected:$candleSelected)
                    .id(engine.rawValue+":"+symbol+":"+String(period)).frame(maxHeight:.infinity)
            }
            if !output.errors.isEmpty {
                Text(output.errors.joined(separator:"；")).font(.caption2).foregroundStyle(MarketPalette.muted)
                    .lineLimit(2).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,6)
            }
            indicatorToolbar.padding(.horizontal,6).background(backgroundStyle.surface)
        }
        .background(backgroundStyle.surface)
        .onAppear {
            if let data=UserDefaults.standard.data(forKey:candleDrawingKey),let saved=try? JSONDecoder().decode([Drawing].self,from:data){candleDrawings=saved}
            if isInteractive || isReplay {attach()} else if window.isEmpty {accept(bars)}
        }
        .onChange(of:candleDrawings){_,drawings in
            if let data=try? JSONEncoder().encode(drawings){UserDefaults.standard.set(data,forKey:candleDrawingKey)}
        }
        .onChange(of:isInteractive){_,active in
            if active {displaySettings=ChartDisplaySettings.load();attach()}
            else {feed.detach(owner:feedOwner);stopCalculation()}
        }
        .onChange(of:scenePhase){_,phase in
            if phase != .active {stopCalculation()} else if isInteractive && !isReplay {attach()}
        }
        .onChange(of:displaySettings){_,settings in settings.save();scheduleCalculation()}
        .onChange(of:colorScheme){_,_ in scheduleCalculation()}
        .onChange(of:engineRaw){_,_ in nativeTool=0;candleTool=nil;selectedCandleTime=nil;scheduleCalculation()}
        .sheet(isPresented:$showingIndicatorSettings){
            IndicatorSettingsView(settings:displaySettings,previewBars:KLineIndicatorData.formulaBars(window)){displaySettings=$0}
        }
        .sheet(isPresented:$showingEngineParameters){
            NavigationStack {
                QihuiEngineParameterView(engine:engine,nativeData:$nativeParameterData,candleData:$candleParameterData,
                    paletteData:engine == .nativeKLine ? $nativePaletteData:$candlePaletteData)
                    .toolbar { ToolbarItem(placement:.confirmationAction){Button("完成"){showingEngineParameters=false}} }
            }
        }
        .onDisappear {feed.detach(owner:feedOwner);stopCalculation()}
    }
    @MainActor private func attach(){
        feed.attach(key:feedKey,owner:feedOwner,fallback:bars,receiveTail:{accept($0)}){_,incoming in accept(incoming)}
    }
    @MainActor private func accept(_ incoming:[MarketBar]){
        guard !incoming.isEmpty,zip(incoming,incoming.dropFirst()).allSatisfy({$0.0.time<$0.1.time}) else{return}
        let started=ProcessInfo.processInfo.systemUptime
        let next=KLineWindow.update(window,incoming:incoming,limit:ChartHistoryBudget.limit(period:period).bars)
        guard next != window else {return}
        window=next
        scheduleCalculation()
        KlineDiagnostics.chartUpdated(symbol:symbol,period:period,newest:incoming.last,started:started)
        if isReplay,let last=incoming.last {onReplayApplied?(last,(ProcessInfo.processInfo.systemUptime-started)*1000)}
    }
    @MainActor private func older(_ before:Int64) async -> KLineChartCandidate.HistoryPage {
        guard more,!loading,window.first?.time==before else{return .init(bars:[],more:false)}
        loading=true;defer{loading=false}
        let requested=min(KlineStartupMerge.historyPageCount,remaining)
        let depth=min(8964,min(max(500,ChartHistoryBudget.limit(period:period).bars+300),max(500,window.count+requested)))
        do {
            let page=try await MarketDataService.fetchOlder(symbol:symbol,period:period,before:before,count:max(5,requested),depth:depth)
            try Task.checkCancellation()
            guard isInteractive,window.first?.time==before else{return .init(bars:[],more:false)}
            let valid=Array(page.filter{$0.time>=cutoff && $0.time<before}.suffix(remaining))
            guard zip(valid,valid.dropFirst()).allSatisfy({$0.0.time<$0.1.time}) else{exhausted=true;return .init(bars:[],more:false)}
            window=valid+window
            exhausted=valid.count<requested
            scheduleCalculation()
            return .init(bars:valid,more:more)
        }catch{if !Task.isCancelled{exhausted=true};return .init(bars:[],more:false)}
    }
    @MainActor private func stopCalculation(){
        calculationID=UUID();calculation?.cancel();calculation=nil;dirty=false
    }
    @MainActor private func scheduleCalculation(){
        guard isInteractive || isReplay else {stopCalculation();return}
        if !isReplay && !selectedFormulas.contains(where:{$0.enabled}) {stopCalculation();output=KLineIndicatorData.Result();return}
        dirty=true
        guard calculation==nil else{return}
        dirty=false
        let id=UUID(),snapshot=window,p=palette
        var formulaSettings=displaySettings
        if !isReplay {formulaSettings.enabled=[];formulaSettings.activeAverages=[]}
        let settings=formulaSettings
        calculationID=id
        calculation=Task { @MainActor in
            let started=DevicePerformanceCapture.shared.beginTiming()
            let computed=await Task.detached(priority:.userInitiated){
                KLineIndicatorData.calculate(snapshot,settings:settings,colors:["#FFD34E","#4C8DFF","#B57CFF","#F18B31"],up:p.up,down:p.down,neutral:p.doji)
            }.value
            guard !Task.isCancelled,calculationID==id else{return}
            DevicePerformanceCapture.shared.endTiming("indicator_bridge",started,detail:"bars=\(snapshot.count) indicators=\(computed.indicators.count)")
            output=computed;outputRevision += 1;calculation=nil
            if dirty{scheduleCalculation()}
        }
    }
    private func indicatorLabel(_ title:String,active:Bool)->some View {
        Text(title).font(.system(size:12,weight:active ? .semibold : .regular))
            .foregroundStyle(active ? MarketPalette.accent : MarketPalette.muted)
            .padding(.horizontal,6).frame(height:30).contentShape(Rectangle())
    }
    private let nativeMains=[(0,"无"),(1,"MA"),(2,"BOLL")]
    private let nativeSubs=[(0,"无"),(3,"MACD"),(4,"KDJ"),(5,"RSI"),(6,"WR")]
    private let nativeTools=[(1,"线段"),(2,"水平线"),(3,"垂直线"),(4,"射线"),(5,"平行通道"),(101,"矩形"),(102,"平行四边形")]
    private func candleToolTitle(_ tool:DrawingTool)->String {
        switch tool {
        case .horizontalLine:return "水平线"
        case .horizontalRay:return "水平射线"
        case .verticalLine:return "垂直线"
        case .trendLine:return "趋势线"
        case .ray:return "射线"
        case .rectangle:return "矩形"
        case .fibonacciRetracement:return "黄金分割"
        case .textNote:return "文字标注"
        case .parallelChannel:return "平行通道"
        case .fibonacciExtension:return "斐波那契扩展"
        case .riskReward:return "风险收益"
        }
    }
    private var indicatorToolbar: some View {
        HStack(spacing:2) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:3) {
                    if engine == .nativeKLine {
                        Menu {
                            ForEach(nativeMains,id:\.0){ item in Button(item.1){nativeMain=item.0} }
                        } label:{indicatorLabel("主图:"+((nativeMains.first{$0.0==nativeMain})?.1 ?? "无"),active:nativeMain != 0)}
                        Menu {
                            ForEach(nativeSubs,id:\.0){ item in Button(item.1){nativeSub=item.0;nativeCustomSub=""} }
                            ForEach(selectedFormulas.filter{!$0.overlay && $0.enabled}) { f in Button(f.name){nativeCustomSub="formula:"+f.id.uuidString} }
                        } label:{indicatorLabel("副图:"+(nativeFormulas.first{!$0.overlay}?.name ?? ((nativeSubs.first{$0.0==nativeSub})?.1 ?? "无")),active:nativeSub != 0 || !nativeCustomSub.isEmpty)}
                    } else {
                        Button { candleVolume.toggle() } label:{indicatorLabel("VOL",active:candleVolume)}.buttonStyle(.plain)
                        ForEach(IndicatorCatalog.full.entries) { entry in
                            Button {
                                var ids=selectedNativeIndicators
                                if ids.contains(entry.identifier){ids.remove(entry.identifier)}else{ids.insert(entry.identifier)}
                                candleIndicatorRaw=ids.sorted().joined(separator:",")
                            } label: {indicatorLabel(entry.makeDefault().shortLabel,active:selectedNativeIndicators.contains(entry.identifier))}
                            .buttonStyle(.plain)
                        }
                    }
                    ForEach(selectedFormulas) { formula in
                        Button {
                            var updated=displaySettings
                            if let i=updated.formulas.firstIndex(where:{$0.id==formula.id}) {updated.formulas[i].enabled.toggle();displaySettings=updated
                                if engine == .nativeKLine && !formula.overlay {nativeCustomSub=updated.formulas[i].enabled ? "formula:"+formula.id.uuidString : ""}}
                        } label:{indicatorLabel(formula.name,active:formula.enabled)}.buttonStyle(.plain)
                    }
                }
            }
            Menu {
                Button("原生指标参数"){showingEngineParameters=true}
                Button("自定义指标管理"){showingIndicatorSettings=true}
            } label:{
                Image(systemName:"slider.horizontal.3").font(.system(size:14)).foregroundStyle(MarketPalette.ink).frame(width:34,height:32)
            }.buttonStyle(.plain).accessibilityLabel("指标参数设置")
            Menu {
                if engine == .nativeKLine {
                    Button("关闭绘图"){nativeTool=0}
                    ForEach(nativeTools,id:\.0){item in Button(item.1){nativeTool=item.0}}
                    Button("清空画线",role:.destructive){nativeTool=0;nativeCommand += 1}
                } else {
                    Button("关闭绘图"){candleTool=nil}
                    ForEach(DrawingTool.allCases,id:\.rawValue){tool in Button(candleToolTitle(tool)){candleTool=tool}}
                    if let selected=candleSelected {
                        Button("删除选中",role:.destructive){candleDrawings.removeAll{$0.id==selected};candleSelected=nil}
                    }
                    Button("清空画线",role:.destructive){candleDrawings=[];candleSelected=nil;candleTool=nil}
                }
            } label:{Label("画线",systemImage:"pencil.tip").font(.system(size:12)).foregroundStyle(MarketPalette.ink).frame(height:32)}
        }
    }
}
