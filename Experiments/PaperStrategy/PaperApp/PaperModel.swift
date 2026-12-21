import Foundation
import SwiftUI
import Security

struct Rule: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var pine: String
    var runnable: Bool { id == "brt-turn-v1" }
    static let builtIn = Rule(id: "brt-turn-v1", name: "BRT 转向", pine: "")
}
enum TradeDirection: String, Codable, CaseIterable, Identifiable {
    case both, long, short
    var id: String { rawValue }
    var title: String {
        switch self {
        case .both: return "双向"
        case .long: return "只做多"
        case .short: return "只做空"
        }
    }
    func allows(_ sign: Int) -> Bool {
        switch self {
        case .both: return sign == 1 || sign == -1
        case .long: return sign == 1
        case .short: return sign == -1
        }
    }
}
enum ExitMode: String, Codable, CaseIterable, Identifiable {
    case fixed, exitOnly = "exit_only", reverse
    var id: Self { self }
    var title: String {
        switch self { case .fixed: return "固定止盈止损"; case .exitOnly: return "反向字只平仓"; case .reverse: return "反向字平仓并反手" }
    }
}
struct TickDistribution: Decodable {
    struct Row: Decodable, Identifiable {
        let ticks: Int
        let favorable: Int
        let adverse: Int
        var id: Int { ticks }
    }
    let id: String
    let symbol: String
    let direction: TradeDirection
    let start: String
    let end: String
    let sample_count: Int
    let rows: [Row]
    let stop_candidates: [Int]
    let target_candidates: [Int]
}
private struct DistributionRankRequest: Encodable {
    let id: String
    let exit_mode: ExitMode
}
struct Settings: Encodable, Equatable {
    let source = "gateway"
    var symbol = "DCE.v2705"
    var start: String? = nil
    var end: String? = nil
    var stop = 30
    var target = 100
    var fee = 5.0
    var lots = 1
    var direction: TradeDirection = .both
    var exit_mode: ExitMode? = nil
    // The current history endpoint replays one lot; the client scales monetary outputs.
    enum CodingKeys: String, CodingKey { case source, symbol, start, end, stop, target, fee, direction, exit_mode }
}
struct OptimizationRequest: Encodable, Equatable {
    let source = "gateway"
    var symbol: String
    var direction: TradeDirection
    var fee: Double
    var start: String?
    var end: String?
    var stop: Int?
    var target: Int?
}
struct OptimizationContext: Equatable {
    let symbol: String
    let direction: TradeDirection
    let fee: Double
    let start: String?
    let end: String?
}
extension OptimizationRequest {
    var context: OptimizationContext {
        OptimizationContext(symbol: symbol, direction: direction, fee: fee, start: start, end: end)
    }
}
struct GridJob: Decodable {
    let id: String
    let status: String
    let completed: Int
    let total: Int
    let result: OptimizationResponse?
    let error: String?
}
struct GridRow: Decodable, Identifiable {
    var id: Int { rank }
    let rank: Int
    let stop: Int
    let target: Int
    let net: Double
    let drawdown: Double
    let trades: Int
    let early: Double
    let late: Double
    let stress: Double
    let pathdiff: Double
    var valid: Bool {
        let stops = [20, 30, 40, 50, 60]
        let targets = [30, 50, 80, 100, 120, 150, 180, 200, 220, 250, 280, 300]
        let floor = stop == 20 ? 30 : stop == 30 ? 50 : 80
        return stops.contains(stop) && targets.contains(target) && target >= floor && numericallyValid
    }
    var numericallyValid: Bool {
        (1...1000).contains(stop) && (1...1000).contains(target) && trades >= 0
            && drawdown >= 0 && pathdiff >= 0
            && [net, drawdown, early, late, stress, pathdiff].allSatisfy { $0.isFinite }
    }
}
struct OptimizationResponse: Decodable {
    var exit_mode: ExitMode?
    var symbol: String
    var direction: TradeDirection
    var rows: [GridRow]
    var reason: String
    var candidate: OptimizationCandidate?
    var train_bars: Int
    var validation_bars: Int
    var validation_start: String?
}
struct OptimizationCandidate: Decodable {
    var stop: Int
    var target: Int
    var validation_net: Double
    var validation_drawdown: Double
    var validation_trades: Int
    var baseline_net: Double
    var valid: Bool {
        (1...1000).contains(stop) && (1...1000).contains(target)
        && validation_net.isFinite && validation_drawdown.isFinite && baseline_net.isFinite
        && validation_trades >= 0
    }
}
struct PaperPlan: Codable, Identifiable, Equatable {
    var id: String { symbol }
    var symbol: String = "DCE.v2705"
    var period = 900
    var strategy_id: String
    var strategy_name: String
    var stop_ticks: Int
    var target_ticks: Int
    var fee_per_side: Double
    var lots = 1
    var enabled = true
    var direction: TradeDirection? = nil
    var effectiveDirection: TradeDirection { direction ?? .both }
    var exit_mode: ExitMode? = nil
    var effectiveExitMode: ExitMode { exit_mode ?? .reverse }
}
struct ProductChoice: Decodable, Identifiable {
    var id: String
    var name: String
}
struct ContractChoice: Decodable, Identifiable, Equatable {
    var id: String { code }
    var code: String
    var month: String
    var priceTick: Double
    var volumeMultiple: Double
    static let pvc=ContractChoice(code:"DCE.v2705",month:"2705",priceTick:1,volumeMultiple:5)
}
struct HistoryResponse: Decodable {
    var exit_mode: ExitMode?
    var symbol: String
    var bars: Int
    var results: [HistorySlice]
    var direction: TradeDirection?
    var effectiveDirection: TradeDirection { direction ?? .both }

