import SwiftUI
import NativeKLineView
import CandleKit

// Native-only adapters. The parent owns the authoritative market window.
struct QihuiNativeChartSurface: View {
    let engine: QihuiChartEngine
    let symbol: String
    let period: Int
    let bars: [MarketBar]
    let palette: KLineChartCandidate.Palette
    let precision: Int
    let main: Int
    let sub: Int
    let nativeTool: Int
    let nativeCommand: Int
    let nativeDrawingKey:String
    let nativeFormulas:[KLineIndicatorData.Indicator]
    let nativeParameters:[String:Int]
    let indicatorColors:[String]
    let candleIndicators: [ChartIndicator]
    let candleVolume: Bool
    let more: Bool
    let onCrosshair: (Int64?) -> Void
    let onHistory: (Int64) async -> Void
    @Binding var candleDrawings: [Drawing]
    @Binding var candleTool: DrawingTool?
    @Binding var candleSelected: UUID?

    private var candleStyle:CandleChartStyle {
        var style=CandleChartStyle(upColor:Self.color(palette.up),downColor:Self.color(palette.down),hollowUpCandles:palette.hollow,indicatorPalette:indicatorColors.map(Self.color))
        style.dojiColor=Self.color(palette.doji)
        return style
    }
    var body: some View {
        switch engine {
        case .nativeKLine:
            QihuiNativeKLineSurface(bars:bars,period:period,palette:palette,precision:precision,
                                    main:main,sub:sub,tool:nativeTool,command:nativeCommand,drawingKey:nativeDrawingKey,formulas:nativeFormulas,parameters:nativeParameters,indicatorColors:indicatorColors,more:more,
                                    onCrosshair:onCrosshair,onHistory:onHistory)
        case .candleKit:
            CandlestickChart(bars.map { Candle(time:Date(timeIntervalSince1970:Double($0.time)),
                open:$0.open,high:$0.high,low:$0.low,close:$0.close,volume:Double($0.volume)) })
                .candleChartStyle(candleStyle)
                .indicators(candleIndicators)
                .headerVisible(false)
                .volumeVisible(candleVolume)
                .priceFractionDigits(precision)
                .onCrosshairChange { onCrosshair($0.map { Int64($0.time.timeIntervalSince1970) }) }
                .onReachOldestCandle { if more,let before=bars.first?.time { Task { await onHistory(before) } } }
                .drawings($candleDrawings)
                .drawingTool($candleTool)
                .selectedDrawing($candleSelected)
                .background(Self.color(palette.background))
        }
    }
    static func color(_ value:String)->Color {
        if value.hasPrefix("rgba(") {
            let components=value.dropFirst(5).dropLast().split(separator:",").compactMap{Double($0.trimmingCharacters(in:.whitespaces))}
            if components.count==4{return Color(red:components[0]/255,green:components[1]/255,blue:components[2]/255,opacity:components[3])}
        }
        let hex=value.trimmingCharacters(in:CharacterSet(charactersIn:"#"))
        guard let n=UInt32(hex,radix:16),hex.count==6 else{return .secondary}
        return Color(red:Double((n>>16)&255)/255,green:Double((n>>8)&255)/255,blue:Double(n&255)/255)
    }
}

struct QihuiNativeKLineSurface: UIViewRepresentable {
    let bars:[MarketBar]
    let period:Int
    let palette:KLineChartCandidate.Palette
    let precision:Int
    let main:Int
    let sub:Int
    let tool:Int
    let command:Int
    let drawingKey:String
    let formulas:[KLineIndicatorData.Indicator]
    let parameters:[String:Int]
    let indicatorColors:[String]
    let more:Bool
    let onCrosshair:(Int64?)->Void
    let onHistory:(Int64) async -> Void

