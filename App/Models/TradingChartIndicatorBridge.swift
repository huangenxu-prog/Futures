import Foundation
import TradingChart

extension ChartDisplaySettings {
    func tradingAverageStyle(key:String,type:MovingAverageType,period:Int)->IndicatorLineStyle {
        let s=averageStyle(key:key,type:type,period:period)
        let color=s.color.map{ c in ChartColor(hex:String(format:"%02X%02X%02X",Int((c.red*255).rounded()),Int((c.green*255).rounded()),Int((c.blue*255).rounded())))! }
        return IndicatorLineStyle(color:color,width:s.width,dash:s.dash)
    }
    private static func movingAverage(type: MovingAverageType, period: Int, style: IndicatorLineStyle) -> any ChartIndicator {
        switch type {
        case .sma: return SMA(period: period, style: style)
        case .ema: return EMA(period: period, style: style)
        case .wma: return WMA(period: period, style: style)
        default:
            // The legacy fixed slots only use the three native types.
            // Extended rows are routed through the overload below.
            return SMA(period: period, style: style)
        }
    }

    private func movingAverage(_ average: AdditionalMovingAverage) -> (any ChartIndicator)? {
        switch average.type {
        case .sma,.ema,.wma:
            return Self.movingAverage(type:average.type,period:average.period,style:tradingAverageStyle(key:average.id.uuidString,type:average.type,period:average.period))
        default:
            guard let expression = try? average.expression(),
                  let program = try? FormulaProgram(luaSource:"plot('A',"+expression+",'auto',1)") else { return nil }
            let style = tradingAverageStyle(key:average.id.uuidString,type:average.type,period:average.type == .dma ? 20 : average.period)
            return QihuiExtendedMovingAverage(average:average,program:program,style:style)
        }
    }

    func indicators(darkAppearance: Bool = true) -> [any ChartIndicator] {
        var result: [any ChartIndicator] = []
        for kind in ChartIndicatorKind.available where enabled.contains(kind) && toolbarKinds.contains(kind) {
            switch kind {
            case .sma: result.append(Self.movingAverage(type: .sma, period: sma, style: tradingAverageStyle(key: ChartIndicatorKind.sma.rawValue, type: .sma, period: sma)))
            case .emaFast: result.append(Self.movingAverage(type: .ema, period: emaFast, style: tradingAverageStyle(key: ChartIndicatorKind.emaFast.rawValue, type: .ema, period: emaFast)))
            case .emaSlow: result.append(Self.movingAverage(type: .ema, period: emaSlow, style: tradingAverageStyle(key: ChartIndicatorKind.emaSlow.rawValue, type: .ema, period: emaSlow)))
            case .wma: result.append(Self.movingAverage(type: .wma, period: wma, style: tradingAverageStyle(key: ChartIndicatorKind.wma.rawValue, type: .wma, period: wma)))
            case .boll: result.append(BollingerBands(period: bollPeriod, multiplier: bollMultiplier))
            case .volume: result.append(Volume(movingAveragePeriod: volumeMA))
            case .macd:
                let diff = IndicatorLineStyle(color: ChartColor(hex: darkAppearance ? "FFFFFF" : "242D3B")!)
                let dea = IndicatorLineStyle(color: ChartColor(hex: darkAppearance ? "FFD34E" : "996000")!)
                result.append(MACD(fast: macdFast, slow: macdSlow, signal: macdSignal,
                                   macdStyle: diff, signalStyle: dea))
            case .rsi: result.append(RSI(period: rsi))
            case .kdj: result.append(QihuiKDJ(period: kdjPeriod, kPeriod: kdjK, dPeriod: kdjD))
            case .atr: result.append(QihuiATR(period: atrPeriod))
            case .sar: result.append(QihuiSAR(step: sarStep, maximum: sarMaximum))
            case .opi: result.append(QihuiOpenInterest())
            case .intraday: break // Independent minute-series pane, not a main-period indicator.
            }
        }
        for average in additionalAverages where average.enabled && toolbarAverages.contains(average.type) && activeAverages.contains(average.type) {
            if let indicator = movingAverage(average) { result.append(indicator) }
        }
        for formula in formulas where formula.pine != true && formula.enabled && toolbarFormulas.contains(formula.id) {
            if let program = try? formula.program() {
                result.append(QihuiFormulaIndicator(definition:formula,program:program))
            }
        }
        return result
    }
}

struct QihuiFormulaIndicator:ChartIndicator {
    let definition:FormulaDefinition
    let program:FormulaProgram
    var id:String{"formula:"+definition.id.uuidString+":"+definition.source}
    var displayName:String{definition.name}
    var placement:IndicatorPlacement{definition.overlay ? .overlay:.pane}
    func calculate(_ input:IndicatorInput)->IndicatorOutput {
        do {
            let bars=input.candles.map{FormulaBar(open:$0.open,high:$0.high,low:$0.low,close:$0.close,volume:$0.volume,openInterest:$0.openInterest,closeInterest:$0.closeInterest)}
            let outputs=try program.evaluate(bars)
            var lines=[IndicatorLine](),histograms=[IndicatorHistogram]()
            for (i,o) in outputs.enumerated() {
                let color=o.color.flatMap{ChartColor(hex:$0)}
                if o.histogram {
                    let values=zip(input.candles,o.values).compactMap{b,v -> HistogramBar? in
                        guard let v,v.isFinite else{return nil}
                        return HistogramBar(time:b.time,value:v,tone:v>0 ? .positive:v<0 ? .negative:.neutral,color:color)
                    }
                    histograms.append(IndicatorHistogram(id:"output."+String(i),name:o.name,bars:values))
                } else {
                    let values=zip(input.candles,o.values).compactMap{b,v -> IndicatorValue? in
                        guard let v,v.isFinite else{return nil}
                        return IndicatorValue(time:b.time,value:v)
                    }
                    lines.append(IndicatorLine(id:"output."+String(i),name:o.name,values:values,style:IndicatorLineStyle(color:color,width:o.width,dash:o.dash),paletteSlot:i))
                }
            }
            return IndicatorOutput(lines:lines,histograms:histograms,statusText:outputs.allSatisfy{!$0.values.contains(where:{$0?.isFinite == true})} ? "指标暂无有效数值":nil)
        } catch {return IndicatorOutput(statusText:"计算失败："+error.localizedDescription)}
    }
}
