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
    // A user-confirmed close belongs to an exact contract, not the current UI selection.
    // This is command identity validation, not a position or tradability rule.
    static func matchesConfirmedContract(confirmed: String?, selected: String?) -> Bool {
        guard let confirmed, !confirmed.isEmpty else { return false }
        return confirmed == selected
    }
    // SDK ALIVE is not proof that the exchange accepted the order.
    // False or missing is_online is not a rejection. This is presentation
    // only: never use it to gate order or cancel commands.
    static func confirmedWorkingDisplay(display: String?, status: String, quantity: Int,
                                        remaining: Int, isOnline: Bool?, isDead: Bool?, isError: Bool?) -> String? {
        guard display == "ALIVE" else { return display }
        guard status == "ALIVE", quantity > 0, remaining == quantity,
              isOnline == true, isDead != true, isError != true else { return "UNKNOWN" }
        return display
    }
    // Nominal premium, excluding fees and seller margin. Reject overflow.
    static func premium(price: Double?, multiplier: Double?, quantity: Int) -> Double? {
        guard let price, let multiplier, price.isFinite, multiplier.isFinite,
              price > 0, multiplier > 0, quantity > 0 else { return nil }
        let amount = price * multiplier * Double(quantity)
        return amount.isFinite && amount > 0 ? amount : nil
    }
    // Fresh one-lot account preview, excluding fees and offsets.
    static func openingMargin(perLot: Double?, quantity: Int, serverAgeMS: Int?,
                              requestStarted: TimeInterval?, now: TimeInterval) -> Double? {
        guard let perLot, perLot.isFinite, perLot > 0, quantity > 0,
              let serverAgeMS, serverAgeMS >= 0, let requestStarted,
              requestStarted.isFinite, now.isFinite, now >= requestStarted,
              Double(serverAgeMS) / 1000 + now - requestStarted < 20 else { return nil }
        let total = perLot * Double(quantity)
        return total.isFinite && total > 0 ? total : nil
    }
    // Indicative nominal single-order capacity, not an exchange-authoritative
    // max. Missing fees, hedge discounts and remaining daily quota are unknown.
    static func referenceOpeningCapacity(available: Double?, perLot: Double?,
                                         perLotFee: Double?, maximum: Int?,
                                         minimum: Int?, dailyLimit: Int?) -> Int? {
        guard let available, available.isFinite, let perLot, perLot.isFinite,
              perLot > 0 else { return nil }
        let fee = perLotFee.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? 0
        let cost = perLot + fee
        guard cost.isFinite, cost > 0 else { return nil }
        var lots = min(Double(Int32.max), floor(max(0, available) / cost))
        if let maximum, maximum > 0 { lots = min(lots, Double(maximum)) }
        if let dailyLimit, dailyLimit > 0 { lots = min(lots, Double(dailyLimit)) }
        if let minimum, minimum > 0, lots < Double(minimum) { return 0 }
        return Int(lots)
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

    // Server-reported snapshot age plus total elapsed time since request start
    // conservatively bounds age. Missing source age is unknown (display only).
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

    // UI classification only: never refresh a timestamp or grant trading
    // permission. Require an observed close near a known DCE/CZCE boundary.
    // Unknown exchanges, holidays and missing/future timestamps stay unknown.
    static func isNormalSessionPause(_ stamp: Stamp?, symbol: String, now: Date = Date()) -> Bool {
        guard let stamp, stamp.date <= now,
              symbol.hasPrefix("CZCE.") || symbol.hasPrefix("DCE.") else { return false }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let day = cal.startOfDay(for: stamp.date)
        let weekday = cal.component(.weekday, from: day)
        guard (2...6).contains(weekday) else { return false }
        for (end, next) in [(615,630), (690,810), (900,1260), (1380,1980)] {
            guard let close = cal.date(byAdding: .minute, value: end, to: day),
                  var reopen = cal.date(byAdding: .minute, value: next, to: day) else { continue }
            if end == 1380 && weekday == 6 {
                guard let monday = cal.date(byAdding: .day, value: 2, to: reopen) else { continue }
                reopen = monday
            }
            if stamp.date >= close.addingTimeInterval(-120), stamp.date <= close,
               now >= close, now < reopen { return true }
        }
        return false
    }

    // Ticket presentation only. The first selected-contract request may be
    // pending even when a display-only cached quote is present.
    static func ticketWarning(completed: Bool, failed: Bool, timestampKnown: Bool,
                              currentOrPaused: Bool, metadataReady: Bool) -> String? {
        guard completed else { return nil }
        if failed { return "报价查询失败" }
        if !timestampKnown { return "报价时间未知，请核对价格" }
        if !currentOrPaused { return "报价陈旧或时间异常" }
        if !metadataReady { return "合约参数不完整" }
        return nil
    }

    static func isFresh(_ stamp: Stamp?, now: Date = Date()) -> Bool {
        guard let stamp else { return false }
        let age = now.timeIntervalSince(stamp.date)
        return age >= 0 && age < 60
    }
}
