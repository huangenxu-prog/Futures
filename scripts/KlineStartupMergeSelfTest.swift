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
        // An authoritative server backfill corrects old stale phone history. A
        // concurrently delivered SSE quote for the still-forming last candle wins.
        let existing = [B(time: 100, price: 1), B(time: 200, price: 2),
                        B(time: 300, price: 3)]
        let server = [B(time: 100, price: 11), B(time: 200, price: 22),
                      B(time: 300, price: 30)]
        let recent = B(time: 300, price: 35)
        assertPrices(KlineStartupMerge.combine(
            server: server, existing: existing, live: recent, timestamp: { $0.time }),
            [B(time: 100, price: 11), B(time: 200, price: 22),
             B(time: 300, price: 35)], "live wins last candle")

        // A new server candle must supersede an obsolete stream candle.
        assertPrices(KlineStartupMerge.combine(
            server: server + [B(time: 400, price: 40)],
            existing: existing, live: recent, timestamp: { $0.time }),
            [B(time: 100, price: 11), B(time: 200, price: 22),
             B(time: 300, price: 30), B(time: 400, price: 40)],
            "server is newer")

        // A two-candle server startup must not discard existing historical pages.
        assertPrices(KlineStartupMerge.combine(
            server: [B(time: 300, price: 31)],
            existing: existing, live: nil, timestamp: { $0.time }),
            [B(time: 100, price: 1), B(time: 200, price: 2),
             B(time: 300, price: 31)], "short snapshot preserves history")

        let long = (1...650).map { B(time: Int64($0), price: $0) }
        let limited = KlineStartupMerge.combine(
            server: long, existing: [], live: nil, limit: 500,
            timestamp: { $0.time })
        precondition(limited.count == 500 && limited.first?.time == 151 &&
                     limited.last?.time == 650, "500-bar memory cap")

        // A 200-bar network page must not discard cached history or a live tick.
        let page = Array(long.suffix(KlineStartupMerge.initialCount))
        let prior = Array(long.suffix(500))
        let live = B(time: 650, price: 999)
        let warmed = KlineStartupMerge.combine(server: page, existing: prior,
                                               live: live, timestamp: { $0.time })
        precondition(KlineStartupMerge.initialCount == 200 && KlineStartupMerge.historyPageCount == 300)
        precondition(page.count == 200 && warmed.count == 500 && warmed.first?.time == 151 && warmed.last == live,
                     "first page preserves cached history and newest live bar")

        let oldWindow = [B(time: 50, price: 5), B(time: 100, price: 1),
                         B(time: 150, price: 999), B(time: 200, price: 2),
                         B(time: 350, price: 999)]
        assertPrices(KlineStartupMerge.authoritative(
            server: server, existing: oldWindow, timestamp: { $0.time }),
            [B(time: 50, price: 5)] + server, "drop stale interior and future timestamps")
        assertPrices(KlineStartupMerge.authoritative(
            server: server, existing: [B(time: 10, price: 1)], timestamp: { $0.time }),
            server, "do not stitch disjoint windows")
        assertPrices(KlineStartupMerge.authoritative(
            server: server, existing: server, timestamp: { $0.time }),
            server, "identical preview and first SSE are stable")
        assertPrices(KlineStartupMerge.authoritative(
            server: [B(time: 300, price: 31)], existing: existing, timestamp: { $0.time }),
            [B(time: 100, price: 1), B(time: 200, price: 2), B(time: 300, price: 31)],
            "authoritative short overlapping window retains older history")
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
        print("K-line parallel startup merge checks OK")
    }
}
