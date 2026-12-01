import Foundation
import SwiftUI
import CandleKit
import TradingChart

/// CandleKit keeps ownership of candle indexing, pane bounds, scaling and hit testing.
struct PineCandleKitAdapter: CandleKit.Indicator {
    static let identifier="qihui-pine"
    static let displayName="Pine Script"
    static let category:CandleKit.IndicatorCategory = .other
    var parameters:[CandleKit.IndicatorParameter]
    let shortLabel:String
    let pane:CandleKit.IndicatorPane
    private let series:[(String,[Date:Double],Bool)]
    let output:TradingChart.IndicatorOutput

    init(_ rendered:PineChartIndicators.Rendered, revision:Int) {
        let formula=rendered.formula
        shortLabel=formula.name
        pane=formula.resolvedPlacement.isOverlay ? .price:.separate()
        let id=formula.id.uuidString
        parameters=[.init(key:"formula",name:"Formula",kind:.choice(options:[id]),value:.choice(id)),
                    .init(key:"revision",name:"Revision",kind:.integer(range:0...Int.max),value:.integer(revision))]
        let drawing=rendered.indicator.output
        output=drawing
        var values=drawing.legendValues.map { line in
            (line.name, Dictionary(line.values.map{($0.time,$0.value)},uniquingKeysWith:{_,v in v}),false)
        }
        for h in drawing.histograms {
            values.append((h.name, Dictionary(h.bars.map{($0.time,$0.value)},uniquingKeysWith:{_,v in v}),false))
        }
        for line in drawing.dataWindowValues {
            values.append((line.name,Dictionary(line.values.map{($0.time,$0.value)},uniquingKeysWith:{_,v in v}),true))
        }
        series=values
    }

    func compute(_ candles:[CandleKit.Candle])->CandleKit.IndicatorResult {
        let plots=series.enumerated().map { i,entry in
            CandleKit.IndicatorPlot(key:String(i),name:entry.0,values:candles.map{entry.1[$0.time]},style:entry.2 ? .hidden : .line())
        }
        return CandleKit.IndicatorResult(plots:plots,levels:output.levels.map{.init(value:$0.value)})
    }

    var native:CandleKit.ChartIndicator {
        var indicator=CandleKit.ChartIndicator(self)
        indicator.qihuiParticipatesInPriceAutoscale=output.participatesInAutoscale
        indicator.nativeDrawing={ context,visible,plot,width,x,y in
            NativeIndicatorPainter.drawHistogramsAndLevels(output,in:context,visible:visible,plot:plot,candleWidth:width,x:x,y:y)
            NativeIndicatorPainter.draw(output,in:context,visible:visible,candleWidth:width,plotWidth:plot.width,fallback:.primary,x:x,y:y)
        }
        return indicator
    }
}
