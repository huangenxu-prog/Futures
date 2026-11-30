import Foundation

// TqSdk sends exchange-local China time, optionally with nanoseconds.
enum TradeQuotePolicy {
    // Persist the user-confirmed identity, never credentials or a trade instruction
    // to be replayed. Exact equality mirrors the JSON request's Int/Double values.
    struct PendingIntent: Codable, Equatable {
        let id, account, symbol, direction, offset: String
        let quantity: Int
        let price: Double

        func matches(account: String, id: String, symbol: String, direction: String,
                     offset: String, quantity: Int, price: Double?) -> Bool {
            self.account == account && self.id == id && self.symbol == symbol &&
                self.direction == direction && self.offset == offset &&
                self.quantity == quantity && self.price == price
        }

        static func hasAcknowledgement(status: String, display: String?, quantity: Int,
                                       remaining: Int, exchangeID: String?, isOnline: Bool?,
                                       isDead: Bool?, isError: Bool?) -> Bool {
            guard quantity > 0, remaining >= 0, remaining <= quantity else { return false }
            let terminal = status == "FINISHED" || isDead == true
            guard terminal || status == "ALIVE" else { return false }
            if let exchangeID, !exchangeID.isEmpty { return true }
            if !terminal {
                return isOnline == true && isError != true && remaining > 0
            }
            return (display == "FILLED" && remaining == 0 && isError != true) ||
                (display == "REJECTED" && remaining == quantity && isError == true)
        }
    }
    // One endpoint-scoped atomic Keychain value; records remain isolated by account.
    // Legacy ID-only data cannot be attributed to an account automatically.
    struct PendingBook: Codable, Equatable {
        var version = 1
        private(set) var records: [PendingIntent] = []
        private(set) var legacyID: String?
        init() {}

        private static func validID(_ id: String) -> Bool {
            id.utf8.count == 32 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        private static func valid(_ intent: PendingIntent) -> Bool {
            validID(intent.id) && !intent.account.isEmpty && !intent.symbol.isEmpty && intent.price.isFinite
        }
        static func restore(_ raw: String?) -> PendingBook? {
            guard let raw else { return PendingBook() }
            let data = Data(raw.utf8)
            if let book = try? JSONDecoder().decode(PendingBook.self, from: data) {
                guard book.version == 1, book.records.allSatisfy(valid),
                      Set(book.records.map(\.id)).count == book.records.count,
                      book.legacyID == nil else { return nil }
                return book
            }
            if let intent = try? JSONDecoder().decode(PendingIntent.self, from: data), valid(intent) {
                var book = PendingBook()
                book.records = [intent]
                return book
            }
            if validID(raw) {
                var book = PendingBook()
                book.legacyID = raw
                return book
            }
            return nil // Unknown/corrupt format is not an empty book.
        }
        func forAccount(_ account: String) -> [PendingIntent] {
            records.filter { $0.account == account }
        }
        func firstID(account: String) -> String? {
            legacyID ?? forAccount(account).first?.id
        }
        func contains(account: String, id: String) -> Bool {
            records.contains { $0.account == account && $0.id == id }
        }
        mutating func append(_ intent: PendingIntent) -> Bool {
            guard legacyID == nil, Self.valid(intent),
                  !records.contains(where: { $0.id == intent.id }) else { return false }
            records.append(intent)
            return true
        }
        mutating func remove(account: String, id: String, manuallyReviewed: Bool = false) -> Bool {
            if legacyID == id, manuallyReviewed {
                legacyID = nil
                return true
            }
            guard let index = records.firstIndex(where: { $0.account == account && $0.id == id }) else { return false }
            records.remove(at: index)
            return true
        }
        var isEmpty: Bool { records.isEmpty && legacyID == nil }
    }
    static func acceptsRevision(_ incoming: Int?, previous: Int?) -> Bool {
        guard let previous else { return incoming.map { $0 >= 0 } ?? true }
        guard let incoming else { return false }
        return incoming >= previous
    }

    static func allCloseFillsPresent(_ fills: [(String, Int)], expected: Int) -> Bool {
        guard expected > 0 else { return false }
        var remaining = expected
        var seen = Set<String>()
        for (id, lots) in fills {
            guard !id.isEmpty, seen.insert(id).inserted, lots > 0, lots <= remaining else { return false }
            remaining -= lots
        }
        return remaining == 0
    }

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
        return now - lastStarted >= 0.8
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

    static func isFresh(_ stamp: Stamp?, now: Date = Date()) -> Bool {
        guard let stamp else { return false }
        let age = now.timeIntervalSince(stamp.date)
        return age >= 0 && age < 60
    }
}
