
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
        let commission, market_value, risk_ratio, frozen_margin, frozen_commission, premium: Double?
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
            TradeQuotePolicy.confirmedWorkingDisplay(display: display_state, status: status, quantity: quantity,
                remaining: remaining, isOnline: is_online, isDead: is_dead, isError: is_error)
        }
        var stateText: String {
            guard quantity > 0, remaining >= 0, remaining <= quantity else { return "数量异常" }
            switch presentationState {
            case "ALIVE": return "未成"
            case "PARTIAL": return "部分成交"
            case "FILLED": return "已成"
            case "CANCELED": return "已撤"
            case "PARTIAL_CANCELED": return "部成部撤"
            case "REJECTED": return "废单"
            default: return terminal ? "已结束" : "待确认"
            }
        }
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
    }
    let positions: [Position]
    let orders: [Order]?
    let fills: [Fill]?
    let simulation_orders: Bool?
    let trade_mode: String?
    let order_submission_enabled: Bool?
    let maintenance: Bool?
    let snapshot_age_ms: Int?
}
private struct CloudFunding: Decodable {
    let symbol: String
    let source: String
    let enabled: Bool
    let buy_per_lot, sell_per_lot: Double?
    let buy_age_ms, sell_age_ms: Int?
}
private struct CloudReply: Decodable {
    let token: String?
    let snapshot: CloudSnapshot?
    let funding: CloudFunding?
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
    private func accepts(_ data: CloudSnapshot, mode: String) -> Bool {
        if mode == "live_readonly" { return data.trade_mode == mode && data.simulation_orders == false && data.order_submission_enabled == false }
        return data.simulation_orders == true && (data.trade_mode == nil || data.trade_mode == mode)
    }
    private var accessKey = ""
    private var endpoint: URL?
    private var generation = UUID()
    private var refreshRequest: UUID?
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
    func allowManualLogin() { manualLogout = false; retryAfter = .distantPast }
    private var awaitingCancelID: String?
    private var trackedOrderID: String?
    private var trackedFeedbackKey: String?
    private var feedbackTask: Task<Void, Never>?
    private var mutationRefreshTask: Task<Void, Never>?
    var actionFeedbackTint: Color {
        guard let message = actionMessage else { return MarketPalette.raised }
        if message.contains("全部成交") || message.contains("部分成交") { return MarketPalette.up }
        if message.contains("拒单") || message.contains("未确认") { return MarketPalette.up }
        return MarketPalette.raised
    }
    private func reconcileSoon() {
        mutationRefreshTask?.cancel()
        let current = generation
        mutationRefreshTask = Task { [weak self] in
            let until = ProcessInfo.processInfo.systemUptime + 3
            while !Task.isCancelled && ProcessInfo.processInfo.systemUptime < until {
                do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
                guard let self, self.generation == current, self.signedIn else { return }
                await self.refresh(fast: true)
            }
        }
    }
    @Published private(set) var lastFilledOrderID: String?
    @Published private(set) var successNotice = false
    private func showFeedback(_ message: String, transient: Bool = false, notice: Bool = false) {
        feedbackTask?.cancel()
        actionMessage = message
        successNotice = notice
        guard transient else { return }
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(notice ? 2.0 : 3.0)) } catch { return }
            guard let self, self.actionMessage == message else { return }
            self.successNotice = false
            self.actionMessage = nil
        }
    }
    private func reconcile(_ data: CloudSnapshot) {
        if let id = awaitingCancelID, let order = data.orders?.first(where: { $0.id == id }), order.terminal {
            awaitingCancelID = nil
            switch order.presentationState {
            case "CANCELED", "PARTIAL_CANCELED":
                showFeedback("撤单通知,合约:\(order.symbol),手数:\(order.remaining)", transient: true, notice: true)
            case "FILLED" where order.quantity > 0 && order.remaining == 0:
                showFeedback("成交通知,合约:\(order.symbol),手数:\(order.quantity)", transient: true, notice: true)
            default: showFeedback("委托状态：" + order.stateText)
            }
        }
        guard let id = trackedOrderID,
              let order = data.orders?.first(where: { $0.id == id }) else { return }
        trackedOrderID = id
        let filled = max(0, order.quantity - order.remaining)
        let key = "\(id)|\(order.presentationState ?? order.status)|\(filled)|\(order.message)"
        guard trackedFeedbackKey != key else { return }
        trackedFeedbackKey = key
        let prefix = "委托：" + order.symbol + " "
        switch order.presentationState {
        case "FILLED" where order.quantity > 0 && order.remaining == 0:
            lastFilledOrderID = id
            trackedOrderID = nil
            showFeedback("成交通知,合约:\(order.symbol),手数:\(filled)", transient: true, notice: true)
        case "PARTIAL":
            showFeedback("部分成交,合约:\(order.symbol),手数:\(filled)", transient: true, notice: true)
        case "ALIVE":
            showFeedback("挂单通知,合约:\(order.symbol),手数:\(order.quantity)", transient: true, notice: true)
        case "REJECTED":
            trackedOrderID = nil
            showFeedback(prefix + "拒单" + (order.message.isEmpty ? "" : " · " + order.message))
        case "CANCELED", "PARTIAL_CANCELED":
            trackedOrderID = nil
            showFeedback("撤单通知,合约:\(order.symbol),手数:\(order.remaining)", transient: true, notice: true)
        default:
            if order.terminal { trackedOrderID = nil }
            showFeedback(prefix + order.stateText + (order.message.isEmpty ? "" : " · " + order.message))
        }
    }
    private func install(_ data: CloudSnapshot, token: String, url: URL, address: String, key: String, username: String, requestStarted: TimeInterval) {
        self.token = token; endpoint = url; accessKey = key; activeAddress = address
        generation = UUID(); refreshRequest = nil; lastPollStarted = nil
        feedbackTask?.cancel(); actionMessage = nil; successNotice = false; awaitingCancelID = nil
        trackedOrderID = nil; trackedFeedbackKey = nil; lastFilledOrderID = nil
        reconcile(data)
        snapshotRequestStarted = requestStarted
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
    @Published private(set) var actionMessage: String?
    private var mutating = false
    var canTrade: Bool { signedIn && !isLive && snapshot?.order_submission_enabled != false && snapshot?.maintenance != true && !busy && !mutating }
    @discardableResult
    func submit(symbol: String, direction: String, offset: String, price: String, quantity: String) async -> String? {
        guard canTrade, let url = endpoint, let token else { return nil }
        mutating = true; busy = true
        // Invalidate pre-mutation reads; a fresh snapshot follows the command.
        refreshRequest = nil; snapshotRequestStarted = nil
        defer { mutating = false; busy = false }
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        guard let exactQuantity = Int(quantity), exactQuantity > 0, let exactPrice = Double(price), exactPrice.isFinite, exactPrice > 0 else {
            showFeedback("委托格式无效，未发送委托")
            return nil
        }
        trackedOrderID = id; trackedFeedbackKey = nil; lastFilledOrderID = nil
        showFeedback("正在提交模拟委托")
        do {
            _ = try await request(base: url, action: "order", key: accessKey, token: token,
                                  body: ["id": id, "symbol": symbol, "direction": direction, "offset": offset, "price": price, "quantity": quantity])
            showFeedback("网关已接收指令，等待SDK回报")
        } catch {
            showFeedback("提交结果未确认，请查看委托列表，勿重复下单。编号：" + id)
        }
        await refresh(afterMutation: true)
        reconcileSoon()
        return id
    }
    func cancel(_ id: String) async {
        guard signedIn, !isLive, snapshot?.maintenance != true, !busy, !mutating, let url = endpoint, let token else { return }
        mutating = true; busy = true
        // Invalidate pre-mutation reads; a fresh snapshot follows the command.
        refreshRequest = nil; snapshotRequestStarted = nil
        defer { mutating = false; busy = false }
        do {
            _ = try await request(base: url, action: "cancel", key: accessKey, token: token, body: ["id": id])
            awaitingCancelID = id
            showFeedback("网关已接收撤单指令，等待SDK回报")
        } catch {
            showFeedback("撤单结果未确认，请核对委托状态")
        }
        await refresh(afterMutation: true)
        reconcileSoon()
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
    func refresh(afterMutation: Bool = false, fast: Bool = false) async {
        guard let url = endpoint, let token, signedIn, !Task.isCancelled else { return }
        let started = ProcessInfo.processInfo.systemUptime
        guard TradeQuotePolicy.shouldPoll(afterMutation: afterMutation, mutating: mutating,
            inFlight: refreshRequest != nil, lastStarted: lastPollStarted, now: started, minimumInterval: fast ? 0.2 : 0.8) else { return }
        let current = generation
        let requestID = UUID()
        refreshRequest = requestID
        lastPollStarted = started
        defer {
            if refreshRequest == requestID { refreshRequest = nil }
        }
        do {
            let reply = try await request(base: url, action: "snapshot", key: accessKey, token: token, body: nil)
            guard current == generation, refreshRequest == requestID, !Task.isCancelled else { return }
            guard let data = reply.snapshot, accepts(data, mode: expectedMode) else { throw CloudTradeError.rejected }
            snapshotRequestStarted = started
            snapshot = data; error = nil
            latencyMS = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            reconcile(data)
        } catch {
            guard current == generation, refreshRequest == requestID, !Task.isCancelled else { return }
            snapshotRequestStarted = nil; snapshot = nil; latencyMS = nil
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
    // An unavailable preview must not affect order/cancel or login state.
    func openingFunding(symbol: String) async -> CloudFunding? {
        guard let url = endpoint, let token, signedIn, !isLive, !Task.isCancelled else { return nil }
        let current = generation
        do {
            let reply = try await request(base: url, action: "funding", key: accessKey, token: token, body: ["symbol":symbol])
            guard generation == current, signedIn, !Task.isCancelled,
                  let value = reply.funding, value.symbol == symbol, ["otg_pre_margin", "commodity_margin_estimate"].contains(value.source), value.enabled else { return nil }
            return value
        } catch { return nil }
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
        feedbackTask?.cancel(); actionMessage = nil; successNotice = false; trackedOrderID = nil; trackedFeedbackKey = nil; lastFilledOrderID = nil; awaitingCancelID = nil
        token = nil; endpoint = nil; accessKey = ""; error = nil
        defer { busy = false }
        if let url, let session {
            _ = try? await request(base: url, action: "logout", key: key, token: session, body: [:])
        }
    }
    private func request(base: URL, action: String, key: String, token: String?, body: [String:String]?) async throws -> CloudReply {
        var req = URLRequest(url: base.appendingPathComponent("v1/trade").appendingPathComponent(action))
        req.httpMethod = body == nil ? "GET" : "POST"
        if action == "snapshot" { req.timeoutInterval = 10 }
        if action == "funding" { req.timeoutInterval = 4 }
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
    @Environment(\.qihuiThemeRevision) private var themeRevision
    @Environment(\.colorScheme) private var appearanceScheme
    @Environment(\.qihuiInPageStack) private var inPageStack
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = CloudTradeSession.shared
    @AppStorage("qihui.trade.endpoint.v1") private var address = "https://43.143.5.184"
    @AppStorage("qihui.trade.default-mode.v1") private var defaultMode = "simulation"
    @AppStorage("qihui.trade.live-endpoint.v1") private var liveEndpoint = ""
    @State private var showConnectionSettings = false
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
    @State private var closeConfirm = false
    @State private var tab = "持仓"
    @State private var quoteStamp: TradeQuotePolicy.Stamp?
    @State private var quoteFromSSE = false
    @State private var fundingStamp: TradeQuotePolicy.Stamp?
    @State private var previewFunding: CloudFunding?
    @State private var previewFundingStarted: TimeInterval?
    @State private var tradeMetadataReady = false
    @State private var quoteError = false
    @State private var selectedQuoteCompleted = false
    @State private var showAccount = false
    @State private var openedInitial = false
    var favoriteIDs: [String] = []
    var mainCodes: [String:String] = [:]
    var initialContract: PaperContract? = nil
    var quickOnly = false

    var body: some View {
        let _ = themeRevision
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
            .overlay {
                if pendingAction != nil || cancelID != nil || closingSide != nil {
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                        ViewThatFits(in: .vertical) {
                            confirmationContent
                            ScrollView { confirmationContent }
                        }
                        .frame(maxWidth: 314)
                        .padding(.horizontal, 24)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityAddTraits(.isModal)
                }
            }
            .background(MarketPalette.background)
            .safeAreaInset(edge: .top, spacing: 0) {
                if quickOnly { quickHeader }
            }
            // Content-local overlay: no negative navigation-bar offset.
            .overlay(alignment: .top) {
                if session.signedIn, session.successNotice, let message = session.actionMessage {
                    Text(message).font(.system(size: 15)).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .padding(.horizontal, 24).frame(height: 40)
                        .background(quickBuy, in: Capsule())
                        .padding(.horizontal, 12).padding(.top, quickOnly ? 52 : 8)
                        .allowsHitTesting(false)
                        .accessibilityLabel(message)
                }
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
                if let chartProduct, let chartQuote {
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
            .task(id: "funding-\(selectionRequest)-\(scenePhase)-\(session.signedIn)") {
                previewFunding = nil; previewFundingStarted = nil
                guard scenePhase == .active, session.signedIn, let symbol = selected?.symbol else { return }
                let selection = selectionRequest
                while !Task.isCancelled {
                    let started = ProcessInfo.processInfo.systemUptime
                    let value = await session.openingFunding(symbol: symbol)
                    guard !Task.isCancelled, selectionRequest == selection, selected?.symbol == symbol, session.signedIn else { return }
                    previewFunding = value
                    previewFundingStarted = value == nil ? nil : started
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
                    selectedQuoteCompleted = false
                    selected = nil; detailedQuote = nil; optionQuote = nil; openedInitial = false
                }
            }
            .navigationDestination(isPresented: $showConnectionSettings) { TradeConnectionSettingsView().environment(\.qihuiInPageStack,true) }
            .task(id: "\(address)-\(scenePhase)") {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    if session.signedIn { await session.refresh() }
                    else if !showConnectionSettings { await connectDefault() }
                    do { try await Task.sleep(for: .seconds(session.signedIn ? 1 : 3)) } catch { return }
                }
            }
        }.tint(MarketPalette.accent)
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

                    if !session.successNotice, let message = session.actionMessage {
                        Text(message).font(.caption).foregroundStyle(MarketPalette.ink)
                            .fixedSize(horizontal: false, vertical: true)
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
            Text("快捷开仓").font(.headline)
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
        return String(format: "%.8f", price).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
    }
    private func validPrice(_ price: Double?) -> Bool {
        guard let price else { return false }
        return price.isFinite && price > 0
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
        quantity > 0
    }
    private func closingQuantityAllowed(_ quantity: Int) -> Bool {
        quantity > 0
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
        guard action == "开多" || action == "开空", session.canTrade,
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
            Button { stepPrice(-1) } label: { Image(systemName: "minus").font(.system(size: 19, weight: .medium)).frame(width: 32, height: 36)
                    .background(MarketPalette.tradeControl(Color(red: 40.0 / 255, green: 43.0 / 255, blue: 56.0 / 255)), in: RoundedRectangle(cornerRadius: 6)) }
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
            Button { stepPrice(1) } label: { Image(systemName: "plus").font(.system(size: 19, weight: .medium)).frame(width: 32, height: 36)
                    .background(MarketPalette.tradeControl(Color(red: 40.0 / 255, green: 43.0 / 255, blue: 56.0 / 255)), in: RoundedRectangle(cornerRadius: 6)) }
                .buttonStyle(.plain).disabled(selected?.tick == nil)
        }.frame(height: 44).overlay(RoundedRectangle(cornerRadius: 6).stroke(MarketPalette.divider))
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
                Image(systemName: "minus").font(.system(size: 19, weight: .medium)).frame(width: 32, height: 36)
                    .background(MarketPalette.tradeControl(Color(red: 40.0 / 255, green: 43.0 / 255, blue: 56.0 / 255)), in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain).accessibilityLabel("减少手数")
            TextField("手数", text: $selectedQuantityText)
                .onChange(of: selectedQuantityText) { _, value in
                    let digits = value.filter { $0.isASCII && $0.isNumber }
                    if digits != value { selectedQuantityText = digits }
                }
                .keyboardType(.numberPad).multilineTextAlignment(.center).font(.system(size: 13)).monospacedDigit()
            Button { if selectedQuantity < Int.max { selectedQuantity += 1 } } label: {
                Image(systemName: "plus").font(.system(size: 19, weight: .medium)).frame(width: 32, height: 36)
                    .background(MarketPalette.tradeControl(Color(red: 40.0 / 255, green: 43.0 / 255, blue: 56.0 / 255)), in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain).accessibilityLabel("增加手数")
        }.frame(height: 44).overlay(RoundedRectangle(cornerRadius: 6).stroke(MarketPalette.divider))
    }
    private var fundingIsFresh: Bool {
        guard !quoteError, tradeMetadataReady, selectedQuantity > 0 else { return false }
        return quoteCurrentOrPaused(fundingStamp) && quoteCurrentOrPaused(quoteStamp)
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
    private func quoteCurrentOrPaused(_ stamp: TradeQuotePolicy.Stamp?) -> Bool {
        TradeQuotePolicy.isFresh(stamp) || (!quoteError && TradeQuotePolicy.isNormalSessionPause(stamp, symbol: selected?.symbol ?? ""))
    }
    @ViewBuilder private var tradeQuoteNotice: some View {
        if selected != nil {
            if quoteError {
                Text("HTTP报价查询失败，保留最近有效行情").font(.caption).foregroundStyle(Color.yellow)
            }
            if quoteStamp == nil {
                Text("原始报价时间未知，请核对委托价格").font(.caption).foregroundStyle(Color.yellow)
            } else if !quoteCurrentOrPaused(quoteStamp) {
                Text("报价陈旧或时间异常，请核对委托价格").font(.caption).foregroundStyle(Color.yellow)
            }
            if !tradeMetadataReady {
                Text("合约参数尚未完整取得，委托以SDK回报为准").font(.caption).foregroundStyle(Color.yellow)
            }
        }
    }

    private let quickBuy = Color(red: 234.0 / 255, green: 82.0 / 255, blue: 76.0 / 255)
    private let quickSell = Color(red: 79.0 / 255, green: 173.0 / 255, blue: 100.0 / 255)
    private let quickClose = Color(red: 78.0 / 255, green: 132.0 / 255, blue: 193.0 / 255)
    private let quickDialogRed = Color(red: 223.0 / 255, green: 31.0 / 255, blue: 23.0 / 255)
    private var dialogMode: AppAppearanceMode {
        ThemePalette.resolvedMode(ThemePalette.storedMode,light:appearanceScheme == .light)
    }
    private var dialogRGB: Int {ThemePalette.effectiveRGB(.dialog,dialogMode)}
    private var dialogDark: Bool {ThemeAppearancePreferences.prefersLightText(on:dialogRGB)}
    private var quickDialogText: Color {
        dialogDark ? Color(red:0.80,green:0.81,blue:0.84) : Color(red:0.12,green:0.15,blue:0.20)
    }
    private var dialogCancelRGB: Int {
        let custom=ThemePalette.overrideRGB(.control,dialogMode)
        if custom >= 0 {return custom}
        if dialogMode == .gray || dialogMode == .black {return ThemePalette.effectiveRGB(.control,dialogMode)}
        return dialogDark ? 0x515461 : 0xD9DFE7
    }
    private var dialogCancelText: Color {
        ThemeAppearancePreferences.prefersLightText(on:dialogCancelRGB) ? Color.white : Color.black
    }
    private var tradeContractHeader: some View {
        Button { if !quickOnly { selecting = true } } label: {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(MarketPalette.muted)
                Text(selected.map { tradeContractName($0.symbol) } ?? initialContract.map { tradeContractName($0.symbol) } ?? "选择交易合约")
                    .font(.system(size: 16)).foregroundStyle(MarketPalette.ink)
                    .lineLimit(1).minimumScaleFactor(0.65)
                Spacer(minLength: 0)
            }.padding(.horizontal, 9).frame(height: 36)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(MarketPalette.divider))
        }.buttonStyle(.plain).disabled(quickOnly)
    }
    private var ticketQuoteWarning: String? {
        guard selected != nil else { return nil }
        return TradeQuotePolicy.ticketWarning(completed: selectedQuoteCompleted,
            failed: quoteError, timestampKnown: quoteStamp != nil,
            currentOrPaused: quoteCurrentOrPaused(quoteStamp), metadataReady: tradeMetadataReady)
    }
    private var tradeLatestLine: some View {
        let warning = ticketQuoteWarning
        return HStack(spacing: 4) {
            Text("最新价").foregroundStyle(MarketPalette.muted)
            Text(tradePrice(selected?.last, option: selected?.isOption == true)).foregroundStyle(quoteColor(selected?.last))
            Spacer(minLength: 2)
            Text("涨跌").foregroundStyle(MarketPalette.muted)
            Text(quoteChange.map { ($0 > 0 ? "+" : "") + tradePrice($0, option: selected?.isOption == true) + "/" + quoteChangeText } ?? "--")
                .foregroundStyle(MarketPalette.movement(quoteChange))
        }.font(.system(size: 12)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            // Keep the existing quote-line height even when an actual warning is shown.
            // The complete warning remains in the confirmation dialog.
            .opacity(warning == nil ? 1 : 0)
            .overlay {
                if let warning {
                    Text(warning).font(.system(size: 12)).foregroundStyle(Color.yellow)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(warning)
                }
            }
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
                Text("最大可开：多" + openingCapacityText(buy: true) + "手，空" + openingCapacityText(buy: false) + "手").monospacedDigit()
                Spacer(minLength: 0)
                Text("预占保证金：" + openingFundingText).monospacedDigit()
            }.font(.system(size: 11)).foregroundStyle(MarketPalette.muted)
                .lineLimit(1).minimumScaleFactor(0.65)
            HStack(spacing: 6) {
                tradeButton("开多", color: quickBuy, title: openingButtonTitle(buy: true))
                tradeButton("开空", color: quickSell, title: openingButtonTitle(buy: false))
                unifiedCloseButton
            }
            openingLimitNotice
        }
    }
    private func estimatedMargin(buy: Bool, quantity: Int? = nil) -> Double? {
        guard session.signedIn, scenePhase == .active, let symbol = selected?.symbol,
              let value = previewFunding, value.symbol == symbol else { return nil }
        return TradeQuotePolicy.openingMargin(perLot: buy ? value.buy_per_lot : value.sell_per_lot,
            quantity: quantity ?? selectedQuantity, serverAgeMS: buy ? value.buy_age_ms : value.sell_age_ms,
            requestStarted: previewFundingStarted, now: ProcessInfo.processInfo.systemUptime)
    }
    // Simulation-only nominal capacity. No position offset, fee, or
    // broker-specific remaining daily quota is inferred. Never gates orders.
    private func openingCapacityText(buy: Bool) -> String {
        guard !session.isLive, session.snapshotUsable, let c = selected else { return "—" }
        let perLot = c.isOption && buy
            ? (fundingIsFresh ? TradeQuotePolicy.premium(price: effectivePrice(buy: true), multiplier: c.multiplier, quantity: 1) : nil)
            : estimatedMargin(buy: buy, quantity: 1)
        let fee = c.isOption ? nil : detailedQuote?.referenceCommission
        guard let capacity = TradeQuotePolicy.referenceOpeningCapacity(
            available: session.snapshot?.account.available, perLot: perLot,
            perLotFee: fee, maximum: openingMaximum, minimum: openingMinimum,
            dailyLimit: dailyOpeningLimit) else { return "—" }
        return "≈" + String(capacity)
    }
    private var openingFundingText: String {
        guard let c = selected, selectedQuantity > 0 else { return "--" }
        let buy = c.isOption
            ? (fundingIsFresh ? TradeQuotePolicy.premium(price: effectivePrice(buy: true), multiplier: c.multiplier, quantity: selectedQuantity) : nil)
            : estimatedMargin(buy: true)
        let sell = estimatedMargin(buy: false)
        func compact(_ amount: Double?) -> String {
            guard let amount, amount.isFinite else { return "--" }
            return amount.formatted(.number.precision(.fractionLength(0...2)))
        }
        // Both futures and options show a single amount for the selected
        // holding direction. A CALL/PUT is not itself a buy/sell direction.
        let amount: Double?
        if expandedHolding == c.symbol + "/long" { amount = buy }
        else if expandedHolding == c.symbol + "/short" { amount = sell }
        else if !c.isOption, let buy, let sell, abs(buy - sell) < 0.005 { amount = buy }
        else { amount = nil }
        let approximate = c.isOption && expandedHolding == c.symbol + "/short" && previewFunding?.source == "commodity_margin_estimate"
        return amount.map { (approximate ? "≈" : "") + compact($0) + "元" } ?? "--"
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
    private var orderPanel: some View { sharedTradeControls.padding(.vertical, 6) }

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
                Text(side == nil ? (closeCandidates.isEmpty ? "--" : "选择方向") : tradePrice(side.flatMap { effectivePrice(buy: !$0) }, option: selected?.isOption == true)).font(.system(size: 19).monospacedDigit())
                Text("平仓").font(.system(size: 16, weight: .medium))
            }.foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 64)
                .background(quickClose.opacity(enabled ? 1 : 0.45), in: RoundedRectangle(cornerRadius: 8))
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
                Text(tradePrice(value, option: selected?.isOption == true)).font(.system(size: 13)).foregroundStyle(quoteColor(value))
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
                Text(tradePrice(effectivePrice(buy: action == "开多"), option: selected?.isOption == true)).font(.system(size: 22, weight: .semibold).monospacedDigit())
                Text(title ?? (selected?.option != nil ? (action == "开多" ? "买开" : "卖开") : action))
            }.font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 64)
                .background(color.opacity(validOrder(action) ? 0.85 : 0.25), in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.borderless).disabled(!validOrder(action))
    }
    private func stepPrice(_ delta: Int) {
        guard let c = selected, let t = c.tick, t.isFinite, t > 0, let p = (priceMode == .limit ? Double(selectedPrice) : c.last), p.isFinite else { return }
        let next = ((p / t).rounded() + Double(delta)) * t
        if next > 0 { priceMode = .limit; selectedPrice = priceText(next) }
    }
    private func choose(_ c: PaperContract) {
        selectedQuoteCompleted = false
        detailedQuote = nil; optionQuote = nil; expandedHolding = nil
        previewFunding = nil; previewFundingStarted = nil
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
    private func tradeContractName(_ symbol: String) -> String {
        let code = String(symbol.split(separator: ".").last ?? Substring(symbol))
        if code.range(of: #"\d-?[CPcp]-?\d"#, options: .regularExpression) != nil { return code }
        return contractName(symbol)
    }
    private func tradePrice(_ value: Double?, option: Bool) -> String {
        guard let value, value.isFinite else { return "--" }
        return value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength((option ? 1 : 0)...12)))
    }
    private func priceModeDetail(_ mode: PriceMode, _ value: String) -> String {
        (mode == .opponent ? "对价" : mode.rawValue) + "(" + value + ")"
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
            selectedQuoteCompleted = true
            if priceMode != .limit, selectedPrice.isEmpty, let last = selected?.last, last.isFinite, last > 0 { selectedPrice = String(last) }
            // Never replace a confirmed limit price on a quote update.
        } catch {
            guard !Task.isCancelled, selectionRequest == request, selected?.symbol == c.symbol else { return }
            quoteError = true
            selectedQuoteCompleted = true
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
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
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
                                if item == "挂单" {
                                    let count = (session.snapshot?.orders ?? []).filter { $0.potentiallyOpen }.count
                                    if count > 0 {
                                        Text(String(count)).font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.white).padding(3)
                                            .background(MarketPalette.up, in: Capsule())
                                    }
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

    private func fixedRecords<Left: View, Right: View>(
        @ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0, content: left)
                .frame(width: frozenContractWidth)
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(spacing: 0, content: right)
            }
        }
    }
    private func fixedName(_ name: String, header: Bool = false, bold: Bool = false) -> some View {
        recordCell(name, width: frozenContractWidth)
            .foregroundStyle(header ? MarketPalette.muted : MarketPalette.ink)
            .fontWeight(bold ? .semibold : .regular)
    }
    private func compactPositions(_ positions: [CloudSnapshot.Position], width: CGFloat) -> some View {
        let layout = RecordLayout(width: width, weights: [112, 66, 80, 88])
        let held = positions.filter { $0.long > 0 || $0.short > 0 }
        return VStack(spacing: 0) {
            recordBand(height: recordHeaderHeight) {
                recordGrid(layout, ["合约 / 多空", "手数/可平", "开仓均价", "浮盈"], header: true)
            }
            ForEach(held) { p in
                if p.long > 0 { compactPositionRow(p, long: true, layout: layout) }
                if p.short > 0 { compactPositionRow(p, long: false, layout: layout) }
            }
            compactPositionTotal(held, layout: layout)
            if held.isEmpty { Text("暂无持仓").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func compactPositionRow(_ p: CloudSnapshot.Position, long: Bool, layout: RecordLayout) -> some View {
        let qty = long ? p.long : p.short
        let frozen = long ? p.frozen_long : p.frozen_short
        let average = long ? p.open_price_long : p.open_price_short
        let profit = (long ? p.float_profit_long : p.float_profit_short) ?? ((p.long == 0 || p.short == 0) ? p.float_profit : nil)
        let selectedRow = expandedHolding == p.symbol + (long ? "/long" : "/short")
        return recordBand(height: recordRowHeight, selected: selectedRow) {
            Button { selectPosition(p, long: long) } label: {
                HStack(spacing: layout.gap) {
                    HStack(spacing: 3) {
                        Text(tradeContractName(p.symbol)).font(.system(size: 13, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.72)
                        Text(long ? "多" : "空").font(.system(size: 13))
                            .foregroundStyle(long ? MarketPalette.up : MarketPalette.down).fixedSize()
                    }.frame(width: layout.widths[0], alignment: .leading)
                    Text(String(qty) + "/" + (frozen.map { String(max(0, qty-$0)) } ?? "--"))
                        .frame(width: layout.widths[1])
                    Text(average.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(2))) } ?? "--")
                        .frame(width: layout.widths[2])
                    Text(money(profit, suffix: false)).foregroundStyle(MarketPalette.movement(profit))
                        .frame(width: layout.widths[3])
                }.font(.system(size: 13)).monospacedDigit().lineLimit(1)
                    .foregroundStyle(MarketPalette.ink).contentShape(Rectangle())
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
        let quantity = String(lots) + "/" + (completeClosable ? String(closable) : "--")
        return recordBand(height: recordRowHeight) {
            recordGrid(layout, ["合计", quantity, "", money(total, suffix: false)],
                       colors: [nil, nil, nil, MarketPalette.movement(total)], bold: true)
        }
    }
    private func compactFills(_ fills: [CloudSnapshot.Fill], width: CGFloat) -> some View {
        let layout = RecordLayout(width: width, weights: [93, 42, 53, 28, 65])
        return VStack(spacing: 0) {
            recordBand(height: recordHeaderHeight) {
                recordGrid(layout, ["合约", "开平", "成交价", "手数", "时间"], header: true)
            }
            ForEach(fills) { f in
                recordBand(height: recordRowHeight) {
                    recordGrid(layout, [tradeContractName(f.symbol), recordAction(f.direction, f.offset),
                        tradePrice(f.price, option: false), String(f.quantity),
                        recordTime(f.time_ns)], colors: [nil, f.direction == "BUY" ? MarketPalette.up : MarketPalette.down,
                        nil, nil, nil])
                }
            }
            if !fills.isEmpty {
                recordBand(height: recordRowHeight) {
                    recordGrid(layout, ["合计", "", "", String(fills.reduce(0) { $0 + $1.quantity }), ""], bold: true)
                }
            } else { Text("暂无成交或未取得数据").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func rejectionReason(_ order: CloudSnapshot.Order) -> String? {
        guard order.display_state == "REJECTED" || order.display_state == "FINISHED" else { return nil }
        let message = order.message.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return message.isEmpty ? nil : message
    }

    private func compactOrders(_ orders: [CloudSnapshot.Order], width: CGFloat) -> some View {
        let pending = tab == "挂单"
        if !pending {
            return AnyView(originalOrderHistory(orders, width: width))
        }
        let layout = RecordLayout(width: width, weights: [112, 38, 46, 57, 30, 44])
        let headings = ["合约", "状态", "开平", "委托价", "手数", "操作"]
        return AnyView(VStack(spacing: 0) {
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
            if orders.isEmpty { Text("暂无挂单").font(.caption).foregroundStyle(.secondary) }
        })
    }
    private func originalOrderHistory(_ orders: [CloudSnapshot.Order], width: CGFloat) -> some View {
        let layout = RecordLayout(width: max(width - frozenContractWidth, 250),
                                  weights: [32, 44, 57, 62, 72])
        return VStack(spacing: 0) {
            fixedRecords {
                recordBand(height: recordHeaderHeight) { fixedName("合约", header: true) }
                ForEach(orders) { order in
                    recordBand(height: recordRowHeight) { fixedName(tradeContractName(order.symbol)) }
                    if rejectionReason(order) != nil {
                        recordBand(height: 23) { fixedName("拒单原因") }
                    }
                }
            } right: {
                recordBand(height: recordHeaderHeight) {
                    recordGrid(layout, ["状态", "开平", "委托价", "成交/委托", "时间"], header: true)
                }
                ForEach(orders) { order in
                    recordBand(height: recordRowHeight) {
                        recordGrid(layout, [order.stateText, recordAction(order.direction, order.offset),
                            tradePrice(order.price, option: false),
                            "\(max(0, order.quantity - order.remaining))/\(order.quantity)",
                            recordTime(order.time_ns)],
                            colors: [nil, order.direction == "BUY" ? MarketPalette.up : MarketPalette.down, nil, nil, nil])
                    }
                    if let reason = rejectionReason(order) {
                        recordBand(height: 23) {
                            Text(reason).font(.system(size: 13)).foregroundStyle(MarketPalette.up)
                                .lineLimit(1).truncationMode(.tail)
                                .frame(width: layout.widths.reduce(0, +) + layout.gap * CGFloat(layout.widths.count - 1), alignment: .leading)
                        }.accessibilityLabel(reason)
                    }
                }
            }
            if orders.isEmpty { Text("暂无委托或未取得数据").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func compactOrderRow(_ o: CloudSnapshot.Order, layout: RecordLayout, pending: Bool) -> some View {
        let common = [tradeContractName(o.symbol), o.stateText, recordAction(o.direction, o.offset),
                      tradePrice(o.price, option: false), String(o.quantity)]
        let values = common + (pending ? ["撤单"] : [String(max(0, o.quantity - o.remaining)), String(max(0, o.remaining))])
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
        Text(value).font(.system(size: 13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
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
    private func beginClose(_ p: CloudSnapshot.Position, long: Bool) {
        IndicatorKeyboard.dismiss()
        if selected?.symbol != p.symbol { selectHolding(p.symbol) }
        closePrice = effectivePrice(buy: !long).map { String($0) } ?? ""
        closeQuantity = max(1, selectedQuantity)
        let yesterday = long ? p.close_long_his : p.close_short_his
        let today = long ? p.close_long_today : p.close_short_today
        closeToday = (p.symbol.hasPrefix("SHFE.") || p.symbol.hasPrefix("INE."))
            && p.split_close_capacity_supported == true
            && (yesterday ?? 0) < closeQuantity && (today ?? 0) >= closeQuantity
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
        guard closingSide == long, session.canTrade,
              TradeQuotePolicy.matchesConfirmedContract(confirmed: closingSymbol, selected: selected?.symbol),
              closingQuantityAllowed(closeQuantity) else { return false }
        if let available = availableForCloseOffset(long), closeQuantity > available { return false }
        return validPrice(Double(closePrice))
    }
    @ViewBuilder private var confirmationContent: some View {
        if let side = closingSide { closingBar(side) }
        else if let id = cancelID { cancelConfirmationBar(id) }
        else if let action = pendingAction { orderConfirmationBar(action) }
    }

    private func confirmationRow<Content: View>(_ label: String, @ViewBuilder value: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(label).foregroundStyle(quickDialogText.opacity(0.8))
            Spacer(minLength: 8)
            value().foregroundStyle(quickDialogText).monospacedDigit()
        }.font(.system(size: 15)).frame(minHeight: 32)
    }

    private func confirmationCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func confirmationPanel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(title).font(.system(size: 18)).foregroundStyle(quickDialogText).frame(maxWidth: .infinity)
            Text("交易明细").font(.system(size: 13)).foregroundStyle(quickDialogText.opacity(0.8))
            Text("当前交易账户：默认模拟账户").font(.system(size: 15))
            content()
        }.padding(20).frame(maxWidth: .infinity)
            .foregroundStyle(quickDialogText)
            .background(CandleAppearance.color(dialogRGB,fallback:MarketPalette.surface), in: RoundedRectangle(cornerRadius: 7))
            .environment(\.colorScheme, dialogDark ? .dark : .light)
    }
    private func confirmationButtons(_ title: String, tint: Color, enabled: Bool,
                                     cancel: @escaping () -> Void, confirm: @escaping () -> Void) -> some View {
        HStack(spacing: 15) {
            Button(action: cancel) {
                Text("取消").font(.system(size: 16)).frame(maxWidth: .infinity).frame(height: 38)
                    .foregroundStyle(dialogCancelText)
                    .background(CandleAppearance.color(dialogCancelRGB,fallback:MarketPalette.raised), in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain)
            Button(action: confirm) {
                Text("确认").font(.system(size: 16)).frame(maxWidth: .infinity).frame(height: 38)
                    .foregroundStyle(.white)
                    .background(quickDialogRed.opacity(enabled ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain).disabled(!enabled)
        }
    }
    private func closingBar(_ long: Bool) -> some View {
        let available = availableForCloseOffset(long)
        let closeType = requiresSplit ? (closeToday ? "平今" : "平昨") : "平仓"
        return confirmationPanel("是否确认下单") {
            confirmationCard {
                Text(tradeContractName(closingSymbol ?? "--") + "，" + priceModeDetail(priceMode, tradePrice(Double(closePrice), option: selected?.isOption == true)))
                    .font(.system(size: 15))
                Text((long ? "卖出" : "买入") + closeType + "，\(closeQuantity)手")
                    .font(.system(size: 15)).foregroundStyle(long ? quickSell : quickBuy)
                if requiresSplit {
                    Picker("平仓类型", selection: $closeToday) {
                        Text("平昨").tag(false)
                        Text("平今").tag(true)
                    }.pickerStyle(.segmented)
                    if selectedPosition?.split_close_capacity_supported != true {
                        Text("分类可平量未知，以柜台校验为准").font(.caption).foregroundStyle(Color.yellow)
                    }
                }
                if let available, closeQuantity > available {
                    Text("可平\(available)手，请取消后调整手数").font(.caption).foregroundStyle(Color.yellow)
                }
                tradeQuoteNotice
            }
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
        let price = closePrice, qty = String(closeQuantity)
        closingSide = nil; closingSymbol = nil; closeConfirm = false
        quickSubmittedID = nil
        Task {
            let id = await session.submit(symbol: symbol, direction: direction, offset: offset, price: price, quantity: qty)
            if quickOnly { quickSubmittedID = id }
        }
    }
    private func cancelConfirmationBar(_ id: String) -> some View {
        let order = session.snapshot?.orders?.first(where: { $0.id == id })
        return confirmationPanel("是否确认撤单") {
            confirmationCard {
                if let order {
                    Text(tradeContractName(order.symbol) + "，" + tradePrice(order.price, option: false)).font(.system(size: 15))
                    Text("撤销" + recordAction(order.direction, order.offset) + "，\(order.remaining)手")
                        .font(.system(size: 15)).foregroundStyle(order.direction == "BUY" ? quickBuy : quickSell)
                } else { Text("委托状态暂不可用").font(.subheadline) }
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
                    Text(tradeContractName(draft.symbol) + "，" + priceModeDetail(draft.priceMode, tradePrice(Double(draft.price), option: selected?.isOption == true)))
                        .font(.system(size: 15))
                    Text((draft.action == "开多" ? "买入开仓" : "卖出开仓") + "，\(draft.quantity)手")
                        .font(.system(size: 15)).foregroundStyle(draft.action == "开多" ? quickBuy : quickSell)
                    if draft.priceMode != .limit && !quoteCurrentOrPaused(draft.sourceStamp) {
                        Text("取价时行情陈旧或未知，请核对价格").font(.caption).foregroundStyle(Color.yellow)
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
