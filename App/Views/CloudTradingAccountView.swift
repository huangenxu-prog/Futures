
import SwiftUI
import Combine
import UIKit
import Foundation
import Security

// Presentation adapter only; the wire model has no UI/model dependency.
private extension CloudSnapshot.InstrumentMetadata {
    var option: PaperOptionDetails? {
        guard isOption, let underlying, let side, let strike else { return nil }
        return PaperOptionDetails(underlying: underlying, side: side, strike: strike)
    }
}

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
    private static let bundleKind = "credentials-v1"
    private static let legacyKinds = ["gateway", "username", "password", "broker-account", "broker-password", "session", "session-live"]
    static func saved(_ address: String) -> TradeSavedLogin? {
        let item = read(address, kind: bundleKind)
        guard item.readable, let value = item.value else { return nil }
        return try? JSONDecoder().decode(TradeSavedLogin.self, from: Data(value.utf8))
    }
    static func settings(_ address: String) -> TradeSavedLogin {
        if let record = saved(address) { return record }
        // Older settings may prefill the form, but never silently authorize login.
        return TradeSavedLogin(key: load(address), username: load(address, kind: "username"),
            password: load(address, kind: "password"), brokerAccount: load(address, kind: "broker-account"),
            brokerPassword: load(address, kind: "broker-password"), manuallyLoggedOut: true)
    }
    static func remember(_ record: TradeSavedLogin, address: String) -> Bool {
        guard record.complete, let bytes = try? JSONEncoder().encode(record),
              let value = String(data: bytes, encoding: .utf8), save(value, address: address, kind: bundleKind) else { return false }
        for kind in legacyKinds { _ = remove(address, kind: kind) }
        NotificationCenter.default.post(name: .qihuiPersonalConfigChanged, object: nil)
        return true
    }
    static func clear(_ address: String) -> Bool {
        ([bundleKind] + legacyKinds).map { remove(address, kind: $0) }.allSatisfy { $0 }
    }
    static func remove(_ address: String, kind: String = "gateway") -> Bool {
        guard let q = query(address, kind: kind) else { return false }
        let status = SecItemDelete(q as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}


// Personal configuration backup bridge; no session token, order, or trading API is exported.
@MainActor enum CloudTradeBackupAccess {
    static func capture(_ address: String) -> TradeSavedLogin? {
        let value = TradeKeychain.settings(address)
        return value.complete ? value : nil
    }
    static var canRestore: Bool {
        !CloudTradeSession.shared.signedIn && !CloudTradeSession.shared.busy
    }
    static func restore(_ record: TradeSavedLogin?, address: String) -> Bool {
        guard canRestore else { return false }
        guard var value = record else { return TradeKeychain.clear(address) }
        value.manuallyLoggedOut = true
        return TradeKeychain.remember(value, address: address)
    }
}

private enum CloudTradeError: LocalizedError {
    case invalidURL, rejected, unavailable, expired, replaced, preopenLoginFailed, conflict, incompatible, storage
    var isSessionExpiry: Bool {
        switch self { case .expired, .replaced: return true; case .preopenLoginFailed: return true; default: return false }
    }
    static func authenticationFailure(_ response: HTTPURLResponse) -> Self {
        switch response.value(forHTTPHeaderField: "X-Qihui-Session-Reason") {
        case "session_replaced": return .replaced
        case "preopen_relogin_failed": return .preopenLoginFailed
        default: return .expired
        }
    }
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "请输入有效的 HTTPS 交易网关地址"
        case .rejected: return "登录或授权失败，请检查快期账户、银河期货账户及网关访问密钥"
        case .unavailable: return "交易网关或快期服务暂不可用"
        case .expired: return "交易会话已失效，请重新登录。"
        case .replaced: return "交易账户已在其他终端登录，请重新登录。"
        case .preopenLoginFailed: return "开盘前重新登录失败，请重新登录。"
        case .conflict: return "交易会话正在处理或关闭，请稍后重试"
        case .incompatible: return "交易服务协议不匹配，请更新服务端"
        case .storage: return "登录信息未能安全保存，请检查设备钥匙串"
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

    private var accessKey = ""
    private var endpoint: URL?
    private var generation = UUID()
    var orderGeneration: UUID { generation }
    private var snapshotStreamRun: UUID?
    private var separateOrderFeedback = false
    private(set) var directOpenSupported = false
    private(set) var directCloseSupported = false
    var snapshotUsable: Bool { snapshot?.snapshot_ready == true }
    private var activeAddress = ""
    private var recovering = false
    private var loginRejected = false
    private var manualLogout = false
    // Owner 2026-12-15: one automatic login attempt until a usable SDK snapshot
    // arrives, or the app returns to the foreground. Never replay an order.
    private var automaticRecoveryAttempted = false
    func allowManualLogin() { manualLogout = false; loginRejected = false; automaticRecoveryAttempted = false }
    func beginForegroundRecovery() { automaticRecoveryAttempted = false }
    private var feedbackScope: TradeFeedbackScope?
    private var feedbackTracker = TradeFeedbackTracker()
    private let orderChanges = PassthroughSubject<[CloudSnapshot.Order], Never>()
    private var feedbackTask: Task<Void, Never>?
    @Published private(set) var sdkTradeNotice: String?
    private var sdkTradeNoticeTask: Task<Void, Never>?
    // Display-only, so an asynchronous order-waiting banner cannot overwrite
    // an authoritative SDK rejection. Reuse the existing four-second window.
    private func showSDKTradeNotice(_ message: String) {
        sdkTradeNoticeTask?.cancel()
        sdkTradeNotice = message
        sdkTradeNoticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard !Task.isCancelled, let self, self.sdkTradeNotice == message else { return }
            self.sdkTradeNotice = nil
        }
    }
    private func clearSDKTradeNotice() {
        sdkTradeNoticeTask?.cancel()
        sdkTradeNotice = nil
    }
    private func showFeedback(_ message: String) {
        feedbackTask?.cancel()
        actionMessage = message
        // Every new feedback event owns a fresh four-second display window.
        // Dismissal never mutates the authoritative order or feedback tracker.
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard !Task.isCancelled, let self, self.actionMessage == message else { return }
            self.actionMessage = nil
        }
    }
    #if DEBUG
    // Explicit simulator-only SDK-shaped presentation fixture. No endpoint,
    // credentials, token, order capability, or production account is installed.
    private var holdingAcceptanceProbe: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("-holding-chart-acceptance-test")
            && arguments.contains("-detail-pager-ui-test")
            && arguments.contains("-pinned-quote-ui-test")
    }

    private init() {
        guard holdingAcceptanceProbe else { return }
        let fixture = """
        {"account":{"risk_text":"--"},"protocol_version":1,"snapshot_ready":true,
         "position_totals":{"lots":5},"working_orders":[],"held_symbols":["DCE.m2705","CZCE.SR2705"],
         "instrument_metadata":{"DCE.m2705":{"ins_class":"FUTURE"},"CZCE.SR2705":{"ins_class":"FUTURE"}},
         "positions":[{"symbol":"DCE.m2705","long":2,"short":0,"default_quantity_long":2,"default_quantity_short":0,"closable_long":2},
                      {"symbol":"CZCE.SR2705","long":0,"short":3,"default_quantity_long":0,"default_quantity_short":3,"closable_short":3}]}
        """
        snapshot = try! JSONDecoder().decode(CloudSnapshot.self, from: Data(fixture.utf8))
        signedIn = true
        precondition(!canTrade)
    }

    func showLayoutProbeFeedback() { showFeedback("布局测试 · 非真实委托") }
    #endif
    private func reconcile(_ data: CloudSnapshot) {
        reconcileOrders(data.orders ?? [])
    }
    private func reconcileOrders(_ rows: [CloudSnapshot.Order]) {
        orderChanges.send(rows)
        let updates = feedbackTracker.reconcile(rows)
        // Keep the existing single notice. Prefer a terminal update, then the
        // server's newest-first order. All orders remain in the account list.
        guard let order = updates.first(where: { $0.terminal }) ?? updates.first else { return }
        showFeedback(order.feedback_text)
    }
    private func install(_ data: CloudSnapshot, token: String, url: URL, address: String, record: TradeSavedLogin) {
        let scope = TradeFeedbackScope(endpoint: url, record: record)
        clearSDKTradeNotice()
        if feedbackScope != scope {
            feedbackTask?.cancel(); actionMessage = nil
            feedbackTracker = TradeFeedbackTracker()
        }
        feedbackScope = scope
        self.token = token; endpoint = url; accessKey = record.key; activeAddress = address
        generation = UUID()
        reconcile(data)
        separateOrderFeedback = data.order_feedback_supported == true
        directOpenSupported = data.direct_open_supported == true
        directCloseSupported = data.direct_close_supported == true
        snapshot = data; signedIn = true
        error = nil
    }
    // Reuse the existing login endpoint and saved credentials. A foreground
    // recovery never authorizes legacy, explicitly stopped or replaced sessions.
    func recover(address: String, automatic: Bool = false) async {
        guard !busy, !signedIn, !recovering, !Task.isCancelled else { return }
        let record: TradeSavedLogin
        if automatic {
            guard !manualLogout, !loginRejected, !automaticRecoveryAttempted,
                  let saved = TradeKeychain.saved(address), saved.complete,
                  !saved.manuallyLoggedOut else { return }
            automaticRecoveryAttempted = true
            record = saved
        } else {
            allowManualLogin()
            var settings = TradeKeychain.settings(address)
            guard settings.complete else { return }
            settings.manuallyLoggedOut = false
            guard TradeKeychain.remember(settings, address: address) else {
                error = CloudTradeError.storage.localizedDescription; return
            }
            record = settings
        }
        recovering = true
        defer { recovering = false }
        await login(address: address, record: record)
    }
    @Published private(set) var actionMessage: String?
    var canTrade: Bool { signedIn && endpoint != nil && token != nil }
    // Only the direct SDK gateway endpoints. No prepare/confirm fallback,
    // repricing, or automatic retry after the user confirms.
    func submitOpen(_ intent: ConfirmedOpenIntent) async {
        guard canTrade, generation == intent.generation, let url = endpoint, let token else {
            showFeedback("交易连接不可用，未发送委托"); return
        }
        let current = generation
        let route: TradeRoute = intent.isClose ? .submitClose : .submitOpen
        feedbackTracker.trackOrder(intent.id)
        showFeedback("正在提交委托")
        do {
            let reply = try await request(base: url, action: route, key: accessKey, token: token, body: intent.fields)
            guard generation == current, signedIn else { return }
            if feedbackTracker.waitingForOrderFeedback(intent.id) {
                showFeedback(reply.message ?? "网关已接收委托，等待SDK回报")
            }
        } catch {
            guard generation == current, signedIn else { return }
            if feedbackTracker.waitingForOrderFeedback(intent.id) {
                showFeedback("提交结果未确认，请查看委托列表，勿重复下单。编号：" + intent.id)
            }
            if let failure = error as? CloudTradeError, failure.isSessionExpiry {
                expireSession(failure)
            }
        }
    }
    func cancel(_ id: String) async {
        guard signedIn, let url = endpoint, let token else { return }
        let current = generation
        feedbackTracker.trackCancel(id)
        do {
            let reply = try await request(base: url, action: .cancel, key: accessKey, token: token, body: TradeWireV1.cancel(id))
            guard generation == current, signedIn else { return }
            if feedbackTracker.waitingForCancel(id) {
                showFeedback(reply.message ?? "网关已接收撤单指令，等待SDK回报")
            }
        } catch {
            guard generation == current, signedIn else { return }
            if feedbackTracker.waitingForCancel(id) {
                showFeedback("撤单结果未确认，请核对委托状态")
            }
            if let failure = error as? CloudTradeError, failure.isSessionExpiry {
                expireSession(failure)
            }
        }
    }
    private let http: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 80
        config.timeoutIntervalForResource = 85
        return URLSession(configuration: config, delegate: TradeRedirectGuard(), delegateQueue: nil)
    }()
    func reportReprice(_ message: String) { showFeedback(message) }

    // Explicit one-shot cancel/reissue, using the existing SDK event stream.
    // Never retry or replay a mutation automatically.
    func replaceOrder(_ original: CloudSnapshot.Order, price: Double, generation expected: UUID) async {
        guard canTrade, generation == expected, price.isFinite, price > 0,
              let url = endpoint, let token,
              let current = snapshot?.orders?.first(where: { $0.id == original.id }),
              current.symbol == original.symbol, current.direction == original.direction,
              current.offset == original.offset, current.quantity == original.quantity,
              current.status == "ALIVE", current.potentiallyOpen,
              current.is_dead != true, current.is_error != true, current.remaining > 0,
              current.price != price,
              (current.offset == "OPEN" ? directOpenSupported : directCloseSupported)
        else { showFeedback("挂单状态已变化或交易接口不可用，未改价"); return }
        feedbackTracker.trackCancel(current.id)
        let (updates, continuation) = AsyncStream<CloudSnapshot.Order>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let observer = orderChanges.sink { rows in
            if let row = rows.first(where: { $0.id == current.id }) {
                _ = continuation.yield(row)
            }
        }
        // [用户截图取消] 等待真实撤单终态，不设10秒业务截止。
        // Losing the account snapshot or foreground cancels the confirmed intent.
        let lifecycle = $snapshot.dropFirst().sink { value in
            if case nil = value { continuation.finish() }
        }
        let foreground = NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { _ in continuation.finish() }
        defer { observer.cancel(); lifecycle.cancel(); foreground.cancel(); continuation.finish() }
        showFeedback("正在撤销原委托，等待SDK回报")
        do {
            _ = try await request(base: url, action: .cancel, key: accessKey, token: token, body: TradeWireV1.cancel(current.id))
        } catch {
            if generation == expected, signedIn {
                showFeedback("撤单结果未确认，未重报，请核对原委托")
                if let failure = error as? CloudTradeError, failure.isSessionExpiry { expireSession(failure) }
            }
            return
        }
        for await final in updates {
            guard !Task.isCancelled, generation == expected, signedIn else { return }
            guard UIApplication.shared.applicationState == .active else {
                showFeedback("交易连接或操作已中断，未重报，请核对原委托")
                return
            }
            guard final.status == "FINISHED" || final.is_dead == true || final.is_error == true else { continue }
            if final.status == "FINISHED", final.is_dead == true, final.is_error == false, final.remaining == 0 {
                showFeedback("原委托已全部成交，无需改价")
                return
            }
            guard let intent = current.replacementIntent(after: final, price: price, generation: expected),
                  (intent.isClose ? directCloseSupported : directOpenSupported)
            else {
                showFeedback("原委托已结束，未确认可安全重报，请核对")
                return
            }
            // Existing direct submission path owns the new unique order ID.
            await submitOpen(intent)
            return
        }
        if generation == expected, signedIn {
            showFeedback("未收到明确撤单终态，未重报，请核对原委托")
        }
    }
    func saveAndConnect(address: String, record: TradeSavedLogin) async -> Bool {
        guard !busy, !signedIn, record.complete, validEndpoint(address) != nil else {
            error = CloudTradeError.invalidURL.localizedDescription; return false
        }
        allowManualLogin()
        guard TradeKeychain.remember(record, address: address) else {
            error = CloudTradeError.storage.localizedDescription; return false
        }
        await login(address: address, record: record)
        return true
    }
    private func validEndpoint(_ address: String) -> URL? {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.host != nil, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else { return nil }
        return parts.url
    }
    private func login(address: String, record: TradeSavedLogin) async {
        guard !busy, !signedIn, record.complete, let url = validEndpoint(address) else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            let reply = try await request(base: url, action: .login, key: record.key, token: nil,
                body: TradeWireV1.login(record))
            try Task.checkCancellation()
            guard let session = reply.token, !session.isEmpty, let data = reply.snapshot, data.supportsV1 else {
                throw CloudTradeError.incompatible
            }
            install(data, token: session, url: url, address: address, record: record)
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            if let failure = error as? CloudTradeError {
                switch failure {
                case .rejected, .incompatible:
                    loginRejected = true
                    var stopped = record
                    stopped.manuallyLoggedOut = true
                    if !TradeKeychain.remember(stopped, address: address) {
                        _ = TradeKeychain.clear(address)
                    }
                default: break
                }
            }
        }
    }
    // No fixed polling. Server events are the source of account and ticket state.
    // Reconnect delays apply only after a broken connection, not data delivery.
    private let streamHTTP: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 7 * 24 * 3600
        return URLSession(configuration: config, delegate: TradeRedirectGuard(), delegateQueue: nil)
    }()
    private func events(path: String, fields: [String:String]?,
                        onReply: (CloudReply) throws -> Void) async throws {
        guard signedIn, let url = endpoint, let token else { throw CloudTradeError.expired }
        let current = generation
        var req = URLRequest(url: url.appendingPathComponent("v1/trade/stream").appendingPathComponent(path))
        req.httpMethod = fields == nil ? "GET" : "POST"
        req.setValue(accessKey, forHTTPHeaderField: "X-Qihui-Access")
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let fields {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(fields)
        }
        let (bytes,response) = try await streamHTTP.bytes(for: req)
        guard let http = response as? HTTPURLResponse else { throw CloudTradeError.unavailable }
        if http.statusCode == 401 { throw CloudTradeError.authenticationFailure(http) }
        if http.statusCode == 403 { throw CloudTradeError.rejected }
        guard http.statusCode == 200,
              http.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("text/event-stream") == true else {
            throw CloudTradeError.unavailable
        }
        // The gateway emits one complete JSON object on each SSE data line.
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard generation == current, signedIn else { throw CancellationError() }
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            let reply = try JSONDecoder().decode(CloudReply.self, from: Data(payload.utf8))
            if reply.session_error == "session_replaced" { throw CloudTradeError.replaced }
            try onReply(reply)
        }
        try Task.checkCancellation()
        throw CloudTradeError.unavailable
    }
    private func expireSession(_ reason: CloudTradeError = .expired) {
        clearSDKTradeNotice()
        generation = UUID()
        snapshotStreamRun = nil
        token = nil; endpoint = nil; accessKey = ""
        snapshot = nil; latencyMS = nil; signedIn = false
        // A normal expiry may recover on the existing foreground task. A
        // reported replacement must remain stopped even across app restarts.
        if case .replaced = reason {
            manualLogout = true
            if !activeAddress.isEmpty, var record = TradeKeychain.saved(activeAddress) {
                record.manuallyLoggedOut = true
                if !TradeKeychain.remember(record, address: activeAddress) {
                    _ = TradeKeychain.clear(activeAddress)
                }
            }
        }
        error = reason.localizedDescription
    }
    func followSnapshots() async {
        #if DEBUG
        if holdingAcceptanceProbe { return }
        #endif
        let current = generation
        let run = UUID()
        snapshotStreamRun = run
        // A separate event stream owns feedback for new gateways, avoiding
        // older account frames reverting the order-feedback state.
        let orderTask = Task { [weak self] in
            await self?.followOrderFeedback(generation: current, run: run)
        }
        defer { orderTask.cancel() }
        // A previously visible page may have stopped consuming events.
        // Do not authorize trading from a retained snapshot on re-entry.
        snapshot = nil; latencyMS = nil
        defer {
            if snapshotStreamRun == run && generation == current {
                snapshotStreamRun = nil
                snapshot = nil; latencyMS = nil
            }
        }
        var retry = TradeReconnectBackoff()
        while !Task.isCancelled && signedIn && generation == current && snapshotStreamRun == run {
            retry.begin()
            let started = ProcessInfo.processInfo.systemUptime
            var first = true
            do {
                try await events(path: "snapshot", fields: nil) { reply in
                    guard snapshotStreamRun == run, generation == current else { throw CancellationError() }
                    guard let data = reply.snapshot, data.supportsV1 else { throw CloudTradeError.incompatible }
                    directOpenSupported = data.direct_open_supported == true
                    directCloseSupported = data.direct_close_supported == true
                    let previousPreopen = snapshot?.preopen_login
                    snapshot = data; error = nil
                    if let login = data.preopen_login, login != previousPreopen, login.needsAttention {
                        showFeedback(login.displayText)
                    }
                    if data.snapshot_ready { automaticRecoveryAttempted = false }
                    if first {
                        latencyMS = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
                        first = false
                    }
                    retry.delivered()
                    if !separateOrderFeedback { reconcile(data) }
                    // Keep the existing reconnect reminder. Owner 2026-12-28
                    // additionally approved exact native -20003/320 notices.
                    if let notice = reply.tradeReconnectNotice { showFeedback(notice) }
                    if let notice = reply.tradeSessionNotice { showSDKTradeNotice(notice) }
                }
            } catch {
                guard !Task.isCancelled, generation == current, snapshotStreamRun == run else { return }
                if let failure = error as? CloudTradeError, failure.isSessionExpiry {
                    expireSession(failure)
                    return
                }
                // Losing the read stream is not proof that the broker session ended.
                // Retain the existing authorization and reconnect only the SSE stream.
                snapshot = nil; latencyMS = nil
                self.error = "交易连接中断，正在重连。"
                do { try await Task.sleep(for: .seconds(retry.failureDelay())) } catch { return }
            }
        }
    }
    private func followOrderFeedback(generation current: UUID, run: UUID) async {
        guard separateOrderFeedback else { return }
        var retry = TradeReconnectBackoff()
        while !Task.isCancelled && signedIn && generation == current && snapshotStreamRun == run {
            retry.begin()
            do {
                try await events(path: "orders", fields: nil) { reply in
                    guard !Task.isCancelled, generation == current, snapshotStreamRun == run else {
                        throw CancellationError()
                    }
                    guard let rows = reply.order_feedback else { throw CloudTradeError.incompatible }
                    retry.delivered()
                    reconcileOrders(rows)
                }
            } catch {
                guard !Task.isCancelled, generation == current, snapshotStreamRun == run else { return }
                if let failure = error as? CloudTradeError, failure.isSessionExpiry {
                    expireSession(failure)
                    return
                }
                do { try await Task.sleep(for: .seconds(retry.failureDelay())) } catch { return }
            }
        }
    }
    func followTicket(_ fields: [String:String], onTicket: (CloudTicket?) -> Void) async {
        #if DEBUG
        if holdingAcceptanceProbe { return }
        #endif
        let current = generation
        var retry = TradeReconnectBackoff()
        while !Task.isCancelled && signedIn && generation == current {
            retry.begin()
            do {
                try await events(path: "ticket", fields: fields) { reply in
                    guard let ticket = reply.ticket else { throw CloudTradeError.incompatible }
                    retry.delivered()
                    onTicket(ticket)
                }
            } catch {
                guard !Task.isCancelled, generation == current else { return }
                if let failure = error as? CloudTradeError, failure.isSessionExpiry {
                    expireSession(failure)
                    return
                }
                onTicket(nil)
                do { try await Task.sleep(for: .seconds(retry.failureDelay())) } catch { return }
            }
        }
    }
    func logout() async {
        guard !busy else { return }
        busy = true
        let url = endpoint, session = token, key = accessKey
        manualLogout = true
        var stored = true
        if !activeAddress.isEmpty, var record = TradeKeychain.saved(activeAddress) {
            record.manuallyLoggedOut = true
            stored = TradeKeychain.remember(record, address: activeAddress)
            if !stored { stored = TradeKeychain.clear(activeAddress) }
        }
        generation = UUID(); snapshotStreamRun = nil; snapshot = nil; signedIn = false; latencyMS = nil
        feedbackTask?.cancel(); actionMessage = nil
        clearSDKTradeNotice()
        feedbackTracker = TradeFeedbackTracker()
        feedbackScope = nil
        token = nil; endpoint = nil; accessKey = ""; error = nil
        defer { busy = false }
        if let url, let session {
            do { _ = try await request(base: url, action: .logout, key: key, token: session, body: [:]) }
            catch { self.error = "已退出本机账户，服务端退出结果未确认" }
        }
        if !stored { error = "退出成功，但本机安全存储清理失败，请检查交易设置" }
    }
    // Read-only, on demand. Does not change login, snapshot or order state.
    func profitCalendar(year: Int, day: String? = nil, expireOnUnauthorized: Bool = true) async throws -> ProfitCalendarResponse {
        guard signedIn, let endpoint, let token,
              var parts = URLComponents(url: endpoint.appendingPathComponent("v1/trade/profit-calendar"), resolvingAgainstBaseURL: false) else {
            throw CloudTradeError.expired
        }
        let currentGeneration = generation
        parts.queryItems = [URLQueryItem(name: "year", value: String(year)), URLQueryItem(name: "basis", value: ProfitCalendarResponse.closeBasis)]
        if let day { parts.queryItems?.append(URLQueryItem(name: "day", value: day)) }
        guard let url = parts.url else { throw CloudTradeError.invalidURL }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue(accessKey, forHTTPHeaderField: "X-Qihui-Access")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await http.data(for: request)
        guard signedIn, generation == currentGeneration, !Task.isCancelled else { throw CancellationError() }
        if let response = response as? HTTPURLResponse, response.statusCode == 401 {
            let failure = CloudTradeError.authenticationFailure(response)
            if expireOnUnauthorized { expireSession(failure) }
            throw failure
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw CloudTradeError.unavailable }
        let result = try JSONDecoder().decode(ProfitCalendarResponse.self, from: data)
        guard result.isValid(for: year) else { throw CloudTradeError.incompatible }
        return result
    }

    private func request(base: URL, action: TradeRoute, key: String, token: String?, body: [String:String]?) async throws -> CloudReply {
        var req = URLRequest(url: base.appendingPathComponent("v1/trade").appendingPathComponent(action.rawValue))
        req.httpMethod = action.isRead ? "GET" : "POST"
        if action.shortRequest { req.timeoutInterval = 10 }
        req.setValue(key, forHTTPHeaderField: "X-Qihui-Access")
        if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await http.data(for: req)
        guard let response = response as? HTTPURLResponse else { throw CloudTradeError.unavailable }
        let status = response.statusCode
        switch status {
        case 200:
            do { return try JSONDecoder().decode(CloudReply.self, from: data) }
            catch { throw CloudTradeError.incompatible }
        case 401: throw token == nil ? CloudTradeError.rejected : CloudTradeError.authenticationFailure(response)
        case 403: throw CloudTradeError.rejected
        case 409: throw CloudTradeError.conflict
        case 429: throw CloudTradeError.conflict
        default: throw NSError(domain: "QihuiTrade", code: status, userInfo: [NSLocalizedDescriptionKey: (try? JSONDecoder().decode(CloudReply.self, from: data).message) ?? ("交易服务 HTTP " + String(status) + "，请重试")])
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
    @Environment(\.qihuiLayout) private var layout
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = CloudTradeSession.shared
    @AppStorage("qihui.trade.endpoint.v1") private var address = "https://43.143.5.184"
    @State private var showConnectionSettings = false
    @State private var showSessionReplaced = false
    @State private var cancelID: String?
    @AppStorage("qihui.trade.quick-order.v2") private var quickOrder = false
    @AppStorage("qihui.trade.show-options.v1") private var showOptions = true
    @State private var expandedOrderID: String?
    @State private var repriceOrder: CloudSnapshot.Order?
    @State private var repricePrice = ""
    @State private var repriceGeneration: UUID?
    @State private var repriceManual = true
    @State private var showManualReprice = false
    @State private var repriceTick: Double?
    @FocusState private var repriceInputFocused: Bool
    @State private var repriceQuoteTime = ""
    @State private var fetchingReprice = false
    @State private var showReprice = false
    @Environment(\.futuresCatalog) private var catalog
    @State private var selected: PaperContract?
    @State private var selecting = false
    @State private var selectingOptionChain = false
        @State private var ticketRefreshID = UUID()
    @State private var expandedHolding: String?
    @State private var detailedQuote: MarketDataService.ContractQuote?
    @State private var optionQuote: MarketDataService.OptionQuote?
    @State private var chartQuote: MarketDataService.ContractQuote?
    @State private var chartProduct: FuturesInstrument?
    @State private var showHoldingChart = false
    @State private var holdingChartRequest: String?
    @AppStorage("qihui.change.basis.v1") private var changeBasis = "settlement"
    @State private var selectionRequest = UUID()
    private enum PriceMode: String, CaseIterable {
        case opponent = "对手价", queued = "排队价", latest = "最新价", limit = "限价"
    }
    @State private var tradeTicket: CloudTicket?
    @State private var loadedTicketKey = ""
    @State private var ticketUnavailable = false
    @State private var closingIntent: ConfirmedOpenIntent?
    @State private var pendingCloseType: String?
    @State private var priceMode: PriceMode = .opponent
    @State private var openingIntent: ConfirmedOpenIntent?
    @State private var selectedPrice = ""
    @FocusState private var priceInputFocused: Bool
    @State private var selectedQuantityText = "1"
    private var selectedQuantity: Int {
        get { Int(selectedQuantityText) ?? 0 }
        nonmutating set { selectedQuantityText = String(newValue) }
    }
    @State private var pendingAction: String?
    @State private var chooseCloseSide = false
    @State private var closingSide: Bool? = nil
    @State private var tab = "持仓"
    @State private var recordTradingDays: [String: Bool] = [:]
    @State private var recordCalendarScope = ""
    @State private var optionsMode = false
    @State private var lastFuture: PaperContract?
    @State private var lastOption: PaperContract?
    @State private var showAccount = false
    @State private var showProfitCalendar = false
    @State private var openedInitial = false
    var favoriteIDs: [String] = []
    var mainCodes: [String:String] = [:]
    var initialContract: PaperContract? = nil
    var nativeDetailNavigation = false
    var body: some View {
        let _ = themeRevision
        QihuiPageStack { tradePageLifecycle }
            .tint(MarketPalette.accent)
    }

    // Opaque view boundaries reduce SwiftUI type-check complexity. Modifier
    // order and the mounted layout are unchanged.
    private var tradePageBase: some View {
        Group {
            if layout.compactTrade {
                ScrollView(.vertical) { tradeContent.fixedSize(horizontal: false, vertical: true) }
            } else {
                tradeContent
            }
        }
        .scrollContentBackground(.hidden)
        .disabled(pendingAction != nil || cancelID != nil || closingSide != nil || showManualReprice)
        .overlay {
            if pendingAction != nil || cancelID != nil || closingSide != nil || showManualReprice {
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
        .toolbar(.visible, for: .navigationBar)
        .navigationBarBackButtonHidden(nativeDetailNavigation && (pendingAction != nil || cancelID != nil || closingSide != nil || showManualReprice))
        .navigationTitle(session.signedIn ? "银河期货" : "交易")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !inPageStack {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            if session.signedIn {
                ToolbarItem(placement: .topBarTrailing) { connectionIndicator }
            }
        }
    }

    private var tradePagePresentation: some View {
        tradePageBase
        .navigationDestination(isPresented: $selecting) {
            PaperContractPicker(instruments: catalog, favoriteIDs: favoriteIDs, mainCodes: mainCodes, optionsOnly: optionsMode) { c in
                choose(c); selecting = false
            }.environment(\.qihuiInPageStack,true)
        }
        .navigationDestination(isPresented: $selectingOptionChain) {
            if let contract = selected, let option = contract.option {
                TradeOptionPicker(underlying: option.underlying, name: contract.name) { c in
                    choose(c); selectingOptionChain = false
                }.environment(\.qihuiInPageStack, true)
            }
        }
        .navigationDestination(isPresented: $showProfitCalendar) {
            ProfitCalendarView(
                loadYear: { year in try await session.profitCalendar(year: year) },
                loadDay: { year, day in try await session.profitCalendar(year: year, day: day) },
                contractName: { symbol in tradeContractName(symbol) }
            )
        }
        .navigationDestination(isPresented: $showHoldingChart) {
            if let chartProduct, let chartQuote {
                InstrumentDetailView(instrument: chartProduct, selectedContract: chartQuote)
            }
        }
        .alert("对价跟进", isPresented: $showReprice, presenting: repriceOrder) { original in
            Button("确认改价") {
                guard let expected = repriceGeneration, let price = Double(repricePrice) else { return }
                Task { await session.replaceOrder(original, price: price, generation: expected) }
            }.disabled(!session.canTrade || !validRepricePrice(original))
            Button("取消", role: .cancel) {}
        } message: { original in
            Text(repriceMessage(original))
        }
        .sheet(isPresented: $showAccount) {
            NavigationStack {
                Form {
                    // Keep the rows mounted even when a live frame is
                    // temporarily absent. Never use stale values for trading.
                    Section {
                        LabeledContent("账户权益", value: money(session.snapshot?.account.balance))
                        LabeledContent("可用资金", value: money(session.snapshot?.account.available))
                        LabeledContent("占用保证金", value: money(session.snapshot?.account.margin))
                        LabeledContent("风险度", value: usage)
                        LabeledContent("浮动盈亏", value: money(session.snapshot?.account.float_profit))
                        LabeledContent("平仓盈亏", value: money(session.snapshot?.account.close_profit))
                        LabeledContent("累计手续费", value: money(session.snapshot?.account.commission))
                        LabeledContent("期权市值", value: money(session.snapshot?.account.market_value))
                        Toggle("快捷下单（免二次确认）", isOn: $quickOrder)
                        Text("开启后直接提交开仓及无需选择今昨仓的平仓；平今、平昨仍须明确选择。")
                            .font(.caption).foregroundStyle(.secondary)
                    } footer: {
                        if !session.snapshotUsable {
                            Text("账户快照待更新，未收到的数据以 -- 显示。")
                        }
                    }
                    Section("交易连接") {
                        LabeledContent("天勤认证（本次初始化）", value: (session.snapshot?.sdk_initialized_at).map { "已认证 · " + $0 } ?? "待确认")
                        LabeledContent("银河前置最近通知", value: session.snapshot?.front_last_notice ?? "无独立确认回执")
                        if let login = session.snapshot?.preopen_login {
                            LabeledContent("开盘前重登时间", value: login.scheduled_at)
                            Text(login.displayText).font(.caption).foregroundStyle(.secondary)
                        } else {
                            LabeledContent("开盘前重登", value: "尚无结果")
                        }
                        Text("这里只显示本次SDK初始化与最近原生通知，不表示报单连接持续在线。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("退出账户", role: .destructive) {
                        Task { await session.logout(); showAccount = false }
                    }.disabled(session.busy || !session.signedIn)
                }
                .navigationTitle("账户")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { showAccount = false }
                    }
                }
            }
        }
    }

    private var tradePageLifecycle: some View {
        tradePagePresentation
        .task(id: holdingChartRequest) {
            guard let symbol = holdingChartRequest else { return }
            await openHoldingChart(symbol)
        }
        .onDisappear { holdingChartRequest = nil }
        .task(id: "\(selectionRequest)-\(scenePhase)-\(session.signedIn)") {
            guard scenePhase == .active, session.signedIn, let c = selected else { return }
            let request = selectionRequest
            await followQuote(c, request: request)
        }
        .task(id: "ticket-\(ticketKey)-\(scenePhase)-\(session.signedIn)-\(ticketRefreshID)") {
            tradeTicket = nil; loadedTicketKey = ""; ticketUnavailable = false
            guard scenePhase == .active, session.signedIn, selected != nil else { return }
            let key = ticketKey
            await session.followTicket(previewTicketInput) { ticket in
                guard !Task.isCancelled, ticketKey == key, session.signedIn else { return }
                tradeTicket = ticket
                loadedTicketKey = ticket?.symbol == selected?.symbol ? key : ""
                ticketUnavailable = loadedTicketKey.isEmpty
            }
        }
        .onAppear {
            openInitialIfReady()
        }
        .onChange(of: session.error) { _, message in
            if message == CloudTradeError.replaced.localizedDescription {
                showSessionReplaced = true
            }
        }
        .alert("交易账户已在其他终端登录", isPresented: $showSessionReplaced) {
            Button("确定", role: .cancel) {}
        } message: {
            Text("本机交易已下线，请手动重新登录。")
        }
        .onChange(of: session.signedIn) { _, signedIn in
            if signedIn {
                openInitialIfReady()
            } else {
                pendingAction = nil; openingIntent = nil; cancelID = nil; closingSide = nil; closingIntent = nil; tradeTicket = nil; loadedTicketKey = ""
                expandedHolding = nil

                selected = nil; detailedQuote = nil; optionQuote = nil; openedInitial = false
                lastFuture = nil; lastOption = nil; optionsMode = false; tab = "持仓"
                recordTradingDays = [:]; recordCalendarScope = ""
            }
        }
        .navigationDestination(isPresented: $showConnectionSettings) { TradeConnectionSettingsView().environment(\.qihuiInPageStack,true) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { session.beginForegroundRecovery() }
        }
        .task(id: "\(address)-\(scenePhase)-\(session.signedIn)-\(!session.signedIn && showConnectionSettings)") {
            guard scenePhase == .active, !feedbackLayoutProbe else { return }
            if session.signedIn {
                await session.followSnapshots()
            } else if !showConnectionSettings {
                await session.recover(address: address, automatic: true)
            }
        }
    }
    private func connectDefault() async {
        if address == "https://8.153.96.190" || address == "https://8.153.96.190/" {
            address = "https://43.143.5.184"
        }
        await session.recover(address: address)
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
                    Task { await connectDefault() }
                }
                .buttonStyle(.borderedProminent)
            }
            if let message = session.error {
                Text(message).font(.caption).foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            if UIDevice.current.userInterfaceIdiom == .phone {
                // Use SwiftUI’s native link for the pushed phone settings page.
                NavigationLink {
                    TradeConnectionSettingsView().environment(\.qihuiInPageStack, true)
                } label: {
                    Text("交易设置")
                }
                .buttonStyle(.bordered).disabled(session.busy)
            } else {
                Button("交易设置") { showConnectionSettings = true }
                    .buttonStyle(.bordered).disabled(session.busy)
            }
            Text("首次配置或更换账户，请进入交易设置。")
                .font(.caption).foregroundStyle(MarketPalette.muted)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MarketPalette.background)
        .contentShape(Rectangle())
    }

    private var feedbackLayoutProbe: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-trade-feedback-layout-test")
        #else
        return false
        #endif
    }

    private var tradeOutline: Color { MarketPalette.divider }
    private var tradeStepFill: Color {
        dialogMode == .dark ? tradeRGB(0x292E38) : ThemePalette.color(.control)
    }
    private func tradeRGB(_ rgb: Int) -> Color {
        Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }
    private var tradeDisabledFill: Color { ThemePalette.color(.control) }
    @ViewBuilder private var tradeContent: some View {
        if session.signedIn || feedbackLayoutProbe {
            signedInPanel
        } else {
            loginPanel
        }
    }
    private var signedInPanel: some View {
        VStack(spacing: 0) {
            if let warning = ticketQuoteWarning {
                Text(warning).font(.system(size: 12)).foregroundStyle(Color.orange)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity).frame(height: 25)
                    .background(MarketPalette.background)
            }
            accountHeader.padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 8)
            VStack(spacing: 0) {
                tradeProductTabs
                #if DEBUG
                if feedbackLayoutProbe {
                    Button("测试反馈") { session.showLayoutProbeFeedback() }
                        .accessibilityIdentifier("trade.feedback.probe")
                }
                #endif
                orderPanel.padding(.horizontal, 15)
            }.padding(.bottom, 10)
                .background(MarketPalette.raised, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 10).padding(.bottom, 8)
            Divider()
            recordsPanel.frame(height: layout.compactTrade ? 240 : nil)
            if !session.snapshotUsable {
                Text("账户快照待更新，委托结果以SDK回报为准").font(.caption).foregroundStyle(Color.yellow)
            }
            if let message = session.error { Text(message).font(.caption).foregroundStyle(.red) }
        }
    }
    // [项目设计·用户2026-12-25明确授权] 个性化显示入口；不修改下单能力和记录。
    // 如果正在浏览期权，或SDK明确报告仍有期权持仓/挂单，保留入口以便管理。
    private var showOptionProductTab: Bool {
        if showOptions || optionsMode { return true }
        guard let snapshot = session.snapshot else { return false }
        return snapshot.positions.contains { ($0.long > 0 || $0.short > 0) && sdkOption($0.symbol) == true }
            || snapshot.working_orders.contains { sdkOption($0.symbol) == true }
    }
    private var tradeProductTabs: some View {
        HStack(spacing: 24) {
            ForEach(showOptionProductTab ? [false, true] : [false], id: \.self) { option in
                Button { switchTradeProduct(option) } label: {
                    VStack(spacing: 5) {
                        Text(option ? "期权" : "期货").font(.system(size: 17, weight: optionsMode == option ? .semibold : .regular))
                            .foregroundStyle(optionsMode == option ? MarketPalette.accent : MarketPalette.muted)
                        Capsule().fill(optionsMode == option ? MarketPalette.accent : Color.clear).frame(width: 12, height: 3)
                    }.frame(minWidth: 34, minHeight: 40)
                }.buttonStyle(.plain).accessibilityIdentifier(option ? "trade.product.option" : "trade.product.future")
            }
            Spacer()
            Button { showAccount = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: quickOrder ? "bolt.fill" : "bolt")
                    Text("快捷")
                }.font(.system(size: 12, weight: .medium))
                    .foregroundStyle(quickOrder ? MarketPalette.accent : MarketPalette.muted)
            }.buttonStyle(.plain).accessibilityLabel(quickOrder ? "快捷下单已开启，设置" : "快捷下单已关闭，设置")
            Button {
                guard selected != nil else { return }
                tradeTicket = nil; loadedTicketKey = ""; ticketUnavailable = false
                selectionRequest = UUID(); ticketRefreshID = UUID()
            } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 20, weight: .light)).frame(width: 34, height: 40)
            }.buttonStyle(.plain).foregroundStyle(MarketPalette.ink)
                .disabled(selected == nil).accessibilityLabel("刷新当前合约行情及交易数据")
        }.padding(.horizontal, 15).padding(.top, 3)
    }
    private func switchTradeProduct(_ option: Bool) {
        guard optionsMode != option else { return }
        if let selected {
            if selected.isOption { lastOption = selected } else { lastFuture = selected }
        }
        optionsMode = option; tab = "持仓"; expandedHolding = nil
        let previous = option ? lastOption : lastFuture
        if let previous {
            choose(previous)
        } else {
            selected = nil; detailedQuote = nil; optionQuote = nil
            tradeTicket = nil; loadedTicketKey = ""; ticketUnavailable = false
            selectedPrice = ""; selectedQuantityText = "1"; priceMode = .opponent
            selectionRequest = UUID()
        }
    }
    private func openInitialIfReady() {
        guard !openedInitial, initialContract != nil, session.signedIn else { return }
        openedInitial = true
        if let initialContract { choose(initialContract) }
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
        VStack(spacing: 9) {
            HStack(spacing: 5) {
                accountMetric("权益", money(session.snapshot?.account.balance, suffix: false))
                    .contentShape(Rectangle()).onTapGesture { showAccount = true }
                Rectangle().fill(MarketPalette.divider).frame(width: 1, height: 25)
                accountMetric("可用", money(session.snapshot?.account.available, suffix: false))
                    .contentShape(Rectangle()).onTapGesture { showAccount = true }
                Rectangle().fill(MarketPalette.divider).frame(width: 1, height: 25)
                Button { showProfitCalendar = true } label: {
                    accountProfitMetric("平仓盈亏", session.snapshot.flatMap { $0.snapshot_ready ? $0.account.close_profit : nil })
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityLabel("平仓盈亏")
                    .accessibilityHint("打开盈亏日历")
            }
            Rectangle().fill(MarketPalette.divider).frame(height: 1)
                .padding(.horizontal, 8)
            HStack(spacing: 5) {
                accountMetric("风险度", usage)
                    .contentShape(Rectangle()).onTapGesture { showAccount = true }
                Rectangle().fill(MarketPalette.divider).frame(width: 1, height: 25)
                accountMetric("手续费", money(session.snapshot?.account.commission, suffix: false))
                    .contentShape(Rectangle()).onTapGesture { showAccount = true }
                Rectangle().fill(MarketPalette.divider).frame(width: 1, height: 25)
                accountProfitMetric("持仓盈亏", session.snapshot?.displayPositionProfit)
                    .contentShape(Rectangle()).onTapGesture { showAccount = true }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 12)
        .background(MarketPalette.raised, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .accessibilityHint("平仓盈亏为账户快照的当日平仓盈亏，手续费单独显示")
        .accessibilityIdentifier("trade.account.summary")
    }
    private func accountMetric(_ label: String, _ value: String, color: Color = MarketPalette.ink) -> some View {
        VStack(spacing: 5) {
            Text(label).font(.system(size: 11)).foregroundStyle(MarketPalette.muted)
            Text(value).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.55)
        }.frame(maxWidth: .infinity)
    }
    private func accountProfitMetric(_ label: String, _ value: Double?) -> some View {
        let amount = value.flatMap { $0.isFinite ? $0 : nil }
        let text = (amount.map { $0 > 0 ? "+" : "" } ?? "") + money(amount, suffix: false)
        let color = amount.map { $0 > 0 ? MarketPalette.up : ($0 < 0 ? MarketPalette.down : MarketPalette.ink) } ?? MarketPalette.ink
        return accountMetric(label, text, color: color)
    }
    private var usage: String { session.snapshot?.account.risk_text ?? "--" }
    private var priceModeKey: String {
        switch priceMode {
        case .opponent: return "opponent"
        case .queued: return "queued"
        case .latest: return "latest"
        case .limit: return "limit"
        }
    }
    private var ticketInput: [String:String] {
        TradeWireV1.ticket(symbol: selected?.symbol ?? "", priceMode: priceModeKey,
            limitPrice: priceMode == .limit ? selectedPrice : "", quantity: selectedQuantityText,
            holdingSide: expandedHolding?.hasSuffix("/long") == true ? "long" : (expandedHolding?.hasSuffix("/short") == true ? "short" : ""),
            changeBasis: changeBasis)
    }
    // An empty quantity requests a one-lot DISPLAY preview, never a real order.
    private var previewTicketInput: [String:String] {
        var fields = ticketInput
        if selectedQuantityText.isEmpty { fields["quantity"] = "1" }
        return fields
    }
    private var ticketKey: String {
        ticketInput.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value.utf8.count):\($0.value)" }.joined(separator: "|")
    }
    private var currentTicket: CloudTicket? {
        guard loadedTicketKey == ticketKey, tradeTicket?.symbol == selected?.symbol else { return nil }
        return tradeTicket
    }
    // User-selected price mode maps to the displayed SDK quote or explicit limit.
    private func effectivePrice(buy: Bool) -> Double? {
        let value: Double?
        switch priceMode {
        case .limit: value = Double(selectedPrice)
        case .latest: value = selected?.last
        case .opponent: value = buy ? selected?.ask : selected?.bid
        case .queued: value = buy ? selected?.bid : selected?.ask
        }
        if let value, value.isFinite, value > 0 { return value }
        return nil
    }
    private func priceText(_ price: Double?) -> String {
        guard let price, price.isFinite, price > 0 else { return "--" }
        return String(format: "%.8f", price).replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
    }
    @ViewBuilder private var openingLimitNotice: some View {
        ForEach(selectedQuantity > 0 ? (currentTicket?.limit_notices ?? []) : [], id: \.self) { notice in
            Text(notice).font(.caption).foregroundStyle(Color.yellow)
        }
    }
    private func validOrder(_ action: String) -> Bool {
        session.canTrade && selectedQuantity > 0 && selected != nil && effectivePrice(buy: action == "开多") != nil
    }
    private var priceInput: some View {
        HStack(spacing: 0) {
            Button { stepPrice(-1) } label: { Image(systemName: "minus").font(.system(size: 19, weight: .medium)).frame(width: 40, height: 40)
                    .foregroundStyle(MarketPalette.ink).background(tradeStepFill) }
                .buttonStyle(.plain).disabled(!canStepPrice)
            Rectangle().fill(tradeOutline).frame(width: 0.5)
            if priceMode == .limit {
                TextField("限价", text: $selectedPrice).keyboardType(.decimalPad).multilineTextAlignment(.center).font(.system(size: 20, weight: .medium)).monospacedDigit()
                    .focused($priceInputFocused)
            } else {
                Button {
                    selectedPrice = selected?.last.map { priceText($0) } ?? ""
                    priceMode = .limit
                    priceInputFocused = true
                } label: {
                    Text(priceMode.rawValue).font(.system(size: 21, weight: .semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity).frame(height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(selected == nil)
                    .accessibilityLabel("编辑委托价格")
            }
            Rectangle().fill(tradeOutline).frame(width: 0.5)
            Button { stepPrice(1) } label: { Image(systemName: "plus").font(.system(size: 19, weight: .medium)).frame(width: 40, height: 40)
                    .foregroundStyle(MarketPalette.ink).background(tradeStepFill) }
                .buttonStyle(.plain).disabled(!canStepPrice)
        }.frame(height: 40).background(MarketPalette.background).clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tradeOutline, lineWidth: 0.6))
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
        HStack(spacing: 0) {
            Button { if selectedQuantity > 1 { selectedQuantity -= 1 } else { selectedQuantity = 1 } } label: {
                Image(systemName: "minus").font(.system(size: 19, weight: .medium)).frame(width: 40, height: 40)
                    .foregroundStyle(MarketPalette.ink).background(tradeStepFill)
            }.buttonStyle(.plain).accessibilityLabel("减少手数")
            Rectangle().fill(tradeOutline).frame(width: 0.5)
            TextField("手数", text: $selectedQuantityText)
                .onChange(of: selectedQuantityText) { _, value in
                    let digits = value.filter { $0.isASCII && $0.isNumber }
                    if digits != value { selectedQuantityText = digits }
                }
                .keyboardType(.numberPad).multilineTextAlignment(.center).font(.system(size: 20, weight: .medium)).monospacedDigit()
            Rectangle().fill(tradeOutline).frame(width: 0.5)
            Button { if selectedQuantity < Int.max { selectedQuantity += 1 } } label: {
                Image(systemName: "plus").font(.system(size: 19, weight: .medium)).frame(width: 40, height: 40)
                    .foregroundStyle(MarketPalette.ink).background(tradeStepFill)
            }.buttonStyle(.plain).accessibilityLabel("增加手数")
        }.frame(height: 40).background(MarketPalette.background).clipShape(RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tradeOutline, lineWidth: 0.6))
    }
    @ViewBuilder private var tradeQuoteNotice: some View {
        ForEach((currentTicket?.notices ?? []).filter { $0 != "当前非交易时间" }, id: \.self) { notice in
            Text(notice).font(.caption).foregroundStyle(Color.yellow)
        }
    }

    private var quickBuy: Color { dialogMode == .navy ? MarketPalette.up : tradeRGB(dialogMode == .wenhua ? 0xC92323 : 0xC53E46) }
    private var quickSell: Color { dialogMode == .navy ? MarketPalette.down : tradeRGB(dialogMode == .wenhua ? 0x087D38 : 0x187C54) }
    private var quickClose: Color { dialogMode == .navy ? MarketPalette.accent : tradeRGB(dialogMode == .light ? 0x315AB5 : 0x4568B6) }
    private func tradeButtonInk(_ color: Color) -> Color {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: appearanceScheme == .light ? .light : .dark))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
        let rgb = (Int((r * 255).rounded()) << 16) | (Int((g * 255).rounded()) << 8) | Int((b * 255).rounded())
        return ThemeAppearancePreferences.prefersLightText(on: rgb) ? .white : .black
    }
    private let quickDialogRed = Color(red: 223.0 / 255, green: 31.0 / 255, blue: 23.0 / 255)
    private var dialogMode: AppAppearanceMode {
        ThemePalette.resolvedMode(ThemePalette.storedMode,light:appearanceScheme == .light)
    }
    private var dialogRGB: Int {ThemePalette.effectiveRGB(.dialog,dialogMode)}
    private var dialogDark: Bool {ThemeAppearancePreferences.prefersLightText(on:dialogRGB)}
    private var quickDialogText: Color {
        dialogMode == .navy ? MarketPalette.ink : (dialogDark ? Color(red:0.80,green:0.81,blue:0.84) : Color(red:0.12,green:0.15,blue:0.20))
    }
    private var dialogCancelRGB: Int {
        if dialogMode == .navy { return ThemePalette.effectiveRGB(.divider,dialogMode) }
        let custom=ThemePalette.overrideRGB(.control,dialogMode)
        if custom >= 0 {return custom}
        if dialogMode == .gray || dialogMode == .black {return ThemePalette.effectiveRGB(.control,dialogMode)}
        return dialogDark ? 0x515461 : 0xD9DFE7
    }
    private var dialogCancelText: Color {
        ThemeAppearancePreferences.prefersLightText(on:dialogCancelRGB) ? Color.white : Color.black
    }
    private var tradeContractHeader: some View {
        HStack(spacing: 10) {
            Button { selecting = true } label: {
                Text(selected.map { tradeContractName($0.symbol) } ?? (optionsMode ? "选择期权合约" : "选择期货合约"))
                    .font(.system(size: 17)).foregroundStyle(MarketPalette.ink)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).frame(height: 40)
                    .background(MarketPalette.background, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tradeOutline, lineWidth: 0.6))
            }.buttonStyle(.plain)
            if optionsMode {
                Button {
                    if selected?.option != nil { selectingOptionChain = true }
                    else { selecting = true }
                } label: {
                    Text("T").font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(MarketPalette.ink).frame(width: 40, height: 40)
                        .background(MarketPalette.background, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tradeOutline, lineWidth: 0.6))
                }.buttonStyle(.plain).accessibilityLabel("T型期权报价")
            }
        }
    }
    private var ticketQuoteWarning: String? {
        let warning = currentTicket?.quote_warning ?? (ticketUnavailable ? "交易数据暂不可用" : nil)
        return warning == "当前非交易时间" ? nil : warning
    }
    private var tradeLatestLine: some View {
        HStack(spacing: 3) {
            Text("新").foregroundStyle(MarketPalette.muted).frame(width: 25, alignment: .leading)
            Text(tradePrice(selected?.last, option: selected?.isOption == true))
                .fontWeight(.semibold).foregroundStyle(quoteColor(selected?.last))
                .frame(maxWidth: .infinity, alignment: .center)
            Text(" ").frame(width: 28)
        }.font(.system(size: 15)).monospacedDigit().lineLimit(1)
            .minimumScaleFactor(0.65).frame(height: 30)
    }
    private var sharedTradeControls: some View {
        VStack(spacing: 12) {
            GeometryReader { geometry in
                let rightWidth = max(100, (geometry.size.width - 10) * 0.42)
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 10) {
                        tradeContractHeader
                        priceInput
                        quantityInput
                    }.frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 9) {
                        VStack(spacing: 0) {
                            tradeLatestLine
                            Rectangle().fill(MarketPalette.divider).frame(height: 0.6)
                            quoteLine("卖", selected?.ask, volume: optionQuote?.askVolume ?? detailedQuote?.askVolume)
                                .frame(height: 30)
                            quoteLine("买", selected?.bid, volume: optionQuote?.bidVolume ?? detailedQuote?.bidVolume)
                                .frame(height: 30)
                        }.padding(.horizontal, 6)
                            .background(MarketPalette.background, in: RoundedRectangle(cornerRadius: 5))
                        VStack(alignment: .leading, spacing: 3) {
                            if optionsMode {
                                if selectedQuantity > 0 {
                                    optionFundingLine("买", color: quickBuy, label: "权利金约", value: currentTicket?.option_funding?.premium ?? "--", suffix: "元")
                                    optionFundingLine("卖", color: quickSell, label: "保证金参考", value: currentTicket?.option_funding?.sellReference ?? "--", suffix: "元")
                                } else {
                                    optionFundingLine("买", color: quickBuy, label: "可开仓约", value: currentTicket?.buy_capacity_text ?? "--", suffix: "手")
                                    optionFundingLine("卖", color: quickSell, label: "可开仓约", value: currentTicket?.sell_capacity_text ?? "--", suffix: "手")
                                }
                            } else {
                                let preview = currentTicket?.futures_funding
                                fundingLine("可开仓约", preview?.capacity ?? "--", suffix: "手")
                                fundingLine(selectedQuantity > 0 ? "保证金约" : "1手保证金约",
                                    selectedQuantity > 0 ? (preview?.total ?? "--") : (preview?.margin ?? "--"), suffix: "元")
                            }
                        }.font(.system(size: 14)).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(width: rightWidth)
                }
            }.frame(height: 140)
            HStack(spacing: 15) {
                tradeButton("开多", color: quickBuy, title: openingButtonTitle(buy: true))
                tradeButton("开空", color: quickSell, title: openingButtonTitle(buy: false))
                unifiedCloseButton
            }
            openingLimitNotice
        }
    }
    private func optionFundingLine(_ side: String, color: Color, label: String, value: String, suffix: String) -> some View {
        HStack(spacing: 4) {
            Text(side).font(.system(size: 12)).foregroundStyle(color)
                .padding(2).overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(color, lineWidth: 0.5))
            fundingLine(label, value, suffix: suffix)
        }
    }
    private func fundingLine(_ label: String, _ value: String, suffix: String) -> some View {
        let cleaned = value.hasPrefix("约") ? String(value.dropFirst()) : value
        return HStack(spacing: 3) {
            Text(label).foregroundStyle(MarketPalette.muted)
            Text(cleaned == "--" || cleaned == "—" ? "--" : cleaned + suffix)
                .foregroundStyle(MarketPalette.ink).monospacedDigit()
        }.lineLimit(1).minimumScaleFactor(0.65)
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
    // Display-only change; order preparation still uses the exact server draft.
    private var quoteChange: Double? {
        guard let last = selected?.last, last.isFinite, last > 0,
              let reference = quoteReference, reference.isFinite, reference > 0 else { return nil }
        return last - reference
    }
    private var quoteChangeText: String {
        guard let change = quoteChange, let reference = quoteReference, reference > 0 else { return "--" }
        let percentage = change / reference * 100
        return percentage.isFinite ? String(format: "%+.2f%%", percentage) : "--"
    }
    private var orderPanel: some View { sharedTradeControls.padding(.top, 14).padding(.bottom, 12) }

    private func openingButtonTitle(buy: Bool) -> String {
        if optionsMode { return buy ? "买入" : "卖出" }
        return (buy ? currentTicket?.buy.title : currentTicket?.sell.title) ?? (buy ? "买多" : "卖空")
    }
    private var selectedSDKPosition: CloudSnapshot.Position? {
        guard session.snapshotUsable, let symbol = selected?.symbol else { return nil }
        return session.snapshot?.positions.first { $0.symbol == symbol }
    }
    private var closeCandidates: [Bool] {
        guard selected != nil else { return [] }
        // A confirmed price is needed to encode a limit order. SDK/broker
        // decides whether the requested side and quantity can be closed.
        return [true, false].filter { effectivePrice(buy: !$0) != nil }
    }
    private var preferredCloseSide: Bool? {
        // SDK positions are a display/default suggestion, never an admission gate.
        let sides = closeCandidates
        if expandedHolding?.hasSuffix("/long") == true && sides.contains(true) { return true }
        if expandedHolding?.hasSuffix("/short") == true && sides.contains(false) { return false }
        guard let pos = selectedSDKPosition else { return nil }
        let held = sides.filter { $0 ? pos.long > 0 : pos.short > 0 }
        return held.count == 1 ? held.first : nil
    }
    private var unifiedCloseButton: some View {
        let side = preferredCloseSide
        let enabled = session.canTrade && selectedQuantity > 0 && !closeCandidates.isEmpty
        return Button {
            if let side { beginClose(long: side) }
            else { chooseCloseSide = true }
        } label: {
            VStack(spacing: 5) {
                Text("平仓").font(.system(size: 14, weight: .medium))
                Text(side == nil ? (closeCandidates.isEmpty ? "--" : "选择方向") : tradePrice(effectivePrice(buy: side == false), option: selected?.isOption == true)).font(.system(size: 19).monospacedDigit())
            }.foregroundStyle(enabled ? tradeButtonInk(quickClose) : MarketPalette.muted)
                .frame(maxWidth: .infinity).frame(height: 47)
                .background(enabled ? quickClose : tradeDisabledFill, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).disabled(!enabled)
            .confirmationDialog("选择平仓方向", isPresented: $chooseCloseSide) {
                Button("平多") { beginClose(long: true) }.disabled(!closeCandidates.contains(true))
                Button("平空") { beginClose(long: false) }.disabled(!closeCandidates.contains(false))
                Button("取消", role: .cancel) {}
            }
    }
    private func quoteLine(_ title: String, _ value: Double?, volume: Double? = nil) -> some View {
        Button {
            if let value, value.isFinite, value > 0 { priceMode = .limit; selectedPrice = priceText(value) }
        } label: {
            HStack(spacing: 3) {
                Text(title).font(.system(size: 14)).foregroundStyle(MarketPalette.muted).frame(width: 25, alignment: .leading)
                Text(tradePrice(value, option: selected?.isOption == true)).font(.system(size: 15, weight: .semibold)).foregroundStyle(quoteColor(value)).frame(maxWidth: .infinity)
                Text(volume.map { $0.formatted() } ?? "--").font(.system(size: 14, weight: .medium)).foregroundStyle(MarketPalette.ink).frame(width: 28, alignment: .trailing).minimumScaleFactor(0.65)
            }.font(.system(size: 13)).monospacedDigit().lineLimit(1)
        }.buttonStyle(.plain).disabled(value == nil)
    }
    private func tradeButton(_ action: String, color: Color, title: String? = nil) -> some View {
        Button {
            guard validOrder(action), let contract = selected,
                  let price = effectivePrice(buy: action == "开多"),
                  let intent = ConfirmedOpenIntent(symbol: contract.symbol, buy: action == "开多",
                      quantity: selectedQuantity, price: price, generation: session.orderGeneration) else { return }
            IndicatorKeyboard.dismiss()
            if quickOrder {
                Task { await session.submitOpen(intent) }
            } else {
                openingIntent = intent; pendingAction = action
            }
        } label: {
            VStack(spacing: 3) {
                Text(title ?? (selected?.option != nil ? (action == "开多" ? "买开" : "卖开") : action))
                Text(tradePrice(effectivePrice(buy: action == "开多"), option: selected?.isOption == true)).font(.system(size: 16, weight: .semibold).monospacedDigit())
            }.font(.system(size: 15, weight: .semibold))
                .foregroundStyle(validOrder(action) ? tradeButtonInk(color) : MarketPalette.muted)
                .frame(maxWidth: .infinity).frame(height: 47)
                .background(validOrder(action) ? color : tradeDisabledFill, in: RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.borderless).disabled(!validOrder(action))
    }
    private var canStepPrice: Bool {
        guard let tick = selected?.tick, tick.isFinite, tick > 0,
              let base = priceMode == .limit ? Double(selectedPrice) : selected?.last,
              base.isFinite, base > 0 else { return false }
        return true
    }
    private func stepPrice(_ delta: Int) {
        guard canStepPrice, let tick = selected?.tick,
              let base = priceMode == .limit ? Double(selectedPrice) : selected?.last,
              let next = adjustedPrice(String(base), tick: tick, delta: delta) else { return }
        // No network round trip for editing. The ticket task refreshes server
        // validation for the new key; old tickets cannot authorize this input.
        selectedPrice = next
        priceMode = .limit
    }
    private func adjustedPrice(_ input: String, tick: Double, delta: Int) -> String? {
        guard tick.isFinite, tick > 0, let base = Double(input), base.isFinite, base > 0,
              let decimalTick = Decimal(string: String(tick), locale: Locale(identifier: "en_US_POSIX")),
              let decimalBase = Decimal(string: String(base), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        var units = decimalBase / decimalTick
        var rounded = Decimal()
        NSDecimalRound(&rounded, &units, 0, .plain)
        let next = (rounded + Decimal(delta)) * decimalTick
        guard next > 0, NSDecimalNumber(decimal: next).doubleValue.isFinite else { return nil }
        return NSDecimalNumber(decimal: next).stringValue
    }
    private func choose(_ c: PaperContract) {

        optionsMode = c.isOption
        detailedQuote = nil; optionQuote = nil; expandedHolding = nil
        tradeTicket = nil; loadedTicketKey = ""; ticketUnavailable = false
        selected = PaperContract(symbol: c.symbol, name: c.name, tick: c.tick, multiplier: c.multiplier, last: nil, bid: nil, ask: nil, option: c.option)
        selectedPrice = ""
        priceMode = .opponent; selectedQuantityText = "1"; selectionRequest = UUID()
    }
    private func product(_ symbol: String) -> FuturesInstrument? {
        catalog.filter { symbol.hasPrefix($0.id) }.max { $0.id.count < $1.id.count }
    }
    private func tradeContractName(_ symbol: String) -> String {
        let code = String(symbol.split(separator: ".").last ?? Substring(symbol))
        if sdkOption(symbol) == true { return code }
        return contractName(symbol)
    }
    private func tradePrice(_ value: Double?, option: Bool) -> String {
        guard let value, value.isFinite else { return "--" }
        return value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength((option ? 1 : 0)...12)))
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
    // [用户截图取消] 只用SDK元数据识别记录，不解析期权代码。
    private func sdkOption(_ symbol: String) -> Bool? {
        if let meta = session.snapshot?.instrument_metadata?[symbol] {
            return meta.isOption
        }
        if let selected, selected.symbol == symbol, selected.option != nil { return true }
        return nil
    }

    private func holdingContract(_ symbol: String) -> PaperContract {
        let option = session.snapshot?.instrument_metadata?[symbol]?.option
            ?? (selected?.symbol == symbol ? selected?.option : nil)
        return PaperContract(symbol: symbol, name: product(symbol)?.name ?? contractName(symbol), tick: nil, multiplier: nil, last: nil, bid: nil, ask: nil, option: option)
    }

    private func selectHolding(_ symbol: String) {
        if selected?.symbol == symbol { priceMode = .opponent; selectionRequest = UUID(); return }
        // Do not route an unclassified record to the wrong quote endpoint.
        guard sdkOption(symbol) != nil else {
            session.reportReprice("SDK合约资料尚未返回，请重试")
            return
        }
        let contract = holdingContract(symbol)
        guard sdkOption(symbol) != true || contract.option != nil else {
            session.reportReprice("SDK期权资料尚未返回，请重试")
            return
        }
        choose(contract)
    }

    @MainActor private func followQuote(_ c: PaperContract, request: UUID) async {
        var retry = TradeReconnectBackoff()
        while !Task.isCancelled && session.signedIn && selectionRequest == request {
            retry.begin()
            do {
                if let option = c.option {
                    try await MarketDataService.streamOptionQuote(symbol: c.symbol, underlying: option.underlying) { q in
                        guard q.code == c.symbol else { return }
                        retry.delivered()
                        applyQuote(q.paperContract(underlying: option.underlying, name: c.name), details: nil, optionDetails: q, request: request)
                    }
                } else {
                    try await MarketDataService.streamContractQuote(symbol: c.symbol) { q in
                        guard q.code == c.symbol else { return }
                        retry.delivered()
                        let next = PaperContract(symbol: q.code, name: c.name, tick: q.priceTick, multiplier: q.volumeMultiple, last: q.last, bid: q.bid, ask: q.ask)
                        applyQuote(next, details: q, optionDetails: nil, request: request)
                    }
                }
            } catch {
                guard !Task.isCancelled, selectionRequest == request, session.signedIn else { return }
                do { try await Task.sleep(for: .seconds(retry.failureDelay())) } catch { return }
            }
        }
    }
    @MainActor private func applyQuote(_ next: PaperContract, details: MarketDataService.ContractQuote?,
                                      optionDetails: MarketDataService.OptionQuote?, request: UUID) {
        guard !Task.isCancelled, selectionRequest == request, selected?.symbol == next.symbol else { return }
        selected = next
        detailedQuote = details
        optionQuote = optionDetails
        if priceMode != .limit, selectedPrice.isEmpty, let last = next.last, last.isFinite, last > 0 {
            selectedPrice = String(last)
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

    private func belongsToTradeProduct(_ symbol: String) -> Bool {
        // Unclassified records remain visible rather than being hidden or guessed.
        sdkOption(symbol).map { $0 == optionsMode } ?? true
    }
    private var recordsPanel: some View {
        VStack(spacing: 5) {
            HStack(spacing: 0) {
                ForEach(["持仓","挂单","委托","成交"], id: \.self) { item in
                    Button { tab = item; expandedHolding = nil } label: {
                        VStack(spacing: 5) {
                            HStack(spacing: 3) {
                                Text(item == "持仓" && optionsMode ? "期权持仓" : item).font(.subheadline.weight(tab == item ? .semibold : .regular))
                                    .foregroundStyle(tab == item ? MarketPalette.accent : MarketPalette.muted)
                                if item == "挂单" {
                                    let count = session.snapshot?.working_orders.filter { belongsToTradeProduct($0.symbol) }.count ?? 0
                                    if count > 0 {
                                        Text(String(count)).font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.white).padding(3)
                                            .background(MarketPalette.up, in: Capsule())
                                    }
                                }
                            }
                            Capsule().fill(tab == item ? MarketPalette.accent : Color.clear).frame(width: 18, height: 3)
                        }.frame(maxWidth: .infinity).frame(height: 36)
                    }.buttonStyle(.plain)
                        .accessibilityLabel(item)
                        .accessibilityIdentifier("trade.record.tab." + item)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("trade.record.tabs")
            Divider()
                // Anchor the banner to a fixed-height divider, not the flexible
                // GeometryReader or the bottom of the trade screen.
                .overlay(alignment: .topLeading) {
                    if let message = session.actionMessage ?? session.sdkTradeNotice {
                        Text(session.sdkTradeNotice ?? message)
                            .font(.system(size: 13))
                            .foregroundStyle(MarketPalette.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(MarketPalette.raised, in: RoundedRectangle(cornerRadius: 9))
                            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(MarketPalette.divider, lineWidth: 1) }
                            .padding(.horizontal, 6)
                            .offset(y: 8)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("trade.feedback.banner")
                    }
                }
                .zIndex(1)
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: 0) {
                        if let snapshot = session.snapshot {
                            if tab == "持仓" {
                                compactPositions(snapshot.positions.filter { belongsToTradeProduct($0.symbol) }, width: max(1, geometry.size.width - 30))
                            } else if tab == "挂单" {
                                compactOrders(snapshot.working_orders.filter { belongsToTradeProduct($0.symbol) }, width: max(1, geometry.size.width - 30))
                            } else {
                                tradingDayRecords(snapshot, width: max(1, geometry.size.width - 30))
                            }
                        } else {
                            Text("账户数据暂不可用").font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.horizontal, 15)
                }
            }
            .id(tab + (optionsMode ? "/option" : "/future"))

        }.frame(maxHeight: .infinity, alignment: .top).background(MarketPalette.background)
    }

    // Only the two history tabs use this projection. Real working orders,
    // order lookup, feedback, account data and transaction actions stay intact.
    private func tradingDayRecords(_ snapshot: CloudSnapshot, width: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let scope = address + "/" + TradeRecordWindow.key(context.date)
            let cutoff = recordCalendarScope == scope
                ? TradeRecordWindow.start(at: context.date, tradingDays: recordTradingDays) : nil
            VStack(spacing: 0) {
                if cutoff == nil {
                    Text("交易日待确认 · 显示全部记录")
                        .font(.caption2).foregroundStyle(MarketPalette.muted)
                        .padding(.vertical, 4)
                }
                if tab == "成交" {
                    compactFills((snapshot.fills ?? []).filter {
                        belongsToTradeProduct($0.symbol) && TradeRecordWindow.includes($0.time_ns, since: cutoff)
                    }, width: width)
                } else {
                    compactOrders((snapshot.orders ?? []).filter {
                        belongsToTradeProduct($0.symbol) && TradeRecordWindow.includes($0.time_ns, since: cutoff)
                    }, width: width)
                }
            }
            .task(id: scope + "/\(scenePhase)") {
                guard scenePhase == .active, session.signedIn, !feedbackLayoutProbe,
                      recordCalendarScope != scope else { return }
                var days: [String: Bool] = [:]
                do {
                    for year in TradeRecordWindow.years(at: context.date) {
                        let response = try await session.profitCalendar(year: year, expireOnUnauthorized: false)
                        guard let entries = response.trading_days, !entries.isEmpty else { return }
                        for entry in entries {
                            if let prior = days[entry.date], prior != entry.trading { return }
                            days[entry.date] = entry.trading
                        }
                    }
                    guard !Task.isCancelled, session.signedIn, address + "/" + TradeRecordWindow.key(Date()) == scope,
                          TradeRecordWindow.start(at: Date(), tradingDays: days) != nil else { return }
                    recordTradingDays = days
                    recordCalendarScope = scope
                } catch {
                    // No reliable calendar: keep the original unfiltered data.
                }
            }
        }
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
        let layout = RecordLayout(width: width, weights: [90, 40, 75, 77, 80])
        let held = positions
        return VStack(spacing: 0) {
            recordBand(height: recordHeaderHeight) {
                recordGrid(layout, ["合约名称", "类型", "可用/总仓", "开仓均价", "浮盈"], header: true)
            }
            ForEach(held) { p in
                if p.long > 0 { compactPositionRow(p, long: true, layout: layout) }
                if p.short > 0 { compactPositionRow(p, long: false, layout: layout) }
            }
            if !held.isEmpty { compactPositionTotal(held, layout: layout) }
            if held.isEmpty { Text("暂无数据").font(.subheadline).foregroundStyle(.secondary).padding(.top, 50) }
        }
    }
    private func compactPositionRow(_ p: CloudSnapshot.Position, long: Bool, layout: RecordLayout) -> some View {
        let qty = long ? p.long : p.short
        let closable = long ? p.closable_long : p.closable_short
        let average = long ? p.open_price_long : p.open_price_short
        let profit = long ? p.profit_long_display : p.profit_short_display
        let selectedRow = expandedHolding == p.symbol + (long ? "/long" : "/short")
        let nearDelivery = sdkOption(p.symbol) != true && ContractDeliveryWarning.isNear(p.symbol)
        return recordBand(height: recordRowHeight, selected: selectedRow) {
            HStack(spacing: 0) {
                HStack(spacing: 3) {
                    if nearDelivery {
                        Text("*").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.red)
                            .accessibilityHidden(true)
                    }
                    Text(tradeContractName(p.symbol)).font(.system(size: 13, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.72)
                }
                .frame(width: layout.widths[0], alignment: .leading)
                .padding(.trailing, layout.gap)
                .frame(height: recordRowHeight)
                .contentShape(Rectangle())
                // Long press and tap are mutually exclusive on the name cell.
                // A released short tap continues to select immediately; a completed
                // 0.8s press only navigates. Moving >10pt cancels the long press.
                .gesture(LongPressGesture(minimumDuration: 0.8, maximumDistance: 10)
                    .exclusively(before: TapGesture())
                    .onEnded { value in
                        guard positionRowActionsAvailable else { return }
                        switch value {
                        case .first(true): requestHoldingChart(p.symbol)
                        case .second: selectPosition(p, long: long)
                        default: break
                        }
                    })
                Button { selectPosition(p, long: long) } label: {
                    HStack(spacing: layout.gap) {
                        Text(long ? "多" : "空").foregroundStyle(long ? MarketPalette.up : MarketPalette.down)
                            .frame(width: layout.widths[1])
                        Text((closable.map { String($0) } ?? "--") + "/" + String(qty))
                            .frame(width: layout.widths[2])
                        Text(average.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(2))) } ?? "--")
                            .frame(width: layout.widths[3])
                        Text(money(profit, suffix: false)).foregroundStyle(MarketPalette.movement(profit))
                            .frame(width: layout.widths[4])
                    }.frame(height: recordRowHeight).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }.font(.system(size: 13)).monospacedDigit().lineLimit(1)
                .foregroundStyle(MarketPalette.ink)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(contractName(p.symbol) + (long ? " 多" : " 空") + (nearDelivery ? " 临近交割月" : ""))
                .accessibilityAction { if positionRowActionsAvailable { selectPosition(p, long: long) } }
                .accessibilityAction(named: "查看行情") { requestHoldingChart(p.symbol) }
        }
    }
    private func compactPositionTotal(_ positions: [CloudSnapshot.Position], layout: RecordLayout) -> some View {
        let lots = positions.reduce(0) { $0 + $1.long + $1.short }
        let sides = positions.flatMap { p -> [(Int?, Double?)] in
            var result: [(Int?, Double?)] = []
            if p.long > 0 { result.append((p.closable_long, p.profit_long_display)) }
            if p.short > 0 { result.append((p.closable_short, p.profit_short_display)) }
            return result
        }
        let closable = sides.compactMap { $0.0 }
        let profits = sides.compactMap { $0.1 }
        let quantity = (closable.count == sides.count ? String(closable.reduce(0,+)) : "--") + "/" + String(lots)
        let total: Double? = profits.count == sides.count ? profits.reduce(0,+) : nil
        return recordBand(height: recordRowHeight) {
            recordGrid(layout, ["合计", "", quantity, "", money(total, suffix: false)],
                       colors: [nil, nil, nil, nil, MarketPalette.movement(total)], bold: true)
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
                    recordGrid(layout, [tradeContractName(f.symbol), f.action_text,
                        tradePrice(f.price, option: sdkOption(f.symbol) == true), String(f.quantity),
                        recordTime(f.time_ns)], colors: [nil, f.direction == "BUY" ? MarketPalette.up : MarketPalette.down,
                        nil, nil, nil])
                }
            }
            if !fills.isEmpty {
                recordBand(height: recordRowHeight) {
                    recordGrid(layout, ["合计", "", "", String(fills.reduce(0) { $0 + $1.quantity }), ""], bold: true)
                }
            } else { Text("暂无数据").font(.subheadline).foregroundStyle(.secondary).padding(.top, 50) }
        }
    }

    private func rejectionReason(_ order: CloudSnapshot.Order) -> String? { order.rejection_reason }

    private func compactOrders(_ orders: [CloudSnapshot.Order], width: CGFloat) -> some View {
        let pending = tab == "挂单"
        if !pending {
            return AnyView(originalOrderHistory(orders, width: width))
        }
        let layout = RecordLayout(width: max(100, width - 20), weights: [112, 55, 65, 45, 20])
        let headings = ["合约", "方向", "委托价", "剩余", ""]
        return AnyView(VStack(spacing: 7) {
            recordBand(height: recordHeaderHeight) { recordGrid(layout, headings, header: true) }
            ForEach(orders) { o in
                VStack(spacing: 8) {
                    Button {
                        expandedOrderID = expandedOrderID == o.id ? nil : o.id
                    } label: {
                        recordGrid(layout, [tradeContractName(o.symbol), o.action_text,
                            tradePrice(o.price, option: sdkOption(o.symbol) == true), String(o.remaining) + "手",
                            expandedOrderID == o.id ? "⌃" : "⌄"],
                            colors: [nil, o.direction == "BUY" ? MarketPalette.up : MarketPalette.down, nil, nil, MarketPalette.muted],
                            bold: true)
                        .frame(height: 39).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("挂单 " + tradeContractName(o.symbol))
                    if expandedOrderID == o.id {
                        HStack(spacing: 8) {
                            pendingActionButton("对价跟进", color: quickSell, enabled: canReprice(o)) { beginReprice(o, manual: false) }
                            pendingActionButton("手动改价", color: quickClose, enabled: canReprice(o)) { beginReprice(o, manual: true) }
                            pendingActionButton("撤单", color: MarketPalette.up, enabled: session.canTrade) { cancelID = o.id }
                        }.padding(.bottom, 9)
                    }
                    if let reason = rejectionReason(o) {
                        Text(reason).font(.caption).foregroundStyle(MarketPalette.up)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 5)
                    }
                }.padding(.horizontal, 10)
                    .background(MarketPalette.raised, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MarketPalette.divider, lineWidth: 0.5))
            }
            if orders.isEmpty { Text("暂无数据").font(.subheadline).foregroundStyle(.secondary).padding(.top, 50) }
        })
    }
    private func pendingActionButton(_ title: String, color: Color, enabled: Bool,
                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(enabled ? color : MarketPalette.muted)
                .frame(maxWidth: .infinity).frame(height: 32)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(enabled ? color : MarketPalette.divider, lineWidth: 1))
        }.buttonStyle(.plain).disabled(!enabled)
    }
    private func canReprice(_ order: CloudSnapshot.Order) -> Bool {
        session.canTrade && !fetchingReprice && order.potentiallyOpen && order.status == "ALIVE"
            && order.is_dead != true && order.is_error != true && order.remaining > 0
            && (order.offset == "OPEN" ? session.directOpenSupported : session.directCloseSupported)
    }
    private func repriceMessage(_ order: CloudSnapshot.Order) -> String {
        let contract = tradeContractName(order.symbol)
        let oldPrice = tradePrice(order.price, option: sdkOption(order.symbol) == true)
        var lines = [contract + " · " + order.action_text, "原委托价 " + oldPrice]
        if !repriceManual {
            lines.append("新委托价 " + repricePrice)
            lines.append("报价时间 " + repriceQuoteTime)
        }
        lines.append("撤单确认后，只按最终未成交手数重新委托。")
        return lines.joined(separator: "\n")
    }
    private func validRepricePrice(_ order: CloudSnapshot.Order) -> Bool {
        guard let price = Double(repricePrice), price.isFinite, price > 0 else { return false }
        return price != order.price
    }
    private func beginReprice(_ order: CloudSnapshot.Order, manual: Bool) {
        guard canReprice(order) else { return }
        let expected = session.orderGeneration
        repriceOrder = order; repriceGeneration = expected; repriceManual = manual
        repriceQuoteTime = ""
        if manual {
            repricePrice = priceText(order.price)
            repriceTick = selected?.symbol == order.symbol ? selected?.tick : nil
            repriceInputFocused = false
            showManualReprice = true
            // Exact SDK quote metadata only; never borrow another contract's tick.
            if repriceTick == nil || repriceTick?.isFinite != true || (repriceTick ?? 0) <= 0 {
                Task {
                    let tick: Double?
                    do {
                        guard let isOption = sdkOption(order.symbol) else { return }
                        if isOption {
                            guard let option = holdingContract(order.symbol).option else { return }
                            let q = try await MarketDataService.optionQuote(symbol: order.symbol, underlying: option.underlying)
                            tick = q.code == order.symbol ? q.priceTick : nil
                        } else {
                            let q = try await MarketDataService.contractQuote(symbol: order.symbol)
                            tick = q.code == order.symbol ? q.priceTick : nil
                        }
                    } catch { return }
                    guard showManualReprice, repriceOrder?.id == order.id,
                          repriceGeneration == expected, session.orderGeneration == expected,
                          let tick, tick.isFinite, tick > 0 else { return }
                    repriceTick = tick
                }
            }
            return
        }
        fetchingReprice = true
        Task {
            defer { fetchingReprice = false }
            do {
                let price: Double?
                let time: String?
                guard let isOption = sdkOption(order.symbol) else {
                    session.reportReprice("SDK合约资料尚未返回，请重试")
                    return
                }
                if isOption {
                    guard let option = holdingContract(order.symbol).option else {
                        session.reportReprice("SDK期权资料尚未返回，请重试")
                        return
                    }
                    let q = try await MarketDataService.optionQuote(symbol: order.symbol, underlying: option.underlying)
                    guard q.code == order.symbol else { return }
                    price = order.direction == "BUY" ? q.ask : q.bid
                    time = q.time
                } else {
                    let q = try await MarketDataService.contractQuote(symbol: order.symbol)
                    guard q.code == order.symbol else { return }
                    price = order.direction == "BUY" ? q.ask : q.bid
                    time = q.time
                }
                guard session.orderGeneration == expected, session.canTrade,
                      let price, price.isFinite, price > 0,
                      let time, TradeQuotePolicy.stamp(time) != nil else {
                    session.reportReprice("未取得有效对手价，未改价")
                    return
                }
                guard price != order.price else {
                    session.reportReprice("当前委托价已是对手价，无需改价")
                    return
                }
                repricePrice = priceText(price); repriceQuoteTime = time
                showReprice = true
            } catch {
                if session.orderGeneration == expected { session.reportReprice("对手价获取失败，未改价") }
            }
        }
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
                        recordGrid(layout, [order.stateText, order.action_text,
                            tradePrice(order.price, option: false),
                            (order.filled_quantity.map { String($0) } ?? "--") + "/" + String(order.quantity),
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
    private func recordCell(_ value: String, width: CGFloat? = nil, alignment: Alignment = .leading) -> some View {
        Text(value).font(.system(size: 13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
            .frame(width: width, alignment: alignment)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: alignment)
    }
    private func recordTime(_ ns: Int64?) -> String {
        guard let ns, ns > 0 else { return "--" }
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: Double(ns) / 1e9))
    }
    private func beginClose(long: Bool) {
        guard session.canTrade, selectedQuantity > 0, let symbol = selected?.symbol,
              let price = effectivePrice(buy: !long) else { return }
        IndicatorKeyboard.dismiss()
        let split = ConfirmedOpenIntent.splitClose(symbol)
        guard let intent = ConfirmedOpenIntent(symbol: symbol, buy: !long,
            quantity: selectedQuantity, price: price, generation: session.orderGeneration,
            offset: "CLOSE") else { return }
        if quickOrder && !split {
            Task { await session.submitOpen(intent) }
            return
        }
        closingIntent = intent
        pendingCloseType = nil; closingSide = long
    }
    private func clearClose() {
        closingSide = nil; closingIntent = nil; pendingCloseType = nil
    }
    @ViewBuilder private var confirmationContent: some View {
        if showManualReprice, let original = repriceOrder { manualRepricePanel(original) }
        else if let intent = closingIntent { directClosingBar(intent) }
        else if let id = cancelID { cancelConfirmationBar(id) }
        else if let action = pendingAction { orderConfirmationBar(action) }
    }

    private func manualRepricePanel(_ original: CloudSnapshot.Order) -> some View {
        confirmationPanel("手动改价") {
            confirmationCard {
                confirmationRow("合约") { Text(tradeContractName(original.symbol)) }
                confirmationRow("方向") { Text(original.action_text) }
                confirmationRow("原委托价") { Text(priceText(original.price)) }
                confirmationRow("剩余手数") { Text(String(original.remaining)) }
                Text("新委托价").font(.system(size: 14))
                HStack(spacing: 0) {
                    repriceStepButton("minus", delta: -1)
                    Rectangle().fill(tradeOutline).frame(width: 0.5)
                    TextField("新的委托价格", text: $repricePrice)
                        .keyboardType(.decimalPad).multilineTextAlignment(.center)
                        .font(.system(size: 20, weight: .medium)).monospacedDigit()
                        .focused($repriceInputFocused)
                    Rectangle().fill(tradeOutline).frame(width: 0.5)
                    repriceStepButton("plus", delta: 1)
                }
                .frame(height: 40).background(MarketPalette.background)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tradeOutline, lineWidth: 0.6))
                if repriceTick == nil || repriceTick?.isFinite != true || (repriceTick ?? 0) <= 0 {
                    Text("最小变动价位暂不可用，可手动输入价格。").font(.caption)
                }
                Text("撤单确认后，只按最终未成交手数重新委托。").font(.caption)
            }
            confirmationButtons("确认改价", tint: quickDialogRed,
                enabled: session.canTrade && repriceGeneration == session.orderGeneration && validRepricePrice(original),
                cancel: { repriceInputFocused = false; showManualReprice = false }) {
                guard let expected = repriceGeneration, let price = Double(repricePrice),
                      validRepricePrice(original), session.canTrade, session.orderGeneration == expected else { return }
                repriceInputFocused = false
                showManualReprice = false
                Task { await session.replaceOrder(original, price: price, generation: expected) }
            }
        }
    }
    private func repriceStepButton(_ icon: String, delta: Int) -> some View {
        let next = repriceTick.flatMap { adjustedPrice(repricePrice, tick: $0, delta: delta) }
        return Button {
            if let next { repricePrice = next }
        } label: {
            Image(systemName: icon).font(.system(size: 19, weight: .medium))
                .frame(width: 40, height: 40)
                .foregroundStyle(MarketPalette.ink).background(tradeStepFill)
        }.buttonStyle(.plain).disabled(next == nil)
            .accessibilityLabel(delta < 0 ? "减少一个最小变动价位" : "增加一个最小变动价位")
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
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(quickDialogText).frame(maxWidth: .infinity)
            Text("交易账户：银河期货").font(.system(size: 13)).foregroundStyle(quickDialogText.opacity(0.8))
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
                Text(title).font(.system(size: 16)).frame(maxWidth: .infinity).frame(height: 38)
                    .foregroundStyle(enabled ? tradeButtonInk(quickClose) : MarketPalette.muted)
                    .background(enabled ? quickClose : tradeDisabledFill, in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain).disabled(!enabled)
        }
    }
    private func directClosingBar(_ intent: ConfirmedOpenIntent) -> some View {
        let chosen = intent.selectingCloseType(pendingCloseType)
        return confirmationPanel("是否确认下单") {
            confirmationCard {
                confirmationRow("合约") { Text(tradeContractName(intent.symbol)) }
                confirmationRow("类型") { Text(chosen?.actionText ?? "--").foregroundStyle(intent.buy ? quickBuy : quickSell) }
                confirmationRow("价格") { Text(intent.price) }
                confirmationRow("手数") { Text(String(intent.quantity)) }
                if ConfirmedOpenIntent.splitClose(intent.symbol) {
                    Picker("平仓类型", selection: $pendingCloseType) {
                        Text("请选择").tag(Optional<String>.none)
                        Text("平昨").tag(Optional("his"))
                        Text("平今").tag(Optional("today"))
                    }.pickerStyle(.segmented)
                }
            }
            confirmationButtons("确认", tint: quickDialogRed,
                enabled: chosen != nil && intent.generation == session.orderGeneration && session.canTrade,
                cancel: { clearClose() }) {
                guard let chosen, chosen.generation == session.orderGeneration, session.canTrade else { return }
                clearClose()
                Task { await session.submitOpen(chosen) }
            }
        }
    }
    private func cancelConfirmationBar(_ id: String) -> some View {
        let order = session.snapshot?.orders?.first(where: { $0.id == id })
        return confirmationPanel("是否确认撤单") {
            confirmationCard {
                if let order {
                    Text(tradeContractName(order.symbol) + "，" + tradePrice(order.price, option: false)).font(.system(size: 15))
                    Text("撤销" + order.action_text + "，\(order.remaining)手")
                        .font(.system(size: 15)).foregroundStyle(order.direction == "BUY" ? quickBuy : quickSell)
                } else { Text("委托状态暂不可用").font(.subheadline) }
            }
            confirmationButtons("确认", tint: quickDialogRed,
                                enabled: session.canTrade,
                                cancel: { cancelID = nil }) {
                cancelID = nil
                Task { await session.cancel(id) }
            }
        }
    }
    private func orderConfirmationBar(_ action: String) -> some View {
        confirmationPanel("是否确认下单") {
            confirmationCard {
                if let intent = openingIntent {
                    confirmationRow("合约") { Text(tradeContractName(intent.symbol)) }
                    confirmationRow("类型") { Text(intent.buy ? "买入开仓" : "卖出开仓").foregroundStyle(intent.buy ? quickBuy : quickSell) }
                    confirmationRow("价格") { Text(intent.price) }
                    confirmationRow("手数") { Text(String(intent.quantity)) }
                    ForEach((currentTicket?.notices ?? []).filter { $0 != "当前非交易时间" }, id: \.self) { notice in
                        Text(notice).font(.caption).foregroundStyle(Color.yellow)
                    }
                } else { Text("委托信息不可用").font(.subheadline) }
            }
            confirmationButtons("确认", tint: quickDialogRed,
                                enabled: openingIntent?.generation == session.orderGeneration && session.canTrade,
                                cancel: { pendingAction = nil; openingIntent = nil }) {
                guard let intent = openingIntent, intent.generation == session.orderGeneration, session.canTrade else { return }
                pendingAction = nil; openingIntent = nil
                Task { await session.submitOpen(intent) }
            }
        }
    }
    // [项目设计·用户2026-12-25明确授权] 只由合约名称的独立长按动作触发行情跳转。
    // 不调用选仓/改价/下单，不改变交易页已选合约、手数或价格模式。
    private var positionRowActionsAvailable: Bool {
        pendingAction == nil && cancelID == nil && closingSide == nil && !showManualReprice
    }
    private func requestHoldingChart(_ symbol: String) {
        guard positionRowActionsAvailable, session.signedIn,
              !showHoldingChart, holdingChartRequest == nil else { return }
        let contract = holdingContract(symbol)
        guard sdkOption(symbol) != true, contract.isConcreteFuture,
              let item = product(symbol), contract.productCode == item.id else { return }
        holdingChartRequest = symbol
    }
    @MainActor private func openHoldingChart(_ symbol: String) async {
        defer {
            if !Task.isCancelled, holdingChartRequest == symbol { holdingChartRequest = nil }
        }
        guard let item = product(symbol) else { return }
        do {
            let quote = try await MarketDataService.contractQuote(symbol: symbol)
            guard !Task.isCancelled, holdingChartRequest == symbol, session.signedIn,
                  positionRowActionsAvailable, quote.code == symbol, !showHoldingChart else { return }
            chartProduct = item
            chartQuote = quote
            showHoldingChart = true
        } catch {
            guard !Task.isCancelled, holdingChartRequest == symbol else { return }
            session.reportReprice("对应合约行情暂不可用，请稍后重试")
        }
    }
    private func selectPosition(_ p: CloudSnapshot.Position, long: Bool) {
        selectHolding(p.symbol)
        expandedHolding = p.symbol + (long ? "/long" : "/short")
        selectedQuantity = long ? p.default_quantity_long : p.default_quantity_short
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
    @State private var draftAddress = ""
    @State private var username = ""
    @State private var password = ""
    @State private var brokerAccount = ""
    @State private var brokerPassword = ""
    @State private var key = ""
    @State private var message: String?
    var body: some View {
        Group {
                Section("账户状态") {
                    LabeledContent("期货公司", value: "银河期货")
                    LabeledContent("登录状态", value: session.signedIn ? "已登录" : "未登录")
                    if session.signedIn {
                        Button("退出账户", role: .destructive) {
                            Task { await session.logout(); loadSaved() }
                        }.disabled(session.busy)
                    }
                }
                Group {
                    Section("快期账户") {
                        TextField("手机号 / 用户名", text: $username)
                        SecureField("快期账户密码", text: $password)
                    }.disabled(session.signedIn || session.busy)
                    Section("银河期货账户") {
                        TextField("资金账号", text: $brokerAccount)
                        SecureField("交易密码", text: $brokerPassword)
                    }.disabled(session.signedIn || session.busy)
                    Section("交易网关") {
                        TextField("HTTPS 网关地址", text: $draftAddress).keyboardType(.URL)
                        SecureField("网关访问密钥", text: $key)
                        Text("账户和密码保存在本机钥匙串，交易入口自动恢复连接。").font(.caption)
                        Button("保存并连接") {
                            let target = draftAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                            let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
                            let record = TradeSavedLogin(key: key, username: user, password: password,
                                brokerAccount: brokerAccount.trimmingCharacters(in: .whitespacesAndNewlines), brokerPassword: brokerPassword)
                            Task {
                                if await session.saveAndConnect(address: target, record: record) {
                                    address = target
                                    message = session.signedIn ? "账户已连接" : "登录信息已保存"
                                    if session.signedIn { password = ""; brokerPassword = ""; key = "" }
                                }
                            }
                        }.disabled(draftAddress.isEmpty || username.isEmpty || password.isEmpty || brokerAccount.isEmpty || brokerPassword.isEmpty || key.isEmpty)
                        Button("清除已保存登录信息", role: .destructive) {
                            let cleared = TradeKeychain.clear(address)
                            message = cleared ? "已清除登录信息" : "部分登录信息清除失败"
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
            .onDisappear { password = ""; brokerPassword = ""; key = "" }
    }
    private func loadSaved() {
        if address == "https://8.153.96.190" || address == "https://8.153.96.190/" {
            address = "https://43.143.5.184"
        }
        draftAddress = address
        let record = TradeKeychain.settings(address)
        username = record.username
        password = record.password
        brokerAccount = record.brokerAccount
        brokerPassword = record.brokerPassword
        key = record.key
    }
}
