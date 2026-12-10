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

    // Keep the transport pool alive across contract/period changes. Each
    // request still owns an independent decoder and cancellation lifecycle.
    // URLSession serializes each native delegate queue. Give candles a
    // dedicated transport so a full-market quote decode cannot delay them.
    private static let quoteTransport = makeStreamTransport("quotes")
    private static let candleTransport = makeStreamTransport("candles")
    private static func makeStreamTransport(_ channel: String, diagnostic: Bool = false) -> (router: SSEConnectionRouter, session: URLSession) {
        let router = SSEConnectionRouter(channel: channel)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 45
        if diagnostic { configuration.timeoutIntervalForResource = 8 }
        let delegateQueue = OperationQueue()
        delegateQueue.name = "qihui.sse.receive." + channel
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.qualityOfService = .userInitiated
        return (router, URLSession(configuration: configuration, delegate: router, delegateQueue: delegateQueue))
    }
    // Temporary read-only A/B diagnostic. Separate, equally configured pools;
    // neither probe can publish data to the real chart or trading state.
    private static let diagnosticA = makeStreamTransport("diag-A", diagnostic: true)
    private static let diagnosticB: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 45
        configuration.timeoutIntervalForResource = 8
        let queue = OperationQueue()
        queue.name = "qihui.sse.receive.diag-B"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: queue)
    }()
    @MainActor private static var diagnosticBusy = false
    @MainActor private static var diagnosticPairs = 0

    @MainActor private static func scheduleDiagnostic(_ request: URLRequest, candle: CandlePush) {
        guard DevicePerformanceCapture.shared.running, !diagnosticBusy, diagnosticPairs < 12,
              candle.period == 900, candle.bars?.count == 200,
              let url = request.url,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              items.contains(where: { $0.name == "intraday" && $0.value == "false" }),
              items.contains(where: { $0.name == "count" && $0.value == "200" }) else { return }
        diagnosticBusy = true
        diagnosticPairs += 1
        let pair = diagnosticPairs
        let symbol = candle.symbol
        let order = pair.isMultiple(of: 2) ? ["B", "A"] : ["A", "B"]
        DevicePerformanceCapture.shared.record("SSE_AB_BEGIN pair=\(pair) symbol=\(symbol) order=\(order.joined())")
        Task {
            defer { diagnosticBusy = false }
            for arm in order {
                guard DevicePerformanceCapture.shared.running else { break }
                let result = await diagnosticProbe(request, symbol: symbol, arm: arm)
                DevicePerformanceCapture.shared.record("SSE_AB_RESULT pair=\(pair) symbol=\(symbol) arm=\(arm) \(result)")
            }
            DevicePerformanceCapture.shared.record("SSE_AB_END pair=\(pair) symbol=\(symbol)")
        }
    }

    private static func diagnosticProbe(_ request: URLRequest, symbol: String, arm: String) async -> String {
        let timing = SSEABClock()
        do {
            let frame: SSEDecodedFrame<CandlePush>
            if arm == "A" {
                let (frames, continuation) = AsyncThrowingStream<SSEDecodedFrame<CandlePush>, Error>.makeStream()
                let receiver = SSEEventReceiver<CandlePush>(continuation: continuation,
                    label: "diagnostic", streamID: "AB-\(UUID().uuidString.prefix(8))", timing: timing)
                let task = diagnosticA.session.dataTask(with: request)
                diagnosticA.router.register(receiver, for: task.taskIdentifier)
                defer {
                    task.cancel()
                    diagnosticA.router.remove(task.taskIdentifier)
                    continuation.finish()
                }
                timing.start()
                task.resume()
                var iterator = frames.makeAsyncIterator()
                guard let first = try await iterator.next() else { throw MarketDataError.noData }
                frame = first
            } else {
                timing.start()
                let (bytes, response) = try await diagnosticB.bytes(for: request)
                defer { bytes.task.cancel() }
                timing.header()
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      (http.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("text/event-stream")
                else { throw MarketDataError.invalidResponse }
                var parser = SSEFrameDecoder<CandlePush>()
                var line = Data()
                var total = 0
                var first: SSEDecodedFrame<CandlePush>?
                for try await byte in bytes {
                    if total == 0 { timing.body() }
                    total += 1
                    guard total <= 2_000_000 else { throw MarketDataError.invalidResponse }
                    line.append(byte)
                    // Preserve the exact wire bytes and existing SSE parser,
                    // including CRLF and the terminating empty line.
                    if byte == 10 {
                        let uptime = ProcessInfo.processInfo.systemUptime
                        try parser.append(line, epoch: Date().timeIntervalSince1970, uptime: uptime) {
                            first = $0
                        }
                        line.removeAll(keepingCapacity: true)
                        if first != nil { break }
                    }
                }
                guard let first else { throw MarketDataError.noData }
                frame = first
            }
            guard frame.value.symbol == symbol, frame.value.period == 900,
                  frame.value.bars?.count == 200 else { throw MarketDataError.invalidResponse }
            return "ok=1 bars=200 " + timing.summary(frame: frame.uptime, decoded: frame.decodedUptime)
        } catch {
            let e = error as NSError
            return "ok=0 error_domain=\(e.domain) error_code=\(e.code) " + timing.summary(frame: nil, decoded: nil)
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
        let (data, response) = try await httpSession.data(for: authorizedRequest(url: url, timeoutInterval: 45))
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
        var id: String { code }

        /// A pinned delivery may use a complete board snapshot only for the
        /// very same identity. Never combine its price with another snapshot's basis.
        func preferredMainDisplay(_ main: MainContract?, basis: String) -> MainContract? {
            guard let main, main.code == code, main.month == month,
                  let stamp = main.time, !stamp.isEmpty,
                  let value = main.last, value.isFinite else { return nil }
            if let time, !time.isEmpty {
                guard stamp >= time else { return nil }
                if stamp == time, last?.isFinite == true,
                   change(basis: basis) != nil || main.change(basis: basis) == nil { return nil }
            }
            return main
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
    }

    /// Exact delivery month only. Never substitute another month's quote.
    static func contractQuote(symbol: String) async throws -> ContractQuote {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-pinned-quote-ui-test") {
            // Simulate a delayed HTTP response older than the first SSE quote.
            try await Task.sleep(for: .milliseconds(650))
            return DetailPagerFixture.delivery(product: String(symbol.dropLast(4)),
                month: String(symbol.suffix(4)), price: 3100)
        }
        #endif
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
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-pinned-quote-ui-test") {
            return [DetailPagerFixture.delivery(product: product, month: "2701", price: 3000),
                    DetailPagerFixture.delivery(product: product, month: "2705", price: 3100)]
        }
        #endif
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
        let (data, response) = try await httpSession.data(for: authorizedRequest(url: url, timeoutInterval: 45, cachePolicy: .reloadIgnoringLocalCacheData))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MarketDataError.invalidResponse }
        let result = try JSONDecoder().decode(OptionGreeksResponse.self, from: data)
        guard result.symbol == symbol, result.side == side else { throw MarketDataError.invalidResponse }
        return result.rows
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
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        // Parse and decode on the serial network delegate, independently
        // of the main actor. Keep every decoded delta in arrival order.
        let label = endpoint.path + "?" + (endpoint.query ?? "")
        let streamID = String(UUID().uuidString.prefix(8))
        let (frames, continuation) = AsyncThrowingStream<SSEDecodedFrame<T>, Error>.makeStream()
        let receiver = SSEEventReceiver<T>(continuation: continuation, label: label, streamID: streamID)
        let isCandle = endpoint.path.hasSuffix("/stream/klines")
        let channel = isCandle ? "candles" : "quotes"
        let transport = isCandle ? candleTransport : quoteTransport
        let task = transport.session.dataTask(with: request)
        transport.router.register(receiver, for: task.taskIdentifier)
        defer {
            task.cancel()
            transport.router.remove(task.taskIdentifier)
            continuation.finish()
        }
        let requestStarted = ProcessInfo.processInfo.systemUptime
        var first = true
        task.resume()
        for try await frame in frames {
            try Task.checkCancellation()
            let value = stamp?(frame.value, frame.epoch, frame.uptime) ?? frame.value
            guard validate?(value) ?? true else { throw MarketDataError.invalidResponse }
            let isFirst = first
            first = false
            // Preserve order, and measure the actual start of main-actor work
            // instead of when the background consumer schedules that work.
            await MainActor.run {
                guard !Task.isCancelled else { return }
                let started = ProcessInfo.processInfo.systemUptime
                onEvent(value)
                let ended = ProcessInfo.processInfo.systemUptime
                if isFirst, let candle = value as? CandlePush {
                    DevicePerformanceCapture.shared.record("SSE_FIRST channel=\(channel) id=\(streamID) task=\(task.taskIdentifier) endpoint=\(label) symbol=\(candle.symbol) bars=\(candle.bars?.count ?? 0) request_to_receive_ms=\(SSEReceiveTrace.ms(frame.uptime-requestStarted)) request_to_apply_ms=\(SSEReceiveTrace.ms(ended-requestStarted)) decode_ms=\(SSEReceiveTrace.ms(frame.decodedUptime-frame.uptime))")
                    if isCandle { scheduleDiagnostic(request, candle: candle) }
                }
                SSEReceiveTrace.record("apply id=\(streamID) seq=\(frame.sequence) queue_ms=\(SSEReceiveTrace.ms(started - frame.decodedUptime)) receive_to_apply_ms=\(SSEReceiveTrace.ms(started - frame.uptime)) apply_ms=\(SSEReceiveTrace.ms(ended - started))")
            }
        }
        try Task.checkCancellation()
        throw MarketDataError.invalidResponse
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

    static func streamOptionQuote(symbol: String, underlying: String,
                                  onEvent: @MainActor @escaping (OptionQuote) -> Void) async throws {
        let url = try baseURL().appendingPathComponent("v1/stream/option-quote")
            .appending(queryItems: [URLQueryItem(name: "symbol", value: symbol), URLQueryItem(name: "underlying", value: underlying)])
        try await events(from: url, validate: { (quote: OptionQuote) in
            quote.code == symbol
        }, onEvent: onEvent)
    }

    static func streamQuotes(
        onEvent: @MainActor @escaping ([String: MainContract]) -> Void
    ) async throws {
        try await events(from: try baseURL().appendingPathComponent("v1/stream/quotes"),
                         onEvent: onEvent)
    }

    static func streamCandles(
        symbol: String, period: Int, count: Int = 200, intraday: Bool = false,
        onEvent: @MainActor @escaping (CandlePush) -> Void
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
                URLQueryItem(name: "delta", value: intraday ? "false" : "true")
            ])
        try await events(from: url, stamp: { (event: CandlePush, epoch, uptime) in
            var timed = event
            timed.phoneEpoch = epoch
            timed.phoneUptime = uptime
            return timed
        }, validate: { (event: CandlePush) in
            guard KlineStartupMerge.matchesResponse(symbol: event.symbol, period: event.period,
                requestedSymbol: symbol, requestedPeriod: period, requirePeriod: true) else { return false }
            if let bars = event.bars, event.bar == nil {
                return KlineStartupMerge.validHTTPWindow(bars, count: count)
            }
            if let bar = event.bar, event.bars == nil { return KlineStartupMerge.validBar(bar) }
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
        let windowEnded = result.history_status == "source_window_start" || result.history_status == "rolling_window_limit"
        guard KlineStartupMerge.validHTTPWindow(result.bars, count: min(10_000,count),
                                                before: before, allowEmpty: windowEnded) else {
            throw MarketDataError.invalidResponse
        }
        return result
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
        guard count>0 else {throw MarketDataError.invalidResponse}
        let wanted = count
        var history = try await fetch(symbol:symbol,period:period,count:min(10_000,wanted),requirePeriod:true)
        guard zip(history,history.dropFirst()).allSatisfy({$0.0.time<$0.1.time}) else {
            throw MarketDataError.invalidResponse
        }
        let depth = min(10_000, max(1200, wanted))
        while history.count < wanted {
            try Task.checkCancellation()
            guard let before = history.first?.time else { throw MarketDataError.noData }
            // Keep ordinary chart prefetch small; explicit backtests may ask
            // for the whole remaining page within the native SDK boundary.
            let page = try await historyPage(symbol:symbol,period:period,before:before,
                count:min(10_000,wanted-history.count),depth:depth)
            history.insert(contentsOf: page.bars, at: 0)
            if page.history_status == "source_window_start" || page.history_status == "rolling_window_limit" {
                break
            }
        }
        return Array(history.suffix(wanted))
    }

    static func fetch(symbol: String, period: Int, count: Int = 100, requirePeriod: Bool = false) async throws -> [MarketBar] {
        let url = try baseURL().appendingPathComponent("v1/klines")
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw MarketDataError.invalidResponse
        }
        parts.queryItems = [
            URLQueryItem(name: "symbol", value: symbol),
            URLQueryItem(name: "period", value: String(period)),
            URLQueryItem(name: "count", value: String(count))
        ]
        guard let endpoint = parts.url else { throw MarketDataError.invalidResponse }
        var request = authorizedRequest(url: endpoint)
        request.timeoutInterval = 25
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

// The delegate queue is explicitly serial; its parser and decoder never
// touch SwiftUI state. Network chunks can be decoded while UI work is pending.
private protocol SSETaskReceiver: AnyObject, Sendable {
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void)
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data)
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?)
}

