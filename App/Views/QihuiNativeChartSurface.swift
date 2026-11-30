import SwiftUI
import CandleKit

// Native-only adapters. The parent owns the authoritative market window.
struct QihuiNativeChartSurface: View {
    let bars: [MarketBar]
    let palette: KLineChartCandidate.Palette
    let precision: Int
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
        style.qihuiShowsTimeAxis=false
        return style
    }
    var body: some View {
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