    func sized(for lots: Int) -> HistoryResponse {
        guard lots != 1 else { return self }
        var copy = self
        let size = Double(lots)
        for i in copy.results.indices {
            copy.results[i].net_CNY *= size
            copy.results[i].fees_CNY *= size
            for j in copy.results[i].trades.indices { copy.results[i].trades[j].net *= size }
        }
        return copy
    }
}
struct HistorySlice: Decodable, Identifiable {
    var id: String { path }
    var path: String
    var net_CNY: Double
    var fees_CNY: Double
    var closed: Int
    var wins: Int
    var trades: [HistoryTrade]
}
struct HistoryTrade: Decodable, Identifiable {
    var id: String { entry_time + exit_time }
    var sign: Int
    var entry: Double
    var exit: Double
    var net: Double
    var reason: String
    var entry_time: String
    var exit_time: String
}
struct PaperPosition: Decodable, Identifiable {
    var id: String { symbol }
    var symbol: String
    var side: String
    var lots: Int
    var entry_price: Double
    var manual: Bool
}
struct PaperFill: Decodable, Identifiable {
    var id: String
    var symbol: String
    var kind: String
    var price: Double
    var lots: Int
    var fee: Double
    var pnl: Double?
    var time: String
    enum CodingKeys: String, CodingKey { case id, symbol, kind, price, lots, fee, pnl, time }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let value = try? c.decode(String.self, forKey: .id) { id = value } else { id = String(try c.decode(Int.self, forKey: .id)) }
        symbol = try c.decode(String.self, forKey: .symbol)
        kind = try c.decode(String.self, forKey: .kind)
        price = try c.decode(Double.self, forKey: .price)
        lots = try c.decode(Int.self, forKey: .lots)
        fee = try c.decode(Double.self, forKey: .fee)
        pnl = try c.decodeIfPresent(Double.self, forKey: .pnl)
        if let s = try? c.decode(String.self, forKey: .time) { time = s }
        else { time = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: try c.decode(Double.self, forKey: .time))) }
    }
}
struct ClosedTradePage: Decodable {
    var symbols: [String]
    var symbol: String?
    var trades: [PaperFill]
    var next_before: Int?
}
struct TerminatedPlan: Decodable, Identifiable {
    var id: String { "\(symbol):\(terminated_at)" }
    var symbol: String
    var period: Int
    var stop_ticks: Int
    var target_ticks: Int
    var terminated_at: Int
    var lots: Int?
    var direction: TradeDirection?
    var effectiveDirection: TradeDirection { direction ?? .both }
    var exit_mode: ExitMode? = nil
    var effectiveExitMode: ExitMode { exit_mode ?? .reverse }
}
struct PaperSnapshot: Decodable {
    var status: String
    var market_status: String
    var supported_directions: [String]?
    var supported_exit_modes: [String]?
    func supportsPlan(_ plan: PaperPlan) -> Bool {
        supportsDirection(plan.effectiveDirection) && (plan.effectiveExitMode == .reverse || supported_exit_modes?.contains(plan.effectiveExitMode.rawValue) == true)
    }
    func supportsDirection(_ direction: TradeDirection) -> Bool {
        direction == .both || supported_directions?.contains(direction.rawValue) == true
    }
    var paused_contracts: [String]?
    var started_contracts: [String]?
    func isStarted(_ symbol: String) -> Bool { started_contracts?.contains(symbol) ?? (status != "stopped" && plans.contains { $0.enabled && $0.symbol == symbol }) }
    func isPaused(_ symbol: String) -> Bool { paused_contracts?.contains(symbol) ?? (status == "paused") }
    var active_strategy_id: String?
    var plans: [PaperPlan]
    var terminated_plans: [TerminatedPlan]?
    var positions: [PaperPosition]
    var fills: [PaperFill]
    var net_pnl: Double
    var fees: Double
    var wins: Int
    var closed: Int
    var canChangeRule: Bool { status == "stopped" }
    func cannotAddContract(_ symbol: String) -> Bool {
        plans.count >= 10 && !plans.contains { $0.symbol == symbol }
    }
}