// URLSession owns connection reuse. This router only isolates the existing
// per-request decoders by task ID. Cancellation cannot tear down other streams.
private final class SSEConnectionRouter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var receivers: [Int: any SSETaskReceiver] = [:]
    private let channel: String
    init(channel: String) { self.channel = channel; super.init() }

    func register(_ receiver: any SSETaskReceiver, for id: Int) {
        lock.lock(); defer { lock.unlock() }
        receivers[id] = receiver
    }
    func remove(_ id: Int) {
        lock.lock(); defer { lock.unlock() }
        receivers.removeValue(forKey: id)
    }
    private func receiver(_ id: Int) -> (any SSETaskReceiver)? {
        lock.lock(); defer { lock.unlock() }
        return receivers[id]
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // Preserve existing key isolation; never follow a redirect.
        completionHandler(nil)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let target = receiver(dataTask.taskIdentifier) else {
            completionHandler(.cancel); return
        }
        target.urlSession(session, dataTask: dataTask, didReceive: response, completionHandler: completionHandler)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        receiver(dataTask.taskIdentifier)?.urlSession(session, dataTask: dataTask, didReceive: data)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let target = receiver(task.taskIdentifier)
        remove(task.taskIdentifier)
        target?.urlSession(session, task: task, didCompleteWithError: error)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let tx = metrics.transactionMetrics.last else { return }
        func elapsed(_ start: Date?, _ end: Date?) -> String {
            guard let start, let end else { return "na" }
            return SSEReceiveTrace.ms(end.timeIntervalSince(start))
        }
        let line = "SSE_TRANSPORT channel=\(channel) task=\(task.taskIdentifier) protocol=\(tx.networkProtocolName ?? "unknown") reused=\(tx.isReusedConnection) dns_ms=\(elapsed(tx.domainLookupStartDate,tx.domainLookupEndDate)) connect_ms=\(elapsed(tx.connectStartDate,tx.connectEndDate)) tls_ms=\(elapsed(tx.secureConnectionStartDate,tx.secureConnectionEndDate)) ttfb_ms=\(elapsed(tx.requestStartDate,tx.responseStartDate))"
        SSEReceiveTrace.record(line)
        Task { @MainActor in DevicePerformanceCapture.shared.record(line) }
    }
}