    final class Coordinator {
        let codec=QihuiNativeDemoCodec()
        var previous:[MarketBar]=[]
        var lastOptions:String?
        var lastTool:Int?=nil
        var lastCommand:Int?=nil
        var lastHistoryRequest:Int64?
        var active=true
        var restored=false
        var drawingKey:String?
        var lastPalette:KLineChartCandidate.Palette?
        var lastFormulas:[KLineIndicatorData.Indicator]=[]
        var lastParameters:[String:Int]=[:]
        var lastColors:[String]=[]
        var lastMain:Int?
        var lastSub:Int?
        var lastPrecision:Int?
        var lastPeriod:Int?
    }
    func makeCoordinator()->Coordinator { Coordinator() }
    func makeUIView(context:Context)->NativeKLineView { NativeKLineView(frame:.zero) }
    static func dismantleUIView(_ uiView:NativeKLineView,coordinator:Coordinator) {
        coordinator.active=false
        if let key=coordinator.drawingKey,coordinator.restored,let data=uiView.qihuiDrawingData(){UserDefaults.standard.set(data,forKey:key)}
        uiView.qihuiSelection=nil;uiView.qihuiReachedOldest=nil;uiView.qihuiDrawingChanged=nil
    }
    func updateUIView(_ view:NativeKLineView,context:Context) {
        let c=context.coordinator
        view.qihuiSelection={ [weak c] time in
            DispatchQueue.main.async { if c?.active == true { onCrosshair(time.map{Int64($0/1000)}) } }
        }
        view.qihuiReachedOldest={ [weak c] in
            guard let c,c.active,more,let before=bars.first?.time,c.lastHistoryRequest != before else{return}
            c.lastHistoryRequest=before
            Task { @MainActor in if c.active { await onHistory(before) };c.lastHistoryRequest=nil }
        }
        guard !bars.isEmpty else{return}
        c.drawingKey=drawingKey
        view.qihuiDrawingChanged={data in UserDefaults.standard.set(data,forKey:drawingKey)}
        if c.previous != bars || c.lastPalette != palette || c.lastFormulas != formulas ||
            c.lastParameters != parameters || c.lastColors != indicatorColors || c.lastMain != main ||
            c.lastSub != sub || c.lastPrecision != precision || c.lastPeriod != period {
        let rows=bars.map{[Double($0.time)*1000,$0.open,$0.high,$0.low,$0.close,Double($0.volume)]}
        // Time formatting uses upstream period categories. The actual candle
        // timestamps and periods are never synthesized by either adapter.
        let timeType=[60:2,180:3,300:4,600:4,900:5,1800:6,3600:7,7200:8,86400:10,604800:11][period] ?? 6
        let colors=["up":packed(palette.up),"down":packed(palette.down),"doji":packed(palette.doji),"background":packed(palette.background)]
        var plots=[[String:Any]]()
        var values=[Double:[String:Double]]()
        for f in formulas {
            for (index,p) in f.figures.enumerated() {
                let key=f.id+":"+String(index)
                plots.append(["key":key,"title":p.name,"overlay":f.overlay,"color":p.color,"kind":p.kind,"width":p.width,"dash":p.dash,"baseline":p.baseline])
                for point in p.points {values[Double(point.time)*1000,default:[:]][key]=point.value}
            }
        }
        view.backgroundColor=UIColor(QihuiNativeChartSurface.color(palette.background))
        if let options=c.codec.encode(rows:rows,dark:palette.dark,period:timeType,main:main,sub:sub,
                                      digits:precision,colors:colors,scrollToEnd:c.previous.isEmpty,hollow:palette.hollow,
                                      formulaPlots:plots,formulaValues:values,parameters:parameters,indicatorColors:indicatorColors.map(packed)),
           options != c.lastOptions {
            let prepend = c.previous.first.map { $0.time > bars[0].time } ?? false
            view.qihuiApply(options,prepend:prepend)
            c.lastOptions=options
            c.previous=bars
        }
        c.lastPalette=palette;c.lastFormulas=formulas;c.lastParameters=parameters;c.lastColors=indicatorColors
        c.lastMain=main;c.lastSub=sub;c.lastPrecision=precision;c.lastPeriod=period
        }
        if !c.restored,!c.previous.isEmpty {
            c.restored=true
            if let saved=UserDefaults.standard.data(forKey:drawingKey){view.qihuiRestoreDrawingData(saved)}
        }
        if c.lastTool != tool || c.lastCommand != command {
            var draw:[String:Any]=["drawType":tool,"shouldReloadDrawItemIndex":tool==0 ? -2 : -1,
                                    "drawShouldContinue":true,"shouldFixDraw":false]
            if c.lastCommand != nil && c.lastCommand != command { draw["shouldClearDraw"]=true }
            if let data=try? JSONSerialization.data(withJSONObject:["drawList":draw]),
               let json=String(data:data,encoding:.utf8) { view.qihuiApply(json) }
            c.lastTool=tool;c.lastCommand=command
            if c.restored,let data=view.qihuiDrawingData(){UserDefaults.standard.set(data,forKey:drawingKey)}
        }
    }
    private func packed(_ css:String)->Int {
        let h=css.trimmingCharacters(in:CharacterSet(charactersIn:"#"))
        guard let rgb=UInt32(h,radix:16),h.count==6 else { return Int(0xFF888888) }
        return Int(0xFF000000 | rgb)
    }
}

struct QihuiCandleFormula: Indicator {
    static let identifier="qihui-formula"
    static let displayName="自定义公式"
    static let category:IndicatorCategory = .other
    var parameters:[IndicatorParameter]
    let data:KLineIndicatorData.Indicator
    init(data:KLineIndicatorData.Indicator,revision:Int) {
        self.data=data
        parameters=[IndicatorParameter(key:"formula",name:"Formula",kind:.choice(options:[data.id]),value:.choice(data.id)),
                    IndicatorParameter(key:"revision",name:"Revision",kind:.integer(range:0...Int.max),value:.integer(revision))]
    }
    var pane:IndicatorPane { data.overlay ? .price : .separate() }
    var shortLabel:String {data.name}
    func compute(_ candles:[Candle])->IndicatorResult {
        let plots=data.figures.enumerated().map { index,figure -> IndicatorPlot in
            let values=Dictionary(figure.points.map{($0.time,$0.value)},uniquingKeysWith:{_,new in new})
            let style:IndicatorPlotStyle = figure.kind=="bar" ? .histogram(baseline:figure.baseline) : .line(width:figure.width,dash:figure.dash.isEmpty ? nil : figure.dash)
            return IndicatorPlot(key:"plot-\(index)",name:figure.name,values:candles.map{values[Int64($0.time.timeIntervalSince1970)]},style:style,colorRole:.series(index))
        }
        return IndicatorResult(plots:plots)
    }
}
