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
        let timeframe:String
        switch period {
        case 86400: timeframe="1D"
        case 604800: timeframe="1W"
        case 60..<86400 where period % 60 == 0: timeframe=String(period/60)
        default: throw PineRuntimeFailure(message:"此周期尚无可用行情时间定义")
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
        let input = try bars.enumerated().map { i,bar in
            let next = i+1<bars.count ? bars[i+1].time:nil
            let boundary = try Self.closeBoundary(open:bar.time,period:period,nextOpen:next)
            return PineRuntimeBar(open:bar.open,high:bar.high,low:bar.low,close:bar.close,volume:Double(bar.volume),
                openTime:bar.time*1000,closeTime:boundary*1000)
        }
        var request = PineRuntimeRequest(source:formula.source,symbol:exchange+":"+ticker,
            timeframe:timeframe,bars:input,symbolInfo:info)
        request.inputJSON = formula.parameters
        return request
    }

    /// TqSdk trading-day attribution: Shanghai 18:00 rolls to the next
    /// weekday, including Friday evening -> Monday. The gateway currently
    /// transmits only the K-line start, not the authoritative close timestamp.
    /// Use the SDK's conservative trading-day boundary, NOT an asserted
    /// exchange settlement/closing time. A subsequent actual bar proves
    /// the preceding one ended no later than its start.
    /// Weekly fallback uses the Friday boundary of that trading week.
    /// Holiday-shortened weeks can confirm late; exact time_close and
    /// session-sensitive indicators still require authoritative metadata.
    static func closeBoundary(open:Int64,period:Int,nextOpen:Int64?) throws -> Int64 {
        guard open>0,open<Int64.max/1000-604800, nextOpen.map({$0>open && $0<Int64.max/1000}) ?? true else {
            throw PineRuntimeFailure(message:"K线时间无效或顺序错误")
        }
        var boundary=open+Int64(period)
        if period==86400 || period==604800 {
            var cal=Calendar(identifier:.gregorian)
            cal.timeZone=TimeZone(identifier:"Asia/Shanghai")!
            let date=Date(timeIntervalSince1970:Double(open))
            var day=cal.startOfDay(for:date)
            if cal.component(.hour,from:date)>=18 {
                day=cal.date(byAdding:.day,value:1,to:day)!
            }
            let weekday=cal.component(.weekday,from:day)
            if weekday==7 {day=cal.date(byAdding:.day,value:2,to:day)!}
            if weekday==1 {day=cal.date(byAdding:.day,value:1,to:day)!}
            if period==604800 {
                let weekday=cal.component(.weekday,from:day)
                day=cal.date(byAdding:.day,value:max(0,6-weekday),to:day)!
            }
            boundary=Int64(day.timeIntervalSince1970)+18*3600
        }
        if let nextOpen { boundary=min(boundary,nextOpen) }
        guard boundary>open else {throw PineRuntimeFailure(message:"K线收盘边界无效")}
        return boundary
    }
}
