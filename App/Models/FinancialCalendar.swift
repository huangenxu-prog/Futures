import Foundation

struct FinancialCalendarEvent: Decodable, Identifiable {
    let id: String
    let source: String
    let date: String
    let time: String?
    let title: String
    let country: String
    let countryCode: String
    let importance: Int?
    let previous: String
    let revised: String
    let forecast: String
    let actual: String
    let unit: String
    let description: String
    let sourceUrl: String?
    let verifiedOn: String?

    var flag: String {
        let scalars = countryCode.uppercased().unicodeScalars
        guard scalars.count == 2, scalars.allSatisfy({ (65...90).contains($0.value) }) else { return "◉" }
        return scalars.compactMap { UnicodeScalar($0.value + 127397) }.map(String.init).joined()
    }
    func display(_ value: String) -> String {
        guard !value.isEmpty else { return "—" }
        return unit.isEmpty || value.hasSuffix(unit) ? value : value + unit
    }
    var sourceLabel: String {
        switch source {
        case "wscn": return "华尔街见闻"
        case "usda": return "USDA"
        case "mpob": return "MPOB"
        default: return source
        }
    }
}

struct FinancialCalendarResponse: Decodable {
    struct Coverage: Decodable {
        let date: String
        let status: String
        let fetchedAt: Int?
    }
    let version: Int
    let timezone: String
    let category: String
    let start: String
    let end: String
    let coverage: [Coverage]
    let events: [FinancialCalendarEvent]
}

struct FinancialHolidayResponse: Decodable {
    struct Day: Decodable, Identifiable {
        var id: String { date }
        let date: String
        let status: String
        let nightSession: String?
        var label: String {
            switch status {
            case "holiday": return "节假日休市"
            case "weekend": return "周末休市"
            case "trading": return "交易日"
            default: return "待确认"
            }
        }
    }
    let version: Int
    let timezone: String
    let start: String
    let end: String
    let coverage: String
    let fetchedAt: Int?
    let scope: String
    let days: [Day]
}

enum FinancialCalendarDates {
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        c.firstWeekday = 2
        return c
    }
    static func key(_ day: Date) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: day)
    }
    static func adding(_ days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }
    static func month(_ offset: Int, now: Date = Date()) -> (Date, Date) {
        let c = calendar
        let first = c.dateInterval(of: .month, for: now)!.start
        let start = c.date(byAdding: .month, value: offset, to: first)!
        return (start, adding(-1, to: c.date(byAdding: .month, value: 1, to: start)!))
    }
    static func week(_ offset: Int, now: Date = Date()) -> (Date, Date) {
        let first = calendar.dateInterval(of: .weekOfYear, for: now)!.start
        let start = adding(offset * 7, to: first)
        return (start, adding(6, to: start))
    }
}

enum FinancialCalendarAPI {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private static let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private static func get<T: Decodable>(_ route: String, start: String, end: String, category: String? = nil) async throws -> T {
        let raw = Bundle.main.object(forInfoDictionaryKey: "QIHUI_API_BASE_URL") as? String ?? ""
        guard let base = URL(string: raw), base.scheme == "https", base.host != nil,
              var parts = URLComponents(url: base.appendingPathComponent("v1/calendar/" + route), resolvingAgainstBaseURL: false) else {
            throw MarketDataError.notConfigured
        }
        var query = [URLQueryItem(name: "start", value: start), URLQueryItem(name: "end", value: end)]
        if let category { query.append(URLQueryItem(name: "category", value: category)) }
        parts.queryItems = query
        guard let url = parts.url else { throw MarketDataError.notConfigured }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let key = MarketAccessKey.load()
        if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "X-Qihui-Market-Access") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw MarketDataError.invalidResponse }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }
    static func events(start: String, end: String, category: String) async throws -> FinancialCalendarResponse {
        let result: FinancialCalendarResponse = try await get("events", start: start, end: end, category: category)
        guard result.version == 1, result.timezone == "Asia/Shanghai", result.category == category,
              result.start == start, result.end == end else { throw MarketDataError.invalidResponse }
        return result
    }
    // [项目设计] Reuse the existing TqSdk upstream holiday table endpoint.
    // Its documented range is 1–31 days, including yesterday for overnight
    // sessions. One display request per active page, never a per-second poll.
    static func sessionTradingDays() async throws -> [String:String] {
        let today = FinancialCalendarDates.calendar.startOfDay(for: Date())
        let start = FinancialCalendarDates.key(FinancialCalendarDates.adding(-1,to:today))
        let end = FinancialCalendarDates.key(FinancialCalendarDates.adding(29,to:today))
        let response = try await holidays(start:start,end:end)
        guard response.coverage == "fresh" || response.coverage == "stale" else { return [:] }
        return Dictionary(response.days.map { ($0.date,$0.status) },uniquingKeysWith:{ first,_ in first })
    }
    static func holidays(start: String, end: String) async throws -> FinancialHolidayResponse {
        let result: FinancialHolidayResponse = try await get("holidays", start: start, end: end)
        guard result.version == 1, result.timezone == "Asia/Shanghai", result.start == start,
              result.end == end, result.scope == "domestic_daytime_only" else { throw MarketDataError.invalidResponse }
        return result
    }
}
