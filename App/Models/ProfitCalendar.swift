import Foundation

struct ProfitCalendarResponse: Decodable {
    static let closeBasis = "futures_close_fill_open_cost_v1"
    struct Day: Decodable, Identifiable {
        var id: String { trading_day }
        let trading_day: String
        let net_cents: Int64
        let observed_at: Int64
        let settled: Bool
        var known_count: Int? = nil
        var missing_count: Int? = nil
        var fee_missing_count: Int? = nil
        var hasAmount: Bool { (known_count ?? 1) > 0 }
        var closeNote: String {
            var notes: [String] = []
            if (missing_count ?? 0) > 0 { notes.append("部分成本缺失") }
            if (fee_missing_count ?? 0) > 0 { notes.append("部分手续费未扣") }
            return hasAmount ? notes.joined(separator: " · ") : "成本缺失"
        }
    }
    let year: Int
    let basis: String
    let records: [Day]
    struct TradingDay: Decodable {
        let date: String
        let trading: Bool
    }
    struct CloseFill: Decodable, Identifiable {
        let id: String
        let symbol: String
        let side: String
        let quantity: Int
        let time: Int64
        let open_cost: String?
        let close_price: Double?
        let gross_cents: Int64?
        let fee_cents: Int64?
        let net_cents: Int64?
    }
    var detail_day: String? = nil
    var details: [CloseFill]? = nil
    var details_truncated: Bool? = nil
    var trading_days: [TradingDay]? = nil

    func isTradingDay(_ key: String) -> Bool? {
        trading_days?.first(where: { $0.date == key })?.trading
    }

    func isValid(for expectedYear: Int) -> Bool {
        guard year == expectedYear, basis == Self.closeBasis,
              records.count <= 366, Set(records.map(\.id)).count == records.count else { return false }
        let prefix = String(format: "%04d-", year)
        return records.allSatisfy { row in
            row.trading_day.hasPrefix(prefix) && row.trading_day.count == 10 &&
            row.observed_at > 0 && row.net_cents >= -1_000_000_000_000 &&
            row.net_cents <= 1_000_000_000_000
        }
    }
}

struct ProfitCalendarTotals {
    let profit: Int64
    let loss: Int64
    let wins: Int
    let losses: Int
    let flat: Int
    let provisional: Int
    var net: Int64 { profit + loss }
    var recordedCount: Int { wins + losses + flat }
    var settledCount: Int { recordedCount - provisional }

    init(_ records: [ProfitCalendarResponse.Day]) {
        // This is the recorded snapshot total, not a broker settlement statement.
        profit = records.reduce(0) { $0 + max(0, $1.net_cents) }
        loss = records.reduce(0) { $0 + min(0, $1.net_cents) }
        wins = records.filter { $0.net_cents > 0 }.count
        losses = records.filter { $0.net_cents < 0 }.count
        flat = records.filter { $0.net_cents == 0 }.count
        provisional = records.filter { !$0.settled }.count
    }

    static func amount(_ cents: Int64) -> String {
        let amount = Decimal(cents) / 100
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return (cents > 0 ? "+" : "") + (f.string(from: NSDecimalNumber(decimal: amount)) ?? "—")
    }
}
