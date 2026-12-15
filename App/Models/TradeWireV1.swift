import Foundation

// Server-authoritative immutable wire contract. No financial calculations.
struct CloudSnapshot: Decodable {
    struct Account: Decodable {
        let balance: Double?
        let available: Double?
        let margin: Double?
        let float_profit: Double?
        let close_profit: Double?
        let position_profit: Double?
        let commission, market_value, risk_ratio, frozen_margin, frozen_commission, premium: Double?
        let risk_text: String
    }
    struct Position: Decodable, Identifiable {
        let symbol: String
        let long: Int
        let short: Int
        let float_profit: Double?
        let open_price_long, open_price_short, float_profit_long, float_profit_short: Double?
        let frozen_long, frozen_short: Int?
        let split_close_capacity_supported: Bool?
        let close_long_today, close_long_his, close_short_today, close_short_his: Int?
        let margin_long, margin_short, market_value_long, market_value_short: Double?
        let closable_long, closable_short: Int?
        let default_quantity_long, default_quantity_short: Int
        let profit_long_display, profit_short_display: Double?
        var id: String { symbol }
    }
    let account: Account
    struct Order: Decodable, Identifiable {
        let id: String
        let symbol: String
        let direction: String
        let offset: String
        let price: Double?
        let quantity: Int
        let remaining: Int
        let status: String
        let message: String
        let time_ns: Int64?
        let display_state: String?
        let trade_price: Double?
        let exchange_order_id: String?
        let is_dead, is_online, is_error: Bool?
        let terminal: Bool
        let potentiallyOpen: Bool
        let state_text: String
        let action_text: String
        let filled_quantity: Int?
        let canceled_quantity: Int?
        let rejection_reason: String?
        let feedback_key: String
        let feedback_text: String
        let feedback_notice: Bool
        var stateText: String { state_text }
    }
    struct Fill: Decodable, Identifiable {
        let id: String
        let symbol: String
        let direction: String
        let offset: String
        let price: Double?
        let quantity: Int
        let time_ns: Int64
        let commission: Double?
        let action_text: String
    }
    struct Totals: Decodable {
        let lots: Int
        let closable: Int?
        let profit: Double?
    }
    let protocol_version: Int
    let snapshot_ready: Bool
    let position_totals: Totals
    let working_orders: [Order]
    let fill_total: Int?
    let held_symbols: [String]
    // Optional for older gateways. Only SDK-provided instrument identity.
    struct InstrumentMetadata: Decodable {
        let ins_class: String
        let underlying: String?
        let side: String?
        let strike: Double?
        var isOption: Bool { ins_class == "OPTION" || ins_class == "FUTURE_OPTION" }
    }
    let instrument_metadata: [String: InstrumentMetadata]?
    let positions: [Position]

