
import SwiftUI
import Foundation
import Security

private enum TradeKeychain {
    private static func query(_ address: String, kind: String = "gateway") -> [String: Any]? {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", let host = parts.host?.lowercased(),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        let scope = "https://" + host + ":" + String(parts.port ?? 443) + parts.path
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "com.huangenxu.futures.trade." + kind,
                kSecAttrAccount as String: scope,
                kSecAttrSynchronizable as String: false]
    }
    static func read(_ address: String, kind: String) -> (value: String?, readable: Bool) {
        guard var q = query(address, kind: kind) else { return (nil, false) }
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return (nil, true) }
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return (nil, false) }
        return (value, true)
    }
    static func load(_ address: String, kind: String = "gateway") -> String {
        read(address, kind: kind).value ?? ""
    }
    static func save(_ key: String, address: String, kind: String = "gateway") -> Bool {
        guard let q = query(address, kind: kind), !key.isEmpty else { return false }
        let attributes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = q
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
    static func remove(_ address: String, kind: String = "gateway") -> Bool {
        guard let q = query(address, kind: kind) else { return false }
        let status = SecItemDelete(q as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}


private struct CloudSnapshot: Decodable {
    struct Account: Decodable {
        let balance: Double?
        let available: Double?
        let margin: Double?
        let float_profit: Double?
        let close_profit: Double?
        let commission, market_value, risk_ratio, frozen_margin, frozen_commission, frozen_premium, premium: Double?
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
        var terminal: Bool { status == "FINISHED" || is_dead == true }
        var potentiallyOpen: Bool {
            status == "ALIVE" && !terminal && quantity > 0 && remaining > 0 && remaining <= quantity
        }
        var presentationState: String? {
            if display_state == "ALIVE", status == "ALIVE", !terminal, is_error != true,
               is_online != true, exchange_order_id?.isEmpty == false, remaining == quantity { return "ACCEPTED" }
            return TradeQuotePolicy.confirmedWorkingDisplay(display: display_state, status: status, quantity: quantity,
                remaining: remaining, isOnline: is_online, isDead: is_dead, isError: is_error)
        }
        var stateText: String {
            guard quantity > 0, remaining >= 0, remaining <= quantity else { return "数量异常" }
            switch presentationState {
            case "ACCEPTED": return "已受理"
            case "ALIVE": return "挂单"
            case "PARTIAL": return "部分成交"
            case "FILLED": return "已成"
            case "CANCELED": return "已撤"
            case "PARTIAL_CANCELED": return "部成部撤"
            case "REJECTED": return "废单"
            default: return terminal ? "结束待确认" : "待确认"
            }
        }
    }
    struct Fill: Decodable, Identifiable {
        let order_id: String?
        let id: String
        let symbol: String
        let direction: String
        let offset: String
        let price: Double?
        let quantity: Int
        let time_ns: Int64
        let calculated_close_profit: Double?
        let commission: Double?
    }
    let positions: [Position]
    let orders: [Order]?
    let fills: [Fill]?
    let simulation_orders: Bool?
    let trade_mode: String?
    let order_submission_enabled: Bool?
    let maintenance: Bool?
    let snapshot_age_ms: Int?
    let snapshot_revision: Int?
    let server_wait_ms: Int?
}
private struct CloudReply: Decodable {
    let token: String?
    let snapshot: CloudSnapshot?
}
private enum CloudTradeError: LocalizedError {
    case invalidURL, rejected, unavailable, expired, conflict
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "请输入有效的 HTTPS 交易网关地址"
        case .rejected: return "登录或授权失败，请检查快期账户及网关访问密钥"
        case .unavailable: return "交易网关或快期服务暂不可用"
        case .expired: return "会话已失效，请退出后重新登录"
        case .conflict: return "交易会话正在处理或关闭，请稍后重试"
        }
    }
}

