import Foundation

private struct B: Equatable {
    let time: Int64
    let price: Int
}

private func assertPrices(_ actual: [B], _ expected: [B], _ label: String) {
    precondition(actual == expected, "\(label): \(actual) != \(expected)")
}

@main
struct KlineStartupMergeSelfTest {
    @MainActor static func main() {
        let old = [B(time: 100, price: 1), B(time: 200, price: 2), B(time: 300, price: 3)]
        let full = [B(time: 200, price: 22), B(time: 300, price: 30), B(time: 400, price: 40)]
        func valid(_ prior: [B], _ snapshot: [B]) -> Bool {
            KlineStreamWindow.validate(snapshot,previous:prior,timestamp:{$0.time})
        }
        precondition(valid(old,full))
        precondition(valid(full,full))
        precondition(!valid(full,old))
        precondition(!valid([],[]))
        precondition(!valid([],Array(full.reversed())))
        precondition(!valid([],full+[full.last!]))
        let long = (1...1000).map { B(time:Int64($0),price:$0) }
        precondition(valid([],long))
        precondition(!valid([],long+[B(time:1001,price:1001)]))
        precondition(valid(long,Array(long.dropFirst())+[B(time:1001,price:1001)]))
        precondition(KlineStartupMerge.initialCount == 1000 && KlineStartupMerge.secondaryCount == 200 && KlineStartupMerge.historyPageCount == 300)
        precondition(ChartHistoryBudget.remainingInteractive(loaded: 4800) == 200)
        precondition(ChartHistoryBudget.remainingInteractive(loaded: 5000) == 0)
        precondition(ChartHistoryBudget.remainingInteractive(loaded: 5100) == 0)
        // All supported chart periods share the same 5,000 bar budget.
        for period in [60,180,300,600,900,1800,3600,7200,86400,604800,2592000] {
            precondition(ChartHistoryBudget.remaining(period:period,loaded:200)==4800)
            precondition(ChartHistoryBudget.remaining(period:period,loaded:4900)==100)
            precondition(ChartHistoryBudget.remaining(period:period,loaded:5000)==0)
            precondition(ChartHistoryBudget.remaining(period:period,loaded:5100)==0)
        }
        // Response identity is checked before merging into a contract/period cache.
        for strict in [false, true] {
            precondition(KlineStartupMerge.matchesResponse(symbol: "CZCE.SR701", period: 300, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict))
            precondition(!KlineStartupMerge.matchesResponse(symbol: "CZCE.SR705", period: 300, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict))
            precondition(!KlineStartupMerge.matchesResponse(symbol: "CZCE.SR701", period: 900, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict))
            precondition(!KlineStartupMerge.matchesResponse(symbol: "CZCE.SR701P5000", period: 300, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict))
            precondition(KlineStartupMerge.matchesResponse(symbol: "CZCE.SR701", period: nil, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict) == !strict)
        }
        // Replay the reported startup regression: a full 3316 frame followed
        // by the gateway's same-candle updates must not remain stuck at 3316.
        let first=[B(time:100,price:3300),B(time:200,price:3316)]
        let delta=B(time:200,price:3325)
        func resolve(_ full:[B]?,_ tail:B?,_ prior:[B])->[B]? {
            KlineStreamWindow.resolve(full:full,tail:tail,previous:prior,timestamp:{$0.time})
        }
        precondition(resolve(first,nil,[])==first)
        precondition(resolve(nil,delta,first)==[first[0],delta])
        precondition(resolve(nil,delta,[])==nil)
        precondition(resolve(nil,B(time:100,price:3324),first)==nil)
        precondition(resolve(nil,B(time:300,price:3324),first)==nil)
        precondition(resolve(first,delta,first)==nil)
        let next=[delta,B(time:300,price:3324)]
        precondition(resolve(next,nil,first)==next)
        precondition(MarketLastDisplay.value(quote:3325,candle:3316)==3325)
        precondition(MarketLastDisplay.value(quote:3324,candle:3319)==3324)
        precondition(MarketLastDisplay.value(quote:nil,candle:3316)==3316)
        func candle(_ time:Int64, open:Double=1, high:Double=2, low:Double=0, close:Double=1, volume:Int64=1)->MarketBar {
            MarketBar(time:time,open:open,high:high,low:low,close:close,preSettlement:nil,volume:volume)
        }
        let bars=[candle(10),candle(20)]
        precondition(KlineStartupMerge.validHTTPWindow(bars,count:2,before:21))
        precondition(!KlineStartupMerge.validHTTPWindow(bars,count:1))
        precondition(!KlineStartupMerge.validHTTPWindow(bars,count:2,before:20))
        precondition(!KlineStartupMerge.validHTTPWindow([bars[1],bars[0]],count:2))
        precondition(!KlineStartupMerge.validHTTPWindow([bars[0],bars[0]],count:2))
        precondition(!KlineStartupMerge.validHTTPWindow([],count:2))
        precondition(KlineStartupMerge.validHTTPWindow([],count:2,allowEmpty:true))
        precondition(!KlineStartupMerge.validHTTPWindow([candle(0)],count:1))
        precondition(!KlineStartupMerge.validBar(candle(10,high:0)))
        precondition(!KlineStartupMerge.validBar(candle(10,low:2)))
        precondition(!KlineStartupMerge.validBar(candle(10,volume:-1)))
        precondition(!KlineStartupMerge.validBar(candle(10,close:.infinity)))
        precondition(KlineStartupMerge.validBar(candle(10,open:-3,high:-1,low:-5,close:-2)))
        let cache = CompletedKlineCache()
        cache.store(key:"A/2701/300",authoritative:bars,now:100)
        precondition(cache.preview(key:"A/2701/300",now:101) == [bars[0]])
        precondition(cache.preview(key:"A/2705/300",now:101) == nil)
        precondition(cache.preview(key:"A/2701/900",now:101) == nil)
        precondition(cache.preview(key:"A/2701/300",now:1001) == nil)
        cache.store(key:"bad",authoritative:[bars[1],bars[0]],now:100)
        precondition(cache.preview(key:"bad",now:101) == nil)
        print("SSE authoritative full/tail window, completed-bar cache and quote display checks OK")
    }
}
