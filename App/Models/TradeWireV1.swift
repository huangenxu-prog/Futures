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
    // Gateway lifecycle evidence only. Never used to authorize an order.
    struct PreopenLogin: Decodable, Equatable {
        let scheduled_at: String
        let state: String
        var displayText: String {
            switch state {
            case "sdk_initialized": return "SDK已重新初始化"
            case "skipped_unfinished": return "未重登：仍有未结束或待确认委托，请核对快期"
            case "orders_unavailable": return "未重登：委托状态未确认，请核对快期"
            case "calendar_unavailable": return "未重登：交易日历未确认"
            case "skipped_late": return "未重登：已错过开盘前窗口"
            case "failed": return "重登失败，请手动重新登录"
            default: return "重登结果待确认"
            }
        }
        var needsAttention: Bool { state != "sdk_initialized" }
    }
    let preopen_login: PreopenLogin?
    let sdk_initialized_at: String?
    let front_last_notice: String?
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
    // [SDK原生/官方] 3.10.6 connect.py emits 2019112902 on reconnect;
    // td_* identifies the trade connection. The existing SDK snapshot is
    // the only order authority. Owner 2026-12-18: a display-only reminder
    // when unresolved orders remain, never an automatic trading action.
    // https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/connect.py#L199-L225
    var tradeReconnectNotice: String? {
        guard sdk_notifications?.contains(where: { $0.code == 2019112902 && $0.conn_id?.hasPrefix("td_") == true }) == true,
              let snapshot,
              snapshot.working_orders.contains(where: { !$0.terminal && $0.potentiallyOpen && $0.state_text == "待确认" }) else { return nil }
        return "交易连接已恢复，仍有待确认委托，请核对快期"
    }
    // Owner 2026-12-28: show the two native trade-session notices confirmed
    // by the live SDK log. These are display only, not an order/login state.
    // -20003 can have no order_id or conn_id; do not infer an order terminal.
    // 320 can be INFO and must not be suppressed by routine-log filtering.
    var tradeSessionNotice: String? {
        let messages = (sdk_notifications ?? []).compactMap { notification -> String? in
            guard notification.code == -20003 || notification.code == 320,
                  let content = notification.content,
                  !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return content
        }
        return messages.isEmpty ? nil : messages.joined(separator: "\n")
    }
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


// SDK operational diagnostics are not trade feedback.
struct SDKNotification: Decodable {
    let content: String?
    let level: String?
    let code: Int?
    let conn_id: String?

    init(content: String?, level: String?, code: Int? = nil, conn_id: String? = nil) {
        self.content = content; self.level = level
        self.code = code; self.conn_id = conn_id
    }

    var userFacingContent: String? {
        guard let text = content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        // Suppress routine success messages regardless of endpoint or level.
        if text == "登录成功" ||
            ((text.hasPrefix("与") || text.hasPrefix("已与")) && text.contains("://") &&
             text.hasSuffix("的网络连接已建立")) { return nil }
        let severity = level?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let severity, ["TRACE", "DEBUG", "INFO"].contains(severity) { return nil }
        // Unknown levels remain visible rather than silently losing a warning.
        return text
    }
}

// Display-only session boundary, based on the existing SDK trading calendar.
// The wire currently has no CTP TradingDay. Never use this to authorize
// orders, cancel them, reset P&L, or remove any stored records.
enum TradeRecordWindow {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return c
    }
    static func key(_ date: Date) -> String {
        let c = calendar
        let p = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }
    static func years(at now: Date) -> [Int] {
        let c = calendar
        return Array(Set([-10, 0, 3].compactMap { offset in
            c.date(byAdding: .day, value: offset, to: now).map { c.component(.year, from: $0) }
        })).sorted()
    }
    private static func weekday(from day: Date, direction: Int) -> Date? {
        let c = calendar
        var date = day
        for _ in 0..<3 {
            guard let next = c.date(byAdding: .day, value: direction, to: date) else { return nil }
            date = next
            if !c.isDateInWeekend(date) { return date }
        }
        return nil
    }
    private static func evening(_ day: Date) -> Date? {
        calendar.date(bySettingHour: 20, minute: 55, second: 0, of: day)
    }
    static func start(at now: Date, tradingDays: [String: Bool]) -> Date? {
        let c = calendar
        let today = c.startOfDay(for: now)
        var recent: Date?
        for offset in 0...10 {
            guard let day = c.date(byAdding: .day, value: -offset, to: today),
                  let trading = tradingDays[key(day)] else { return nil }
            if trading { recent = day; break }
        }
        guard let day = recent, let next = weekday(from: day, direction: 1),
              let nextTrades = tradingDays[key(next)], let night = evening(day) else { return nil }
        // Friday evening belongs to Monday only if Monday actually trades.
        // A holiday before the next weekday suppresses the evening session.
        if nextTrades && now >= night { return night }
        guard let previous = weekday(from: day, direction: -1),
              let previousTrades = tradingDays[key(previous)] else { return nil }
        if previousTrades { return evening(previous) }
        // First trading day after a holiday starts without a preceding night.
        return day
    }
    static func includes(_ timestamp: Int64?, since start: Date?) -> Bool {
        // No calendar / invalid timestamp: retain the row instead of hiding it.
        guard let start, let timestamp, timestamp > 0 else { return true }
        return timestamp / 1_000_000_000 >= Int64(start.timeIntervalSince1970)
    }
}
