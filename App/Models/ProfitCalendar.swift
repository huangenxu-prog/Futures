import Foundation

struct ProfitCalendarResponse: Decodable {
    struct Day: Decodable, Identifiable {
        var id: String { trading_day }
        let trading_day: String
        let net_cents: Int64
        let observed_at: Int64
        let settled: Bool
    }
    let year: Int
    let basis: String
    let records: [Day]
    struct TradingDay: Decodable {
        let date: String
        let trading: Bool
    }
    var trading_days: [TradingDay]? = nil

    func isTradingDay(_ key: String) -> Bool? {
        trading_days?.first(where: { $0.date == key })?.trading
    }

    func isValid(for expectedYear: Int) -> Bool {
        guard year == expectedYear, basis == "futures_mtm_net_commission_v1",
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
