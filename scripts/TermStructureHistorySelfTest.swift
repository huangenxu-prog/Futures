import Foundation

@main struct TermStructureHistorySelfTest {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func date(_ day: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
        }
        func bar(_ day: Int, _ price: Double) -> MarketBar {
            MarketBar(time: Int64(date(day).timeIntervalSince1970), open: price, high: price,
                      low: price, close: price, preSettlement: nil, volume: 1)
        }
        let a = TermStructureHistory.Identity(code: "CZCE.MA701", month: "2701")
        let reused = TermStructureHistory.Identity(code: "CZCE.MA701", month: "3701")
        let b = TermStructureHistory.Identity(code: "CZCE.MA705", month: "2705")
        let cutoff = Int64(date(8).timeIntervalSince1970)
        let next = Int64(date(9).timeIntervalSince1970)
        var history = TermStructureHistory()
        precondition(history.needsLoad(for: a, cutoff: cutoff))
        // Failed/cancelled/empty requests must not mark the day complete.
        history.store([], for: a, cutoff: cutoff)
        precondition(history.needsLoad(for: a, cutoff: cutoff))
        history.store([bar(7, 100)], for: a, cutoff: cutoff)
        precondition(!history.needsLoad(for: a, cutoff: cutoff))
        precondition(history.needsLoad(for: a, cutoff: next))
        precondition(history.needsLoad(for: reused, cutoff: cutoff))
        precondition(history.bars(for: reused).isEmpty)
        history.store([bar(4, 105)], for: b, cutoff: cutoff)
        // Removed delivery must not choose a common date for active contracts.
        precondition(history.latestDay(for: [b], onOrBefore: date(7), calendar: calendar) == date(4))
        precondition(history.latestDay(for: [a,b], onOrBefore: date(7), calendar: calendar) == date(7))
        precondition(history.latestDay(for: [a,b], onOrBefore: date(3), calendar: calendar) == nil)
        history.store([bar(7, 100),bar(8, 110)], for: a, cutoff: next)
        precondition(!history.needsLoad(for: a, cutoff: next))
        precondition(history.latestDay(for: [a], onOrBefore: date(8), calendar: calendar) == date(8))
        precondition(history.bars(for: a).last?.close == 110)
        print("TERM_STRUCTURE_HISTORY_OK")
    }
}