@MainActor
private final class CloudTradeSession: ObservableObject {
    static let shared = CloudTradeSession()
    @Published private(set) var snapshot: CloudSnapshot?
    @Published private(set) var signedIn = false
    @Published private(set) var busy = false
    @Published private(set) var latencyMS: Int?
    @Published private(set) var error: String?
    private var token: String?
    private var expectedMode = "simulation"
    var isLive: Bool { expectedMode == "live_readonly" }
    var accountDisplayName: String { activeUsername.isEmpty ? "模拟账户" : activeUsername }
    private func accepts(_ data: CloudSnapshot, mode: String) -> Bool {
        if mode == "live_readonly" { return data.trade_mode == mode && data.simulation_orders == false && data.order_submission_enabled == false }
        return data.simulation_orders == true && (data.trade_mode == nil || data.trade_mode == mode)
    }
    private var accessKey = ""
    private var endpoint: URL?
    private var generation = UUID()
    private var refreshRequest: UUID?
    private var lastRevision: Int?
    var usesRevisionFeed: Bool { lastRevision != nil && signedIn && error == nil }
    private var lastPollStarted: TimeInterval?
    private var snapshotRequestStarted: TimeInterval?
    var snapshotUsable: Bool {
        guard let snapshot else { return false }
        return TradeQuotePolicy.accountSnapshotUsable(serverAgeMS: snapshot.snapshot_age_ms,
            requestStarted: snapshotRequestStarted, now: ProcessInfo.processInfo.systemUptime)
    }
    private var activeAddress = ""
    private var recovering = false
    private var retryAfter = Date.distantPast
    private var manualLogout = false
    private var savedPendingAddress = ""
    private var activeUsername = ""
    private var pendingBook = TradeQuotePolicy.PendingBook()
    @Published private var pendingStoreReadable = false
    private func persistPending(_ next: TradeQuotePolicy.PendingBook) -> Bool {
        guard pendingStoreReadable, !savedPendingAddress.isEmpty else { return false }
        let saved: Bool
        if next.isEmpty {
            saved = TradeKeychain.remove(savedPendingAddress, kind: "pending")
        } else {
            guard let encoded = try? JSONEncoder().encode(next),
                  let record = String(data: encoded, encoding: .utf8) else { return false }
            saved = TradeKeychain.save(record, address: savedPendingAddress, kind: "pending")
        }
        guard saved else { return false }
        pendingBook = next
        pendingOrder = next.firstID(account: activeUsername)
        return true
    }
    @discardableResult private func clearPending(_ id: String, manuallyReviewed: Bool = false) -> Bool {
        var next = pendingBook
        guard next.remove(account: activeUsername, id: id, manuallyReviewed: manuallyReviewed) else { return false }
        guard persistPending(next) else {
            showFeedback("委托保护记录未能安全清除，请核对后重试")
            return false
        }
        return true
    }
    func allowManualLogin() { manualLogout = false; retryAfter = .distantPast }
    private var awaitingCancelIDs: Set<String> = []
    private var trackedOrders: [String: TradeQuotePolicy.PendingIntent] = [:]
    private var feedbackKeys: [String: String] = [:]
    private struct ReversePlan {
        let close: TradeQuotePolicy.PendingIntent
        let expires: TimeInterval
    }
    private var reversePlan: ReversePlan?
    private func advanceReverse(_ data: CloudSnapshot) async {
        guard let plan = reversePlan, !mutating else { return }
        let intent = plan.close
        guard ProcessInfo.processInfo.systemUptime <= plan.expires else {
            reversePlan = nil
            showFeedback("反手等待超时，请核对平仓结果；反向开仓未发送")
            return
        }
        guard let order = data.orders?.first(where: { $0.id == intent.id }) else { return }
        guard intent.matches(account: activeUsername, id: order.id, symbol: order.symbol, direction: order.direction,
                             offset: order.offset, quantity: order.quantity, price: order.price) else {
            reversePlan = nil
            showFeedback("反手委托身份不一致，请核对平仓记录")
            return
        }
        guard order.terminal else { return }
        guard order.presentationState == "FILLED", order.remaining == 0 else {
            reversePlan = nil
            showFeedback("反手已停止，平仓状态：" + order.stateText)
            return
        }
        let fills = (data.fills ?? []).filter { $0.order_id == intent.id }
        guard fills.allSatisfy({ $0.symbol == intent.symbol && $0.direction == intent.direction && $0.offset == intent.offset }),
              TradeQuotePolicy.allCloseFillsPresent(fills.map { ($0.id, $0.quantity) }, expected: intent.quantity),
              !pendingBook.contains(account: activeUsername, id: intent.id), snapshotUsable, canTrade else { return }
        reversePlan = nil
        _ = await submit(symbol: intent.symbol, direction: intent.direction, offset: "OPEN",
                         price: String(intent.price), quantity: String(intent.quantity))
    }
    private var feedbackTask: Task<Void, Never>?
    @Published private(set) var lastFilledOrderID: String?
    @Published private(set) var successTitle: String?
    private func showFeedback(_ message: String, transient: Bool = false, success: String? = nil) {
        feedbackTask?.cancel()
        actionMessage = message
        successTitle = success
        guard transient else { return }
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(success == nil ? 3.0 : 2.0)) } catch { return }
            guard let self, self.actionMessage == message else { return }
            self.successTitle = nil
            if self.pendingOrder == nil { self.actionMessage = nil }
        }
    }
    private func tradeNotice(_ title: String, order: CloudSnapshot.Order, quantity: Int) -> String {
        "\(title),合约:\(order.symbol),手数:\(quantity)"
    }
    private func reconcile(_ data: CloudSnapshot) {
        for id in Array(awaitingCancelIDs) {
            guard trackedOrders[id] == nil, let order = data.orders?.first(where: { $0.id == id }), order.terminal else { continue }
            awaitingCancelIDs.remove(id)
            switch order.presentationState {
            case "CANCELED", "PARTIAL_CANCELED":
                showFeedback(tradeNotice("撤单通知", order: order, quantity: order.remaining), transient: true, success: "撤单通知")
            case "FILLED" where order.quantity > 0 && order.remaining == 0:
                showFeedback(tradeNotice("成交通知", order: order, quantity: order.quantity), transient: true, success: "成交通知")
            default:
                showFeedback("委托状态：" + order.stateText)
            }
        }
        // Reconcile each persisted intent independently. An unknown earlier
        // order must not prevent a later matching record from being cleared.
        let current = pendingBook.forAccount(activeUsername)
        for intent in current {
            guard let order = data.orders?.first(where: { $0.id == intent.id }) else { continue }
            guard intent.matches(account: activeUsername, id: order.id, symbol: order.symbol,
                                 direction: order.direction, offset: order.offset,
                                 quantity: order.quantity, price: order.price) else {
                showFeedback("委托身份核对不一致，请核对官方委托记录：" + intent.id)
                continue
            }
            guard TradeQuotePolicy.PendingIntent.hasAcknowledgement(status: order.status,
                display: order.display_state, quantity: order.quantity, remaining: order.remaining,
                exchangeID: order.exchange_order_id, isOnline: order.is_online,
                isDead: order.is_dead, isError: order.is_error) else { continue }
            if clearPending(intent.id) { trackedOrders[intent.id] = intent }
        }
        for (id, intent) in Array(trackedOrders) {
            guard !pendingBook.contains(account: activeUsername, id: id),
                  let order = data.orders?.first(where: { $0.id == id }),
                  intent.matches(account: activeUsername, id: id, symbol: order.symbol, direction: order.direction,
                                 offset: order.offset, quantity: order.quantity, price: order.price) else { continue }
            let filled = max(0, order.quantity - order.remaining)
            let key = "\(order.presentationState ?? order.status)|\(filled)"
            guard feedbackKeys[id] != key else { continue }
            feedbackKeys[id] = key
            if order.terminal {
                feedbackKeys.removeValue(forKey: id)
                trackedOrders.removeValue(forKey: id)
                awaitingCancelIDs.remove(id)
            }
            report(order, filled: filled)
        }
    }
    private func report(_ order: CloudSnapshot.Order, filled: Int) {
        let prefix = "委托：" + order.symbol + " "
        switch order.presentationState {
        case "FILLED" where order.quantity > 0 && order.remaining == 0:
            lastFilledOrderID = order.id
            showFeedback(tradeNotice("成交通知", order: order, quantity: filled), transient: true, success: "成交通知")
        case "PARTIAL":
            showFeedback(tradeNotice("部分成交", order: order, quantity: filled), transient: true, success: "部分成交")
        case "ACCEPTED":
            showFeedback(tradeNotice("委托受理", order: order, quantity: order.quantity), transient: true, success: "委托受理")
        case "ALIVE":
            showFeedback(tradeNotice("挂单通知", order: order, quantity: order.quantity), transient: true, success: "挂单通知")
        case "REJECTED":
            showFeedback(prefix + "拒单" + (order.message.isEmpty ? "" : " · " + order.message))
        case "CANCELED", "PARTIAL_CANCELED":
            showFeedback(tradeNotice("撤单通知", order: order, quantity: order.remaining), transient: true, success: "撤单通知")
        default:
            showFeedback(prefix + order.stateText + (order.message.isEmpty ? "" : " · " + order.message))
        }
    }
    private func install(_ data: CloudSnapshot, token: String, url: URL, address: String, key: String, username: String, requestStarted: TimeInterval) {
        self.token = token; endpoint = url; accessKey = key; activeAddress = address; activeUsername = username
        generation = UUID(); refreshRequest = nil; lastPollStarted = nil
        savedPendingAddress = address
        pendingBook = TradeQuotePolicy.PendingBook()
        pendingOrder = nil; pendingStoreReadable = false
        feedbackTask?.cancel(); actionMessage = nil; successTitle = nil; awaitingCancelIDs.removeAll()
        if !isLive {
            let stored = TradeKeychain.read(address, kind: "pending")
            if stored.readable, let book = TradeQuotePolicy.PendingBook.restore(stored.value) {
                pendingStoreReadable = true
                pendingBook = book
                pendingOrder = book.firstID(account: username)
                if book.legacyID != nil {
                    showFeedback("旧委托保护记录缺少完整身份，请在快期核对后解除锁定")
                } else if pendingOrder != nil {
                    showFeedback("存在待确认委托，请在快期核对，勿重复提交")
                }
            } else {
                showFeedback("无法读取委托保护记录，请重新登录核对；未发送委托")
            }
        }
        trackedOrders.removeAll(); feedbackKeys.removeAll(); reversePlan = nil; lastFilledOrderID = nil
        reconcile(data)
        snapshotRequestStarted = requestStarted
        lastRevision = data.snapshot_revision
        snapshot = data; signedIn = true
        error = nil
    }
    func recover(address: String, mode: String = "simulation") async {
        guard !manualLogout, !busy, !signedIn, !recovering, Date() >= retryAfter else { return }
        let key = TradeKeychain.load(address)
        let user = TradeKeychain.load(address, kind: "username")
        let password = TradeKeychain.load(address, kind: "password")
        guard !key.isEmpty, !user.isEmpty, !password.isEmpty else { return }
        recovering = true
        retryAfter = Date().addingTimeInterval(20)
        defer { recovering = false }
        await login(address: address, key: key, username: user, password: password, mode: mode)
    }
    @Published private(set) var pendingOrder: String?
    @Published private(set) var actionMessage: String?
    private var mutating = false
    var reversePending: Bool { reversePlan != nil }
    var canTrade: Bool { signedIn && snapshotUsable && !isLive && snapshot?.order_submission_enabled != false && snapshot?.maintenance != true && !busy && !mutating && pendingStoreReadable && pendingBook.legacyID == nil }
    @discardableResult
    func submit(symbol: String, direction: String, offset: String, price: String, quantity: String, reverseAfterFill: Bool = false) async -> String? {
        guard canTrade, !reversePending, let url = endpoint, let token else { return nil }
        mutating = true; busy = true
        // Invalidate pre-mutation reads; a fresh snapshot follows the command.
        refreshRequest = nil; snapshotRequestStarted = nil
        defer { mutating = false; busy = false }
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        guard let exactQuantity = Int(quantity), let exactPrice = Double(price), exactPrice.isFinite else {
            showFeedback("委托格式无效，未发送委托")
            return nil
        }
        let intent = TradeQuotePolicy.PendingIntent(id: id, account: activeUsername, symbol: symbol,
            direction: direction, offset: offset, quantity: exactQuantity, price: exactPrice)
        var next = pendingBook
        guard !pendingBook.forAccount(activeUsername).contains(where: {
            $0.matches(account: activeUsername, id: $0.id, symbol: symbol, direction: direction,
                       offset: offset, quantity: exactQuantity, price: exactPrice)
        }) else {
            showFeedback("相同委托的结果尚未确认，请核对委托记录")
            return nil
        }
        guard !activeAddress.isEmpty, !activeUsername.isEmpty,
              next.append(intent), persistPending(next) else {
            showFeedback("无法保存委托保护记录，未发送委托")
            return nil
        }
        lastFilledOrderID = nil
        if reverseAfterFill {
            reversePlan = ReversePlan(close: intent, expires: ProcessInfo.processInfo.systemUptime + 60)
        }
        showFeedback("正在提交模拟委托")
        do {
            _ = try await request(base: url, action: "order", key: accessKey, token: token,
                                  body: ["id": id, "symbol": symbol, "direction": direction, "offset": offset, "price": price, "quantity": quantity])
            if pendingBook.contains(account: activeUsername, id: id) { showFeedback("网关已接收指令，等待SDK回报") }
        } catch {
            if reverseAfterFill { reversePlan = nil }
            if pendingBook.contains(account: activeUsername, id: id) { showFeedback("提交结果未确认，请查看委托列表，勿重复下单。编号：" + id) }
        }
        await refresh(afterMutation: true)
        return id
    }
    func cancel(_ id: String) async {
        guard signedIn, !isLive, snapshot?.maintenance != true, !busy, !mutating,
              snapshot?.orders?.first(where: { $0.id == id })?.potentiallyOpen == true,
              let url = endpoint, let token else { return }
        mutating = true; busy = true
        // Invalidate pre-mutation reads; a fresh snapshot follows the command.
        refreshRequest = nil; snapshotRequestStarted = nil
        defer { mutating = false; busy = false }
        awaitingCancelIDs.insert(id)
        if reversePlan?.close.id == id { reversePlan = nil }
        do {
            _ = try await request(base: url, action: "cancel", key: accessKey, token: token, body: ["id": id])
            showFeedback("网关已接收撤单指令，等待SDK回报")
        } catch {
            showFeedback("撤单结果未确认，请核对委托状态")
        }
        await refresh(afterMutation: true)
    }
    func acknowledgeUncertainOrder(_ id: String) {
        guard signedIn, !isLive, !busy, clearPending(id, manuallyReviewed: true) else { return }
        trackedOrders.removeValue(forKey: id); feedbackKeys.removeValue(forKey: id)
        if reversePlan?.close.id == id { reversePlan = nil }
        showFeedback("已解除该笔委托保护，其他待确认委托不受影响")
    }
    private let http: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 80
        config.timeoutIntervalForResource = 85
        return URLSession(configuration: config, delegate: TradeRedirectGuard(), delegateQueue: nil)
    }()
    func login(address: String, key: String, username: String, password: String, mode: String = "simulation") async {
        guard !busy, !signedIn else { return }
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", parts.host != nil, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, let url = parts.url else {
            error = CloudTradeError.invalidURL.localizedDescription; return
        }
        busy = true; error = nil
        defer { busy = false }
        do {
            expectedMode = mode
            let previous = isLive ? "" : TradeKeychain.load(address, kind: "session")
            if !previous.isEmpty,
               TradeKeychain.load(address, kind: "username") == username,
               TradeKeychain.load(address, kind: "password") == password {
                do {
                    let started = ProcessInfo.processInfo.systemUptime
                    let reply = try await request(base: url, action: "snapshot", key: key, token: previous, body: nil)
                    guard let data = reply.snapshot, accepts(data, mode: mode) else { throw CloudTradeError.rejected }
                    install(data, token: previous, url: url, address: address, key: key, username: username, requestStarted: started)
                    return
                } catch let failure as CloudTradeError {
                    guard case .expired = failure else { throw failure }
                    _ = TradeKeychain.remove(address, kind: "session")
                }
            }
            let started = ProcessInfo.processInfo.systemUptime
            let reply = try await request(base: url, action: "login", key: key, token: nil,
                                          body: ["username": username, "password": password, "mode": mode])
            guard let session = reply.token, !session.isEmpty, let data = reply.snapshot, accepts(data, mode: mode) else { throw CloudTradeError.rejected }
            install(data, token: session, url: url, address: address, key: key, username: username, requestStarted: started)
            if isLive { return } // Live credentials are configured explicitly in Settings.
            let saved = [
                TradeKeychain.save(key, address: address),
                TradeKeychain.save(username, address: address, kind: "username"),
                TradeKeychain.save(password, address: address, kind: "password"),
                TradeKeychain.save(session, address: address, kind: "session")
            ]
            if saved.contains(false) {
                self.error = "登录成功，但设备安全存储未能完整保存登录信息"
            }
        } catch {
            self.error = error.localizedDescription
            if let failure = error as? CloudTradeError, case .rejected = failure {
                retryAfter = .distantFuture
            }
        }
    }
    func refresh(afterMutation: Bool = false) async {
        guard let url = endpoint, let token, signedIn, !Task.isCancelled else { return }
        let started = ProcessInfo.processInfo.systemUptime
        guard TradeQuotePolicy.shouldPoll(afterMutation: afterMutation, mutating: mutating,
            inFlight: refreshRequest != nil, lastStarted: usesRevisionFeed ? nil : lastPollStarted, now: started) else { return }
        let current = generation
        let requestID = UUID()
        refreshRequest = requestID
        lastPollStarted = started
        defer {
            if refreshRequest == requestID { refreshRequest = nil }
        }
        do {
            let reply = try await request(base: url, action: "snapshot", key: accessKey, token: token, body: nil, afterRevision: afterMutation ? nil : lastRevision)
            guard current == generation, refreshRequest == requestID, !Task.isCancelled else { return }
            guard let data = reply.snapshot, accepts(data, mode: expectedMode) else { throw CloudTradeError.rejected }
            guard TradeQuotePolicy.acceptsRevision(data.snapshot_revision, previous: lastRevision) else { return }
            lastRevision = data.snapshot_revision
            snapshotRequestStarted = started
            snapshot = data; error = nil
            latencyMS = max(0, Int((ProcessInfo.processInfo.systemUptime - started) * 1000) - (data.server_wait_ms ?? 0))
            reconcile(data)
            await advanceReverse(data)
        } catch {
            guard current == generation, refreshRequest == requestID, !Task.isCancelled else { return }
            snapshotRequestStarted = nil; snapshot = nil; latencyMS = nil
            if reversePlan != nil { reversePlan = nil; showFeedback("连接中断，反手已停止，请核对平仓结果") }
            if let failure = error as? CloudTradeError, case .expired = failure {
                generation = UUID(); refreshRequest = nil; lastPollStarted = nil
                _ = TradeKeychain.remove(activeAddress, kind: "session")
                retryAfter = .distantPast
                self.token = nil; self.endpoint = nil; self.accessKey = ""
                signedIn = false
                self.error = "交易会话已失效，请重新登录。网关密钥已保留。"
            } else {
                self.error = error.localizedDescription
            }
        }
    }
    func logout() async {
        guard !busy else { return }
        busy = true
        let url = endpoint, session = token, key = accessKey
        manualLogout = true
        if !isLive && !activeAddress.isEmpty {
            _ = TradeKeychain.remove(activeAddress, kind: "session")
        }
        generation = UUID(); refreshRequest = nil; lastPollStarted = nil; snapshotRequestStarted = nil; snapshot = nil; signedIn = false; latencyMS = nil
        feedbackTask?.cancel(); actionMessage = nil; successTitle = nil; trackedOrders.removeAll(); feedbackKeys.removeAll(); reversePlan = nil; lastFilledOrderID = nil; awaitingCancelIDs.removeAll()
        token = nil; endpoint = nil; accessKey = ""; error = nil
        defer { busy = false }
        if let url, let session {
            _ = try? await request(base: url, action: "logout", key: key, token: session, body: [:])
        }
    }
    private func request(base: URL, action: String, key: String, token: String?, body: [String:String]?, afterRevision: Int? = nil) async throws -> CloudReply {
        var req = URLRequest(url: base.appendingPathComponent("v1/trade").appendingPathComponent(action))
        req.httpMethod = body == nil ? "GET" : "POST"
        if action == "snapshot" { req.timeoutInterval = 10 }
        if let afterRevision { req.setValue(String(afterRevision), forHTTPHeaderField: "X-Qihui-After-Revision") }
        req.setValue(key, forHTTPHeaderField: "X-Qihui-Access")
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if action == "order" {
                guard let quantity = body["quantity"].flatMap(Int.init), let price = body["price"].flatMap(Double.init), price.isFinite else { throw CloudTradeError.rejected }
                var payload: [String: Any] = body.mapValues { $0 as Any }
                payload["quantity"] = quantity; payload["price"] = price
                req.httpBody = try JSONSerialization.data(withJSONObject: payload)
            } else { req.httpBody = try JSONEncoder().encode(body) }
        }
        let (data, response) = try await http.data(for: req)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw CloudTradeError.unavailable }
        switch status {
        case 200: return try JSONDecoder().decode(CloudReply.self, from: data)
        case 401: throw token == nil ? CloudTradeError.rejected : CloudTradeError.expired
        case 403: throw CloudTradeError.rejected
        case 409: throw CloudTradeError.conflict
        case 429: throw CloudTradeError.conflict
        default: throw NSError(domain: "QihuiTrade", code: status, userInfo: [NSLocalizedDescriptionKey: "交易服务 HTTP " + String(status) + "，请重试"])
        }
    }
}
private final class TradeRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct TradingCenterView: View {
    @Environment(\.qihuiInPageStack) private var inPageStack
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = CloudTradeSession.shared
    @AppStorage("qihui.trade.endpoint.v1") private var address = "https://43.143.5.184"
    @AppStorage("qihui.trade.default-mode.v1") private var defaultMode = "simulation"
    @AppStorage("qihui.trade.live-endpoint.v1") private var liveEndpoint = ""
    @State private var showConnectionSettings = false
    @State private var unlock = false
    @State private var unlockOrderID: String?
    @State private var cancelID: String?
    @Environment(\.futuresCatalog) private var catalog
    @Environment(\.mainContracts) private var liveMainQuotes
    @State private var selected: PaperContract?
    private struct CachedTradeQuote {
        let contract: PaperContract
        let details: MarketDataService.ContractQuote?
        let optionDetails: MarketDataService.OptionQuote?
        let received: Date
    }
    @State private var recentTradeQuotes: [String: CachedTradeQuote] = [:]
    @State private var selecting = false
    @State private var expandedHolding: String?
    @State private var detailedQuote: MarketDataService.ContractQuote?
    @State private var optionQuote: MarketDataService.OptionQuote?
    @State private var optionChart: MarketDataService.OptionQuote?
    @State private var chartUnderlying = ""
    @State private var chartQuote: MarketDataService.ContractQuote?
    @State private var chartProduct: FuturesInstrument?
    @State private var showHoldingChart = false
    @AppStorage("qihui.change.basis.v1") private var changeBasis = "settlement"
    @State private var selectionRequest = UUID()
    private enum PriceMode: String, CaseIterable {
        case opponent = "对手价", queued = "排队价", latest = "最新价", limit = "限价"
    }
    private struct OpeningDraft {
        let symbol: String
        let action: String
        let title: String
        let price: String
        let quantity: Int
        let priceMode: PriceMode
        let sourceStamp: TradeQuotePolicy.Stamp?
    }
    @State private var priceMode: PriceMode = .opponent
    @State private var openingDraft: OpeningDraft?
    @State private var selectedPrice = ""
    @FocusState private var priceInputFocused: Bool
    @State private var selectedQuantityText = "1"
    private var selectedQuantity: Int {
        get { Int(selectedQuantityText) ?? 0 }
        nonmutating set { selectedQuantityText = String(newValue) }
    }
    @State private var pendingAction: String?
    @State private var quickSubmittedID: String?
    @State private var quickConfirmationError: String?
    @State private var chooseCloseSide = false
    @State private var closeToday = false
    @State private var closingSide: Bool? = nil
    @State private var closingSymbol: String?
    @State private var closePrice = ""
    @State private var closeQuantityText = "1"
    private var closeQuantity: Int {
        get { Int(closeQuantityText) ?? 0 }
        nonmutating set { closeQuantityText = String(newValue) }
    }
    @State private var reverseClose = false
    @State private var closeConfirm = false
    @State private var tab = "持仓"
    @State private var quoteStamp: TradeQuotePolicy.Stamp?
    @State private var quoteFromSSE = false
    @State private var fundingStamp: TradeQuotePolicy.Stamp?
    @State private var tradeMetadataReady = false
    @State private var quoteError = false
    @State private var showAccount = false
    @State private var openedInitial = false
    var favoriteIDs: [String] = []
    var mainCodes: [String:String] = [:]
    var initialContract: PaperContract? = nil
    var quickOnly = false

