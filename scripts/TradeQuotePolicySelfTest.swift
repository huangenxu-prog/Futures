import Foundation
@main struct TradeQuotePolicySelfTest {
    static func main() {
        let a = TradeQuotePolicy.stamp("2026-11-27 15:00:00.000000001")!
        let b = TradeQuotePolicy.stamp("2026-11-27 15:00:00.000000002")!
        let c = TradeQuotePolicy.stamp("2026-11-27 15:00:01")!
        precondition(a < b && b < c)
        precondition(TradeQuotePolicy.stamp("2026-11-27 15:00:00.1") == TradeQuotePolicy.stamp("2026-11-27 15:00:00.100000000"))
        precondition(TradeQuotePolicy.stamp("2026-02-30 15:00:00") == nil)
        precondition(TradeQuotePolicy.stamp("2026-11-27 15:00:00.") == nil)
        precondition(TradeQuotePolicy.stamp("2026-11-27 15:00:00.1234567890") == nil)
        precondition(TradeQuotePolicy.stamp(nil) == nil)
        precondition(!TradeQuotePolicy.accepts(a, over: b, allowEqual: true))
        precondition(!TradeQuotePolicy.accepts(nil, over: b, allowEqual: true))
        precondition(!TradeQuotePolicy.accepts(b, over: b, allowEqual: false))
        precondition(TradeQuotePolicy.accepts(b, over: b, allowEqual: true))
        precondition(TradeQuotePolicy.accepts(b, over: a, allowEqual: false))
        precondition(TradeQuotePolicy.accepts(nil, over: nil, allowEqual: false))
        precondition(abs(c.date.timeIntervalSince1970 - 1795762801) < 1)
        precondition(TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: false, inFlight: false, lastStarted: nil, now: 10))
        precondition(!TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: false, inFlight: true, lastStarted: 1, now: 10))
        precondition(!TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: true, inFlight: false, lastStarted: 1, now: 10))
        precondition(!TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: false, inFlight: false, lastStarted: 9.5, now: 10))
        precondition(TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: false, inFlight: false, lastStarted: 9.1, now: 10))
        precondition(TradeQuotePolicy.shouldPoll(afterMutation: true, mutating: true, inFlight: true, lastStarted: 10, now: 10))
        let now = Date(timeIntervalSince1970: 100)
        precondition(TradeQuotePolicy.isRecentCache(received: now.addingTimeInterval(-14), now: now, maxAge: 15))
        precondition(!TradeQuotePolicy.isRecentCache(received: now.addingTimeInterval(-15), now: now, maxAge: 15))
        precondition(!TradeQuotePolicy.isRecentCache(received: nil, now: now, maxAge: 15))
        print("Trade transport policy passed")
    }
}
