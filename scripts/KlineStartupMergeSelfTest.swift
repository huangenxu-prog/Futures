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
    static func main() {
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
        let long = (1...200).map { B(time:Int64($0),price:$0) }
        precondition(valid([],long))
        precondition(!valid([],long+[B(time:201,price:201)]))
        precondition(valid(long,Array(long.dropFirst())+[B(time:201,price:201)]))
        precondition(KlineStartupMerge.initialCount == 200 && KlineStartupMerge.historyPageCount == 300)
        precondition(ChartHistoryBudget.remainingInteractive(loaded: 4800) == 200)
        precondition(ChartHistoryBudget.remainingInteractive(loaded: 5000) == 0)
        precondition(ChartHistoryBudget.remainingInteractive(loaded: 5100) == 0)
        // Restore the Friday per-period discretionary history budgets.
        for (period, expectedDays, expectedBars) in [
            (60, 7, 1500), (180, 7, 800), (300, 15, 800),
            (600, 15, 500), (900, 30, 500), (1800, 30, 500),
            (3600, 60, 500), (7200, 90, 300), (86400, 365, 300),
            (604800, 1826, 300), (2592000, 36525, 300)
        ] {
            let limit = ChartHistoryBudget.limit(period: period)
            precondition(limit.days == expectedDays && limit.bars == expectedBars)
            precondition(ChartHistoryBudget.remaining(period: period, loaded: 200) == expectedBars - 200)
            precondition(ChartHistoryBudget.remaining(period: period, loaded: expectedBars) == 0)
            precondition(ChartHistoryBudget.remaining(period: period, loaded: expectedBars + 1) == 0)
            precondition(ChartHistoryBudget.cutoff(period: period, now: 2_000_000_000) == 2_000_000_000 - Int64(expectedDays) * 86400)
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
        print("SSE authoritative full/tail window and quote display checks OK")
    }
}