private final class StayOnHost: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
private struct APIFailure: LocalizedError {
    var line: String
    var code: Int? = nil
    var errorDescription: String? { line }
}

struct Credentials: Codable {
    var user = ""
    var password = ""
    var available: Bool { !user.isEmpty && !password.isEmpty && !user.contains(":") }
}
private enum DeviceCredentials {
    private static let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.huangenxu.futures.paper.qihui-web",
        kSecAttrAccount as String: "owner"
    ]
    static func load() -> Credentials {
        var request = key
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = try? JSONDecoder().decode(Credentials.self, from: data),
              value.available else { return Credentials() }
        return value
    }
    static func save(_ value: Credentials) {
        guard value.available, let data = try? JSONEncoder().encode(value) else { return }
        let attrs: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(key as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var item = key
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            _ = SecItemAdd(item as CFDictionary, nil)
        }
    }
}

private struct Empty: Encodable {}
private struct PlanBatch: Encodable { let plans: [PaperPlan] }
private struct FailureBody: Decodable { let error: String?; let message: String? }
private struct API {
    static let session = URLSession(configuration: .ephemeral, delegate: StayOnHost(), delegateQueue: nil)
    let credentials: Credentials
    func perform<T: Decodable>(_ path: String, _ http: String = "GET", body: Data? = nil, timeout: TimeInterval = 90) async throws -> T {
        guard credentials.available else { throw APIFailure(line: "先输入期汇网页版账号密码。") }
        var r = URLRequest(url: URL(string: "https://qh.artfish.top" + path)!, timeoutInterval: timeout)
        r.httpMethod = http
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.httpBody = body
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Basic " + Data((credentials.user + ":" + credentials.password).utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        let (data, response) = try await Self.session.data(for: r)
        guard let reply = response as? HTTPURLResponse else { throw APIFailure(line: "服务器没有返回有效响应。") }
        switch reply.statusCode {
        case 200 ..< 300:
            do { return try JSONDecoder().decode(T.self, from: data) }
            catch { throw APIFailure(line: "服务器响应格式不匹配。") }
        case 401: throw APIFailure(line: "登录未通过，请核对期汇网页版账号。", code: 401)
        case 404: throw APIFailure(line: "此服务还未部署，未开始运行。", code: 404)
        default:
            let f = try? JSONDecoder().decode(FailureBody.self, from: data)
            throw APIFailure(line: f?.error ?? f?.message ?? "请求未成功（HTTP \(reply.statusCode)）。", code: reply.statusCode)
        }
    }
}

@MainActor final class PaperModel: ObservableObject {
    @Published var tab = 0
    @Published var rules: [Rule] = []
    @Published var activeID: String? = "brt-turn-v1"
    @Published var credentials = DeviceCredentials.load()
    @Published var requiresReauth = false
    @Published var loginShowing = false {
        didSet { if !loginShowing { pendingBacktest = nil } }
    }
    @Published var history: HistoryResponse?
    @Published var historyConfig: Settings?
    @Published var rankingFillNeedsBacktest = false
    @Published var optimization: OptimizationResponse?
    @Published var optimizationConfig: OptimizationRequest?
    @Published var optimizationError: String?
    @Published var distribution: TickDistribution?
    @Published var distributionContext: OptimizationContext?
    @Published var distributionError: String?
    @Published var workingDistribution = false
    @Published var rankMode: ExitMode?
    @Published var gridTotal = 53
    private var fitRevision = 0
    private var rankRevision = 0
    @Published var workingOptimization = false
    @Published var gridCompleted = 0
    @Published var drafts: [PaperPlan] = []
    @Published var paper: PaperSnapshot?
    @Published var historyError: String?
    @Published var paperError: String?
    @Published var workingHistory = false
    @Published var workingPaper = false
    @Published var startIssueShowing = false
    @Published private(set) var startIssue = ""
    private func reportStartIssue(_ text: String) {
        startIssue = text
        startIssueShowing = true
    }
    @Published private var productNames = UserDefaults.standard.dictionary(forKey: "qihui.paper.product-names.v1") as? [String: String] ?? [:]
    private let key = "qihui.paper.library.v1"
    private var generation = 0
    private var pendingBacktest: Settings?
    private func recordAuthentication(_ error: Error) {
        if (error as? APIFailure)?.code == 401 { requiresReauth = true }
    }
    var active: Rule? { rules.first { $0.id == activeID } }

