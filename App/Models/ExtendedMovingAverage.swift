import TradingChart

struct QihuiExtendedMovingAverage: ChartIndicator {
    let average: AdditionalMovingAverage
    let style: IndicatorLineStyle
    var id: String { "qihui.extended-average:\(average.id):\(average.key):\(average.type.rawValue)" }
    var displayName: String { average.label }
    var placement: IndicatorPlacement { .overlay }

    func calculate(_ input: IndicatorInput) -> IndicatorOutput {
        guard let output = try? average.nativeValues(input.candles.map { Optional($0.close) }) else { return .empty }
        let values = zip(input.candles,output).compactMap { candle,value -> IndicatorValue? in
            guard let value,value.isFinite else { return nil }
            return IndicatorValue(time:candle.time,value:value)
        }
        return IndicatorOutput(lines:[IndicatorLine(id:id+".line",name:displayName,values:values,style:style)])
    }
}
