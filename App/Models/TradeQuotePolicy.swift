import Foundation

// TqSdk sends exchange-local China time, optionally with nanoseconds.
enum TradeQuotePolicy {
    struct Stamp: Comparable {
        let key: String
        let date: Date
        static func < (lhs: Stamp, rhs: Stamp) -> Bool { lhs.key < rhs.key }
        static func == (lhs: Stamp, rhs: Stamp) -> Bool { lhs.key == rhs.key }
    }
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.isLenient = false
        return f
    }()
    static func stamp(_ raw: String?) -> Stamp? {
        guard let raw, raw.count >= 19 else { return nil }
        let base = String(raw.prefix(19))
        guard let seconds = formatter.date(from: base), formatter.string(from: seconds) == base else { return nil }
        let suffix = String(raw.dropFirst(19))
        var fraction = ""
        if !suffix.isEmpty {
            guard suffix.first == "." else { return nil }
            fraction = String(suffix.dropFirst())
            guard (1...9).contains(fraction.count), fraction.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        }
        let nanos = fraction + String(repeating: "0", count: 9 - fraction.count)
        guard let n = Int(nanos) else { return nil }
        return Stamp(key: base + "." + nanos, date: seconds.addingTimeInterval(Double(n) / 1_000_000_000))
    }
    static func accepts(_ incoming: Stamp?, over current: Stamp?, allowEqual: Bool) -> Bool {
        guard let current else { return true }
        guard let incoming else { return false }
        return incoming > current || (allowEqual && incoming == current)
    }
    // Nominal premium, excluding fees and seller margin. Reject overflow.
    static func premium(price: Double?, multiplier: Double?, quantity: Int) -> Double? {
        guard let price, let multiplier, price.isFinite, multiplier.isFinite,
              price > 0, multiplier > 0, quantity > 0 else { return nil }
        let amount = price * multiplier * Double(quantity)
        return amount.isFinite && amount > 0 ? amount : nil
    }
    static func totalCloseCapacity(held: Int, frozen: Int) -> Int? {
        guard held >= 0, frozen >= 0 else { return nil }
        return max(0, held - frozen)
    }
    static func closeCapacity(total: Int?, requiresSplit: Bool, splitSupported: Bool, bucket: Int?) -> Int? {
        guard let total, total >= 0 else { return nil }
        if !requiresSplit || !splitSupported { return total }
        guard let bucket, bucket >= 0 else { return nil }
        return min(total, bucket)
    }
    // Do not present a subtotal as the complete money total.
    static func completeMoneyTotal(_ values: [Double?]) -> Double? {
        guard !values.isEmpty else { return nil }
        var total = 0.0
        for value in values {
            guard let value, value.isFinite else { return nil }
            total += value
            guard total.isFinite else { return nil }
        }
        return total
    }
    // Shared account polling is bounded; explicit post-command reconciliation
    // must bypass the ordinary poll gate and invalidate earlier responses.
    static func shouldPoll(afterMutation: Bool, mutating: Bool, inFlight: Bool,
                           lastStarted: TimeInterval?, now: TimeInterval) -> Bool {
        if afterMutation { return true }
        guard !mutating, !inFlight else { return false }
        guard let lastStarted else { return true }
        return now - lastStarted >= 2.5
    }

    // Receipt time is used only for display-cache reuse, never market freshness.
    static func isRecentCache(received: Date?, now: Date, maxAge: TimeInterval) -> Bool {
        guard let received else { return false }
        let age = now.timeIntervalSince(received)
        return age >= 0 && age < maxAge
    }

    // Server-reported snapshot age plus total elapsed time since request start
    // conservatively bounds age. Missing source age fails closed.
    // Neither establishes broker connectivity.
    static func accountSnapshotUsable(serverAgeMS: Int?, requestStarted: TimeInterval?, now: TimeInterval) -> Bool {
        guard let requestStarted, requestStarted.isFinite, now.isFinite else { return false }
        let elapsed = now - requestStarted
        guard elapsed >= 0, let serverAgeMS, serverAgeMS >= 0 else {
            // A missing server age is not a verified snapshot age.
            return false
        }
        return elapsed + Double(serverAgeMS) / 1000 <= 5
    }

    static func confirmedOrder(status: String, state: String?, quantity: Int, remaining: Int,
                               exchangeID: String?, isDead: Bool? = nil, isError: Bool? = nil) -> Bool {
        guard quantity > 0, remaining >= 0, remaining <= quantity else { return false }
        let acknowledged = !(exchangeID ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let terminal = status == "FINISHED" || isDead == true
        let open = status == "ALIVE" && !terminal && isError != true
        switch state {
        case "ALIVE": return open && remaining == quantity && acknowledged
        case "PARTIAL": return open && remaining > 0 && remaining < quantity && acknowledged
        case "FILLED": return terminal && remaining == 0
        case "REJECTED": return terminal && remaining == quantity && isError != false
        case "CANCELED": return terminal && remaining == quantity && isError != true && acknowledged
        case "PARTIAL_CANCELED": return terminal && remaining > 0 && remaining < quantity && isError != true && acknowledged
        default: return false
        }
    }
    static func isFresh(_ stamp: Stamp?, now: Date = Date()) -> Bool {
        guard let stamp else { return false }
        let age = now.timeIntervalSince(stamp.date)
        return age >= 0 && age < 60
    }
}
