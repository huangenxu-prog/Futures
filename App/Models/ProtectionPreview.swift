import Foundation

struct ProtectionPreview {
    enum Side: Equatable { case long, short }
    let trigger: Decimal
    let limit: Decimal
    let estimatedPnL: Decimal
    let concessionClipped: Bool

    static func parse(_ text: String) -> Decimal? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.range(of: "^[0-9]{1,9}(\\.[0-9]{1,8})?$", options: .regularExpression) != nil,
              let value = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")),
              value > 0 else { return nil }
        return value
    }

    private static func tickAligned(_ value: Decimal, tick: Decimal) -> Bool {
        guard value > 0, tick > 0 else { return false }
        let ratio = value / tick
        var input = ratio
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, 0, .plain)
        return rounded * tick == value
    }

    static func make(side: Side, isStop: Bool, concedeOneTick: Bool, trigger: Decimal,
                     cost: Decimal, lots: Int, tick: Decimal, multiplier: Decimal,
                     lower: Decimal?, upper: Decimal?) -> Self? {
        guard cost > 0, (1...10_000).contains(lots), multiplier > 0,
              tickAligned(trigger, tick: tick) else { return nil }
        var price = trigger
        var clipped = false
        if isStop && concedeOneTick {
            guard let lower, let upper, tickAligned(lower, tick: tick), tickAligned(upper, tick: tick),
                  lower <= trigger, trigger <= upper else { return nil }
            let proposed = side == .long ? trigger - tick : trigger + tick
            price = min(upper, max(lower, proposed))
            clipped = price != proposed
        } else if let lower, let upper, (trigger < lower || trigger > upper || upper < lower) {
            return nil
        }
        let points = side == .long ? price - cost : cost - price
        return .init(trigger: trigger, limit: price, estimatedPnL: points * Decimal(lots) * multiplier,
                     concessionClipped: clipped)
    }
}
