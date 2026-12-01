import Foundation

@main struct PineHigherTimeframeTest {
    static func require(_ condition:Bool,_ message:String) throws {
        guard condition else{throw PineRuntimeFailure(message:message)}
    }
    static func main() async throws {
        let fmt=ISO8601DateFormatter()
        func ts(_ value:String)->Int64 {Int64(fmt.date(from:value)!.timeIntervalSince1970)}
        let friday=ts("2024-11-29T18:00:00+08:00")
        let mondayEnd=ts("2024-12-02T18:00:00+08:00")
        let mondayOpen=ts("2024-12-02T09:00:00+08:00")
        let weekEnd=ts("2024-12-06T18:00:00+08:00")
        let d=try PineChartSnapshot.closeBoundary(open:friday,period:86400,nextOpen:nil)
        let w=try PineChartSnapshot.closeBoundary(open:friday,period:604800,nextOpen:nil)
        let daytime=try PineChartSnapshot.closeBoundary(open:mondayOpen,period:86400,nextOpen:nil)
        try require(d==mondayEnd && w==weekEnd && daytime==mondayEnd,
                    "Trading-day boundaries: daily=\(d), weekly=\(w), daytime=\(daytime)")
        let clipped=try PineChartSnapshot.closeBoundary(open:mondayOpen,period:7200,nextOpen:mondayOpen+3600)
        try require(clipped==mondayOpen+3600,"Intraday next-open clipping: \(clipped)")
        let runtime=PineFormulaRuntime(assetDirectory:URL(fileURLWithPath:CommandLine.arguments[1]))
        var calendar=Calendar(identifier:.gregorian);calendar.timeZone=TimeZone(identifier:"Asia/Shanghai")!
        // 180 weekly bars beginning in 2024 extend into 2027. An
        // unclosed future bar MUST NOT satisfy barstate.isconfirmed.
        // Keep this historical fixture entirely in the past.
        let initial=fmt.date(from:"2020-01-06T09:00:00+08:00")!
        for (period,kind,flag) in [(86400,"1D","timeframe.isdaily"),(604800,"1W","timeframe.isweekly")] {
            var bars=[MarketBar]()
            for i in 0..<180 {
                let day=calendar.date(byAdding:.day,value:period==86400 ? i:i*7,to:initial)!
                if period==86400 && [1,7].contains(calendar.component(.weekday,from:day)){continue}
                let c=3200+12*sin(Double(i)*0.3)+Double(i)*0.3
                bars.append(.init(time:Int64(day.timeIntervalSince1970),open:c,high:c+2,low:c-2,close:c,preSettlement:nil,volume:100))
            }
            let market=PineChartSnapshot(symbol:"CZCE.MA701",period:period,tick:1,multiplier:10,bars:bars)
            var formula=FormulaDefinition()
            formula.source="//@version=6\nindicator(\"Higher timeframe\",overlay=true)\nplot(ta.ema(close,20),\"EMA\")\nplot(\(flag) ? 1 : 0,\"Period\")\nplot(barstate.isconfirmed ? 1 : 0,\"Confirmed\")"
            let request=try market.request(for:formula)
            try require(request.timeframe==kind && request.bars.map(\.openTime)==bars.map{$0.time*1000},
                        "\(kind): timeframe or timestamp mismatch")
            try require(request.bars.allSatisfy{Double($0.closeTime)<Date().timeIntervalSince1970*1000},
                        "\(kind): historical fixture contains an unclosed or future candle")
            let frame=try await runtime.evaluate(request)
            try require(frame.entry("EMA")?.points.last?.value.number != nil,"\(kind): EMA missing")
            try require(frame.entry("Period")?.points.last?.value.number==1,
                        "\(kind): incorrect Pine timeframe flag")
            try require(frame.entry("Confirmed")?.points.last?.value.number==1,
                        "\(kind): historical close not confirmed")
            try require(frame.entry("EMA")?.points.map(\.timestampMS)==request.bars.map(\.openTime),
                        "\(kind): EMA timestamps diverge from source")
            formula.source=try String(contentsOfFile:CommandLine.arguments[2],encoding:.utf8)
            let brt=try await runtime.evaluate(market.request(for:formula))
            try require(brt.entry("Bayesian Trend Score")?.points.count==bars.count,
                        "\(kind): BRT score count mismatch")
            print("Pine \(kind): real start timestamps, period semantics and BRT execution passed")
        }
    }
}
