import Foundation
import Security

enum MarketAccessKey {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "qihui.market.access",
         kSecAttrAccount as String: "gateway"]
    }
    static func load() -> String {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ key: String) -> Bool {
        if key.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard key.utf8.count >= 32, key.utf8.count <= 256,
              key.utf8.allSatisfy({ (33...126).contains($0) }) else { return false }
        let data = Data(key.utf8)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}

private struct KlineResponse: Decodable {
    let symbol: String
    let period: Int?
    let bars: [MarketBar]
    let retry_after_seconds: Int?
    let source: String?
}

enum MarketDataError: LocalizedError {
    case notConfigured
    case invalidResponse
    case noData

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "尚未配置行情服务器地址"
        case .invalidResponse: return "行情服务器返回异常"
        case .noData: return "暂无可用行情"
        }
    }
}

enum MarketDataService {
    private static func authorizedRequest(url: URL, timeoutInterval: TimeInterval = 60,
                                          cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: cachePolicy, timeoutInterval: timeoutInterval)
        let key = MarketAccessKey.load()
        if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "X-Qihui-Market-Access") }
        return request
    }
    // Do not forward a private gateway key through HTTP redirects.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private static let httpSession = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private static let cacheWriter = DispatchQueue(label: "qihui.kline.cache-writer", qos: .utility)
    // Versioned disposable cache: legacy per-contract JSON files are not
    // imported or rendered. The current SDK snapshot remains authoritative.
    private static let snapshotStore: MarketSnapshotStore? = {
        guard let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return try? MarketSnapshotStore(path: directory.appendingPathComponent("qihui_market_snapshots_v2.sqlite").path)
    }()

    static func cache(_ bars: [MarketBar], symbol: String, period: Int) {
        guard !bars.isEmpty else { return }
        save(bars, symbol: symbol, period: period)
    }

    static func cached(symbol: String, period: Int) -> [MarketBar]? {
        try? snapshotStore?.read(symbol: symbol, period: period)
    }

    static func cachedAsync(symbol: String, period: Int) async -> [MarketBar]? {
        await Task.detached(priority: .utility) {
            cached(symbol: symbol, period: period)
        }.value
    }

    private static func save(_ bars: [MarketBar], symbol: String, period: Int) {
        cacheWriter.async {
            try? snapshotStore?.save(bars, symbol: symbol, period: period)
        }
    }

    // Configure via QIHUI_API_BASE_URL in Info.plist at build time.
    // Must be an authenticated HTTPS gateway reachable from the device.
    static var configuredHost: String { (try? baseURL().host) ?? "--" }
    private static func baseURL() throws -> URL {
        // Temporary device-test endpoint. Quick Tunnel URLs change when restarted.
        // The Info.plist setting takes precedence when available.
        let configured = Bundle.main.object(forInfoDictionaryKey: "QIHUI_API_BASE_URL") as? String
        let raw = (configured?.hasPrefix("https://") == true)
            ? configured!
            : "https://43.143.5.184"
        guard let base = URL(string: raw), base.scheme == "https",
              let host = base.host, !host.isEmpty else {
            throw MarketDataError.notConfigured
        }
        return base
    }

    /// Schedule a bounded VPS history warmup for actual watchlist contracts.
    /// This never changes the user's favorites or creates an account.
    static func warmFavoriteHistory(_ symbols: [String]) async throws {
        let unique = Array(Set(symbols)).sorted()
        guard !unique.isEmpty else { return }
        for start in stride(from: 0, to: unique.count, by: 16) {
            try Task.checkCancellation()
            let batch = Array(unique[start..<min(start + 16, unique.count)])
            let url = try baseURL().appendingPathComponent("v1/cache/warm")
                .appending(queryItems: batch.map {
                    URLQueryItem(name: "symbol", value: $0)
                })
            let (data, response) = try await httpSession.data(
                for: authorizedRequest(url: url, timeoutInterval: 12)
            )
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  (try? JSONSerialization.jsonObject(with: data)) != nil else {
                throw MarketDataError.invalidResponse
            }
        }
    }

    static func catalogProducts() async throws -> [FuturesInstrument] {
        let url = try baseURL().appendingPathComponent("v1/catalog")
        let (data, response) = try await httpSession.data(
            for: authorizedRequest(url: url, timeoutInterval: 35)
        )
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        let catalog = try JSONDecoder().decode([FuturesInstrument].self, from: data)
        guard !catalog.isEmpty else { throw MarketDataError.noData }
        return catalog
    }

    /// Fetches only actively viewed or favorited main-contract quotes.
    /// The server rejects requests larger than 48 products.
    static func selectedProductQuotes(_ products: [String]) async throws -> [String: MainContract] {
        guard !products.isEmpty, products.count <= 48 else { return [:] }
        let url = try baseURL().appendingPathComponent("v1/product-quotes")
            .appending(queryItems: products.map { URLQueryItem(name: "product", value: $0) })
        let (data, response) = try await httpSession.data(
            for: authorizedRequest(url: url, timeoutInterval: 12)
        )
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        return try JSONDecoder().decode([String: MainContract].self, from: data)
    }

    struct MainContract: Codable, Equatable, Sendable {
        let code: String
        let month: String
        let last, settlement, bid, ask, volume, interest, previousInterest: Double?
        let bidVolume, askVolume: Double?
        var opening: Double? = nil
        var highest: Double? = nil
        var lowest: Double? = nil
        var estimatedFunds: Double? = nil
        var estimatedFundFlow: Double? = nil
        let time: String?

        var identity: MainContract {
            MainContract(code: code, month: month, last: nil, settlement: nil, bid: nil,
                         ask: nil, volume: nil, interest: nil, previousInterest: nil,
                         bidVolume: nil, askVolume: nil, time: nil)
        }

        var change: Double? {
            change(basis: "settlement")
        }
        func change(basis: String) -> Double? {
            guard let last, last.isFinite, let reference = basis == "open" ? opening : settlement, reference.isFinite, reference > 0 else { return nil }
            return last - reference
        }

        var changePercent: String {
            changePercent(basis: "settlement")
        }
        func ratio(basis: String) -> Double? {
            guard let change = change(basis: basis), let reference = basis == "open" ? opening : settlement, reference > 0 else { return nil }
            return change / reference
        }
        func changePercent(basis: String) -> String {
            guard let ratio = ratio(basis: basis) else { return "--" }
            return String(format: "%+.2f%%", ratio * 100)
        }

        var interestChange: Double? {
            guard let interest, let previousInterest else { return nil }
            return interest - previousInterest
        }
    }

    struct ContractQuote: Decodable, Identifiable {
        let code: String
        let month: String
        let last, settlement, bid, ask, volume, interest, priceTick, volumeMultiple: Double?
        let bidVolume, askVolume: Double?
        var opening: Double? = nil
        var highest: Double? = nil
        var lowest: Double? = nil
        var previousInterest: Double? = nil
        var estimatedFunds: Double? = nil
        var estimatedFundFlow: Double? = nil
        var interestChange: Double? {
            guard let interest, let previousInterest else { return nil }
            return interest - previousInterest
        }
        var upperLimit: Double? = nil
        var lowerLimit: Double? = nil
        var referenceMargin: Double? = nil
        var referenceCommission: Double? = nil
        var openMinLimitVolume: Int? = nil
        var openMaxLimitVolume: Int? = nil
        var minLimitVolume: Int? = nil
        var maxLimitVolume: Int? = nil
        var dailyOpenLimit: Int? = nil
        let time: String?
        var id: String { code }

        var change: Double? {
            change(basis: "settlement")
        }
        func change(basis: String) -> Double? {
            guard let last, last.isFinite, let reference = basis == "open" ? opening : settlement, reference.isFinite, reference > 0 else { return nil }
            return last - reference
        }
        var changePercent: String {
            changePercent(basis: "settlement")
        }
        func ratio(basis: String) -> Double? {
            guard let change = change(basis: basis), let reference = basis == "open" ? opening : settlement, reference > 0 else { return nil }
            return change / reference
        }
        func changePercent(basis: String) -> String {
            guard let ratio = ratio(basis: basis) else { return "--" }
            return String(format: "%+.2f%%", ratio * 100)
        }
    }

    /// Exact delivery month only. Never substitute another month's quote.
    static func contractQuote(symbol: String) async throws -> ContractQuote {
        let url = try baseURL().appendingPathComponent("v1/quote")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: symbol)])
        let (data, response) = try await httpSession.data(
            for: authorizedRequest(url: url, timeoutInterval: 12, cachePolicy: .reloadIgnoringLocalCacheData)
        )
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        let quote = try JSONDecoder().decode(ContractQuote.self, from: data)
        guard quote.code == symbol else { throw MarketDataError.invalidResponse }
        return quote
    }

    static func listedContracts(for product: String) async throws -> [ContractQuote] {
        let url = try baseURL().appendingPathComponent("v1/contracts")
            .appending(queryItems: [URLQueryItem(name: "product", value: product)])
        let (data, response) = try await httpSession.data(
            for: authorizedRequest(url: url, timeoutInterval: 35)
        )
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        return try JSONDecoder().decode([ContractQuote].self, from: data)
    }

    struct OptionQuote: Decodable, Identifiable {
        let code, side: String
        let strike: Double
        let last, ask, bid, volume, interest: Double?
        let priceTick, volumeMultiple: Double?
        var settlement, opening, highest, lowest, upperLimit, lowerLimit, bidVolume, askVolume: Double?
        var time: String?
        var previousInterest: Double? = nil
        var expireEpoch: Double? = nil
        var openMinLimitVolume: Int? = nil
        var openMaxLimitVolume: Int? = nil
        var minLimitVolume: Int? = nil
        var maxLimitVolume: Int? = nil
        var dailyOpenLimit: Int? = nil
        var id: String { code }
        func paperContract(underlying:String,name:String)->PaperContract {
            PaperContract(symbol:code,name:name,tick:priceTick,multiplier:volumeMultiple,last:last,bid:bid,ask:ask,
                          option:PaperOptionDetails(underlying:underlying,side:side,strike:strike))
        }
    }

    static func optionQuote(symbol: String, underlying: String) async throws -> OptionQuote {
        let url = try baseURL().appendingPathComponent("v1/option-quote")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: symbol), URLQueryItem(name: "underlying", value: underlying)])
        let (data, response) = try await httpSession.data(for: authorizedRequest(url: url, timeoutInterval: 12, cachePolicy: .reloadIgnoringLocalCacheData))
        if (response as? HTTPURLResponse)?.statusCode == 404 {
            guard let row = try await options(for: underlying).first(where: { $0.code == symbol }) else { throw MarketDataError.noData }
            return row
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MarketDataError.invalidResponse }
        let row = try JSONDecoder().decode(OptionQuote.self, from: data)
        guard row.code == symbol else { throw MarketDataError.invalidResponse }
        return row
    }

    static func options(for code: String) async throws -> [OptionQuote] {
        let url = try baseURL().appendingPathComponent("v1/options")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: code)])
        let (data, response) = try await httpSession.data(for:authorizedRequest(url: url, timeoutInterval: 35))
        if (response as? HTTPURLResponse)?.statusCode == 404 {
            throw NSError(domain: "Futures", code: 404, userInfo: [NSLocalizedDescriptionKey: "请升级行情网关以查看期权"])
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MarketDataError.invalidResponse }
        return try JSONDecoder().decode([OptionQuote].self, from: data)
    }

    static func mainContracts() async throws -> [String: MainContract] {
        let url = try baseURL().appendingPathComponent("v1/main-contracts")
        let (data, response) = try await httpSession.data(for: authorizedRequest(url: url, timeoutInterval: 25))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MarketDataError.invalidResponse }
        return try JSONDecoder().decode([String: MainContract].self, from: data)
    }

    struct CandlePush: Decodable, Sendable {
        struct Timing: Decodable, Sendable {
            let version: Int
            let received_at: Double
            let sent_at: Double
        }
        let symbol: String
        let bars: [MarketBar]?
        let bar: MarketBar?
        let diag: Timing?
        var phoneEpoch: Double? = nil
        var phoneUptime: Double? = nil
        private enum CodingKeys: String, CodingKey { case symbol, bars, bar, diag }
    }

    // Reads real server-sent events. Heartbeats carry no data and are ignored.
    // Ending the connection throws so the caller can reconnect or fall back to HTTP.
    private static func events<T: Decodable & Sendable>(
        from endpoint: URL,
        stamp: ((T, Double, Double) -> T)? = nil,
        onEvent: @MainActor @escaping (T) -> Void
    ) async throws {
        var request = authorizedRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 45
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        // Parse and decode on the serial network delegate, independently
        // of the main actor. Keep every decoded delta in arrival order.
        let label = endpoint.path + "?" + (endpoint.query ?? "")
        let streamID = String(UUID().uuidString.prefix(8))
        let (frames, continuation) = AsyncThrowingStream<SSEDecodedFrame<T>, Error>.makeStream()
        let receiver = SSEEventReceiver<T>(continuation: continuation, label: label, streamID: streamID)
        let delegateQueue = OperationQueue()
        delegateQueue.name = "qihui.sse.receive." + streamID
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .userInitiated
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 45
        let session = URLSession(configuration: configuration, delegate: receiver, delegateQueue: delegateQueue)
        let task = session.dataTask(with: request)
        defer {
            task.cancel()
            session.invalidateAndCancel()
            continuation.finish()
        }
        task.resume()
        for try await frame in frames {
            try Task.checkCancellation()
            let value = stamp?(frame.value, frame.epoch, frame.uptime) ?? frame.value
            // Preserve order, and measure the actual start of main-actor work
            // instead of when the background consumer schedules that work.
            await MainActor.run {
                guard !Task.isCancelled else { return }
                let started = ProcessInfo.processInfo.systemUptime
                onEvent(value)
                let ended = ProcessInfo.processInfo.systemUptime
                SSEReceiveTrace.record("apply id=\(streamID) seq=\(frame.sequence) queue_ms=\(SSEReceiveTrace.ms(started - frame.decodedUptime)) receive_to_apply_ms=\(SSEReceiveTrace.ms(started - frame.uptime)) apply_ms=\(SSEReceiveTrace.ms(ended - started))")
            }
        }
        try Task.checkCancellation()
        throw MarketDataError.invalidResponse
    }

    static func streamQuotes(
        onEvent: @MainActor @escaping ([String: MainContract]) -> Void
    ) async throws {
        try await events(from: try baseURL().appendingPathComponent("v1/stream/quotes"),
                         onEvent: onEvent)
    }

    static func streamCandles(
        symbol: String, period: Int, count: Int = 200,
        onEvent: @MainActor @escaping (CandlePush) -> Void
    ) async throws {
        let url = try baseURL().appendingPathComponent("v1/stream/klines")
            .appending(queryItems: [
                URLQueryItem(name: "symbol", value: symbol),
                URLQueryItem(name: "period", value: String(period)),
                URLQueryItem(name: "count", value: String(count))
            ])
        try await events(from: url, stamp: { (event: CandlePush, epoch, uptime) in
            var timed = event
            timed.phoneEpoch = epoch
            timed.phoneUptime = uptime
            return timed
        }, onEvent: onEvent)
    }

    /// Returns candles strictly older than `before`. The server progressively
    /// widens the TqSdk rolling window; no fabricated historical candles.
    static func fetchOlder(
        symbol: String, period: Int, before: Int64,
        count: Int = 300, depth: Int = 1100
    ) async throws -> [MarketBar] {
        try await fetchOlderPage(symbol: symbol, period: period, before: before, count: count, depth: depth).bars
    }

    static func fetchOlderPage(
        symbol: String, period: Int, before: Int64,
        count: Int = 300, depth: Int = 1100
    ) async throws -> (bars: [MarketBar], retryAfter: Int?) {
        let url = try baseURL().appendingPathComponent("v1/history")
            .appending(queryItems: [
                URLQueryItem(name: "symbol", value: symbol),
                URLQueryItem(name: "period", value: String(period)),
                URLQueryItem(name: "before", value: String(before)),
                URLQueryItem(name: "count", value: String(min(300, max(5, count)))),
                URLQueryItem(name: "depth", value: String(min(8964, max(500, depth))))
            ])
        var request = authorizedRequest(url: url)
        request.timeoutInterval = 35
        let (data, response) = try await httpSession.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        let result = try JSONDecoder().decode(KlineResponse.self, from: data)
        guard KlineStartupMerge.matchesResponse(symbol: result.symbol, period: result.period,
                requestedSymbol: symbol, requestedPeriod: period, requirePeriod: true) else {
            throw MarketDataError.invalidResponse
        }
        return (result.bars.filter { $0.time < before }.sorted { $0.time < $1.time }, result.retry_after_seconds)
    }

    /// Read-only backtest: seed with the gateway SDK snapshot, then page the archive.
    /// The SDK depth is a per-query bound, not a total archive limit.
    static func executeBacktest(_ payload: FuturesBacktest.ReplayRequest) async throws -> FuturesBacktest.ReplayResponse {
        let url = try baseURL().appendingPathComponent("v1/backtest/run")
        var request = authorizedRequest(url:url,timeoutInterval:135,cachePolicy:.reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        let (data,response) = try await httpSession.data(for:request)
        guard let http = response as? HTTPURLResponse else { throw MarketDataError.invalidResponse }
        guard http.statusCode == 200 else {
            if http.statusCode == 429 { throw FormulaFailure("回测服务繁忙，请稍后重试") }
            throw FormulaFailure("Backtrader 回测失败（HTTP \(http.statusCode)）")
        }
        let value = try JSONDecoder().decode(FuturesBacktest.ReplayResponse.self,from:data)
        guard value.engine == "Backtrader", value.result.equity.count == payload.bars.count-payload.startIndex,
              value.result.trades.allSatisfy({ $0.entryIndex >= payload.startIndex && $0.exitIndex >= $0.entryIndex && $0.exitIndex < payload.bars.count && $0.plannedRisk > 0 }) else {
            throw MarketDataError.invalidResponse
        }
        return value
    }

    static func backtestHistory(symbol: String, period: Int, count: Int) async throws -> [MarketBar] {
        let wanted = max(1, count)
        var indexed: [Int64:MarketBar] = [:]
        // Do not treat an archived tail as the latest market snapshot.
        let recent = try await fetch(symbol:symbol,period:period,count:min(500,max(5,wanted)),mergeCached:false)
        for bar in recent { indexed[bar.time] = bar }
        guard var before = indexed.keys.min() else { throw MarketDataError.noData }
        var depth = min(8964, max(1200, min(wanted, 8964)))
        while indexed.count < wanted {
            try Task.checkCancellation()
            let page = try await fetchOlderPage(symbol:symbol,period:period,before:before,
                count:min(300,max(5,wanted-indexed.count)),depth:depth)
            let valid = page.bars.filter { $0.time < before }
            if let next = valid.map(\.time).min(), next < before {
                for bar in valid { indexed[bar.time] = bar }
                before = next
            } else {
                if page.retryAfter != nil || depth == 8964 { break }
                depth = min(8964, depth + 1200)
            }
        }
        return Array(indexed.values.sorted { $0.time < $1.time }.suffix(wanted))
    }

    static func fetch(symbol: String, period: Int, count: Int = 100, mergeCached: Bool = true, localOnly: Bool = false, readyOnly: Bool = false) async throws -> [MarketBar] {
        let url = try baseURL().appendingPathComponent("v1/klines")
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw MarketDataError.invalidResponse
        }
        parts.queryItems = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "period", value: String(period)),
            URLQueryItem(name: "count", value: String(count))
        ]
        if localOnly { parts.queryItems?.append(URLQueryItem(name: "local", value: "1")) }
        if readyOnly { parts.queryItems?.append(URLQueryItem(name: "ready_only", value: "1")) }
        guard let endpoint = parts.url else { throw MarketDataError.invalidResponse }
        var request = authorizedRequest(url: endpoint)
        request.timeoutInterval = localOnly ? 4 : 25
        let (data, response) = try await httpSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        let responseBars = try JSONDecoder().decode(KlineResponse.self, from: data)
        guard KlineStartupMerge.matchesResponse(symbol: responseBars.symbol, period: responseBars.period,
                requestedSymbol: symbol, requestedPeriod: period, requirePeriod: false) else {
            throw MarketDataError.invalidResponse
        }
        // A preview must not accidentally accept a legacy archive response.
        if readyOnly && responseBars.source != "live" { throw MarketDataError.noData }
        let bars = responseBars.bars
        guard !bars.isEmpty else { throw MarketDataError.noData }
        // The chart startup merges on the main actor with the latest SSE bar.
        // Return only the requested network page and do not overwrite its cache.
        if !mergeCached {
            return Array(bars.sorted { $0.time < $1.time }.suffix(max(1, count)))
        }
        // Never destroy a previously hydrated phone history with a short
        // 2-bar HTTP snapshot or a partial first subscription response.
        var byTime: [Int64: MarketBar] = [:]
        for bar in cached(symbol: symbol, period: period) ?? [] {
            byTime[bar.time] = bar
        }
        for bar in bars { byTime[bar.time] = bar }
        let merged = Array(byTime.values.sorted { $0.time < $1.time }.suffix(500))
        save(merged, symbol: symbol, period: period)
        return merged
    }
}

