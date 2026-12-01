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
            guard average.isValid else { return nil }
            let style = tradingAverageStyle(key:average.id.uuidString,type:average.type,period:average.type == .dma ? 20 : average.period)
            return QihuiExtendedMovingAverage(average:average,style:style)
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
        return result
    }
}