    // Display only: the SDK's mark-to-market holding P&L is distinct
    // from open-cost float_profit. Legacy snapshots can establish zero
    // only when the authoritative position list is empty.
    var displayPositionProfit: Double? {
        guard snapshot_ready else { return nil }
        if let p = account.position_profit, p.isFinite { return p }
        return positions.isEmpty ? 0 : nil
    }
    var displayDailyProfit: Double? {
        guard let holding = displayPositionProfit,
              let closed = account.close_profit, closed.isFinite,
              let fee = account.commission, fee.isFinite else { return nil }
        let total = closed + holding - fee
        return total.isFinite ? total : nil
    }
    let orders: [Order]?
    let fills: [Fill]?
    let simulation_orders: Bool?
    let trade_mode: String?
    let order_submission_enabled: Bool?
    let maintenance: Bool?
    let direct_open_supported: Bool?
    let direct_close_supported: Bool?
    let order_feedback_supported: Bool?
    let snapshot_age_ms: Int?
    var supportsV1: Bool {
        protocol_version == TradeWireV1.version && trade_mode == "live" && simulation_orders == false && order_submission_enabled != nil
    }
}
struct CloudTicket: Decodable {
    struct Action: Decodable {
        let title: String
        let price: Double?
        let enabled: Bool
    }
    let symbol: String
    let buy, sell, close_long, close_short: Action
    let close_sides: [String]
    let preferred_close_side: String?
    let buy_capacity_text, sell_capacity_text: String
    let quote_warning: String?
    var trade_status: String? = nil
    var trading_time: [String:[[String]]]? = nil
    let notices: [String]
    let limit_notices: [String]
    let can_step_price: Bool
    let quote_change: Double?
    let quote_change_text: String
    // Authoritative display-only estimates from the gateway. Old gateways
    // may omit the fields; display unavailable instead of recalculating.
    struct FuturesFunding: Decodable {
        let margin, capacity, total: String
    }
    struct OptionFunding: Decodable {
        let premium, sellReference: String
    }
    let futures_funding: FuturesFunding?
    let option_funding: OptionFunding?
}
struct CloudDraft: Decodable {
    struct CloseType: Decodable, Identifiable {
        let key, title: String
        var id: String { key }
    }
    let id, order_id, symbol, price_text, action_text: String
    let can_confirm: Bool
    let notices: [String]
    let close_types: [CloseType]
    let close_type: String?
}
struct CloudReply: Decodable {
    let session_error: String?
    let token: String?
    let snapshot: CloudSnapshot?
    let order_feedback: [CloudSnapshot.Order]?
    var sdk_notifications: [SDKNotification]? = nil
    let ticket: CloudTicket?
    let draft: CloudDraft?
    let limit_price: String?
    let message: String?
}
// Store all credentials as one Keychain record. Session tokens are memory-only.
struct TradeSavedLogin: Codable, Equatable {
    let key, username, password, brokerAccount, brokerPassword: String
    var manuallyLoggedOut: Bool = false
    var complete: Bool {
        !key.isEmpty && !username.isEmpty && !password.isEmpty && !brokerAccount.isEmpty && !brokerPassword.isEmpty
    }
}

// In-memory feedback ownership, not authentication or order authority.
struct TradeFeedbackScope: Equatable {
    let endpoint: URL
    let username: String
    let brokerAccount: String

    init(endpoint: URL, record: TradeSavedLogin) {
        self.endpoint = endpoint
        username = record.username
        brokerAccount = record.brokerAccount
    }
}

/// Tracks user-initiated actions by server order ID. Does not submit orders.
struct TradeFeedbackTracker {
    private var orders: Set<String> = []
    private var feedbackKeys: [String: String] = [:]
    private var cancellations: Set<String> = []

    mutating func trackOrder(_ id: String) {
        if orders.insert(id).inserted { feedbackKeys.removeValue(forKey: id) }
    }

    mutating func trackCancel(_ id: String) { cancellations.insert(id) }

    func waitingForOrderFeedback(_ id: String) -> Bool {
        orders.contains(id) && feedbackKeys[id] == nil
    }

    func waitingForCancel(_ id: String) -> Bool { cancellations.contains(id) }

    mutating func reconcile(_ rows: [CloudSnapshot.Order]) -> [CloudSnapshot.Order] {
        var updates: [CloudSnapshot.Order] = []
        for row in rows {
            let cancelFinished = row.terminal && cancellations.remove(row.id) != nil
            let orderChanged = orders.contains(row.id) && feedbackKeys[row.id] != row.feedback_key
            if orderChanged {
                if row.terminal {
                    orders.remove(row.id)
                    feedbackKeys.removeValue(forKey: row.id)
                } else {
                    feedbackKeys[row.id] = row.feedback_key
                }
            }
            if cancelFinished || orderChanged { updates.append(row) }
        }
        return updates
    }
}

