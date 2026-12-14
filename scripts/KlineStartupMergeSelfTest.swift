import Foundation

@main
struct KlineStartupMergeSelfTest {
    @MainActor static func main() {
        precondition(KlineStartupMerge.initialCount == 200)
        // Response identity is checked before merging into a contract/period cache.
        for strict in [false, true] {
            precondition(KlineStartupMerge.matchesResponse(symbol: "CZCE.SR701", period: 300, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict))
            precondition(!KlineStartupMerge.matchesResponse(symbol: "CZCE.SR705", period: 300, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict))
            precondition(!KlineStartupMerge.matchesResponse(symbol: "CZCE.SR701", period: 900, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict))
            precondition(!KlineStartupMerge.matchesResponse(symbol: "CZCE.SR701P5000", period: 300, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict))
            precondition(KlineStartupMerge.matchesResponse(symbol: "CZCE.SR701", period: nil, requestedSymbol: "CZCE.SR701", requestedPeriod: 300, requirePeriod: strict) == !strict)
        }
        precondition(MarketLastDisplay.value(quote:3325)==3325)
        precondition(MarketLastDisplay.value(quote:3324)==3324)
        precondition(MarketLastDisplay.value(quote:nil)==nil)
        precondition(MarketLastDisplay.value(quote:0)==0)
        precondition(MarketLastDisplay.value(quote:-1)==(-1))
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
        print("Authoritative candle wire validation and quote display checks OK")
    }
}