    init() {
        let d = UserDefaults.standard
        rules = [Rule.builtIn] + ((d.data(forKey: key).flatMap { try? JSONDecoder().decode([Rule].self, from: $0) }) ?? []).filter { !$0.runnable }
        if d.bool(forKey: key + ".explicit") { activeID = d.string(forKey: key + ".active") }
    }
    private func persist() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(rules.filter { !$0.runnable }), forKey: key)
        d.set(true, forKey: key + ".explicit")
        d.set(activeID, forKey: key + ".active")
    }
    func save(_ rule: Rule) {
        guard !rule.runnable, !rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !rule.pine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, rule.pine.utf8.count <= 65536 else { return }
        if let i = rules.firstIndex(where: { $0.id == rule.id }) { rules[i] = rule }
        else { rules.append(rule) }
        persist()
    }
    func remove(_ rule: Rule) {
        guard !rule.runnable, rule.id != activeID else { return }
        rules.removeAll { $0.id == rule.id }
        UserDefaults.standard.set(try? JSONEncoder().encode(rules.filter { !$0.runnable }), forKey: key)
    }

    private static let hiddenTerminationsKey = "qihui.paper.hidden-terminations.v1"
    @Published private var hiddenTerminations = UserDefaults.standard.dictionary(
        forKey: PaperModel.hiddenTerminationsKey) as? [String: [String]] ?? [:]
    func visibleTerminations(_ plans: [TerminatedPlan]) -> [TerminatedPlan] {
        let hidden = Set(hiddenTerminations[credentials.user] ?? [])
        return plans.filter { !hidden.contains($0.id) }
    }
    func hideTermination(_ plan: TerminatedPlan) {
        guard paper?.terminated_plans?.contains(where: { $0.id == plan.id }) == true else { return }
        var ids = Set(hiddenTerminations[credentials.user] ?? [])
        guard ids.insert(plan.id).inserted else { return }
        hiddenTerminations[credentials.user] = ids.sorted()
        UserDefaults.standard.set(hiddenTerminations, forKey: Self.hiddenTerminationsKey)
    }
    func changeActive(_ id: String?) {
        guard paper?.canChangeRule != false, !(paper == nil && paperError != nil && activeID != nil), id == nil || id == "brt-turn-v1" else { return }
        generation += 1
        activeID = id
        history = nil; historyConfig = nil; drafts = []
        clearDistribution()
        persist()
    }
    func login(_ value: Credentials) {
        generation += 1
        let resume = pendingBacktest
        credentials = value
        DeviceCredentials.save(value)
        requiresReauth = false
        history = nil; historyConfig = nil; drafts = []
        clearDistribution()
        paper = nil; paperError = nil; historyError = nil
        loginShowing = false
        if let resume {
            Task { await backtest(resume) }
        } else {
            Task { await refresh() }
        }
    }
    func backtest(_ c: Settings) async {
        guard credentials.available, !requiresReauth else { pendingBacktest = c; loginShowing = true; return }
        guard active?.runnable == true, !workingHistory, !workingOptimization, !workingDistribution else { return }
        guard (1...1000).contains(c.stop), (1...1000).contains(c.target), c.fee.isFinite, (0...1000).contains(c.fee), (1...1000).contains(c.lots) else { historyError = "请检查手数、止盈止损和手续费。"; return }
        let epoch = generation
        workingHistory = true; historyError = nil
        defer { workingHistory = false }
        do {
            let endpoint = c.exit_mode == nil ? "/qihui-backtest/api/backtest" : "/qihui-backtest-preview/api/backtest"
            let output: HistoryResponse = try await API(credentials: credentials).perform(endpoint, "POST", body: JSONEncoder().encode(c))
            guard epoch == generation, active?.runnable == true else { return }
            guard output.symbol == c.symbol else {
                historyError = "服务器返回了另一个合约，未接受该结果。"
                historyConfig = nil
                return
            }
            guard c.exit_mode == nil || output.exit_mode == c.exit_mode else {
                historyError = "回测服务未确认所选平仓规则，该结果未接受。"
                historyConfig = nil
                return
            }
            guard output.effectiveDirection == c.direction,
                  c.direction == .both || output.results.allSatisfy({ slice in slice.trades.allSatisfy { c.direction.allows($0.sign) } }) else {
                historyError = "回测服务未确认所选交易方向，该结果未接受。"
                historyConfig = nil
                return
            }
            history = output.sized(for: c.lots); historyConfig = c; rankingFillNeedsBacktest = false
        } catch {
            if epoch == generation {
                recordAuthentication(error)
                historyError = error.localizedDescription
                historyConfig = nil
                if requiresReauth { pendingBacktest = c; loginShowing = true }
            }
        }
    }
    func clearRanking() {
        rankRevision += 1
        optimization = nil; optimizationConfig = nil; optimizationError = nil; rankMode = nil
    }
    func clearDistribution() {
        fitRevision += 1
        distribution = nil; distributionContext = nil; distributionError = nil
        clearRanking()
    }
    func measureDistribution(_ c: OptimizationRequest, displayContext: OptimizationContext) async {
        guard credentials.available, !requiresReauth else { loginShowing = true; return }
        guard !workingDistribution, !workingOptimization, !workingHistory, active?.runnable == true else { return }
        clearDistribution()
        let revision = fitRevision, epoch = generation
        distributionContext = displayContext
        workingDistribution = true
        defer { workingDistribution = false }
        do {
            let d: TickDistribution = try await API(credentials: credentials).perform(
                "/qihui-backtest-preview/api/distribution", "POST", body: JSONEncoder().encode(c), timeout: 90)
            guard revision == fitRevision, epoch == generation else { return }
            guard d.symbol == c.symbol, d.direction == c.direction, !d.id.isEmpty, !d.rows.isEmpty,
                  d.sample_count > 0, d.start <= d.end,
                  Set(d.rows.map(\.ticks)).count == d.rows.count,
                  (1...7).contains(d.stop_candidates.count), (1...7).contains(d.target_candidates.count),
                  Set(d.stop_candidates).count == d.stop_candidates.count,
                  Set(d.target_candidates).count == d.target_candidates.count,
                  (d.stop_candidates + d.target_candidates).allSatisfy({ (1...1000).contains($0) }),
                  d.rows.allSatisfy({ $0.ticks >= 0 && (0...d.sample_count).contains($0.favorable) &&
                      (0...d.sample_count).contains($0.adverse) }) else {
                throw APIFailure(line: "分布响应不完整，未采用结果。")
            }
            distribution = d
        } catch {
            guard revision == fitRevision, epoch == generation else { return }
            recordAuthentication(error)
            distributionError = (error as? APIFailure)?.code == 404 ? "服务器尚未升级跳数分布，普通回测仍可用。" : error.localizedDescription
            if requiresReauth { loginShowing = true }
        }
    }
    func optimize(_ c: OptimizationRequest, exitMode: ExitMode? = nil) async {
        guard credentials.available, !requiresReauth else { loginShowing = true; return }
        guard active?.runnable == true, !workingOptimization, !workingHistory else { return }
        guard !workingDistribution else { return }
        let fit = distributionContext == c.context ? distribution : nil
        if exitMode != nil && fit == nil { return }
        let expectedTotal = exitMode == nil ? 53 : (fit.map { $0.stop_candidates.count * $0.target_candidates.count } ?? 0)
        clearRanking()
        let revision = rankRevision, epoch = generation
        rankMode = exitMode
        workingOptimization = true
        gridTotal = exitMode == nil ? 53 : 1
        gridCompleted = 0
        optimization = nil; optimizationConfig = c; optimizationError = nil
        defer { workingOptimization = false }
        do {
            let api = API(credentials: credentials)
            let first: GridJob
            if let exitMode, let fit {
                first = try await api.perform("/qihui-backtest-preview/api/distribution/rank/start", "POST",
                    body: JSONEncoder().encode(DistributionRankRequest(id: fit.id, exit_mode: exitMode)), timeout: 15)
            } else {
                first = try await api.perform("/qihui-backtest/api/grid53/start", "POST", body: JSONEncoder().encode(c), timeout: 15)
            }
            guard revision == rankRevision, epoch == generation else { return }
            guard first.total > 0, first.total == expectedTotal else {
                throw APIFailure(line: "组合总数无效。")
            }
            gridTotal = first.total
            guard !first.id.isEmpty else { throw APIFailure(line: "服务没有返回有效任务编号。") }
            var route = URLComponents()
            route.path = exitMode == nil ? "/qihui-backtest/api/grid53/status" : "/qihui-backtest-preview/api/grid53/status"
            route.queryItems = [URLQueryItem(name: "id", value: first.id)]
            guard let statusPath = route.string else { throw APIFailure(line: "任务地址无效。") }
            var job = first
            var failures = 0
            let deadline = ProcessInfo.processInfo.systemUptime + 200
            while true {
                guard revision == rankRevision, epoch == generation, active?.runnable == true, !Task.isCancelled else { return }
                guard job.id == first.id, job.total == first.total, (0...first.total).contains(job.completed) else {
                    throw APIFailure(line: "服务返回的组合进度不一致。")
                }
                gridCompleted = max(gridCompleted, job.completed)
                switch job.status {
                case "done":
                    guard let result = job.result, result.symbol == c.symbol, result.direction == c.direction,
                          exitMode == nil || result.exit_mode == exitMode,
                          result.rows.count == first.total, job.completed == first.total,
                          Set(result.rows.map(\.rank)) == Set(1...first.total),
                          result.rows.allSatisfy({ row in
                              guard exitMode != nil, let fit else { return row.valid }
                              return row.numericallyValid && fit.stop_candidates.contains(row.stop)
                                  && fit.target_candidates.contains(row.target)
                          }),
                          Set(result.rows.map { "\($0.stop):\($0.target)" }).count == first.total else {
                        throw APIFailure(line: "排行返回的合约、方向或组合不一致，未采用结果。")
                    }
                    if let candidate = result.candidate {
                        guard candidate.valid, result.rows.contains(where: { $0.stop == candidate.stop && $0.target == candidate.target }) else {
                            throw APIFailure(line: "服务返回的建议参数不在本次结果内。")
                        }
                    }
                    optimization = result
                    return
                case "failed":
                    throw APIFailure(line: job.error ?? "服务未完成本次排行。")
                case "running": break
                default: throw APIFailure(line: "服务返回了未知任务状态。")
                }
                guard ProcessInfo.processInfo.systemUptime < deadline else {
                    throw APIFailure(line: "等待组合排行超时，未采用未完成的结果。")
                }
                try await Task.sleep(nanoseconds: 1_500_000_000)
                guard revision == rankRevision, epoch == generation, !Task.isCancelled else { return }
                do {
                    job = try await api.perform(statusPath, timeout: 8)
                    failures = 0
                } catch {
                    let code = (error as? APIFailure)?.code
                    let retryable = error is URLError || code == 429 || code.map { (500...599).contains($0) } == true
                    failures += 1
                    guard retryable, failures < 4 else { throw error }
                }
            }
        } catch {
            guard revision == rankRevision, epoch == generation, !Task.isCancelled else { return }
            recordAuthentication(error)
            optimizationError = (error as? APIFailure)?.code == 404
                ? "排行接口未上线或任务已过期，未使用旧版测算代替。"
                : error.localizedDescription
            if requiresReauth { loginShowing = true }
        }
    }
    func closedTrades(symbol: String?, before: Int? = nil) async throws -> ClosedTradePage? {
        var route = URLComponents()
        route.path = "/qihui-paper/api/closed-trades"
        var params: [URLQueryItem] = []
        if let symbol { params.append(URLQueryItem(name: "symbol", value: symbol)) }
        if let before { params.append(URLQueryItem(name: "before", value: String(before))) }
        if !params.isEmpty { route.queryItems = params }
        guard let path = route.string else { throw APIFailure(line: "合约不可用。") }
        do { return try await API(credentials: credentials).perform(path) }
        catch let failure as APIFailure where failure.code == 404 { return nil }
    }
    func productDisplayName(_ product: ProductChoice) -> String {
        product.id.lowercased() == "dce.v" ? "PVC" : (Self.cleanProductName(product.name) ?? Self.familiarNames[product.id.lowercased()] ?? product.name)
    }

    private static let familiarNames = ["dce.v": "PVC", "dce.p": "棕榈油", "czce.sh": "烧碱"]
    private static func cleanProductName(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 36, name.range(of: #"\p{Han}"#, options: .regularExpression) != nil else { return nil }
        return name
    }
    func contractTitle(_ symbol: String) -> String {
        guard symbol.range(of: #"^(CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]{1,5}[0-9]{2}(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil else { return symbol }
        let product = String(symbol.dropLast(4)).lowercased()
        if product == "dce.v" { return "PVC" + String(symbol.suffix(4)) }
        guard let name = Self.cleanProductName(productNames[product] ?? "") ?? Self.familiarNames[product] else { return symbol }
        return name + String(symbol.suffix(4))
    }
    func loadContractNames() async {
        guard credentials.available, !requiresReauth else { return }
        _ = try? await products()
    }
    func products() async throws -> [ProductChoice] {
        let products: [ProductChoice] = try await API(credentials: credentials).perform("/qihui-backtest/api/products")
        var names = productNames
        for product in products {
            if let name = Self.cleanProductName(product.name) { names[product.id.lowercased()] = name }
        }
        if names != productNames {
            productNames = names
            UserDefaults.standard.set(names, forKey: "qihui.paper.product-names.v1")
        }
        return products
    }
    func contracts(_ product: ProductChoice) async throws -> [ContractChoice] {
        let slug = product.id
        guard slug.range(of: #"^(CFFEX|SHFE|DCE|CZCE|INE|GFEX)\.[A-Za-z]{1,5}$"#, options: .regularExpression) != nil else {
            throw APIFailure(line: "无效品种。")
        }
        return try await API(credentials: credentials).perform("/qihui-backtest/api/contracts?product=" + slug)
    }
    func transfer(_ c: Settings) {
        guard !rankingFillNeedsBacktest, c == historyConfig, let rule = active, rule.runnable else { return }
        let plan = PaperPlan(symbol: c.symbol, strategy_id: rule.id, strategy_name: rule.name, stop_ticks: c.stop, target_ticks: c.target, fee_per_side: c.fee, lots: c.lots, direction: c.direction, exit_mode: c.exit_mode == .reverse ? nil : c.exit_mode)
        if let i = drafts.firstIndex(where: { $0.symbol == plan.symbol }) {
            drafts[i] = plan
        } else {
            guard drafts.count < 10 else { historyError = "已有 10 个待启动合约，请先移除不用的参数。"; return }
            drafts.append(plan)
        }
        tab = 2
    }
    func refresh() async {
        guard credentials.available, !requiresReauth, !workingPaper else { return }
        let epoch = generation
        workingPaper = true
        defer { workingPaper = false }
        await loadPaper(epoch: epoch)
    }
    private func loadPaper(epoch: Int) async {
        do {
            let output: PaperSnapshot = try await API(credentials: credentials).perform("/qihui-paper/api/state")
            guard epoch == generation else { return }
            paper = output; paperError = nil
        } catch {
            if epoch == generation { recordAuthentication(error); paper = nil; paperError = error.localizedDescription }
        }
    }
    private func requirements(_ plans: [PaperPlan]) -> String {
        var flags: [String] = []
        if plans.contains(where: { $0.effectiveDirection != .both }) { flags.append("require_direction=1") }
        if plans.contains(where: { $0.effectiveExitMode != .reverse }) { flags.append("require_exit_mode=1") }
        return flags.isEmpty ? "" : "?" + flags.joined(separator: "&")
    }
    func command(_ op: String) async {
        guard credentials.available, !requiresReauth else { loginShowing = true; return }
        guard ["start", "pause", "terminate"].contains(op), !workingPaper else { return }
        guard let snapshot = paper else { return }
        var directionSuffix = ""
        if op == "start" {
            guard active?.runnable == true, snapshot.status == "stopped" || snapshot.status == "paused" else { return }
            guard !drafts.isEmpty || snapshot.plans.contains(where: { $0.enabled && $0.strategy_id == activeID }) else { return }
            let all = drafts + snapshot.plans.filter { plan in plan.enabled && !drafts.contains { $0.symbol == plan.symbol } }
            guard all.allSatisfy({ snapshot.supportsPlan($0) }) else {
                reportStartIssue("运行服务暂不支持所选交易方向或平仓规则，没有启动。")
                return
            }
            directionSuffix = requirements(all)
        }
        let epoch = generation
        let api = API(credentials: credentials)
        workingPaper = true; paperError = nil
        defer { workingPaper = false }
        do {
            if op == "start", !drafts.isEmpty {
                let updated: PaperSnapshot = try await api.perform("/qihui-paper/api/plan-batch" + directionSuffix, "POST", body: JSONEncoder().encode(PlanBatch(plans: drafts)))
                guard epoch == generation else { return }
                paper = updated
                guard updated.plans.filter({ $0.enabled }).allSatisfy({ updated.supportsPlan($0) }),
                      drafts.allSatisfy({ plan in
                    guard updated.supportsPlan(plan), let saved = updated.plans.first(where: { $0.symbol == plan.symbol }) else { return false }
                    return saved.effectiveDirection == plan.effectiveDirection && saved.effectiveExitMode == plan.effectiveExitMode
                }) else {
                    reportStartIssue("运行服务未确认合约的交易方向或平仓规则，没有启动。")
                    return
                }
                directionSuffix = requirements(updated.plans.filter { $0.enabled })
            }
            let _: PaperSnapshot = try await api.perform("/qihui-paper/api/" + op + directionSuffix, "POST", body: JSONEncoder().encode(Empty()))
            guard epoch == generation else { return }
            if op == "start" { drafts = [] }
            await loadPaper(epoch: epoch)
        } catch {
            if epoch == generation {
                let detail = error.localizedDescription
                await loadPaper(epoch: epoch)
                paperError = detail
            }
        }
    }
    func contractCommand(_ op: String, symbol: String) async {
        guard ["terminate-contract", "pause-contract", "resume-contract", "remove-contract"].contains(op) else { return }
        guard credentials.available, !requiresReauth, !workingPaper, let snapshot = paper,
              snapshot.plans.contains(where: { $0.enabled && $0.symbol == symbol }),
              snapshot.isStarted(symbol) == (op != "remove-contract") else { return }
        let resuming = op == "resume-contract" ? snapshot.plans.filter { $0.symbol == symbol } : []
        let directionSuffix = requirements(resuming)
        if !resuming.allSatisfy({ snapshot.supportsPlan($0) }) {
            reportStartIssue("运行服务暂不支持此合约的交易方向或平仓规则，没有继续。")
            return
        }
        let epoch = generation
        workingPaper = true; paperError = nil
        defer { workingPaper = false }
        do {
            let result: PaperSnapshot = try await API(credentials: credentials).perform("/qihui-paper/api/" + op + directionSuffix, "POST", body: JSONEncoder().encode(["symbol":symbol]))
            guard epoch == generation else { return }
            paper = result
        } catch {
            if epoch == generation { recordAuthentication(error); paperError = error.localizedDescription }
        }
    }
    func startContract(_ plan: PaperPlan) async {
        guard credentials.available, !requiresReauth, !workingPaper, let snapshot = paper,
              !snapshot.isStarted(plan.symbol), active?.runnable == true, plan.strategy_id == activeID else { return }
        guard snapshot.supportsPlan(plan) else {
            reportStartIssue("运行服务暂不支持此合约的交易方向或平仓规则，没有启动。")
            return
        }
        if snapshot.cannotAddContract(plan.symbol) {
            reportStartIssue("最多同时配置 10 个合约。先终止一个在运行或暂停的合约，或移除一个未启动的合约。")
            return
        }
        let epoch = generation
        workingPaper = true; paperError = nil
        defer { workingPaper = false }
        do {
            let result: PaperSnapshot = try await API(credentials: credentials).perform("/qihui-paper/api/start-contract" + requirements([plan]), "POST", body: JSONEncoder().encode(plan))
            guard epoch == generation else { return }
            paper = result
            guard let started = result.plans.first(where: { $0.symbol == plan.symbol }),
                  started.effectiveDirection == plan.effectiveDirection,
                  started.effectiveExitMode == plan.effectiveExitMode else {
                reportStartIssue("运行服务没有确认策略方向或平仓规则，请检查该合约状态。")
                return
            }
            drafts.removeAll { $0.symbol == plan.symbol }
        } catch {
            if epoch == generation { recordAuthentication(error); reportStartIssue(error.localizedDescription) }
        }
    }
    func manualClose(_ symbol: String) async {
        guard credentials.available, !workingPaper,
              paper?.positions.contains(where: { $0.symbol == symbol && $0.manual }) == true else { return }
        let epoch = generation
        workingPaper = true
        defer { workingPaper = false }
        do {
            let response: PaperSnapshot = try await API(credentials: credentials).perform("/qihui-paper/api/manual-close", "POST", body: JSONEncoder().encode(["symbol":symbol]))
            guard epoch == generation else { return }
            paper=response; paperError=nil
        } catch {
            if epoch == generation { paperError=error.localizedDescription }
        }
    }

}