// The exact price visible to the user is frozen at confirmation; no repricing.
struct ConfirmedOpenIntent {
    let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    let symbol: String
    let buy: Bool
    let quantity: Int
    let price: String
    let generation: UUID
    let offset: String
    static func splitClose(_ symbol: String) -> Bool { symbol.hasPrefix("SHFE.") || symbol.hasPrefix("INE.") }
    init?(symbol: String, buy: Bool, quantity: Int, price: Double, generation: UUID, offset: String = "OPEN") {
        guard !symbol.isEmpty, quantity > 0, price.isFinite, price > 0 else { return nil }
        guard ["OPEN","CLOSE","CLOSETODAY"].contains(offset), offset != "CLOSETODAY" || Self.splitClose(symbol) else { return nil }
        self.symbol = symbol; self.buy = buy; self.quantity = quantity; self.offset = offset
        self.price = String(price); self.generation = generation
    }
    var isClose: Bool { offset != "OPEN" }
    var closeType: String? { isClose && Self.splitClose(symbol) ? (offset == "CLOSETODAY" ? "today" : "his") : nil }
    var actionText: String {
        let label = offset == "OPEN" ? "开仓" : (closeType == "today" ? "平今" : (closeType == "his" ? "平昨" : "平仓"))
        return (buy ? "买入" : "卖出") + label + "，\(quantity)手"
    }
    var fields: [String:String] {
        var result = ["id": id, "symbol": symbol, "direction": buy ? "BUY" : "SELL",
                      "quantity": String(quantity), "price": price]
        if isClose { result["offset"] = offset }
        return result
    }
    func selectingCloseType(_ type: String?) -> ConfirmedOpenIntent? {
        guard isClose, let value = Double(price) else { return nil }
        if Self.splitClose(symbol) && type != "today" && type != "his" { return nil }
        return ConfirmedOpenIntent(symbol: symbol, buy: buy, quantity: quantity, price: value,
                                  generation: generation, offset: type == "today" ? "CLOSETODAY" : "CLOSE")
    }
    var legacyPrepare: [String:String] {
        TradeWireV1.prepare(TradeWireV1.ticket(symbol: symbol, priceMode: "limit", limitPrice: price,
            quantity: String(quantity), holdingSide: "", changeBasis: "settlement"),
            action: isClose ? (buy ? "close_short" : "close_long") : (buy ? "open_long" : "open_short"), closeType: closeType)
    }
    func matches(_ draft: CloudDraft) -> Bool {
        guard draft.symbol == symbol, draft.action_text == actionText, draft.can_confirm,
              draft.price_text.hasPrefix("限价("), draft.price_text.hasSuffix(")") else { return false }
        return (!isClose || draft.close_type == closeType) && Double(draft.price_text.dropFirst(3).dropLast()) == Double(price)
    }
}
// Manual repricing: use only the original identity and final SDK remainder.
extension CloudSnapshot.Order {
    func replacementIntent(after final: Self, price: Double, generation: UUID) -> ConfirmedOpenIntent? {
        guard status == "ALIVE", remaining > 0,
              id == final.id, symbol == final.symbol, direction == final.direction,
              offset == final.offset, quantity == final.quantity,
              direction == "BUY" || direction == "SELL",
              final.status == "FINISHED", final.is_dead == true, final.is_error == false,
              final.remaining > 0, final.remaining <= remaining, final.remaining <= quantity
        else { return nil }
        return ConfirmedOpenIntent(symbol: symbol, buy: direction == "BUY",
            quantity: final.remaining, price: price, generation: generation, offset: offset)
    }
}
enum TradeRoute: String {
    case login, logout, snapshot, ticket, prepare, confirm, cancel
    case priceStep = "price_step"
    case submitOpen = "submit_open"
    case submitClose = "submit_close"
    var isRead: Bool { self == .snapshot }
    var shortRequest: Bool {
        self == .snapshot || self == .ticket || self == .prepare || self == .priceStep
    }
}

enum TradeWireV1 {
    static let version = 1
    static func login(_ record: TradeSavedLogin) -> [String:String] {
        ["username": record.username, "password": record.password,
         "broker_account": record.brokerAccount, "broker_password": record.brokerPassword, "mode": "live"]
    }
    static func ticket(symbol: String, priceMode: String, limitPrice: String, quantity: String,
                       holdingSide: String, changeBasis: String) -> [String:String] {
        ["symbol": symbol, "price_mode": priceMode, "limit_price": limitPrice, "quantity": quantity,
         "holding_side": holdingSide, "change_basis": changeBasis]
    }
    static func prepare(_ input: [String:String], action: String, closeType: String?) -> [String:String] {
        var fields = input
        fields["action"] = action
        fields["close_type"] = closeType ?? ""
        return fields
    }
    static func step(_ input: [String:String], delta: Int) -> [String:String] {
        var fields = input
        fields["delta"] = String(delta)
        return fields
    }
    static func confirm(_ id: String) -> [String:String] { ["confirmation_id": id] }
    static func cancel(_ id: String) -> [String:String] { ["id": id] }
}


/// Retry only connection establishment/read streams, never order submission.
/// The first failure retries immediately; repeated short-lived connections
/// back off even if each connection managed to send one initial frame.
struct TradeReconnectBackoff {
    private var failures = 0
    private var started = 0.0
    private var received = false

