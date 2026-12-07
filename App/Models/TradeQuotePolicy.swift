import Foundation

// Transport and display-cache ordering only. Trading business rules live on the gateway.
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
    // Shared account polling is bounded; explicit post-command reconciliation
    // must bypass the ordinary poll gate and invalidate earlier responses.
    static func shouldPoll(afterMutation: Bool, mutating: Bool, inFlight: Bool,
                           lastStarted: TimeInterval?, now: TimeInterval, minimumInterval: TimeInterval = 0.8) -> Bool {
        if afterMutation { return true }
        guard !mutating, !inFlight else { return false }
        guard let lastStarted else { return true }
        return now - lastStarted >= minimumInterval
    }

    // Receipt time is used only for display-cache reuse, never market freshness.
    static func isRecentCache(received: Date?, now: Date, maxAge: TimeInterval) -> Bool {
        guard let received else { return false }
        let age = now.timeIntervalSince(received)
        return age >= 0 && age < maxAge
    }

}
