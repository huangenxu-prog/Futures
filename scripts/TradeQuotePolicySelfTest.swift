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
        precondition(TradeQuotePolicy.completeMoneyTotal([10, -10]) == 0)
        precondition(TradeQuotePolicy.completeMoneyTotal([0]) == 0)
        precondition(TradeQuotePolicy.completeMoneyTotal([10, nil]) == nil)
        precondition(TradeQuotePolicy.completeMoneyTotal([nil, -10]) == nil)
        precondition(TradeQuotePolicy.completeMoneyTotal([]) == nil)
        precondition(TradeQuotePolicy.completeMoneyTotal([10, Double.nan]) == nil)
        precondition(TradeQuotePolicy.completeMoneyTotal([Double.greatestFiniteMagnitude, Double.greatestFiniteMagnitude]) == nil)
        precondition(TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: false, inFlight: false, lastStarted: nil, now: 10))
        precondition(!TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: false, inFlight: true, lastStarted: 1, now: 10))
        precondition(!TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: true, inFlight: false, lastStarted: 1, now: 10))
        precondition(!TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: false, inFlight: false, lastStarted: 9.5, now: 10))
        precondition(TradeQuotePolicy.shouldPoll(afterMutation: false, mutating: false, inFlight: false, lastStarted: 9.1, now: 10))
        precondition(TradeQuotePolicy.shouldPoll(afterMutation: true, mutating: true, inFlight: true, lastStarted: 10, now: 10))
        let cacheNow = Date(timeIntervalSince1970: 100)
        precondition(TradeQuotePolicy.isRecentCache(received: cacheNow.addingTimeInterval(-14), now: cacheNow, maxAge: 15))
        precondition(!TradeQuotePolicy.isRecentCache(received: cacheNow.addingTimeInterval(-15), now: cacheNow, maxAge: 15))
        precondition(!TradeQuotePolicy.isRecentCache(received: cacheNow.addingTimeInterval(1), now: cacheNow, maxAge: 15))
        precondition(!TradeQuotePolicy.isRecentCache(received: nil, now: cacheNow, maxAge: 15))
        precondition(TradeQuotePolicy.accountSnapshotUsable(serverAgeMS: 500, requestStarted: 10, now: 14.5))
        precondition(!TradeQuotePolicy.accountSnapshotUsable(serverAgeMS: 501, requestStarted: 10, now: 14.5))
        precondition(!TradeQuotePolicy.accountSnapshotUsable(serverAgeMS: nil, requestStarted: 10, now: 10))
        precondition(!TradeQuotePolicy.accountSnapshotUsable(serverAgeMS: 0, requestStarted: nil, now: 10))
        precondition(!TradeQuotePolicy.accountSnapshotUsable(serverAgeMS: -1, requestStarted: 10, now: 10))
        precondition(!TradeQuotePolicy.accountSnapshotUsable(serverAgeMS: 0, requestStarted: 10, now: 9))
        precondition(TradeQuotePolicy.matchesConfirmedContract(confirmed: "CZCE.SR701", selected: "CZCE.SR701"))
        precondition(!TradeQuotePolicy.matchesConfirmedContract(confirmed: "CZCE.SR701", selected: "CZCE.SR705"))
        precondition(!TradeQuotePolicy.matchesConfirmedContract(confirmed: "SHFE.ag2701", selected: "SHFE.ag2701C15000"))
        precondition(!TradeQuotePolicy.matchesConfirmedContract(confirmed: nil, selected: nil))
        precondition(!TradeQuotePolicy.matchesConfirmedContract(confirmed: "DCE.m2701", selected: nil))
        precondition(!TradeQuotePolicy.matchesConfirmedContract(confirmed: "", selected: ""))
        // The confirmation flag can change without changing raw ALIVE.
        func workingDisplay(_ display: String?, _ status: String, _ qty: Int, _ left: Int,
                            _ online: Bool?, _ dead: Bool?, _ error: Bool?) -> String? {
            TradeQuotePolicy.confirmedWorkingDisplay(display: display, status: status, quantity: qty,
                remaining: left, isOnline: online, isDead: dead, isError: error)
        }
        precondition(workingDisplay("ALIVE","ALIVE",3,3,false,false,false) == "UNKNOWN")
        precondition(workingDisplay("ALIVE","ALIVE",3,3,nil,nil,nil) == "UNKNOWN")
        precondition(workingDisplay("ALIVE","ALIVE",3,3,true,false,false) == "ALIVE")
        precondition(workingDisplay("ALIVE","FINISHED",3,3,true,true,false) == "UNKNOWN")
        precondition(workingDisplay("ALIVE","ALIVE",3,0,true,false,false) == "UNKNOWN")
        precondition(workingDisplay("ALIVE","ALIVE",3,3,true,false,true) == "UNKNOWN")
        precondition(workingDisplay("ALIVE","ALIVE",0,0,true,false,false) == "UNKNOWN")
        precondition(workingDisplay("PARTIAL","ALIVE",3,2,nil,false,false) == "PARTIAL")
        precondition(workingDisplay("FILLED","FINISHED",3,0,nil,true,false) == "FILLED")
        precondition(workingDisplay("REJECTED","FINISHED",3,3,nil,true,true) == "REJECTED")
        precondition(workingDisplay(nil,"FINISHED",3,3,nil,true,nil) == nil)
        let intent = TradeQuotePolicy.PendingIntent(id: "abc", account: "user-a", symbol: "CZCE.SR701",
            direction: "BUY", offset: "OPEN", quantity: 2, price: 5000.5)
        let stored = try! JSONEncoder().encode(intent)
        let recovered = try! JSONDecoder().decode(TradeQuotePolicy.PendingIntent.self, from: stored)
        precondition(recovered == intent)
        precondition((try? JSONDecoder().decode(TradeQuotePolicy.PendingIntent.self, from: Data("abc".utf8))) == nil)
        func matches(_ account: String = "user-a", _ id: String = "abc", _ symbol: String = "CZCE.SR701",
                     _ direction: String = "BUY", _ offset: String = "OPEN", _ quantity: Int = 2,
                     _ price: Double? = 5000.5) -> Bool {
            recovered.matches(account: account, id: id, symbol: symbol, direction: direction,
                              offset: offset, quantity: quantity, price: price)
        }
        precondition(matches())
        precondition(!matches("user-b"))
        precondition(!matches("user-a", "other"))
        precondition(!matches("user-a", "abc", "CZCE.SR705"))
        precondition(!matches("user-a", "abc", "CZCE.SR701", "SELL"))
        precondition(!matches("user-a", "abc", "CZCE.SR701", "BUY", "CLOSE"))
        precondition(!matches("user-a", "abc", "CZCE.SR701", "BUY", "OPEN", 3))
        precondition(!matches("user-a", "abc", "CZCE.SR701", "BUY", "OPEN", 2, 5001))
        precondition(!matches("user-a", "abc", "CZCE.SR701", "BUY", "OPEN", 2, nil))
        func ack(_ status: String, _ display: String?, _ left: Int, _ exchange: String?,
                 _ online: Bool?, _ dead: Bool?, _ error: Bool?) -> Bool {
            TradeQuotePolicy.PendingIntent.hasAcknowledgement(status: status, display: display,
                quantity: 2, remaining: left, exchangeID: exchange, isOnline: online,
                isDead: dead, isError: error)
        }
        precondition(!ack("ALIVE", "ALIVE", 2, nil, nil, nil, nil))
        precondition(!ack("ALIVE", "ALIVE", 2, "", false, false, false))
        precondition(ack("ALIVE", "ALIVE", 2, nil, true, false, false))
        precondition(ack("ALIVE", "ALIVE", 2, "exchange", nil, nil, nil))
        precondition(!ack("ALIVE", "ALIVE", 3, "exchange", true, false, false))
        precondition(!ack("UNKNOWN", "UNKNOWN", 2, "exchange", true, false, false))
        precondition(ack("FINISHED", "FILLED", 0, nil, nil, true, false))
        precondition(ack("FINISHED", "REJECTED", 2, nil, nil, true, true))
        precondition(!ack("FINISHED", "REJECTED", 2, nil, nil, true, nil))
        precondition(!ack("FINISHED", "FINISHED", 2, nil, nil, true, nil))
        // Multi-intent protection migration, account isolation and per-ID removal.
        let idA = String(repeating: "a", count: 32)
        let idB = String(repeating: "b", count: 32)
        let idC = String(repeating: "c", count: 32)
        let first = TradeQuotePolicy.PendingIntent(id: idA, account: "user-a", symbol: "CZCE.SR701",
            direction: "BUY", offset: "OPEN", quantity: 2, price: 5000.5)
        let second = TradeQuotePolicy.PendingIntent(id: idB, account: "user-a", symbol: "CZCE.SR705",
            direction: "SELL", offset: "OPEN", quantity: 3, price: 5100)
        let other = TradeQuotePolicy.PendingIntent(id: idC, account: "user-b", symbol: "CZCE.SR701",
            direction: "BUY", offset: "OPEN", quantity: 1, price: 5001)
        let single = String(data: try! JSONEncoder().encode(first), encoding: .utf8)!
        var book = TradeQuotePolicy.PendingBook.restore(single)!
        precondition(book.records == [first])
        precondition(book.append(second))
        precondition(book.append(other))
        precondition(!book.append(first))
        precondition(book.firstID(account: "user-a") == idA)
        precondition(book.firstID(account: "user-b") == idC)
        let multi = String(data: try! JSONEncoder().encode(book), encoding: .utf8)!
        var restored = TradeQuotePolicy.PendingBook.restore(multi)!
        precondition(restored == book)
        precondition(!restored.remove(account: "user-b", id: idA, manuallyReviewed: true))
        precondition(restored.remove(account: "user-a", id: idB))
        precondition(restored.records == [first, other])
        precondition(!restored.remove(account: "user-a", id: idB, manuallyReviewed: true))
        precondition(restored.firstID(account: "user-a") == idA)
        precondition(restored.remove(account: "user-a", id: idA, manuallyReviewed: true))
        precondition(restored.firstID(account: "user-a") == nil)
        precondition(restored.contains(account: "user-b", id: idC))
        precondition(restored.remove(account: "user-b", id: idC))
        precondition(restored.isEmpty)
        var legacy = TradeQuotePolicy.PendingBook.restore(idA)!
        precondition(legacy.legacyID == idA && !legacy.isEmpty)
        precondition(!legacy.append(second))
        precondition(!legacy.remove(account: "user-a", id: idA))
        precondition(legacy.remove(account: "user-a", id: idA, manuallyReviewed: true))
        precondition(legacy.isEmpty)
        precondition(TradeQuotePolicy.PendingBook.restore(nil)!.isEmpty)
        precondition(TradeQuotePolicy.PendingBook.restore("corrupt") == nil)
        precondition(TradeQuotePolicy.PendingBook.restore("{\"version\":2,\"records\":[]}") == nil)
        print("Trade quote policy passed")
    }
}