    mutating func begin(now: Double = ProcessInfo.processInfo.systemUptime) {
        started = now
        received = false
    }

    mutating func delivered() { received = true }

    mutating func failureDelay(now: Double = ProcessInfo.processInfo.systemUptime) -> Double {
        if received && now - started >= 5 { failures = 0 }
        failures = min(failures + 1, 7)
        received = false
        if failures == 1 { return 0 }
        return min(8, 0.25 * pow(2, Double(failures - 2)))
    }
}


// [SDK原生/官方] TqSdk 3.10.6 Quote.trading_time.day/night.
// SDK status is authoritative. Estimated boundaries are display only.
struct SDKNotification: Decodable {
    let content: String?
}
struct TradingCountdownPlan {
    let title: String
    let target: Date

    static func make(status: String?, schedule: [String:[[String]]]?, days: [String:String],
                     now: Date, openingOnly: Bool) -> Self? {
        guard let schedule, let status,
              ["CONTINOUS","AUCTIONORDERING","NOTRADING"].contains(status),
              !openingOnly || status != "CONTINOUS" else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let fmt = DateFormatter()
        fmt.calendar = calendar; fmt.timeZone = calendar.timeZone
        fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.dateFormat = "yyyy-MM-dd"
        let today = calendar.startOfDay(for: now)
        func offset(_ day: Date, _ n: Int) -> Date? {
            calendar.date(byAdding: .day, value: n, to: day)
        }
        func state(_ date: Date) -> String? { days[fmt.string(from: date)] }
        func seconds(_ text: String) -> Int? {
            let p = text.split(separator: ":").compactMap { Int($0) }
            guard p.count == 3, (0...47).contains(p[0]), (0..<60).contains(p[1]),
                  (0..<60).contains(p[2]) else { return nil }
            return p[0]*3600+p[1]*60+p[2]
        }
        func intervals(_ rows: [[String]], at day: Date) -> [(Date,Date)] {
            rows.compactMap { row in
                guard row.count == 2, let start = seconds(row[0]), let end = seconds(row[1]),
                      end > start else { return nil }
                return (day.addingTimeInterval(Double(start)),day.addingTimeInterval(Double(end)))
            }
        }
        // The existing SDK holiday feed specifies daytime sessions.
        // Night sessions are estimates on regular consecutive trading days
        // and normal Friday weekends, not invented special holiday-eve sessions.
        func regularNight(_ date: Date) -> Bool {
            guard let next = offset(date,1), state(date) == "trading" else { return false }
            if state(next) == "trading" { return true }
            if calendar.component(.weekday,from:date) == 6,
               let sunday = offset(date,2), let monday = offset(date,3) {
                return state(next) == "weekend" && state(sunday) == "weekend" && state(monday) == "trading"
            }
            return false
        }
        var windows: [(Date,Date)] = []
        for key in days.keys.sorted() {
            guard let date = fmt.date(from:key), date >= (offset(today,-1) ?? today),
                  days[key] == "trading" else { continue }
            windows += intervals(schedule["day"] ?? [],at:date)
            if regularNight(date) { windows += intervals(schedule["night"] ?? [],at:date) }
            // Stop once both today's sessions and at least one later trading
            // day's sessions are available; no need to expand the whole month.
            if date > today { break }
        }
        windows.sort { $0.0 < $1.0 }
        if status == "CONTINOUS" {
            guard let active = windows.first(where: { $0.0 <= now && now < $0.1 }) else { return nil }
            return Self(title:"交易中 · 距本段结束",target:active.1)
        }
        // An estimated start already passed but SDK still says closed:
        // do not assume trading or jump to a later session.
        guard !windows.contains(where: { $0.0 <= now && now < $0.1 }),
              let next = windows.first(where: { $0.0 > now }) else { return nil }
        return Self(title:status == "AUCTIONORDERING" ? "集合竞价 · 预计开盘" : "预计开盘",target:next.0)
    }

    func label(at date: Date, compact: Bool) -> String? {
        let remaining = target.timeIntervalSince(date)
        guard remaining > 0 else { return nil }
        let n = Int(remaining.rounded(.up))
        let text = n >= 3600 ? String(format:"%02d:%02d:%02d",n/3600,n/60%60,n%60)
                             : String(format:"%02d:%02d",n/60,n%60)
        return (compact ? "预计 " : title + " ") + text
    }
}