// The delegate queue is explicitly serial; its parser and decoder never
// touch SwiftUI state. Network chunks can be decoded while UI work is pending.
private final class SSEEventReceiver<T: Decodable & Sendable>: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let continuation: AsyncThrowingStream<SSEDecodedFrame<T>, Error>.Continuation
    private let label: String
    private let streamID: String
    private var parser = SSEFrameDecoder<T>()
    private var chunkSequence = 0

    init(continuation: AsyncThrowingStream<SSEDecodedFrame<T>, Error>.Continuation,
         label: String, streamID: String) {
        self.continuation = continuation
        self.label = label
        self.streamID = streamID
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              (http.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("text/event-stream") else {
            SSEReceiveTrace.record("invalid_response id=\(streamID) endpoint=\(label) status=\((response as? HTTPURLResponse)?.statusCode ?? 0)")
            continuation.finish(throwing: MarketDataError.invalidResponse)
            completionHandler(.cancel)
            return
        }
        SSEReceiveTrace.record("connected id=\(streamID) endpoint=\(label)")
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let epoch = Date().timeIntervalSince1970
        let uptime = ProcessInfo.processInfo.systemUptime
        chunkSequence += 1
        let chunkID = chunkSequence
        SSEReceiveTrace.record("chunk id=\(streamID) chunk=\(chunkID) epoch=\(String(format: "%.3f", epoch)) bytes=\(data.count)")
        do {
            try parser.append(data, epoch: epoch, uptime: uptime) { frame in
                var details = ""
                if let push = frame.value as? MarketDataService.CandlePush,
                   let bar = push.bar ?? push.bars?.last {
                    details = " symbol=\(push.symbol) candle=\(bar.time) close=\(bar.close) volume=\(bar.volume)"
                }
                SSEReceiveTrace.record("decoded id=\(streamID) chunk=\(chunkID) seq=\(frame.sequence) decode_ms=\(SSEReceiveTrace.ms(frame.decodedUptime - frame.uptime))" + details)
                continuation.yield(frame)
            }
        } catch {
            SSEReceiveTrace.record("decode_error id=\(streamID) chunk=\(chunkID)")
            continuation.finish(throwing: error)
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let code = error.map { ($0 as NSError).code } ?? 0
        SSEReceiveTrace.record("disconnected id=\(streamID) endpoint=\(label) error_code=\(code)")
        continuation.finish(throwing: error)
    }
}
