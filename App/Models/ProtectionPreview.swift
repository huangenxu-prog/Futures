import Foundation

struct ProtectionStatus: Decodable, Identifiable {
    let id: String
    let state: String
    let filled: Int?
    let quantity: Int?
    var canDisarm: Bool { state == "armed" || state == "paused_session_changed" }
    var unresolved: Bool { !["filled", "cancelled", "rejected", "disarmed"].contains(state) }
    var label: String {
        switch state {
        case "armed": "待触发"
        case "paused_session_changed": "会话已变更，条件暂停"
        case "awaiting_broker": "已触发，等待柜台回报"
        case "working": "委托已挂，未成交"
        case "partially_filled": "部分成交，余量沿用原单"
        case "filled": "已全部成交"
        case "cancelled": "委托已撤"
        case "rejected": "委托被拒"
        case "disarmed": "条件已停用"
        case "not_sent_session_changed": "账户会话变化，未发单"
        default: "状态待核实，不会自动重发"
        }
    }
}

struct ProtectionCapability: Decodable {
    let available: Bool
    let mode: String
    var enabled: Bool { available && mode == "one_shot_fixed_limit_v1" }
}

struct ProtectionCurrent: Decodable { let rule: ProtectionStatus? }

struct ProtectionArmRequest: Encodable {
    let symbol: String
    let side: String
    let lots: Int
    let offset: String
    let stop: String?
    let target: String?
    let stop_one_tick: Bool
    let confirmed: Bool
}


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
