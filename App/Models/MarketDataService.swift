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
    let source: String?
    let history_status: String?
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
    // [用户截图取消] 行情HTTP不再设置12/25/35秒专属业务截止，使用URLSession原生默认通信设置。
    private static func authorizedRequest(url: URL,
                                          cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: cachePolicy)
        let key = MarketAccessKey.load()
        if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "X-Qihui-Market-Access") }
        return request
    }
    // Do not forward a private gateway key through HTTP redirects.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let channel: String?
        init(channel: String? = nil) { self.channel = channel; super.init() }
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let channel, let tx = metrics.transactionMetrics.last else { return }
        func elapsed(_ start: Date?, _ end: Date?) -> String {
            guard let start, let end else { return "na" }
            return SSEReceiveTrace.ms(end.timeIntervalSince(start))
        }
        let line = "SSE_TRANSPORT channel=\(channel) task=\(task.taskIdentifier) protocol=\(tx.networkProtocolName ?? "unknown") reused=\(tx.isReusedConnection) dns_ms=\(elapsed(tx.domainLookupStartDate,tx.domainLookupEndDate)) connect_ms=\(elapsed(tx.connectStartDate,tx.connectEndDate)) tls_ms=\(elapsed(tx.secureConnectionStartDate,tx.secureConnectionEndDate)) ttfb_ms=\(elapsed(tx.requestStartDate,tx.responseStartDate)) wire_body_bytes=\(tx.countOfResponseBodyBytesReceived) decoded_body_bytes=\(tx.countOfResponseBodyBytesAfterDecoding)"
        SSEReceiveTrace.record(line)
        Task { @MainActor in DevicePerformanceCapture.shared.record(line) }
    }
    }
    private static let httpSession = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)

    // Reuse the same native URLSession connection pools. Each data task has
    // Apple's task-specific delegate; no application router or frame FIFO.
    private static let quoteTransport = makeStreamTransport("quotes")
    private static let candleTransport = makeStreamTransport("candles")
    private static func makeStreamTransport(_ channel: String) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 45
        return URLSession(configuration: configuration, delegate: NoRedirect(channel: channel), delegateQueue: nil)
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

    /// Submit the distinct watchlist contracts to the existing SDK gateway.
    /// The gateway owns subscription admission and deduplication.
    // [用户取消] 16合约串行批次及900秒冷却不得恢复；一次提交全部自选。
    static func warmFavoriteHistory(_ symbols: [String]) async throws {
        let unique = Array(Set(symbols)).sorted()
        guard !unique.isEmpty else { return }
        try Task.checkCancellation()
        let url = try baseURL().appendingPathComponent("v1/cache/warm")
            .appending(queryItems: unique.map {
                URLQueryItem(name: "symbol", value: $0)
            })
        let (data, response) = try await httpSession.data(
            for: authorizedRequest(url: url)
        )
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              (try? JSONSerialization.jsonObject(with: data)) != nil else {
            throw MarketDataError.invalidResponse
        }
    }

    static func catalogProducts() async throws -> [FuturesInstrument] {
        let url = try baseURL().appendingPathComponent("v1/catalog")
        let (data, response) = try await httpSession.data(
            for: authorizedRequest(url: url)
        )
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        let catalog = try JSONDecoder().decode([FuturesInstrument].self, from: data)
        guard !catalog.isEmpty else { throw MarketDataError.noData }
        return catalog
    }

    /// Fetches only actively viewed or favorited main-contract quotes.
    // [用户取消] M09/M10 48品种限制无充分依据；不得截断完整请求集合。
    static func selectedProductQuotes(_ products: [String]) async throws -> [String: MainContract] {
        guard !products.isEmpty else { return [:] }
        let url = try baseURL().appendingPathComponent("v1/product-quotes")
            .appending(queryItems: products.map { URLQueryItem(name: "product", value: $0) })
        let (data, response) = try await httpSession.data(
            for: authorizedRequest(url: url)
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
        let time: String?
        var tradeStatus: String? = nil
        var tradingTime: [String:[[String]]]? = nil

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

    struct RankingRow: Decodable, Identifiable, Sendable {
        let rank: Int
        let broker: String
        let quantity: Int
        let change: Int?
        var id: Int { rank }
    }

    struct RankingPoint: Decodable, Identifiable, Sendable {
        let date: String
        let long: Int
        let short: Int
        let net: Int
        var id: String { date }
    }

    struct RankingResult: Decodable, Sendable {
        let symbol: String
        let kind: String
        let date: String?
        let rows: [RankingRow]
        let trend: [RankingPoint]?
    }

    static func contractRanking(symbol: String, kind: String, day: String?) async throws -> RankingResult {
        var items = [URLQueryItem(name: "symbol", value: symbol), URLQueryItem(name: "kind", value: kind)]
        if let day { items.append(URLQueryItem(name: "day", value: day)) }
        let url = try baseURL().appendingPathComponent("v1/ranking").appending(queryItems: items)
        // [用户取消] 排名请求沿用现有HTTP通信超时，不再独立限时。
        let (data, response) = try await httpSession.data(for: authorizedRequest(url: url))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MarketDataError.invalidResponse }
        let value = try JSONDecoder().decode(RankingResult.self, from: data)
        guard value.symbol == symbol, value.kind == kind,
              value.rows.isEmpty || (value.date != nil && (day == nil || value.date == day)),
              value.rows.count <= 20, Set(value.rows.map(\.rank)).count == value.rows.count,
              value.rows.allSatisfy({ (1...20).contains($0.rank) && $0.quantity >= 0 })
        else { throw MarketDataError.invalidResponse }
        if kind == "SUMMARY" {
            let points = value.trend ?? []
            guard value.rows.isEmpty, points.count <= 20,
                  Set(points.map(\.date)).count == points.count,
                  points.map(\.date) == points.map(\.date).sorted(),
                  points.allSatisfy({ $0.long >= 0 && $0.short >= 0 && $0.net == $0.long - $0.short }),
                  points.last?.date == value.date,
                  points.isEmpty || day == nil || value.date == day
            else { throw MarketDataError.invalidResponse }
        }
        return value
    }

    struct ContractQuote: Decodable, Identifiable, Sendable {
        let code: String
        let month: String
        let last, settlement, bid, ask, volume, interest, priceTick, volumeMultiple: Double?
        let bidVolume, askVolume: Double?
        var opening: Double? = nil
        var highest: Double? = nil
        var lowest: Double? = nil
        var previousInterest: Double? = nil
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
        var tradeStatus: String? = nil
        var tradingTime: [String:[[String]]]? = nil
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
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-pinned-quote-ui-test") {
            // Simulate a delayed HTTP response older than the first SSE quote.
            // Only the status-indicator UI acceptance keeps the actual retry observable.
            let noticeProbe = ProcessInfo.processInfo.arguments.contains("-reconnect-notice-acceptance-test")
            try await Task.sleep(for: .milliseconds(noticeProbe ? 1800 : 650))
            return DetailPagerFixture.delivery(product: String(symbol.dropLast(4)),
                month: String(symbol.suffix(4)), price: 3100)
        }
        #endif
        let url = try baseURL().appendingPathComponent("v1/quote")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: symbol)])
        let (data, response) = try await httpSession.data(
            for: authorizedRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        )
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        let quote = try JSONDecoder().decode(ContractQuote.self, from: data)
        guard quote.code == symbol else { throw MarketDataError.invalidResponse }
        return quote
    }

    static func listedContracts(for product: String) async throws -> [ContractQuote] {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-pinned-quote-ui-test") {
            return [DetailPagerFixture.delivery(product: product, month: "2701", price: 3000),
                    DetailPagerFixture.delivery(product: product, month: "2705", price: 3100)]
        }
        #endif
        let url = try baseURL().appendingPathComponent("v1/contracts")
            .appending(queryItems: [URLQueryItem(name: "product", value: product)])
        let (data, response) = try await httpSession.data(
            for: authorizedRequest(url: url)
        )
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        return try JSONDecoder().decode([ContractQuote].self, from: data)
    }

    struct OptionQuote: Decodable, Identifiable, Sendable {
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

    struct OptionGreeks: Decodable, Sendable {
        let delta, gamma, theta, vega, rho: Double?
    }

    private struct OptionGreeksResponse: Decodable {
        let symbol: String
        let side: String
        let rows: [String: OptionGreeks]
    }

    static func optionGreeks(symbol: String, side: String) async throws -> [String: OptionGreeks] {
        let url = try baseURL().appendingPathComponent("v1/option-greeks")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: symbol), URLQueryItem(name: "side", value: side)])
        // [用户取消] 不再单独设置希腊值业务截止，使用现有HTTP通信超时。
        let (data, response) = try await httpSession.data(for: authorizedRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MarketDataError.invalidResponse }
        let result = try JSONDecoder().decode(OptionGreeksResponse.self, from: data)
        guard result.symbol == symbol, result.side == side else { throw MarketDataError.invalidResponse }
        return result.rows
    }

    static func optionQuote(symbol: String, underlying: String) async throws -> OptionQuote {
        let url = try baseURL().appendingPathComponent("v1/option-quote")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: symbol), URLQueryItem(name: "underlying", value: underlying)])
        let (data, response) = try await httpSession.data(for: authorizedRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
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
        let (data, response) = try await httpSession.data(for:authorizedRequest(url: url))
        if (response as? HTTPURLResponse)?.statusCode == 404 {
            throw NSError(domain: "Futures", code: 404, userInfo: [NSLocalizedDescriptionKey: "请升级行情网关以查看期权"])
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MarketDataError.invalidResponse }
        return try JSONDecoder().decode([OptionQuote].self, from: data)
    }

    static func mainContracts() async throws -> [String: MainContract] {
        let url = try baseURL().appendingPathComponent("v1/main-contracts")
        let (data, response) = try await httpSession.data(for: authorizedRequest(url: url))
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
        var period: Int? = nil
        let bars: [MarketBar]?
        let bar: MarketBar?
        let diag: Timing?
        var trading_day: Int64? = nil
        var session_start: Int64? = nil
        var session_complete: Bool? = nil
        var averages: [Double?]? = nil
        var phoneEpoch: Double? = nil
        var phoneUptime: Double? = nil
        private enum CodingKeys: String, CodingKey { case symbol, period, bars, bar, diag, trading_day, session_start, session_complete, averages }
    }

    // Reads real server-sent events. Heartbeats carry no data and are ignored.
    // Ending the connection throws so the caller can reconnect or fall back to HTTP.
    private static func events<T: Decodable & Sendable>(
        from endpoint: URL,
        stamp: ((T, Double, Double) -> T)? = nil,
        validate: ((T) -> Bool)? = nil,
        onEvent: @MainActor @escaping (T) -> Void
    ) async throws {
        var request = authorizedRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 45
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue(endpoint.path.hasSuffix("/stream/klines") ? "gzip" : "identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        // [用户授权] B arm: native Data chunks, unchanged SSE decoder and wire.
        let label = endpoint.path + "?" + (endpoint.query ?? "")
        let isCandle = endpoint.path.hasSuffix("/stream/klines")
        let channel = isCandle ? "candles" : "quotes"
        let transport = isCandle ? candleTransport : quoteTransport
        let traceFirst = await DevicePerformanceCapture.shared.running
        let receiver = SSEChunkReceiver<T>(label: label, channel: channel, traceFirst: traceFirst,
                                          stamp: stamp, validate: validate, onEvent: onEvent)
        let task = transport.dataTask(with: request)
        task.delegate = receiver
        defer { task.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                receiver.start(task, continuation: continuation)
            }
        } onCancel: {
            receiver.cancel(task)
        }
        try Task.checkCancellation()
        throw MarketDataError.invalidResponse
    }

    // The default URLSession delegate queue is serial, independently for
    // quotes and candles. Parse each native Data chunk on that queue. Hand off
    // complete events synchronously to MainActor, with no independent producer
    // or frame buffer. No lifecycle lock is held during the UI handoff.
    private final class SSEChunkReceiver<T: Decodable & Sendable>: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let label: String
        private let channel: String
        private let traceFirst: Bool
        private let stamp: ((T, Double, Double) -> T)?
        private let validate: ((T) -> Bool)?
        private let onEvent: @MainActor (T) -> Void
        private let streamID = String(UUID().uuidString.prefix(8))
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?
        private var finished = false
        // The fields below are touched only by the serial native delegate
        // callbacks after resume (requestStarted is set before resume).
        private var requestStarted = 0.0
        private var headersReady = 0.0
        private var parser = SSEFrameDecoder<T>()
        private var first = true
        private var firstBodyByte: Double?
        private var firstChunkBytes = 0
        private var firstChunkCount = 0
        private var firstParseSeconds = 0.0

        init(label: String, channel: String, traceFirst: Bool,
             stamp: ((T, Double, Double) -> T)?, validate: ((T) -> Bool)?,
             onEvent: @MainActor @escaping (T) -> Void) {
            self.label = label
            self.channel = channel
            self.traceFirst = traceFirst
            self.stamp = stamp
            self.validate = validate
            self.onEvent = onEvent
        }

        private var active: Bool {
            lock.lock()
            defer { lock.unlock() }
            return !finished
        }

        func start(_ task: URLSessionDataTask, continuation: CheckedContinuation<Void, Error>) {
            lock.lock()
            if finished {
                lock.unlock()
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation
            requestStarted = ProcessInfo.processInfo.systemUptime
            lock.unlock()
            task.resume()
        }

        private func finish(_ error: Error) {
            lock.lock()
            guard !finished else { lock.unlock(); return }
            finished = true
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(throwing: error)
        }

        func cancel(_ task: URLSessionTask) {
            finish(CancellationError())
            task.cancel()
        }

        // Task-specific delegate must maintain the existing redirect denial.
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                        didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            headersReady = ProcessInfo.processInfo.systemUptime
            guard active, let http = response as? HTTPURLResponse, http.statusCode == 200,
                  (http.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("text/event-stream") else {
                finish(MarketDataError.invalidResponse)
                completionHandler(.cancel)
                return
            }
            SSEReceiveTrace.record("connected id=\(streamID) endpoint=\(label)")
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            guard active, !data.isEmpty else { return }
            let epoch = Date().timeIntervalSince1970
            let uptime = ProcessInfo.processInfo.systemUptime
            let measure = traceFirst && first
            if measure {
                if firstBodyByte == nil { firstBodyByte = uptime }
                firstChunkBytes += data.count
                firstChunkCount += 1
            }
            var rejected = false
            do {
                try parser.append(data, epoch: epoch, uptime: uptime, measureJSON: measure) { frame in
                    guard !rejected, active else { return }
                    let value = stamp?(frame.value, frame.epoch, frame.uptime) ?? frame.value
                    guard validate?(value) ?? true else { rejected = true; return }
                    // No Task-per-frame and no queued frames. The existing
                    // consumer is MainActor; native delegate callbacks wait for
                    // its synchronous delivery, exactly once and in order.
                    let isFirst = first
                    let parseSeconds = firstParseSeconds + max(0, frame.decodedUptime - uptime)
                    DispatchQueue.main.sync {
                        MainActor.assumeIsolated {
                            guard self.active else { return }
                            self.onEvent(value)
                            let ended = ProcessInfo.processInfo.systemUptime
                            let ms = SSEReceiveTrace.ms
                            if isFirst, let candle = value as? CandlePush {
                                DevicePerformanceCapture.shared.record("SSE_FIRST channel=\(self.channel) id=\(self.streamID) task=\(dataTask.taskIdentifier) endpoint=\(self.label) symbol=\(candle.symbol) bars=\(candle.bars?.count ?? 0) request_to_read_ms=\(ms(frame.uptime-self.requestStarted)) request_to_apply_ms=\(ms(ended-self.requestStarted)) decode_ms=\(ms(frame.decodedUptime-frame.uptime))")
                            }
                            if self.traceFirst && isFirst, let body = self.firstBodyByte {
                                let json = frame.jsonDecodeSeconds ?? 0
                                let residual = max(0, frame.decodedUptime - body - parseSeconds)
                                // A native callback may contain later events too.
                                // Byte count covers the chunk containing the frame,
                                // not necessarily the exact first SSE delimiter.
                                DevicePerformanceCapture.shared.record("SSE_FIRST_DETAIL transport=delegate-chunks channel=\(self.channel) id=\(self.streamID) task=\(dataTask.taskIdentifier) endpoint=\(self.label) bytes_through_chunk=\(self.firstChunkBytes) chunks=\(self.firstChunkCount) request_to_headers_ms=\(ms(self.headersReady-self.requestStarted)) headers_to_first_byte_ms=\(ms(body-self.headersReady)) first_byte_to_frame_ms=\(ms(frame.uptime-body)) first_byte_to_decoded_ms=\(ms(frame.decodedUptime-body)) parser_total_ms=\(ms(parseSeconds)) text_parse_ms=\(ms(max(0,parseSeconds-json))) json_only_ms=\(ms(json)) read_path_residual_ms=\(ms(residual)) decoded_to_apply_ms=\(ms(ended-frame.decodedUptime)) request_to_apply_ms=\(ms(ended-self.requestStarted))")
                            }
                            SSEReceiveTrace.record("apply id=\(self.streamID) seq=\(frame.sequence) read_to_apply_ms=\(ms(ended-frame.uptime))")
                        }
                    }
                    first = false
                }
                if measure && first {
                    firstParseSeconds += ProcessInfo.processInfo.systemUptime - uptime
                }
                if rejected {
                    finish(MarketDataError.invalidResponse)
                    dataTask.cancel()
                }
            } catch {
                finish(error)
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            finish(error ?? MarketDataError.invalidResponse)
        }
    }

    static func streamContractQuote(symbol: String,
                                    onEvent: @MainActor @escaping (ContractQuote) -> Void) async throws {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-pinned-quote-ui-test") {
            let product = String(symbol.dropLast(4)), month = String(symbol.suffix(4))
            let attempt = await PinnedQuoteTestFeed.shared.next(symbol)
            let price: Double = month == "2705" ? 3123 : 3023
            if attempt == 1 {
                await onEvent(DetailPagerFixture.delivery(product: product, month: month, price: price,
                    stamp: "2026-12-08 10:00:02"))
                try await Task.sleep(for: .milliseconds(900))
                await onEvent(DetailPagerFixture.delivery(product: product, month: month, price: price+1,
                    stamp: "2026-12-08 10:00:03"))
                try await Task.sleep(for: .milliseconds(300))
                // One stream failure exercises HTTP fallback and reconnection.
                throw MarketDataError.invalidResponse
            }
            await onEvent(DetailPagerFixture.delivery(product: product, month: month, price: price+2,
                stamp: "2026-12-08 10:00:04"))
            try await Task.sleep(for: .milliseconds(300))
            await onEvent(DetailPagerFixture.delivery(product: product, month: month, price: price+3,
                stamp: "2026-12-08 10:00:05"))
            while !Task.isCancelled { try await Task.sleep(for: .seconds(3600)) }
            return
        }
        #endif
        let url = try baseURL().appendingPathComponent("v1/stream/quote")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: symbol)])
        try await events(from: url, validate: { (quote: ContractQuote) in
            quote.code == symbol
        }, onEvent: onEvent)
    }

    private struct OptionChainPush: Decodable, Sendable {
        let symbol: String
        let rows: [OptionQuote]
    }

    static func streamOptions(symbol: String,
                              onEvent: @MainActor @escaping ([OptionQuote]) -> Void) async throws {
        let url = try baseURL().appendingPathComponent("v1/stream/options")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: symbol)])
        try await events(from: url, validate: { (frame: OptionChainPush) in
            frame.symbol == symbol
        }) { frame in
            onEvent(frame.rows)
        }
    }

    static func streamOptionQuote(symbol: String, underlying: String,
                                  onEvent: @MainActor @escaping (OptionQuote) -> Void) async throws {
        let url = try baseURL().appendingPathComponent("v1/stream/option-quote")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: symbol), URLQueryItem(name: "underlying", value: underlying)])
        try await events(from: url, validate: { (quote: OptionQuote) in
            quote.code == symbol
        }, onEvent: onEvent)
    }

    // Opt-in snapshot/delta envelope. An older gateway ignores the query and
    // returns the original complete dictionary; it remains a valid snapshot.
    struct QuoteBoardPush: Decodable, Sendable {
        let snapshot: Bool
        let rows: [String: MainContract]
        let removed: [String]
        private enum CodingKeys: String, CodingKey { case snapshot, rows, removed }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.snapshot) {
                snapshot = try container.decode(Bool.self, forKey: .snapshot)
                rows = try container.decode([String: MainContract].self, forKey: .rows)
                removed = try container.decode([String].self, forKey: .removed)
            } else {
                snapshot = true
                rows = try decoder.singleValueContainer().decode([String: MainContract].self)
                removed = []
            }
        }

        func apply(to board: inout [String: MainContract]) {
            if snapshot { board = rows }
            else {
                for product in removed { board.removeValue(forKey: product) }
                for (product, row) in rows { board[product] = row }
            }
        }
    }

    static func streamQuotes(
        products: [String]? = nil,
        onEvent: @MainActor @escaping ([String: MainContract]) -> Void
    ) async throws {
        let requested = products.map { Set($0) }
        if requested?.isEmpty == true { return }
        let items = [URLQueryItem(name: "delta", value: "true")] +
            (requested?.sorted().map { URLQueryItem(name: "product", value: $0) } ?? [])
        let url = try baseURL().appendingPathComponent("v1/stream/quotes")
            .appending(queryItems: items)
        var first = true
        var board: [String: MainContract] = [:]
        try await events(from: url, validate: { (frame: QuoteBoardPush) in
            guard !first || frame.snapshot else { return false }
            first = false
            return true
        }, onEvent: { (frame: QuoteBoardPush) in
            frame.apply(to: &board)
            // Legacy servers may ignore the product filter. Never expose
            // unrelated rows to a scoped consumer, even in that case.
            if let requested { board = board.filter { requested.contains($0.key) } }
            onEvent(board)
        })
    }

    static func streamCandles(
        symbol: String, period: Int, count: Int = 200, intraday: Bool = false,
        delta: Bool = true, onEvent: @MainActor @escaping (CandlePush) -> Void
    ) async throws {
        #if DEBUG
        // The offline pager UI suite consumes the same full-window shape as production.
        if ProcessInfo.processInfo.arguments.contains("-detail-pager-ui-test") {
            let bars = DetailPagerFixture.candles(period: period, count: count)
            await onEvent(CandlePush(symbol: symbol, period: period, bars: bars, bar: nil, diag: nil))
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(3600))
            }
            return
        }
        #endif
        let url = try baseURL().appendingPathComponent("v1/stream/klines")
            .appending(queryItems: [
                URLQueryItem(name: "symbol", value: symbol),
                URLQueryItem(name: "period", value: String(period)),
                URLQueryItem(name: "count", value: String(count)),
                URLQueryItem(name: "intraday", value: intraday ? "true" : "false"),
                URLQueryItem(name: "delta", value: (!intraday && delta) ? "true" : "false")
            ])
        try await events(from: url, stamp: { (event: CandlePush, epoch, uptime) in
            var timed = event
            timed.phoneEpoch = epoch
            timed.phoneUptime = uptime
            return timed
        }, validate: { (event: CandlePush) in
            guard KlineStartupMerge.matchesResponse(symbol: event.symbol, period: event.period,
                requestedSymbol: symbol, requestedPeriod: period, requirePeriod: true) else { return false }
            // SDK gateway owns candle data. Check only wire shape and identity,
            // not OHLC relationships or an independent window policy.
            if let bars = event.bars, event.bar == nil { return !bars.isEmpty }
            if event.bar != nil, event.bars == nil { return true }
            return false
        }, onEvent: onEvent)
    }

    /// Returns candles strictly older than `before`. The server progressively
    /// widens the TqSdk rolling window; no fabricated historical candles.
    static func fetchOlder(
        symbol: String, period: Int, before: Int64,
        count: Int = 300, depth: Int = 1100
    ) async throws -> [MarketBar] {
        let page = try await historyPage(symbol:symbol,period:period,before:before,count:count,depth:depth)
        // Chart callers retain their existing nonempty page contract.
        guard !page.bars.isEmpty else { throw MarketDataError.noData }
        return page.bars
    }

    // [SDK原生] 10000为TqSdk 3.10.6 get_kline_serial单次滚动序列上限。
    // https://github.com/shinnytech/tqsdk-python/blob/4ca1760a9d5908d4ff4e55606ed98ad27be829a1/tqsdk/api.py
    // 非图表或真实SQLite归档总量上限；300/1100默认请求值仍待溯源。
    private static func historyPage(symbol:String,period:Int,before:Int64,
                                    count:Int,depth:Int) async throws -> KlineResponse {
        guard count>0,depth>0 else {throw MarketDataError.invalidResponse}
        let url = try baseURL().appendingPathComponent("v1/history")
            .appending(queryItems: [
                URLQueryItem(name: "symbol", value: symbol),
                URLQueryItem(name: "period", value: String(period)),
                URLQueryItem(name: "before", value: String(before)),
                URLQueryItem(name: "count", value: String(min(10_000, count))),
                URLQueryItem(name: "depth", value: String(min(10_000, depth)))
            ])
        let request = authorizedRequest(url: url)
        let (data, response) = try await httpSession.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        let result = try JSONDecoder().decode(KlineResponse.self, from: data)
        guard KlineStartupMerge.matchesResponse(symbol: result.symbol, period: result.period,
                requestedSymbol: symbol, requestedPeriod: period, requirePeriod: true) else {
            throw MarketDataError.invalidResponse
        }
        let windowEnded = result.history_status == "source_window_start" || result.history_status == "rolling_window_limit"
        guard KlineStartupMerge.validHTTPWindow(result.bars, count: min(10_000,count),
                                                before: before, allowEmpty: windowEnded) else {
            throw MarketDataError.invalidResponse
        }
        return result
    }

    static func fetch(symbol: String, period: Int, count: Int = 100, requirePeriod: Bool = false, readyOnly: Bool = false) async throws -> [MarketBar] {
        let url = try baseURL().appendingPathComponent("v1/klines")
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw MarketDataError.invalidResponse
        }
        parts.queryItems = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "period", value: String(period)),
            URLQueryItem(name: "count", value: String(count))
        ]
        // [项目设计·市场洞察] 只读已有 SDK 序列；服务端 market.py /v1/klines
        // ready_only=true 不调用 register，避免扫描创建持久行情订阅。
        if readyOnly { parts.queryItems?.append(URLQueryItem(name: "ready_only", value: "true")) }
        guard let endpoint = parts.url else { throw MarketDataError.invalidResponse }
        let request = authorizedRequest(url: endpoint)
        let (data, response) = try await httpSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw MarketDataError.invalidResponse
        }
        let responseBars = try JSONDecoder().decode(KlineResponse.self, from: data)
        guard KlineStartupMerge.matchesResponse(symbol: responseBars.symbol, period: responseBars.period,
                requestedSymbol: symbol, requestedPeriod: period, requirePeriod: requirePeriod) else {
            throw MarketDataError.invalidResponse
        }
        guard responseBars.source == "live" else { throw MarketDataError.noData }
        let bars = responseBars.bars
        guard !bars.isEmpty else { throw MarketDataError.noData }
        guard KlineStartupMerge.validHTTPWindow(bars, count: count) else {
            throw MarketDataError.invalidResponse
        }
        return bars
    }
}