    var body: some View {
        QihuiPageStack {
            Group {
                if session.signedIn {
                    if quickOnly {
                        ScrollView {
                            signedInPanel
                        }
                        .scrollDismissesKeyboard(.interactively)
                    } else {
                        signedInPanel
                    }
                } else {
                    loginPanel
                }
            }
            .scrollContentBackground(.hidden)
            .disabled(pendingAction != nil || cancelID != nil || closingSide != nil)
            .accessibilityHidden(pendingAction != nil || cancelID != nil || closingSide != nil)
            .background(MarketPalette.background)
            .overlay {
                if pendingAction != nil || cancelID != nil || closingSide != nil {
                    ZStack {
                        Color.black.opacity(0.20).ignoresSafeArea()
                        ViewThatFits(in: .vertical) {
                            confirmationContent
                            ScrollView { confirmationContent }
                                .scrollDismissesKeyboard(.interactively)
                        }
                        .frame(maxWidth: 314)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .accessibilityAddTraits(.isModal)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if quickOnly { quickHeader }
            }
            .toolbar(quickOnly ? .hidden : .visible, for: .navigationBar)
            .navigationTitle(quickOnly ? "快捷开仓" : (session.signedIn ? (session.isLive ? "实盘交易" : "模拟交易") : (defaultMode == "live_readonly" ? "实盘交易" : "模拟交易")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !inPageStack && !quickOnly {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                }
                if !quickOnly && session.signedIn {
                    ToolbarItem(placement: .topBarTrailing) { connectionIndicator }
                }
            }
            .navigationDestination(isPresented: $selecting) {
                PaperContractPicker(instruments: catalog, favoriteIDs: favoriteIDs, mainCodes: mainCodes) { c in
                    choose(c); selecting = false
                }.environment(\.qihuiInPageStack,true)
            }
            .navigationDestination(isPresented: $showHoldingChart) {
                if let optionChart {
                    OptionDetailView(underlying: chartUnderlying, name: contractName(chartUnderlying), initial: optionChart, initialSpot: nil)
                } else if let chartProduct, let chartQuote {
                    InstrumentDetailView(instrument: chartProduct, selectedContract: chartQuote)
                }
            }
            .navigationDestination(isPresented: $showAccount) {
                QihuiPageStack {
                    Form {
                        if let a = session.snapshot?.account {
                            LabeledContent("账户权益", value: money(a.balance))
                            LabeledContent("可用资金", value: money(a.available))
                            LabeledContent("占用保证金", value: money(a.margin))
                            LabeledContent("浮动盈亏", value: money(a.float_profit))
                            LabeledContent("平仓盈亏", value: money(a.close_profit))
                            if let amount = a.frozen_margin { LabeledContent("冻结保证金", value: money(amount)) }
                            if let amount = a.frozen_premium { LabeledContent("冻结权利金", value: money(amount)) }
                            if let fee = a.frozen_commission { LabeledContent("冻结手续费", value: money(fee)) }
                            if let fee = a.commission { LabeledContent("累计手续费", value: money(fee)) }
                            if let value = a.market_value { LabeledContent("期权市值", value: money(value)) }
                        }
                        Button("银期转账（未开放）") {}.disabled(true)
                        Button("退出账户", role: .destructive) {
                            Task { await session.logout(); showAccount = false }
                        }.disabled(session.busy)
                    }
                    .navigationTitle(session.isLive ? "实盘只读账户" : "模拟账户")
                }.environment(\.qihuiInPageStack,true)
            }
            .task(id: quickFilledID) {
                guard let id = quickFilledID else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard quickFilledID == id, !session.busy, pendingAction == nil, closingSide == nil, cancelID == nil else { return }
                dismiss()
            }
            .confirmationDialog("确认已在快期核对委托结果？", isPresented: $unlock) {
                Button("解除锁定") {
                    if let id = unlockOrderID { session.acknowledgeUncertainOrder(id) }
                    unlockOrderID = nil
                }
            } message: {
                Text("未知结果可能已经下单，切勿重复提交。委托编号：" + (unlockOrderID ?? ""))
            }
            .task(id: "\(heldSymbols.joined(separator: ","))-\(scenePhase)-\(session.signedIn)") {
                let symbols = heldSymbols
                guard scenePhase == .active, session.signedIn, !symbols.isEmpty else { return }
                while !Task.isCancelled && session.signedIn {
                    await warmHoldingQuotes(symbols)
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .qihuiLiveQuotes)) { notification in
                guard scenePhase == .active, let updates = notification.object as? [String: MarketDataService.MainContract], let c = selected, c.option == nil, let p = product(c.symbol), let q = updates[p.id], q.code == c.symbol, let last = q.last, last.isFinite, last > 0 else { return }
                let incoming = TradeQuotePolicy.stamp(q.time)
                guard TradeQuotePolicy.accepts(incoming, over: quoteStamp, allowEqual: true) else { return }
                quoteStamp = incoming
                quoteFromSSE = true
                selected = PaperContract(symbol: c.symbol, name: c.name, tick: c.tick, multiplier: c.multiplier, last: last, bid: q.bid, ask: q.ask, option: nil)
                detailedQuote = MarketDataService.ContractQuote(code: q.code, month: q.month, last: q.last, settlement: q.settlement, bid: q.bid, ask: q.ask, volume: q.volume, interest: q.interest, priceTick: c.tick, volumeMultiple: c.multiplier, bidVolume: q.bidVolume, askVolume: q.askVolume, opening: q.opening, highest: q.highest, lowest: q.lowest, upperLimit: detailedQuote?.upperLimit, lowerLimit: detailedQuote?.lowerLimit, referenceMargin: detailedQuote?.referenceMargin, referenceCommission: detailedQuote?.referenceCommission, openMinLimitVolume: detailedQuote?.openMinLimitVolume, openMaxLimitVolume: detailedQuote?.openMaxLimitVolume, minLimitVolume: detailedQuote?.minLimitVolume, maxLimitVolume: detailedQuote?.maxLimitVolume, dailyOpenLimit: detailedQuote?.dailyOpenLimit, time: q.time)
            }
            .task(id: "\(selectionRequest)-\(scenePhase)-\(session.signedIn)") {
                guard scenePhase == .active, session.signedIn, let c = selected else { return }
                let request = selectionRequest
                while !Task.isCancelled {
                    await refreshQuote(c, request: request)
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                }
            }
            .onAppear {
                openInitialIfReady()
            }
            .onChange(of: session.signedIn) { _, signedIn in
                if signedIn {
                    openInitialIfReady()
                } else {
                    pendingAction = nil; openingDraft = nil; quickSubmittedID = nil; cancelID = nil; closingSide = nil; closingSymbol = nil; closeConfirm = false
                    recentTradeQuotes.removeAll(); expandedHolding = nil
                    quoteStamp = nil; quoteFromSSE = false; fundingStamp = nil; tradeMetadataReady = false; quoteError = false
                    selected = nil; detailedQuote = nil; optionQuote = nil; openedInitial = false
                }
            }
            .navigationDestination(isPresented: $showConnectionSettings) { TradeConnectionSettingsView().environment(\.qihuiInPageStack,true) }
            .task(id: "\(address)-\(scenePhase)") {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    if session.signedIn { await session.refresh() }
                    else if !showConnectionSettings { await connectDefault() }
                    do { try await Task.sleep(for: .milliseconds(session.usesRevisionFeed ? 100 : (session.signedIn ? 1000 : 3000))) } catch { return }
                }
            }
        }
        .tint(MarketPalette.accent)
        .overlay(alignment: .top) {
            if session.signedIn, session.successTitle != nil,
               let message = session.actionMessage {
                Text(message)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .padding(.horizontal, 24)
                    .frame(height: 40)
                    .background(Color(red: 234.0 / 255, green: 82.0 / 255, blue: 76.0 / 255), in: Capsule())
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .offset(y: inPageStack && !quickOnly ? -36 : 0)
                    .allowsHitTesting(false)
                    .accessibilityLabel(message)
            }
        }
    }
    private var quickFilledID: String? {
        guard quickOnly, !session.busy, let id = quickSubmittedID, session.lastFilledOrderID == id,
              pendingAction == nil, closingSide == nil else { return nil }
        return id
    }
    private func connectDefault() async {
        if address == "https://8.153.96.190" || address == "https://8.153.96.190/" {
            address = "https://43.143.5.184"
        }
        if liveEndpoint == "https://8.153.96.190" || liveEndpoint == "https://8.153.96.190/" {
            liveEndpoint = "https://43.143.5.184"
        }
        let target = defaultMode == "live_readonly" ? liveEndpoint : address
        guard !target.isEmpty, defaultMode != "live_readonly" || target != address else { return }
        await session.recover(address: target, mode: defaultMode)
    }
    private var loginPanel: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.circle").font(.system(size: 42))
                .foregroundStyle(MarketPalette.muted)
            Text(session.busy ? "正在连接账户" : "交易账户未连接").font(.headline)
            if session.busy {
                ProgressView()
            } else {
                Button("重新连接") {
                    session.allowManualLogin()
                    Task { await connectDefault() }
                }
                .buttonStyle(.borderedProminent)
            }
            if let message = session.error {
                Text(message).font(.caption).foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            Button("交易设置") { showConnectionSettings = true }
                .buttonStyle(.bordered).disabled(session.busy)
            Text("首次配置或更换账户，请进入交易设置。")
                .font(.caption).foregroundStyle(MarketPalette.muted)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MarketPalette.background)
    }

    private var signedInPanel: some View {
        VStack(spacing: 0) {
                        if !quickOnly { accountHeader; Divider() }
                        if session.isLive {
                            Text("实盘只读 · 禁止下单及撤单").font(.caption).foregroundStyle(.secondary)
                            if quickOnly { Button("退出账户") { Task { await session.logout() } } }
                        } else if quickOnly { quickOrderPanel } else { orderPanel }
                        if !quickOnly { Divider(); recordsPanel }

                    if session.successTitle == nil, let message = session.actionMessage { Text(message).font(.caption).foregroundStyle(MarketPalette.ink).lineLimit(3).padding(.vertical, 5) }
                    if session.pendingOrder != nil {
                        Button("已核对官方委托，解除锁定") {
                            unlockOrderID = session.pendingOrder
                            unlock = unlockOrderID != nil
                        }.disabled(session.busy).font(.caption)
                    }
                    if !session.isLive && !session.snapshotUsable {
                        Text("账户快照待更新，委托结果以SDK回报为准").font(.caption).foregroundStyle(Color.yellow)
                    }
                    if let message = session.error { Text(message).font(.caption).foregroundStyle(.red) }
                    }
                    .padding(.horizontal, 12)
    }
    private var quickHeader: some View {
        HStack {
            Button("关闭") { dismiss() }
                .font(.subheadline.weight(.medium))
                .frame(minWidth: 64, minHeight: 44, alignment: .leading)
            Spacer()
            Text("快捷下单").font(.headline)
            Spacer()
            Color.clear.frame(width: 64, height: 44)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .background(MarketPalette.background)
    }
    private func openInitialIfReady() {
        guard !openedInitial, initialContract != nil, session.signedIn else { return }
        openedInitial = true
        if let initialContract { choose(initialContract); seedHoldingQuote(initialContract) }
    }

    private var connectionIndicator: some View {
        HStack(spacing: 4) {
            Circle().fill(session.snapshotUsable ? Color.green : Color.orange).frame(width: 5, height: 5)
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.snapshotUsable ? "快照已更新" : "快照待更新")
                    .font(.system(size: 9)).foregroundStyle(MarketPalette.muted)
                if let ms = session.latencyMS, session.snapshot != nil {
                    Text("\(ms)ms").font(.system(size: 10)).monospacedDigit()
                        .foregroundStyle(ms < 150 ? Color.green : Color.orange)
                        .accessibilityLabel("账户快照请求耗时 \(ms) 毫秒")
                }
            }
            Button { showAccount = true } label: {
                Image(systemName: "person.crop.circle").font(.title3)
            }.buttonStyle(.plain).accessibilityLabel("账户明细与设置")
        }
    }
    private var accountHeader: some View {
        VStack(spacing: 5) {
            HStack(spacing: 8) {
                VStack(spacing: 5) {
                    accountMetric("账户权益", money(session.snapshot?.account.balance, suffix: false))
                    accountMetric("可用资金", money(session.snapshot?.account.available, suffix: false))
                }
                Divider().frame(height: 34)
                VStack(spacing: 5) {
                    accountMetric("持仓盈亏", money(session.snapshot?.account.float_profit, suffix: false),
                                  tint: MarketPalette.movement(session.snapshot?.account.float_profit))
                    accountMetric("平仓盈亏", money(session.snapshot?.account.close_profit, suffix: false),
                                  tint: MarketPalette.movement(session.snapshot?.account.close_profit))
                }
            }
            HStack(spacing: 8) {
                accountMetric("风险", usage)
                Color.clear.frame(width: 1, height: 1)
                HStack(spacing: 5) {
                    Text("手续费").font(.system(size: 11))
                        .foregroundStyle(MarketPalette.muted).fixedSize()
                    Text(money(session.snapshot?.account.commission, suffix: false))
                        .font(.system(size: 14, weight: .medium)).monospacedDigit()
                        .foregroundStyle(MarketPalette.ink).lineLimit(1).minimumScaleFactor(0.65)
                    Spacer(minLength: 0)
                    Button {} label: {
                        Text("银期转账").font(.system(size: 12, weight: .medium))
                            .lineLimit(1).fixedSize(horizontal: true, vertical: true)
                            .padding(.horizontal, 5).frame(height: 22)
                            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(MarketPalette.accent.opacity(0.65)) }
                    }.buttonStyle(.plain)
                        .foregroundStyle(MarketPalette.accent)
                        .fixedSize(horizontal: true, vertical: true)
                        .disabled(true).accessibilityHint("暂未开放")
                }.frame(maxWidth: .infinity)
            }.frame(height: 24)
        }.fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
    }
    private func accountMetric(_ label: String, _ value: String, tint: Color = MarketPalette.ink) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.system(size: 11)).foregroundStyle(MarketPalette.muted).fixedSize()
            Spacer(minLength: 0)
            Text(value).font(.system(size: 14, weight: .medium)).monospacedDigit()
                .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth: .infinity)
    }
    private var usage: String {
        guard let a = session.snapshot?.account, let b = a.balance, let m = a.margin,
              b.isFinite, m.isFinite, b > 0 else { return "--" }
        return String(format: "%.2f%%", m / b * 100)
    }
    private func metric(_ title: String, _ value: String, tint: Color = MarketPalette.ink) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10)).foregroundStyle(MarketPalette.muted)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit().foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var requiresSplit: Bool {
        selected?.symbol.hasPrefix("SHFE.") == true || selected?.symbol.hasPrefix("INE.") == true
    }
    private func effectivePrice(buy: Bool) -> Double? {
        let value: Double?
        switch priceMode {
        case .opponent: value = buy ? selected?.ask : selected?.bid
        case .queued: value = buy ? selected?.bid : selected?.ask
        case .latest: value = selected?.last
        case .limit: value = Double(selectedPrice)
        }
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }
    private func priceText(_ price: Double?) -> String {
        guard let price, price.isFinite, price > 0 else { return "--" }
        return price.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...12)))
    }
    private func validPrice(_ price: Double?) -> Bool {
        guard let price, price.isFinite, price > 0 else { return false }
        if let tick = selected?.tick, tick.isFinite, tick > 0 {
            let steps = price / tick
            guard abs(steps - steps.rounded()) < 0.000001 else { return false }
        }
        if let lower = optionQuote?.lowerLimit ?? detailedQuote?.lowerLimit, lower > 0, price < lower { return false }
        if let upper = optionQuote?.upperLimit ?? detailedQuote?.upperLimit, upper > 0, price > upper { return false }
        return true
    }
    private var openingMinimum: Int? {
        guard let c = selected else { return nil }
        return c.isOption ? optionQuote?.openMinLimitVolume : detailedQuote?.openMinLimitVolume
    }
    private var openingMaximum: Int? {
        guard let c = selected else { return nil }
        return c.isOption ? optionQuote?.openMaxLimitVolume : detailedQuote?.openMaxLimitVolume
    }
    private var dailyOpeningLimit: Int? {
        guard let c = selected else { return nil }
        return c.isOption ? optionQuote?.dailyOpenLimit : detailedQuote?.dailyOpenLimit
    }
    private func openingQuantityAllowed(_ quantity: Int) -> Bool {
        quantity > 0 && quantity >= (openingMinimum ?? 1) && (openingMaximum.flatMap { $0 > 0 ? $0 : nil }.map { quantity <= $0 } ?? true)
    }
    private func closingQuantityAllowed(_ quantity: Int) -> Bool {
        let minimum = optionQuote?.minLimitVolume ?? detailedQuote?.minLimitVolume ?? 1
        let maximum = optionQuote?.maxLimitVolume ?? detailedQuote?.maxLimitVolume ?? 0
        return quantity >= max(1, minimum) && (maximum <= 0 || quantity <= maximum)
    }
    @ViewBuilder private var openingLimitNotice: some View {
        if let minimum = openingMinimum, minimum > 1, selectedQuantity < minimum {
            Text("最小开仓 \(minimum)手").font(.caption).foregroundStyle(Color.yellow)
        }
        if let maximum = openingMaximum, maximum > 0, selectedQuantity > maximum {
            Text("单笔最多开仓 \(maximum)手").font(.caption).foregroundStyle(Color.yellow)
        }
    }
    private func validOrder(_ action: String) -> Bool {
        guard action == "开多" || action == "开空", session.canTrade, !session.reversePending,
              selected != nil, openingQuantityAllowed(selectedQuantity) else { return false }
        return validPrice(effectivePrice(buy: action == "开多"))
    }
    private func validDraft(_ action: String) -> Bool {
        guard let draft = openingDraft, draft.action == action, draft.symbol == selected?.symbol,
              session.canTrade, openingQuantityAllowed(draft.quantity) else { return false }
        return validPrice(Double(draft.price))
    }
    private var priceModePicker: some View {
        HStack(spacing: 4) {
            ForEach(PriceMode.allCases, id: \.self) { mode in
                Button {
                    IndicatorKeyboard.dismiss()
                    if mode == .limit && priceMode != .limit {
                        selectedPrice = selected?.last.map { priceText($0) } ?? ""
                    }
                    priceMode = mode
                } label: {
                    Text(mode.rawValue).font(.caption2.weight(.medium))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .foregroundStyle(priceMode == mode ? MarketPalette.accent : MarketPalette.muted)
                        .background(priceMode == mode ? MarketPalette.accent.opacity(0.12) : MarketPalette.raised, in: RoundedRectangle(cornerRadius: 4))
                }.buttonStyle(.plain)
            }
        }
    }
    private var priceInput: some View {
        HStack(spacing: 2) {
            Button { stepPrice(-1) } label: { Image(systemName: "minus").font(.system(size: 13)).frame(width: 30, height: 44) }
                .buttonStyle(.plain).disabled(selected?.tick == nil)
            if priceMode == .limit {
                TextField("限价", text: $selectedPrice).keyboardType(.decimalPad).multilineTextAlignment(.center).font(.system(size: 13)).monospacedDigit()
                    .focused($priceInputFocused)
            } else {
                Button {
                    selectedPrice = selected?.last.map { priceText($0) } ?? ""
                    priceMode = .limit
                    priceInputFocused = true
                } label: {
                    Text(priceMode == .opponent ? "对价" : priceMode.rawValue).font(.system(size: 16)).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(selected == nil)
                    .accessibilityLabel("编辑委托价格")
            }
            Button { stepPrice(1) } label: { Image(systemName: "plus").font(.system(size: 13)).frame(width: 30, height: 44) }
                .buttonStyle(.plain).disabled(selected?.tick == nil)
        }.frame(height: 40).overlay(RoundedRectangle(cornerRadius: 6).stroke(MarketPalette.divider))
            .contextMenu {
                ForEach(PriceMode.allCases, id: \.self) { mode in
                    Button(mode == .opponent ? "对价" : mode.rawValue) {
                        IndicatorKeyboard.dismiss()
                        if mode == .limit && priceMode != .limit { selectedPrice = selected?.last.map { priceText($0) } ?? "" }
                        priceMode = mode
                    }
                }
            }
    }
    private var quantityInput: some View {
        HStack(spacing: 2) {
            Button { if selectedQuantity > 1 { selectedQuantity -= 1 } else { selectedQuantity = 1 } } label: {
                Image(systemName: "minus").font(.system(size: 13)).frame(width: 30, height: 44)
            }.buttonStyle(.plain).accessibilityLabel("减少手数")
            TextField("手数", text: $selectedQuantityText)
                .onChange(of: selectedQuantityText) { _, value in
                    let digits = value.filter { $0.isASCII && $0.isNumber }
                    if digits != value { selectedQuantityText = digits }
                }
                .keyboardType(.numberPad).multilineTextAlignment(.center).font(.system(size: 13)).monospacedDigit()
            Button { if selectedQuantity < Int.max { selectedQuantity += 1 } } label: {
                Image(systemName: "plus").font(.system(size: 13)).frame(width: 30, height: 44)
            }.buttonStyle(.plain).accessibilityLabel("增加手数")
        }.frame(height: 40).overlay(RoundedRectangle(cornerRadius: 6).stroke(MarketPalette.divider))
    }
    private var fundingIsFresh: Bool {
        guard !quoteError, tradeMetadataReady, selectedQuantity > 0 else { return false }
        return TradeQuotePolicy.isFresh(fundingStamp) && TradeQuotePolicy.isFresh(quoteStamp)
    }
    private var ticketMargin: String {
        guard fundingIsFresh, let c = selected else { return "--" }
        // For options this field refers only to seller margin; unavailable is unknown.
        if c.isOption { return "--" }
        guard let q = detailedQuote, q.code == c.symbol, let value = q.referenceMargin,
              value.isFinite, value > 0 else { return "--" }
        return money(value * Double(selectedQuantity))
    }
    private var ticketFeeOrPremium: String {
        guard fundingIsFresh, let c = selected else { return "--" }
        if c.isOption {
            guard let amount = TradeQuotePolicy.premium(price: effectivePrice(buy: true), multiplier: c.multiplier, quantity: selectedQuantity) else { return "--" }
            return money(amount)
        }
        guard let q = detailedQuote, q.code == c.symbol, let fee = q.referenceCommission,
              fee.isFinite, fee > 0 else { return "--" }
        return money(fee) + "/手"
    }
    private func ticketInfo(_ label: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.system(size: 13)).foregroundStyle(MarketPalette.muted).fixedSize()
            Spacer(minLength: 0)
            Text(value).font(.system(size: 13)).foregroundStyle(MarketPalette.ink).lineLimit(1)
        }.font(.system(size: 13)).monospacedDigit()
    }
    @ViewBuilder private var tradeQuoteNotice: some View {
        if selected != nil {
            if quoteError {
                Text("HTTP报价查询失败，保留最近有效行情").font(.caption).foregroundStyle(Color.yellow)
            }
            if quoteStamp == nil {
                Text("原始报价时间未知，请核对委托价格").font(.caption).foregroundStyle(Color.yellow)
            } else if !TradeQuotePolicy.isFresh(quoteStamp) {
                Text("报价陈旧或时间异常，请核对委托价格").font(.caption).foregroundStyle(Color.yellow)
            }
            if !tradeMetadataReady {
                Text("合约参数尚未完整取得，委托以SDK回报为准").font(.caption).foregroundStyle(Color.yellow)
            }
        }
    }

    private var tradeContractHeader: some View {
        Button {
            if !quickOnly { selecting = true }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(MarketPalette.muted)
                Text(selected.map { contractName($0.symbol) } ?? initialContract.map { contractName($0.symbol) } ?? "选择交易合约")
                    .font(.system(size: 16)).foregroundStyle(MarketPalette.ink)
                    .lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
            }.padding(.horizontal, 9).frame(height: 36)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(MarketPalette.divider))
        }.buttonStyle(.plain).disabled(quickOnly).accessibilityLabel("选择交易合约")
    }

    private var tradeLatestLine: some View {
        HStack(spacing: 4) {
            Text("最新价").foregroundStyle(MarketPalette.muted)
            Text(priceText(selected?.last)).foregroundStyle(quoteColor(selected?.last))
            Spacer(minLength: 2)
            Text("涨跌").foregroundStyle(MarketPalette.muted)
            Text(quoteChange.map { ($0 > 0 ? "+" : "") + $0.formatted(.number.grouping(.never)) + "/" + quoteChangeText } ?? "--")
                .foregroundStyle(MarketPalette.movement(quoteChange))
        }.font(.system(size: 12)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
    }

    private var sharedTradeControls: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 8) {
                    tradeContractHeader
                    tradeLatestLine
                    priceInput
                    quantityInput
                }.frame(maxWidth: .infinity)
                VStack(spacing: 7) {
                    quoteLine("涨停", optionQuote?.upperLimit ?? detailedQuote?.upperLimit)
                    quoteLine("最高", optionQuote?.highest ?? detailedQuote?.highest)
                    quoteLine("卖", selected?.ask, volume: optionQuote?.askVolume ?? detailedQuote?.askVolume)
                    quoteLine("买", selected?.bid, volume: optionQuote?.bidVolume ?? detailedQuote?.bidVolume)
                    quoteLine("最低", optionQuote?.lowest ?? detailedQuote?.lowest)
                    quoteLine("跌停", optionQuote?.lowerLimit ?? detailedQuote?.lowerLimit)
                }.padding(7).frame(width: 116)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(MarketPalette.divider))
            }
            HStack(spacing: 8) {
                Text("最大可开：多—手，空—手")
                Spacer(minLength: 0)
                Text(selected?.isOption == true ? "卖出预占保证金：--" : "预占保证金：" + perLotMargin)
            }.font(.system(size: 11)).foregroundStyle(MarketPalette.muted)
                .lineLimit(1).minimumScaleFactor(0.65)
            if selected?.isOption == true {
                ticketInfo("买入权利金", ticketFeeOrPremium)
            }
            HStack(spacing: 6) {
                tradeButton("开多", color: quickBuy, title: openingButtonTitle(buy: true))
                tradeButton("开空", color: quickSell, title: openingButtonTitle(buy: false))
                unifiedCloseButton
            }
            openingLimitNotice
            tradeQuoteNotice
        }
    }
    private var perLotMargin: String {
        guard fundingIsFresh, selected?.isOption == false,
              let value = detailedQuote?.referenceMargin, value.isFinite, value > 0 else { return "--" }
        return value.formatted(.number.precision(.fractionLength(0...2))) + "元/手（参考）"
    }
    private var quickOrderPanel: some View {
        VStack(spacing: 8) {
            sharedTradeControls
            if let quickConfirmationError { Text(quickConfirmationError).font(.caption).foregroundStyle(.red) }
        }.padding(.vertical, 8)
    }
    private func quoteColor(_ value: Double?) -> Color {
        guard let value, value.isFinite else { return MarketPalette.muted }
        guard let reference = quoteReference,
              reference.isFinite, reference > 0 else { return MarketPalette.ink }
        if abs(value - reference) < 0.0000001 { return MarketPalette.ink }
        return MarketPalette.movement(value - reference)
    }
    private var quoteReference: Double? {
        changeBasis == "open" ? (optionQuote?.opening ?? detailedQuote?.opening) : (optionQuote?.settlement ?? detailedQuote?.settlement)
    }
    private var quoteChange: Double? {
        guard let last = selected?.last, let reference = quoteReference, last.isFinite, reference.isFinite, reference > 0 else { return nil }
        return last - reference
    }
    private var quoteChangeText: String {
        guard let change = quoteChange, let reference = quoteReference else { return "--" }
        return String(format: "%+.2f%%", change / reference * 100)
    }
    private var orderPanel: some View {
        sharedTradeControls.padding(.vertical, 6)
    }

    private func openingButtonTitle(buy: Bool) -> String {
        if session.snapshotUsable, let side = preferredCloseSide {
            return buy == side ? (buy ? "加多" : "加空") : "锁仓"
        }

        return buy ? "买多" : "卖空"
    }

    private var closeCandidates: [Bool] {
        guard let position = selectedPosition else { return [] }
        return [true, false].filter { $0 ? position.long > 0 : position.short > 0 }
    }

    private var preferredCloseSide: Bool? {
        if let symbol = selected?.symbol {
            if expandedHolding == symbol + "/long", closeCandidates.contains(true) { return true }
            if expandedHolding == symbol + "/short", closeCandidates.contains(false) { return false }
        }
        return closeCandidates.count == 1 ? closeCandidates.first : nil
    }

    private var unifiedCloseButton: some View {
        let side = preferredCloseSide
        let enabled = session.canTrade && !closeCandidates.isEmpty
        return Button {
            guard enabled, let p = session.snapshot?.positions.first(where: { $0.symbol == selected?.symbol }) else { return }
            if let side { beginClose(p, long: side) }
            else { chooseCloseSide = true }
        } label: {
            VStack(spacing: 5) {
                Text(side == nil ? "先开先平" : priceText(side.flatMap { effectivePrice(buy: !$0) })).font(.system(size: 19).monospacedDigit())
                Text("平仓").font(.system(size: 16, weight: .medium))
            }.foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 64)
                .background(quickClose, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).disabled(!enabled)
            .confirmationDialog("选择平仓方向", isPresented: $chooseCloseSide) {
                if let p = session.snapshot?.positions.first(where: { $0.symbol == selected?.symbol }) {
                    Button("平多") { beginClose(p, long: true) }.disabled(p.long <= 0)
                    Button("平空") { beginClose(p, long: false) }.disabled(p.short <= 0)
                }
                Button("取消", role: .cancel) {}
            }
    }
    private func closeActionButton(long: Bool) -> some View {
        let tint = long ? MarketPalette.down : MarketPalette.up
        let position = session.snapshot?.positions.first { $0.symbol == selected?.symbol }
        let available = availableToClose(long)
        let enabled = session.canTrade && (long ? (position?.long ?? 0) : (position?.short ?? 0)) > 0
        let title = selected?.isOption == true ? (long ? "卖平" : "买平") : (long ? "平多" : "平空")
        return Button {
            guard enabled, let position else { return }
            beginClose(position, long: long)
        } label: {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(available.map { "可平 \($0)" } ?? "可平 --").font(.caption2)
            }
            .foregroundStyle(tint.opacity(enabled ? 1 : 0.45))
            .frame(maxWidth: .infinity).frame(height: 35)
            .background(MarketPalette.surface, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(tint.opacity(enabled ? 0.8 : 0.2)))
        }.buttonStyle(.plain).disabled(!enabled)
    }
    private func quoteLine(_ title: String, _ value: Double?, volume: Double? = nil) -> some View {
        Button {
            if let value, value.isFinite, value > 0 { priceMode = .limit; selectedPrice = priceText(value) }
        } label: {
            HStack(spacing: 3) {
                Text(title).font(.system(size: 13)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(value.map { $0.formatted() } ?? "--").font(.system(size: 13)).foregroundStyle(quoteColor(value))
                if let volume { Text(volume.formatted()).font(.system(size: 13)).foregroundStyle(.secondary) }
            }.font(.system(size: 13)).monospacedDigit().lineLimit(1)
        }.buttonStyle(.plain).disabled(value == nil)
    }
    private func priceButton(_ title: String, _ value: Double?) -> some View {
        Button {
            if let value, value.isFinite, value > 0 { priceMode = .limit; selectedPrice = priceText(value) }
        } label: {
            VStack(spacing: 4) {
                Text(title).font(quickOnly ? .caption : .caption2).foregroundStyle(quickOnly ? MarketPalette.muted : Color.secondary)
                Text(value.map { $0.formatted() } ?? "--").font(quickOnly ? .title3.weight(.semibold) : .subheadline.weight(.medium)).monospacedDigit().foregroundStyle(quoteColor(value))
            }.frame(maxWidth: .infinity).padding(.vertical, 7)
        }.buttonStyle(.borderless).disabled(value == nil)
    }
    private func tradeButton(_ action: String, color: Color, title: String? = nil) -> some View {
        Button {
            guard validOrder(action), let c = selected, let price = effectivePrice(buy: action == "开多") else { return }
            IndicatorKeyboard.dismiss()
            openingDraft = OpeningDraft(symbol: c.symbol, action: action, title: title ?? openingTitle(action), price: priceMode == .limit ? selectedPrice : String(price), quantity: selectedQuantity, priceMode: priceMode, sourceStamp: quoteStamp)
            quickConfirmationError = nil
            pendingAction = action
            quickSubmittedID = nil
        } label: {
            VStack(spacing: 3) {
                Text(priceText(effectivePrice(buy: action == "开多"))).font(.system(size: 22, weight: .semibold).monospacedDigit())
                Text(title ?? (selected?.option != nil ? (action == "开多" ? "买开" : "卖开") : action))
            }.font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 64)
                .background(color.opacity(validOrder(action) ? 1 : 0.25), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.borderless).disabled(!validOrder(action))
    }
    private func stepPrice(_ delta: Int) {
        guard let c = selected, let t = c.tick, t.isFinite, t > 0, let p = (priceMode == .limit ? Double(selectedPrice) : c.last), p.isFinite else { return }
        let next = ((p / t).rounded() + Double(delta)) * t
        if next > 0 { priceMode = .limit; selectedPrice = priceText(next) }
    }
    private func choose(_ c: PaperContract) {
        detailedQuote = nil; optionQuote = nil; expandedHolding = nil
        selected = c; selectedPrice = c.last.flatMap { $0.isFinite && $0 > 0 ? String($0) : nil } ?? ""
        priceMode = .opponent; selectedQuantity = 1; closeToday = false; quoteStamp = nil; quoteFromSSE = false; fundingStamp = nil; tradeMetadataReady = false; quoteError = false; selectionRequest = UUID()
    }
    // A display-only seed must never authorize a new order or reuse another
    // month's prices. The existing network refresh supplies tradable metadata.
    private func seedHoldingQuote(_ c: PaperContract) {
        let cached = recentTradeQuotes[c.symbol].flatMap {
            Date().timeIntervalSince($0.received) <= 30 ? $0 : nil
        }
        if let cached {
            detailedQuote = cached.details
            optionQuote = cached.optionDetails
            quoteStamp = TradeQuotePolicy.stamp(cached.optionDetails?.time ?? cached.details?.time)
            let q = cached.contract
            selected = PaperContract(symbol: c.symbol, name: c.name, tick: nil, multiplier: nil,
                                     last: q.last, bid: q.bid, ask: q.ask, option: c.option)
        }
        if c.option == nil, let p = product(c.symbol), let q = liveMainQuotes[p.id],
           q.code == c.symbol, let last = q.last, last.isFinite, last > 0 {
            let incoming = TradeQuotePolicy.stamp(q.time)
            guard TradeQuotePolicy.accepts(incoming, over: quoteStamp, allowEqual: true) else { return }
            quoteStamp = incoming
            quoteFromSSE = true
            selected = PaperContract(symbol: c.symbol, name: c.name, tick: nil, multiplier: nil,
                                     last: last, bid: q.bid, ask: q.ask, option: nil)
            detailedQuote = MarketDataService.ContractQuote(
                code: q.code, month: q.month, last: q.last, settlement: q.settlement,
                bid: q.bid, ask: q.ask, volume: q.volume, interest: q.interest,
                priceTick: nil, volumeMultiple: nil, bidVolume: q.bidVolume, askVolume: q.askVolume,
                opening: q.opening, highest: q.highest, lowest: q.lowest,
                upperLimit: cached?.details?.upperLimit, lowerLimit: cached?.details?.lowerLimit, time: q.time)
        }
    }
    private func product(_ symbol: String) -> FuturesInstrument? {
        catalog.filter { symbol.hasPrefix($0.id) }.max { $0.id.count < $1.id.count }
    }
    private func contractName(_ symbol: String) -> String {
        guard let p = product(symbol) else { return symbol }
        let suffix = String(symbol.dropFirst(p.id.count))
        if symbol.hasPrefix("CZCE."), suffix.count >= 3 {
            let digits = suffix.prefix(while: { $0.isNumber })
            if digits.count == 3, let yearDigit = digits.first?.wholeNumberValue {
                let calendar = Calendar(identifier: .gregorian)
                let year = calendar.component(.year, from: Date())
                let decade = year / 10 * 10
                let candidates = [decade - 10 + yearDigit, decade + yearDigit, decade + 10 + yearDigit]
                let contractYear = candidates.min { abs($0-year) < abs($1-year) } ?? year
                return p.name + String(format: "%02d", contractYear % 100) + String(suffix.dropFirst())
            }
        }
        return p.name + suffix
    }
    private func holdingContract(_ symbol: String) -> PaperContract {
        // Exchange option symbols use C/P with an optional hyphen before/after it.
        let pattern = #"^([A-Za-z]+\.[A-Za-z]+[0-9]{3,4})-?([CPcp])-?([0-9]+(?:\.[0-9]+)?)$"#
        var option: PaperOptionDetails?
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: symbol, range: NSRange(symbol.startIndex..., in: symbol)),
           let u = Range(match.range(at: 1), in: symbol),
           let side = Range(match.range(at: 2), in: symbol),
           let strikeRange = Range(match.range(at: 3), in: symbol),
           let strike = Double(symbol[strikeRange]), strike > 0 {
            option = PaperOptionDetails(underlying: String(symbol[u]), side: symbol[side].uppercased() == "C" ? "CALL" : "PUT", strike: strike)
        }
        return PaperContract(symbol: symbol, name: product(symbol)?.name ?? contractName(symbol), tick: nil, multiplier: nil, last: nil, bid: nil, ask: nil, option: option)
    }

    private func selectHolding(_ symbol: String) {
        if selected?.symbol == symbol { priceMode = .opponent; selectionRequest = UUID(); return }
        let contract = holdingContract(symbol)
        choose(contract)
        seedHoldingQuote(contract)
    }

    private var heldSymbols: [String] {
        Array(Set((session.snapshot?.positions ?? []).filter { $0.long > 0 || $0.short > 0 }.map { $0.symbol })).sorted()
    }

    @MainActor private func warmHoldingQuotes(_ symbols: [String]) async {
        // Futures use exact symbols; options retain grouped underlying queries.
        let now = Date()
        let contracts = symbols.filter { symbol in
            symbol != selected?.symbol &&
                !TradeQuotePolicy.isRecentCache(received: recentTradeQuotes[symbol]?.received, now: now, maxAge: 15)
        }.map { holdingContract($0) }
        let futures = contracts.filter { $0.option == nil }
        let options = Dictionary(grouping: contracts.filter { $0.option != nil }) { $0.option?.underlying ?? "" }
        for item in futures {
            guard !Task.isCancelled, session.signedIn else { return }
            do {
                let q = try await MarketDataService.contractQuote(symbol: item.symbol)
                guard !Task.isCancelled, session.signedIn, scenePhase == .active else { return }
                guard item.symbol != selected?.symbol else { continue }
                let contract = PaperContract(symbol: q.code, name: item.name, tick: q.priceTick, multiplier: q.volumeMultiple, last: q.last, bid: q.bid, ask: q.ask)
                recentTradeQuotes[item.symbol] = CachedTradeQuote(contract: contract, details: q, optionDetails: nil, received: Date())
            } catch { /* Selected-contract refresh remains independent. */ }
        }
        for (underlying, items) in options.sorted(by: { $0.key < $1.key }) {
            guard !Task.isCancelled, session.signedIn else { return }
            guard !underlying.isEmpty else { continue }
            do {
                let quotes = try await MarketDataService.options(for: underlying)
                guard !Task.isCancelled, session.signedIn, scenePhase == .active else { return }
                let received = Date()
                for item in items {
                    guard item.symbol != selected?.symbol,
                          let q = quotes.first(where: { $0.code == item.symbol }) else { continue }
                    recentTradeQuotes[item.symbol] = CachedTradeQuote(contract: q.paperContract(underlying: underlying, name: item.name), details: nil, optionDetails: q, received: received)
                }
            } catch { /* Keep any existing display cache until expiry. */ }
        }
        recentTradeQuotes = recentTradeQuotes.filter { Date().timeIntervalSince($0.value.received) <= 30 }
    }
    @MainActor private func refreshQuote(_ c: PaperContract, request: UUID) async {
        do {
            let next: PaperContract
            var details: MarketDataService.ContractQuote?
            var optionDetails: MarketDataService.OptionQuote?
            if let option = c.option {
                let q = try await MarketDataService.optionQuote(symbol: c.symbol, underlying: option.underlying)
                optionDetails = q
                next = q.paperContract(underlying: option.underlying, name: c.name)
            } else {
                guard let p = product(c.symbol) else { throw MarketDataError.noData }
                let q = try await MarketDataService.contractQuote(symbol: c.symbol)
                details = q
                next = PaperContract(symbol: q.code, name: p.name, tick: q.priceTick, multiplier: q.volumeMultiple, last: q.last, bid: q.bid, ask: q.ask)
            }
            guard !Task.isCancelled, selectionRequest == request, selected?.symbol == c.symbol else { return }
            guard next.symbol == c.symbol else { throw MarketDataError.noData }
            let incoming = TradeQuotePolicy.stamp(optionDetails?.time ?? details?.time)
            let acceptPrices = TradeQuotePolicy.accepts(incoming, over: quoteStamp, allowEqual: !quoteFromSSE)
            tradeMetadataReady = next.hasMetadata
            fundingStamp = incoming
            if acceptPrices {
                selected = next
                detailedQuote = details
                optionQuote = optionDetails
                quoteStamp = incoming
                quoteFromSSE = false
            } else if let current = selected {
                selected = PaperContract(symbol: next.symbol, name: next.name, tick: next.tick,
                                         multiplier: next.multiplier, last: current.last, bid: current.bid,
                                         ask: current.ask, option: next.option)
                if let latest = detailedQuote, let metadata = details {
                    detailedQuote = MarketDataService.ContractQuote(
                        code: latest.code, month: latest.month, last: latest.last, settlement: latest.settlement,
                        bid: latest.bid, ask: latest.ask, volume: latest.volume, interest: latest.interest,
                        priceTick: metadata.priceTick, volumeMultiple: metadata.volumeMultiple,
                        bidVolume: latest.bidVolume, askVolume: latest.askVolume,
                        opening: latest.opening, highest: latest.highest, lowest: latest.lowest,
                        upperLimit: metadata.upperLimit, lowerLimit: metadata.lowerLimit,
                        referenceMargin: metadata.referenceMargin, referenceCommission: metadata.referenceCommission,
                        openMinLimitVolume: metadata.openMinLimitVolume, openMaxLimitVolume: metadata.openMaxLimitVolume,
                        minLimitVolume: metadata.minLimitVolume, maxLimitVolume: metadata.maxLimitVolume,
                        dailyOpenLimit: metadata.dailyOpenLimit, time: latest.time)
                } else if var latest = optionQuote, let metadata = optionDetails {
                    latest.openMinLimitVolume = metadata.openMinLimitVolume
                    latest.openMaxLimitVolume = metadata.openMaxLimitVolume
                    latest.minLimitVolume = metadata.minLimitVolume
                    latest.maxLimitVolume = metadata.maxLimitVolume
                    latest.dailyOpenLimit = metadata.dailyOpenLimit
                    optionQuote = latest
                }
            }
            let received = Date()
            recentTradeQuotes = recentTradeQuotes.filter { received.timeIntervalSince($0.value.received) <= 30 }
            if let selected {
                recentTradeQuotes[c.symbol] = CachedTradeQuote(contract: selected, details: detailedQuote,
                                                               optionDetails: optionQuote, received: received)
            }
            quoteError = false
            if priceMode != .limit, selectedPrice.isEmpty, let last = selected?.last, last.isFinite, last > 0 { selectedPrice = String(last) }
            // Never replace a confirmed limit price on a quote update.
        } catch {
            guard !Task.isCancelled, selectionRequest == request, selected?.symbol == c.symbol else { return }
            quoteError = true
        }
    }
    private let frozenContractWidth: CGFloat = 100
    private let recordHeaderHeight: CGFloat = 28
    private let recordRowHeight: CGFloat = 34

    private func recordBand<Content: View>(height: CGFloat, selected: Bool = false,
                                          @ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(height: height)
            .background(selected ? MarketPalette.raised : MarketPalette.background)
            .overlay(alignment: .bottom) {
                Rectangle().fill(MarketPalette.divider).frame(height: 0.5)
            }
    }

    private struct RecordLayout {
        let widths: [CGFloat]
        let gap: CGFloat = 3
        init(width: CGFloat, weights: [CGFloat]) {
            let available = max(0, width - 3 * CGFloat(weights.count - 1))
            let total = weights.reduce(0, +)
            widths = weights.map { available * $0 / total }
        }
    }
    private func recordGrid(_ layout: RecordLayout, _ cells: [String],
                            colors: [Color?] = [], header: Bool = false,
                            bold: Bool = false) -> some View {
        HStack(spacing: layout.gap) {
            ForEach(cells.indices, id: \.self) { i in
                Text(cells[i])
                    .font(.system(size: 13, weight: bold ? .semibold : .regular))
                    .monospacedDigit().lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(header ? MarketPalette.muted : (i < colors.count ? colors[i] ?? MarketPalette.ink : MarketPalette.ink))
                    .frame(width: layout.widths[i], alignment: i == 0 ? .leading : .center)
            }
        }
    }

    private var recordsPanel: some View {
        VStack(spacing: 5) {
            HStack(spacing: 0) {
                ForEach(["持仓","挂单","委托","成交"], id: \.self) { item in
                    Button { tab = item; expandedHolding = nil } label: {
                        VStack(spacing: 5) {
                            HStack(spacing: 3) {
                                Text(item).font(.subheadline.weight(tab == item ? .semibold : .regular))
                                    .foregroundStyle(tab == item ? MarketPalette.ink : MarketPalette.muted)
                                if item == "挂单", let count = session.snapshot?.orders?.filter({ $0.potentiallyOpen }).count, count > 0 {
                                    Text(String(count)).font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white).padding(4)
                                        .background(MarketPalette.up, in: Circle())
                                }
                            }
                            Capsule().fill(tab == item ? quickDialogRed : Color.clear).frame(width: 30, height: 3)
                        }.frame(maxWidth: .infinity).padding(.top, 5)
                    }.buttonStyle(.plain)
                }
            }
            Divider()
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 0) {
                        if let snapshot = session.snapshot {
                            if tab == "持仓" {
                                compactPositions(snapshot.positions, width: geometry.size.width)
                            } else if tab == "成交" {
                                compactFills((snapshot.fills ?? []).sorted { $0.time_ns > $1.time_ns }, width: geometry.size.width)
                            } else {
                                compactOrders((snapshot.orders ?? []).filter { tab != "挂单" || $0.potentiallyOpen }.sorted {
                                    ($0.time_ns ?? 0) == ($1.time_ns ?? 0) ? $0.id > $1.id : ($0.time_ns ?? 0) > ($1.time_ns ?? 0)
                                }, width: geometry.size.width)
                            }
                        } else {
                            Text("账户数据暂不可用").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .id(tab)
        }.padding(.top, 5).frame(maxHeight: .infinity, alignment: .top)
    }

    private func compactPositions(_ positions: [CloudSnapshot.Position], width: CGFloat) -> some View {
        let layout = RecordLayout(width: width, weights: [104, 32, 33, 33, 78, 75])
        let held = positions.filter { $0.long > 0 || $0.short > 0 }
        return VStack(spacing: 0) {
            recordBand(height: recordHeaderHeight) {
                recordGrid(layout, ["合约", "多空", "手数", "可用", "开仓均价", "浮动盈亏"], header: true)
            }
            ForEach(held) { p in
                if p.long > 0 { compactPositionRow(p, long: true, layout: layout) }
                if expandedHolding == p.symbol + "/long", p.long > 0 { holdingActions(p, long: true) }
                if p.short > 0 { compactPositionRow(p, long: false, layout: layout) }
                if expandedHolding == p.symbol + "/short", p.short > 0 { holdingActions(p, long: false) }
            }
            compactPositionTotal(held, layout: layout)
            if held.isEmpty { Text("暂无持仓").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func holdingActions(_ position: CloudSnapshot.Position, long: Bool) -> some View {
        HStack {
            Spacer()
            if let quote = optionQuote, quote.code == position.symbol, let underlying = selected?.option?.underlying {
                Button("图表") {
                    optionChart = quote
                    chartUnderlying = underlying
                    showHoldingChart = true
                }
            } else if let quote = detailedQuote, quote.code == position.symbol, let instrument = product(position.symbol) {
                Button("图表") {
                    optionChart = nil
                    chartQuote = quote
                    chartProduct = instrument
                    showHoldingChart = true
                }
            }
            Button("反手") { beginClose(position, long: long, reverse: true) }
                .disabled(!session.canTrade || session.reversePending || (availableToClose(long) ?? 0) == 0)
            Button(long ? "平多" : "平空") { beginClose(position, long: long) }
                .disabled(!session.canTrade || (availableToClose(long) ?? 0) == 0)
        }
        .buttonStyle(.bordered).font(.caption).padding(.vertical, 4)
    }
    private func compactPositionRow(_ p: CloudSnapshot.Position, long: Bool, layout: RecordLayout) -> some View {
        let qty = long ? p.long : p.short
        let frozen = long ? p.frozen_long : p.frozen_short
        let average = long ? p.open_price_long : p.open_price_short
        let profit = (long ? p.float_profit_long : p.float_profit_short) ?? ((p.long == 0 || p.short == 0) ? p.float_profit : nil)
        let selectedRow = expandedHolding == p.symbol + (long ? "/long" : "/short")
        return recordBand(height: recordRowHeight, selected: selectedRow) {
            Button { selectPosition(p, long: long) } label: {
                recordGrid(layout, [contractName(p.symbol), long ? "多" : "空", String(qty),
                    frozen.map { String(max(0, qty - $0)) } ?? "--",
                    average.map { $0.formatted(.number.precision(.fractionLength(1...2))) } ?? "--",
                    money(profit, suffix: false)],
                    colors: [nil, long ? quickBuy : quickSell, nil, nil, nil, MarketPalette.movement(profit)])
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(contractName(p.symbol) + (long ? " 多" : " 空"))
        }
    }
    private func compactPositionTotal(_ positions: [CloudSnapshot.Position], layout: RecordLayout) -> some View {
        let lots = positions.reduce(0) { $0 + $1.long + $1.short }
        var closable = 0
        var completeClosable = true
        var profit = 0.0
        var completeProfit = true
        for p in positions {
            for long in [true, false] {
                let qty = long ? p.long : p.short
                guard qty > 0 else { continue }
                if let frozen = long ? p.frozen_long : p.frozen_short {
                    closable += max(0, qty - frozen)
                } else { completeClosable = false }
                let sideProfit = (long ? p.float_profit_long : p.float_profit_short)
                    ?? ((p.long == 0 || p.short == 0) ? p.float_profit : nil)
                if let sideProfit, sideProfit.isFinite { profit += sideProfit } else { completeProfit = false }
            }
        }
        let total: Double? = completeProfit && profit.isFinite ? profit : nil
        let count = positions.reduce(0) { $0 + ($1.long > 0 ? 1 : 0) + ($1.short > 0 ? 1 : 0) }
        return recordBand(height: recordRowHeight) {
            recordGrid(layout, ["合计(\(count))", "", String(lots), "", "", money(total, suffix: false)],
                       colors: [nil, nil, nil, nil, nil, MarketPalette.movement(total)], bold: true)
        }
    }
    private func compactFills(_ fills: [CloudSnapshot.Fill], width: CGFloat) -> some View {
        let layout = RecordLayout(width: width, weights: [93, 32, 53, 28, 79, 65])
        let closed = fills.filter { $0.offset == "CLOSE" || $0.offset == "CLOSETODAY" }
        let total = TradeQuotePolicy.completeMoneyTotal(closed.map { $0.calculated_close_profit })
        let incomplete = !closed.isEmpty && total == nil
        return VStack(spacing: 0) {
            recordBand(height: recordHeaderHeight) {
                recordGrid(layout, ["合约", "开平", "成交价", "手数", "估算平盈", "时间"], header: true)
            }
            ForEach(fills) { f in
                recordBand(height: recordRowHeight) {
                    recordGrid(layout, [contractName(f.symbol), recordAction(f.direction, f.offset),
                        f.price?.formatted() ?? "", String(f.quantity),
                        (f.offset == "CLOSE" || f.offset == "CLOSETODAY") ? money(f.calculated_close_profit, suffix: false) : "",
                        recordTime(f.time_ns)], colors: [nil, f.direction == "BUY" ? MarketPalette.up : MarketPalette.down,
                        nil, nil, MarketPalette.movement(f.calculated_close_profit), nil])
                }
            }
            if !fills.isEmpty {
                recordBand(height: recordRowHeight) {
                    recordGrid(layout, ["合计", "", "", String(fills.reduce(0) { $0 + $1.quantity }),
                        closed.isEmpty ? "" : money(total, suffix: false), ""],
                        colors: [nil, nil, nil, nil, MarketPalette.movement(total), nil], bold: true)
                }
                if !closed.isEmpty {
                    Text(incomplete ? "部分平仓成本缺失，无法计算完整合计" : "估算平盈按开仓成本计算，未扣手续费；柜台盈亏以账户数据为准")
                        .font(.caption2).foregroundStyle(incomplete ? Color.yellow : Color.secondary)
                }
            } else { Text("暂无成交或未取得数据").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func rejectionReason(_ order: CloudSnapshot.Order) -> String? {
        guard order.display_state == "REJECTED" else { return nil }
        let message = order.message.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? nil : message
    }

    private func compactOrders(_ orders: [CloudSnapshot.Order], width: CGFloat) -> some View {
        let pending = tab == "挂单"
        let layout = RecordLayout(width: width, weights: pending ? [88, 30, 32, 52, 27, 32, 65] : [92, 32, 32, 56, 30, 46, 46])
        let headings = pending ? ["合约", "状态", "开平", "委托价", "手数", "操作", "时间"] :
            ["合约", "状态", "开平", "委托价", "手数", "已成交", "剩余量"]
        return VStack(spacing: 0) {
            recordBand(height: recordHeaderHeight) { recordGrid(layout, headings, header: true) }
            ForEach(orders) { o in
                recordBand(height: recordRowHeight) {
                    compactOrderRow(o, layout: layout, pending: pending)
                }
                if let reason = rejectionReason(o) {
                    recordBand(height: 23) {
                        Text(reason).font(.system(size: 13)).foregroundStyle(MarketPalette.up)
                            .lineLimit(1).truncationMode(.tail).frame(width: width, alignment: .leading)
                    }.accessibilityLabel(reason)
                }
            }
            if orders.isEmpty { Text(pending ? "暂无挂单" : "暂无委托或未取得数据").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func compactOrderRow(_ o: CloudSnapshot.Order, layout: RecordLayout, pending: Bool) -> some View {
        let common = [contractName(o.symbol), o.stateText, recordAction(o.direction, o.offset),
                      o.price?.formatted() ?? "", String(o.quantity)]
        let values = common + (pending ? ["撤单", recordTime(o.time_ns)] : [String(max(0, o.quantity - o.remaining)), String(max(0, o.remaining))])
        return HStack(spacing: layout.gap) {
            ForEach(values.indices, id: \.self) { i in
                if pending && i == 5 {
                    Button("撤单", role: .destructive) { cancelID = o.id }
                        .font(.system(size: 13)).lineLimit(1).buttonStyle(.plain)
                        .foregroundStyle(MarketPalette.up)
                        .frame(width: layout.widths[i], height: recordRowHeight)
                        .contentShape(Rectangle())
                        .disabled(session.busy || session.isLive || !o.potentiallyOpen)
                        .accessibilityLabel("撤单 " + contractName(o.symbol))
                } else {
                    recordCell(values[i], width: layout.widths[i], alignment: i == 0 ? .leading : .center)
                        .foregroundStyle(i == 2 ? (o.direction == "BUY" ? MarketPalette.up : MarketPalette.down) : MarketPalette.ink)
                }
            }
        }
    }

    private func canceledQuantity(_ order: CloudSnapshot.Order) -> String {
        switch order.display_state {
        case "CANCELED", "PARTIAL_CANCELED": return String(max(0, order.remaining))
        case "FILLED", "ALIVE", "PARTIAL": return "0"
        default: return "--"
        }
    }
    private func recordCell(_ value: String, width: CGFloat? = nil, alignment: Alignment = .leading) -> some View {
        Text(value).font(.system(size: 13)).monospacedDigit().lineLimit(1).truncationMode(.tail)
            .frame(width: width, alignment: alignment)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
    }
    private func recordAction(_ direction: String, _ offset: String) -> String {
        (direction == "BUY" ? "买" : "卖") + (offset == "OPEN" ? "开" : (offset == "CLOSETODAY" ? "平今" : "平"))
    }
    private func recordTime(_ ns: Int64?) -> String {
        guard let ns, ns > 0 else { return "--" }
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: Double(ns) / 1e9))
    }
    private func beginClose(_ p: CloudSnapshot.Position, long: Bool, reverse: Bool = false) {
        reverseClose = reverse
        IndicatorKeyboard.dismiss()
        if selected?.symbol != p.symbol { selectHolding(p.symbol) }
        closePrice = effectivePrice(buy: !long).map { String($0) } ?? ""
        closeToday = requiresSplit && (reportedCloseCapacity(long, today: false) ?? 0) == 0 && (reportedCloseCapacity(long, today: true) ?? 0) > 0
        closeQuantity = max(1, min(selectedQuantity, availableForCloseOffset(long) ?? selectedQuantity))
        closeConfirm = false
        closingSymbol = p.symbol
        closingSide = long
    }
    private func availableToClose(_ long: Bool) -> Int? {
        guard let symbol = selected?.symbol,
              let p = session.snapshot?.positions.first(where: { $0.symbol == symbol }),
              let frozen = long ? p.frozen_long : p.frozen_short else { return nil }
        return TradeQuotePolicy.totalCloseCapacity(held: long ? p.long : p.short, frozen: frozen)
    }
    private var selectedPosition: CloudSnapshot.Position? {
        session.snapshot?.positions.first(where: { $0.symbol == selected?.symbol })
    }
    private func reportedCloseCapacity(_ long: Bool, today: Bool) -> Int? {
        guard let p = selectedPosition else { return nil }
        return long ? (today ? p.close_long_today : p.close_long_his)
                    : (today ? p.close_short_today : p.close_short_his)
    }
    private func availableForCloseOffset(_ long: Bool) -> Int? {
        TradeQuotePolicy.closeCapacity(total: availableToClose(long), requiresSplit: requiresSplit,
            splitSupported: selectedPosition?.split_close_capacity_supported == true,
            bucket: reportedCloseCapacity(long, today: closeToday))
    }
    private func validClose(_ long: Bool) -> Bool {
        guard closingSide == long, session.canTrade, !session.reversePending,
              (!reverseClose || openingQuantityAllowed(closeQuantity)),
              TradeQuotePolicy.matchesConfirmedContract(confirmed: closingSymbol, selected: selected?.symbol),
              closingQuantityAllowed(closeQuantity) else { return false }
        return session.snapshotUsable && (availableForCloseOffset(long).map { closeQuantity <= $0 } ?? false) && validPrice(Double(closePrice))
    }
    @ViewBuilder private var confirmationContent: some View {
        if let side = closingSide { closingBar(side) }
        else if let id = cancelID { cancelConfirmationBar(id) }
        else if let action = pendingAction { orderConfirmationBar(action) }
    }

    private func confirmationRow<Content: View>(_ label: String, @ViewBuilder value: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(MarketPalette.muted)
            Spacer(minLength: 8)
            value().foregroundStyle(MarketPalette.ink).monospacedDigit()
        }.font(.system(size: 15)).frame(minHeight: 32)
    }

    private let quickDialogBackground = Color(red: 38.0 / 255, green: 42.0 / 255, blue: 58.0 / 255)
    private let quickDialogText = Color(red: 0.80, green: 0.81, blue: 0.84)
    private let quickDialogRed = Color(red: 223.0 / 255, green: 31.0 / 255, blue: 23.0 / 255)
    private let quickBuy = Color(red: 234.0 / 255, green: 82.0 / 255, blue: 76.0 / 255)
    private let quickSell = Color(red: 79.0 / 255, green: 179.0 / 255, blue: 104.0 / 255)
    private let quickClose = Color(red: 80.0 / 255, green: 137.0 / 255, blue: 200.0 / 255)

    private func confirmationCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(quickDialogText)
    }

    private func confirmationPanel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 22) {
            Text(title).font(.system(size: 18, weight: .regular))
                .foregroundStyle(.white).frame(maxWidth: .infinity)
            content()
        }
        .padding(20).frame(maxWidth: .infinity)
        .background(quickDialogBackground, in: RoundedRectangle(cornerRadius: 7))
        .environment(\.colorScheme, .dark)
    }

    private func confirmationButtons(_ title: String, tint: Color, enabled: Bool,
                                     cancel: @escaping () -> Void, confirm: @escaping () -> Void) -> some View {
        HStack(spacing: 15) {
            Button(action: cancel) {
                Text("取消").font(.system(size: 16)).frame(maxWidth: .infinity).frame(height: 38)
                    .foregroundStyle(quickDialogText)
                    .background(Color(red: 81.0 / 255, green: 84.0 / 255, blue: 97.0 / 255), in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain)
            Button(action: confirm) {
                Text(title).font(.system(size: 16)).frame(maxWidth: .infinity).frame(height: 38)
                    .foregroundStyle(.white)
                    .background(quickDialogRed.opacity(enabled ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain).disabled(!enabled)
        }
    }

    private func quickOrderDetails(symbol: String, price: String, direction: String, quantity: Int, buy: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("交易明细").font(.system(size: 13)).foregroundStyle(Color.gray)
            Text("当前交易账户：" + session.accountDisplayName)
            Text(symbol + "，" + price).monospacedDigit()
            Text(direction + "，\(quantity)手").foregroundStyle(buy ? quickBuy : quickSell)
        }
        .font(.system(size: 15))
        .foregroundStyle(quickDialogText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func closingBar(_ long: Bool) -> some View {
        let available = availableForCloseOffset(long)
        let closeType = requiresSplit ? (closeToday ? "平今" : "平昨") : "平仓"
        return confirmationPanel(reverseClose ? "是否确认反手" : "是否确认下单") {
            confirmationCard {
                quickOrderDetails(symbol: closingSymbol ?? "--", price: priceText(Double(closePrice)),
                    direction: (long ? "卖出" : "买入") + closeType, quantity: closeQuantity, buy: !long)
                if reverseClose {
                    Text("全部平仓成交后，按同一限价" + (long ? "卖出开仓" : "买入开仓") + "，" + String(closeQuantity) + "手")
                    Text("60秒内等待平仓回报，连接中断或超时后停止反手。").font(.caption)
                }
                confirmationRow("可平手数") { Text(availableToClose(long).map { String($0) } ?? "--") }
                Divider()
                HStack {
                    Button("买一 " + (selected?.bid.map { $0.formatted() } ?? "--")) {
                        if let v = selected?.bid { closePrice = String(v) }
                    }.buttonStyle(.borderless)
                    Spacer()
                    Button("卖一 " + (selected?.ask.map { $0.formatted() } ?? "--")) {
                        if let v = selected?.ask { closePrice = String(v) }
                    }.buttonStyle(.borderless)
                }.font(.caption)
                confirmationRow("平仓价格") {
                    TextField("限价", text: $closePrice).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
                confirmationRow("平仓手数") {
                    HStack {
                        TextField("手数", text: $closeQuantityText)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                            .onChange(of: closeQuantityText) { _, value in
                                let digits = value.filter { $0.isASCII && $0.isNumber }
                                if digits != value { closeQuantityText = digits }
                            }
                        Button("最多") { closeQuantity = available ?? 0 }.buttonStyle(.borderless).disabled((available ?? 0) <= 0 || (requiresSplit && selectedPosition?.split_close_capacity_supported != true))
                    }
                }
                if requiresSplit {
                    Picker("平仓类型", selection: $closeToday) {
                        Text("平昨").tag(false)
                        Text("平今").tag(true)
                    }.pickerStyle(.segmented)
                    if selectedPosition?.split_close_capacity_supported == true {
                        confirmationRow("分类可平") {
                            Text("平昨 " + (reportedCloseCapacity(long, today: false).map { String($0) } ?? "--")
                                 + " · 平今 " + (reportedCloseCapacity(long, today: true).map { String($0) } ?? "--"))
                        }
                        if available == nil {
                            Text("所选平仓类型可用数量未知，以SDK回报为准").font(.caption2).foregroundStyle(Color.yellow)
                        }
                    } else {
                        Text("旧网关仅提供合计可平，分类可平由柜台校验").font(.caption2).foregroundStyle(Color.yellow)
                    }
                }

            }
            tradeQuoteNotice
            confirmationButtons("确认", tint: quickDialogRed,
                                enabled: validClose(long), cancel: { closingSide = nil; closingSymbol = nil; closeConfirm = false }) {
                IndicatorKeyboard.dismiss()
                submitClose(long)
            }
        }
    }
    private func submitClose(_ long: Bool) {
        guard validClose(long), let symbol = closingSymbol else { return }
        let direction = long ? "SELL" : "BUY"
        let offset = requiresSplit && closeToday ? "CLOSETODAY" : "CLOSE"
        let price = closePrice, qty = String(closeQuantity), reverse = reverseClose
        closingSide = nil; closingSymbol = nil; closeConfirm = false
        quickSubmittedID = nil
        Task {
            let id = await session.submit(symbol: symbol, direction: direction, offset: offset, price: price, quantity: qty, reverseAfterFill: reverse)
            if quickOnly { quickSubmittedID = id }
        }
    }
    private func cancelConfirmationBar(_ id: String) -> some View {
        let order = session.snapshot?.orders?.first(where: { $0.id == id })
        return confirmationPanel("是否确认撤单") {
            confirmationCard {
                if let order {
                    confirmationRow("当前交易账户") { Text(session.accountDisplayName) }
                    confirmationRow("合约") { Text(contractName(order.symbol) + " · " + actionName(order.direction, order.offset)) }
                    Divider()
                    confirmationRow("委托") { Text(orderQuantityText(order)) }
                } else {
                    Text("委托状态暂不可用").font(.subheadline)
                }
            }
            confirmationButtons("确认", tint: quickDialogRed,
                                enabled: order?.potentiallyOpen == true && !session.busy && !session.isLive,
                                cancel: { cancelID = nil }) {
                cancelID = nil
                Task { await session.cancel(id) }
            }
        }
    }
    private func orderConfirmationBar(_ action: String) -> some View {
        confirmationPanel("是否确认下单") {
            confirmationCard {
                if let draft = openingDraft {
                    quickOrderDetails(symbol: draft.symbol, price: priceText(Double(draft.price)),
                        direction: draft.action == "开多" ? "买入开仓" : "卖出开仓",
                        quantity: draft.quantity, buy: draft.action == "开多")
                    if draft.priceMode != .limit && !TradeQuotePolicy.isFresh(draft.sourceStamp) {
                        Text("取价时行情陈旧或时间未知，请核对价格").font(.caption).foregroundStyle(Color.yellow)
                    }
                } else { Text("委托信息不可用").font(.subheadline) }
                tradeQuoteNotice
            }
            confirmationButtons("确认", tint: quickDialogRed,
                                enabled: validDraft(action), cancel: { pendingAction = nil; openingDraft = nil }) {
                submitConfirmed(action)
            }
        }
    }
    private func submitConfirmed(_ action: String) {
        guard pendingAction == action, let draft = openingDraft, validDraft(action) else { return }
        let direction = action == "开多" ? "BUY" : "SELL"
        pendingAction = nil; openingDraft = nil
        Task {
            let id = await session.submit(symbol: draft.symbol, direction: direction, offset: "OPEN", price: draft.price, quantity: String(draft.quantity))
            if quickOnly { quickSubmittedID = id }
        }
    }
    private func openingTitle(_ action: String) -> String {
        selected?.option != nil ? (action == "开多" ? "买开" : "卖开") : action
    }
    private func orderConfirmationText(_ action: String) -> String {
        guard let draft = openingDraft, draft.action == action else { return "委托信息不可用" }
        return "\(contractName(draft.symbol)) \(draft.title) \(draft.quantity) 手 @ \(draft.price)"
    }
    private func fillQuantityText(_ fill: CloudSnapshot.Fill) -> String {
        let price = fill.price?.formatted() ?? "--"
        return "\(price) × \(fill.quantity)"
    }
    private func orderQuantityText(_ order: CloudSnapshot.Order) -> String {
        let price = order.price?.formatted() ?? "--"
        let filled = order.quantity - order.remaining
        return "\(price) · \(filled)/\(order.quantity)手"
    }
    private var positionSummaryUnavailable: some View {
        Text("合计 --").font(.system(size: 13)).foregroundStyle(MarketPalette.muted)
    }
    private func positionSummary(_ positions: [CloudSnapshot.Position]) -> some View {
        let lots = positions.reduce(0) { $0 + $1.long + $1.short }
        var closable = 0
        var completeClosable = true
        var profit = 0.0
        var completeProfit = true
        for p in positions {
            for long in [true, false] {
                let qty = long ? p.long : p.short
                guard qty > 0 else { continue }
                if let frozen = long ? p.frozen_long : p.frozen_short {
                    closable += max(0, qty - frozen)
                } else { completeClosable = false }
                let sideProfit = (long ? p.float_profit_long : p.float_profit_short)
                    ?? ((p.long == 0 || p.short == 0) ? p.float_profit : nil)
                if let sideProfit, sideProfit.isFinite {
                    profit += sideProfit
                } else { completeProfit = false }
            }
        }
        let totalProfit: Double? = completeProfit && profit.isFinite ? profit : nil
        return positionSummaryBar(lots: lots,
                                  closable: completeClosable ? closable : nil, profit: totalProfit)
    }
    private func positionSummaryBar(lots: Int?, closable: Int?, profit: Double?) -> some View {
        recordBand(height: recordRowHeight) {
            HStack(spacing: 5) {
                Text((lots.map { String($0) } ?? "--") + "/" + (closable.map { String($0) } ?? "--"))
                    .lineLimit(1).frame(width: 72)
                Color.clear.frame(width: 70)
                Text(money(profit, suffix: false))
                    .foregroundStyle(MarketPalette.movement(profit))
                    .lineLimit(1).frame(width: 75, alignment: .trailing)
                Color.clear.frame(width: 85)
                Color.clear.frame(width: 85)
            }.font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(MarketPalette.ink)
        }
    }
    private func selectPosition(_ p: CloudSnapshot.Position, long: Bool) {
        if expandedHolding == p.symbol + (long ? "/long" : "/short") { expandedHolding = nil; return }
        let qty = long ? p.long : p.short
        let frozen = long ? p.frozen_long : p.frozen_short
        selectHolding(p.symbol)
        expandedHolding = p.symbol + (long ? "/long" : "/short")
        selectedQuantity = frozen.map { max(1, qty - $0) } ?? 1
    }
    private func frozenPositionName(_ p: CloudSnapshot.Position, long: Bool) -> some View {
        let selectedRow = expandedHolding == p.symbol + (long ? "/long" : "/short")
        return recordBand(height: recordRowHeight, selected: selectedRow) {
            Button { selectPosition(p, long: long) } label: {
                HStack(spacing: 3) {
                    Text(contractName(p.symbol)).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.tail)
                    Text(long ? "多" : "空").font(.system(size: 13))
                        .foregroundStyle(long ? MarketPalette.up : MarketPalette.down).fixedSize()
                }.frame(width: frozenContractWidth, alignment: .leading)
                    .frame(height: recordRowHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(contractName(p.symbol) + (long ? " 多" : " 空"))
        }
    }
    private func positionRow(_ p: CloudSnapshot.Position, long: Bool) -> some View {
        let qty = long ? p.long : p.short
        let frozen = long ? p.frozen_long : p.frozen_short
        let average = long ? p.open_price_long : p.open_price_short
        let profit = (long ? p.float_profit_long : p.float_profit_short) ?? ((p.long == 0 || p.short == 0) ? p.float_profit : nil)
        let selectedRow = expandedHolding == p.symbol + (long ? "/long" : "/short")
        return recordBand(height: recordRowHeight, selected: selectedRow) {
            Button { selectPosition(p, long: long) } label: {
                HStack(spacing: 5) {
                    Text(String(qty) + "/" + (frozen.map { String(max(0, qty-$0)) } ?? "--")).frame(width: 72)
                    Text(average.map { $0.formatted(.number.precision(.fractionLength(2))) } ?? "--").frame(width: 70, alignment: .trailing)
                    Text(money(profit, suffix: false)).foregroundStyle(MarketPalette.movement(profit)).frame(width: 75, alignment: .trailing)
                    Text(money(long ? p.margin_long : p.margin_short, suffix: false)).frame(width: 85, alignment: .trailing)
                    Text(money(long ? p.market_value_long : p.market_value_short, suffix: false)).frame(width: 85, alignment: .trailing)
                }.font(.system(size: 13)).monospacedDigit().foregroundStyle(MarketPalette.ink).lineLimit(1)
                    .frame(height: recordRowHeight).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
    private func actionName(_ direction: String, _ offset: String) -> String {
        if offset == "OPEN" { return direction == "BUY" ? "开多" : "开空" }
        return (direction == "BUY" ? "平空" : "平多") + (offset == "CLOSETODAY" ? "今" : "")
    }
    private func money(_ value: Double?, suffix: Bool = true) -> String {
        guard let value, value.isFinite else { return "--" }
        return value.formatted(.number.precision(.fractionLength(2))) + (suffix ? " 元" : "")
    }
}


struct TradeConnectionSettingsView: View {
    @Environment(\.qihuiInPageStack) private var inPageStack
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        QihuiPageStack {
            Form { TradeConnectionFields() }
                .navigationTitle("交易设置").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !inPageStack { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
                }
        }.tint(MarketPalette.accent)
    }
}

struct TradeConnectionFields: View {
    @ObservedObject private var session = CloudTradeSession.shared
    @AppStorage("qihui.trade.endpoint.v1") private var address = "https://43.143.5.184"
    @AppStorage("qihui.trade.default-mode.v1") private var defaultMode = "simulation"
    @AppStorage("qihui.trade.live-endpoint.v1") private var savedLiveEndpoint = ""
    @State private var draftAddress = ""
    @State private var username = ""
    @State private var password = ""
    @State private var key = ""
    @State private var liveAddress = ""
    @State private var liveUsername = ""
    @State private var livePassword = ""
    @State private var liveKey = ""
    @State private var message: String?
    var body: some View {
        Group {
                Section("账户状态") {
                    LabeledContent("交易模式", value: session.signedIn ? (session.isLive ? "实盘只读" : "快期云端模拟") : "未连接")
                    LabeledContent("登录状态", value: session.signedIn ? "已登录" : "未登录")
                    if session.signedIn {
                        Button("退出账户", role: .destructive) {
                            Task { await session.logout(); loadSaved() }
                        }.disabled(session.busy)
                    }
                }
                Section("默认交易模式") {
                    Picker("默认登录", selection: $defaultMode) {
                        Text("模拟交易").tag("simulation")
                        Text("实盘只读").tag("live_readonly")
                    }.pickerStyle(.segmented)
                }.disabled(session.signedIn || session.busy)
                Group {
                    Section("银河期货 · 实盘只读") {
                        TextField("独立 HTTPS 实盘网关", text: $liveAddress).keyboardType(.URL)
                        TextField("快期用户名", text: $liveUsername)
                        SecureField("快期密码", text: $livePassword)
                        SecureField("实盘网关访问密钥", text: $liveKey)
                        Text("仅查询账户，不支持下单及撤单。凭据仅保存在本机钥匙串。").font(.caption)
                        Button("连接实盘只读账户") {
                            session.allowManualLogin()
                            Task {
                                await session.login(address: liveAddress, key: liveKey, username: liveUsername, password: livePassword, mode: "live_readonly")
                                if session.signedIn && session.isLive {
                                    let results = [TradeKeychain.save(liveKey, address: liveAddress), TradeKeychain.save(liveUsername, address: liveAddress, kind: "username"), TradeKeychain.save(livePassword, address: liveAddress, kind: "password")]
                                    if results.allSatisfy({ $0 }) { savedLiveEndpoint = liveAddress; defaultMode = "live_readonly"; message = "实盘只读配置已保存" }
                                    else { message = "安全存储失败" }
                                }
                                livePassword = ""; liveKey = ""
                            }
                        }.disabled(liveAddress.isEmpty || liveAddress == address || liveUsername.isEmpty || livePassword.isEmpty || liveKey.isEmpty)
                    }.disabled(session.signedIn || session.busy)
                }
                Group {
                    Section("快期账户") {
                        TextField("手机号 / 用户名", text: $username)
                        SecureField("快期账户密码", text: $password)
                    }.disabled(session.signedIn || session.busy)
                    Section("交易网关") {
                        TextField("HTTPS 网关地址", text: $draftAddress).keyboardType(.URL)
                        SecureField("网关访问密钥", text: $key)
                        Text("模拟账户登录成功后，密码、密钥及会话保存在本机钥匙串，交易入口自动恢复。").font(.caption)
                        Button("保存并连接") {
                            let target = draftAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                            let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
                            session.allowManualLogin()
                            Task {
                                await session.login(address: target, key: key, username: user, password: password)
                                if session.signedIn && !session.isLive {
                                    defaultMode = "simulation"
                                    address = target
                                    message = "账户已连接"
                                    password = ""; key = ""
                                }
                            }
                        }.disabled(draftAddress.isEmpty || username.isEmpty || password.isEmpty || key.isEmpty)
                        Button("清除已保存登录信息", role: .destructive) {
                            let results = ["gateway", "username", "password", "session"].map { TradeKeychain.remove(address, kind: $0) }
                            message = results.allSatisfy { $0 } ? "已清除登录信息" : "部分登录信息清除失败"
                            loadSaved()
                        }
                    }.disabled(session.signedIn || session.busy)
                }
                if session.busy { ProgressView("正在连接") }
                if let error = session.error { Text(error).foregroundStyle(.red).font(.caption) }
                if let message { Text(message).font(.caption) }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onAppear { loadSaved() }
            .onDisappear { password = ""; key = ""; livePassword = ""; liveKey = "" }
    }
    private func loadSaved() {
        if address == "https://8.153.96.190" || address == "https://8.153.96.190/" {
            address = "https://43.143.5.184"
        }
        if savedLiveEndpoint == "https://8.153.96.190" || savedLiveEndpoint == "https://8.153.96.190/" {
            savedLiveEndpoint = "https://43.143.5.184"
        }
        draftAddress = address
        liveAddress = savedLiveEndpoint
        liveUsername = TradeKeychain.load(liveAddress, kind: "username")
        livePassword = TradeKeychain.load(liveAddress, kind: "password")
        liveKey = TradeKeychain.load(liveAddress)
        username = TradeKeychain.load(address, kind: "username")
        password = TradeKeychain.load(address, kind: "password")
        key = TradeKeychain.load(address)
    }
}