// Used only by the temporary diagnostic. Delegate and async consumers
// share monotonic timestamps, not any market data or credentials.
private final class SSEABClock: @unchecked Sendable {
    private let lock = NSLock()
    private var started: Double = 0
    private var headerAt: Double?
    private var bodyAt: Double?
    func start() { lock.withLock { started = ProcessInfo.processInfo.systemUptime } }
    func header() { lock.withLock { headerAt = ProcessInfo.processInfo.systemUptime } }
    func body() {
        lock.withLock {
            if bodyAt == nil { bodyAt = ProcessInfo.processInfo.systemUptime }
        }
    }
    func summary(frame: Double?, decoded: Double?) -> String {
        lock.withLock {
            func ms(_ value: Double?) -> String {
                value.map { SSEReceiveTrace.ms($0 - started) } ?? "na"
            }
            let decode = frame.flatMap { f in decoded.map { SSEReceiveTrace.ms($0 - f) } } ?? "na"
            return "header_ms=\(ms(headerAt)) first_body_ms=\(ms(bodyAt)) full_ms=\(ms(frame)) decode_ms=\(decode)"
        }
    }
}

private final class SSEEventReceiver<T: Decodable & Sendable>: NSObject, SSETaskReceiver, @unchecked Sendable {
    private let continuation: AsyncThrowingStream<SSEDecodedFrame<T>, Error>.Continuation
    private let label: String
    private let streamID: String
    private var parser = SSEFrameDecoder<T>()
    private var chunkSequence = 0
    private let timing: SSEABClock?

    init(continuation: AsyncThrowingStream<SSEDecodedFrame<T>, Error>.Continuation,
         label: String, streamID: String, timing: SSEABClock? = nil) {
        self.continuation = continuation
        self.label = label
        self.streamID = streamID
        self.timing = timing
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
        timing?.header()
        SSEReceiveTrace.record("connected id=\(streamID) endpoint=\(label)")
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let epoch = Date().timeIntervalSince1970
        let uptime = ProcessInfo.processInfo.systemUptime
        if chunkSequence == 0 { timing?.body() }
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
