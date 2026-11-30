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
        func apply(_ existing:[B], _ snapshot:[B]? = nil, _ delta:B? = nil, first:Bool = false) -> (bars:[B],tailOnly:Bool)? {
            KlineStreamWindow.apply(existing:existing,full:snapshot,delta:delta,requireFull:first,timestamp:{$0.time})
        }
        assertPrices(apply(old,full,first:true)!.bars,full,"exact full frame, no retained stale candles")
        precondition(apply([],nil,full[2],first:true) == nil)
        precondition(apply(old,nil,full[2],first:true) == nil)
        precondition(apply(full,old,first:true) == nil)
        precondition(apply([],[],first:true) == nil)
        precondition(apply([],Array(full.reversed()),first:true) == nil)
        precondition(apply([],full+[full.last!],first:true) == nil)
        precondition(apply([],full,full[2],first:true) == nil)
        precondition(apply(full,nil,full[0]) == nil)
        let tick = B(time:400,price:45)
        let changed = apply(full,nil,tick)!
        assertPrices(changed.bars,Array(full.dropLast())+[tick],"same timestamp replaces only")
        precondition(changed.tailOnly)
        let appended = apply(changed.bars,nil,B(time:500,price:50))!
        precondition(appended.bars.count == 4 && appended.bars.last?.time == 500 && appended.tailOnly)
        let long = (1...200).map { B(time:Int64($0),price:$0) }
        let rolling = apply(long,nil,B(time:201,price:201))!
        precondition(rolling.bars.count == 200 && rolling.bars.first?.time == 2 && rolling.bars.last?.time == 201)
        precondition(!apply(rolling.bars,rolling.bars,first:true)!.tailOnly)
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
        print("SSE-only K-line full frame and delta checks OK")
    }
}
