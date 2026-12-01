import Foundation

/// Market timestamps are exchange timestamps. Each native chart provides its
/// own (possibly gap-free) horizontal coordinates separately.
struct PineChartSnapshot: Sendable {
    let symbol: String
    let period: Int
    let tick, multiplier: Double?
    let bars: [MarketBar]

    func request(for formula: FormulaDefinition) throws -> PineRuntimeRequest {
        let parts = symbol.split(separator: ".", maxSplits: 1)
        guard parts.count == 2, let tick, tick.isFinite, tick > 0 else {
            throw PineRuntimeFailure(message: "缺少交易所、合约代码或最小变动价位")
        }
        // Only the intraday fixed-minute intervals have a nominal close in
        // this feed. Daily/weekly/monthly need the actual trading-session end.
        guard period >= 60, period < 86400, period % 60 == 0 else {
            throw PineRuntimeFailure(message: "此周期缺少交易时段收盘时间")
        }
        let exchange = String(parts[0]), ticker = String(parts[1])
        guard ["CFFEX","SHFE","INE","CZCE","DCE","GFEX"].contains(exchange) else {
            throw PineRuntimeFailure(message: "缺少该交易所的币种和时区信息")
        }
        let digits = MarketPricePrecision.digits(tick:tick,observations:[])
        let scale = Int(pow(10.0, Double(digits)))
        let info = PineSymbolInfo(mintick:tick,minmove:Int((tick*Double(scale)).rounded()),pricescale:scale,
            pointvalue:multiplier,mincontract:nil,timezone:"Asia/Shanghai",type:"futures",currency:"CNY",
            prefix:exchange,ticker:ticker,description:ticker)
        let input = bars.map { bar in
            PineRuntimeBar(open:bar.open,high:bar.high,low:bar.low,close:bar.close,volume:Double(bar.volume),
                openTime:bar.time*1000,closeTime:(bar.time+Int64(period))*1000)
        }
        var request = PineRuntimeRequest(source:formula.source,symbol:exchange+":"+ticker,
            timeframe:String(period/60),bars:input,symbolInfo:info)
        request.inputJSON = formula.parameters
        return request
    }
}
