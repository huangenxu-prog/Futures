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
        precondition(TradeQuotePolicy.isFresh(c, now: c.date.addingTimeInterval(59)))
        precondition(!TradeQuotePolicy.isFresh(c, now: c.date.addingTimeInterval(60)))
        precondition(!TradeQuotePolicy.isFresh(c, now: c.date.addingTimeInterval(-1)))
        precondition(!TradeQuotePolicy.isFresh(nil))
        precondition(abs(c.date.timeIntervalSince1970 - 1795762801) < 1)
        // HTTP-only instruments accept equal-time snapshots; an SSE snapshot wins ties.
        precondition(TradeQuotePolicy.accepts(b, over: b, allowEqual: true))
        precondition(!TradeQuotePolicy.accepts(b, over: b, allowEqual: false))
        precondition(TradeQuotePolicy.premium(price: 18, multiplier: 10, quantity: 3) == 540)
        precondition(TradeQuotePolicy.premium(price: 17, multiplier: 10, quantity: 3) == 510)
        precondition(TradeQuotePolicy.premium(price: nil, multiplier: 10, quantity: 3) == nil)
        precondition(TradeQuotePolicy.premium(price: 18, multiplier: 10, quantity: 0) == nil)
        precondition(TradeQuotePolicy.premium(price: Double.greatestFiniteMagnitude, multiplier: 10, quantity: 3) == nil)
        precondition(TradeQuotePolicy.totalCloseCapacity(held: 5, frozen: 2) == 3)
        precondition(TradeQuotePolicy.totalCloseCapacity(held: 5, frozen: 6) == 0)
        precondition(TradeQuotePolicy.totalCloseCapacity(held: 5, frozen: -1) == nil)
        precondition(TradeQuotePolicy.closeCapacity(total: 5, requiresSplit: true, splitSupported: true, bucket: 2) == 2)
        precondition(TradeQuotePolicy.closeCapacity(total: 5, requiresSplit: true, splitSupported: true, bucket: 9) == 5)
        precondition(TradeQuotePolicy.closeCapacity(total: 5, requiresSplit: true, splitSupported: true, bucket: nil) == nil)
        precondition(TradeQuotePolicy.closeCapacity(total: 5, requiresSplit: true, splitSupported: false, bucket: nil) == 5)
        precondition(TradeQuotePolicy.closeCapacity(total: 5, requiresSplit: false, splitSupported: false, bucket: nil) == 5)
        precondition(TradeQuotePolicy.closeCapacity(total: nil, requiresSplit: true, splitSupported: true, bucket: 2) == nil)
        print("Trade quote policy passed")
    }
}
