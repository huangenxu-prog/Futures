import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Personal read-only overseas observation; independent of TqSdk and trading.
/// Public quote pages https://quote.eastmoney.com/globalfuture/<code>.html and
/// AKShare futures_hf_em.py market mapping. Only GC/SI/CL/MPM were actually
/// requested successfully by the owner on 2026-12-18; remaining IDs are candidates.
struct ExternalQuoteInstrument: Identifiable, Hashable {
    let id: String
    let name: String
    static let items: [Self] = [
        .init(id:"102.CL00Y",name:"WTI原油"),
        .init(id:"110.MPM27K",name:"马棕油2705"),
        .init(id:"101.GC00Y",name:"COMEX黄金"),
        .init(id:"101.SI00Y",name:"COMEX白银"),
        .init(id:"112.B00Y",name:"布伦特原油"),
        .init(id:"102.NG00Y",name:"天然气"),
        .init(id:"109.LCPT",name:"伦铜3个月"),
        .init(id:"109.LALT",name:"伦铝3个月"),
        .init(id:"109.LNKT",name:"伦镍3个月"),
        .init(id:"109.LZNT",name:"伦锌3个月"),
        .init(id:"103.ZS00Y",name:"美豆"),
        .init(id:"103.ZL00Y",name:"美豆油"),
        .init(id:"103.ZM00Y",name:"美豆粕"),
        .init(id:"108.SB00Y",name:"美糖11号")
    ]
    var code: String { String(id.split(separator:".").last ?? "") }
}

enum ExternalQuotePeriod: Int, CaseIterable, Identifiable {
    case five = 5, fifteen = 15, thirty = 30, sixty = 60, day = 101
    var id: Int { rawValue }
    var title: String { self == .day ? "日线" : "\(rawValue)分" }
    var timeframe: String { self == .day ? "1D" : String(rawValue) }
}

struct ExternalQuoteSnapshot: Equatable {
    let name: String
    let bars: [MarketBar]
    let lastLabel: String
    let lastPrice: String
    // Presentation quantum derived from provider decimal text, not a trade tick.
    let displayQuantum: Double?
}

enum ExternalQuoteData {
    enum Failure: LocalizedError {
        case response, identity, unavailable, invalidBar
        var errorDescription: String? {
            switch self {
            case .response: return "外盘接口请求失败"
            case .identity: return "外盘合约身份不匹配"
            case .unavailable: return "当前外盘暂无K线"
            case .invalidBar: return "外盘K线格式异常"
            }
        }
    }

    private struct Envelope: Decodable {
        let data: Body?
        struct Body: Decodable {
            let code: String
            let name: String
            let klines: [String]?
        }
    }

    // [项目设计·本轮授权] 外盘无需1500根；按此前提出的轻量500根请求，
    // 供应商不足则显示实际返回数量。仅外盘，不改变国内1500根约定。
    static func request(_ instrument: ExternalQuoteInstrument, _ period: ExternalQuotePeriod) -> URLRequest {
        var url = URLComponents(string:"https://push2his.eastmoney.com/api/qt/stock/kline/get")!
        let params: [(String,String)] = [
            ("secid",instrument.id),("klt",String(period.rawValue)),("fqt","1"),
            ("lmt","500"),("end","20500000"),("iscca","1"),
            ("fields1","f1,f2,f3,f4,f5,f6,f7,f8"),
            ("fields2",(51...64).map{"f\($0)"}.joined(separator:",")),
            ("ut","f057cbcbce2a86e2866ab8877db1d059"),("forcect","1")
        ]
        url.queryItems = params.map { URLQueryItem(name:$0.0,value:$0.1) }
        var request = URLRequest(url:url.url!,cachePolicy:.reloadIgnoringLocalCacheData)
        request.setValue("Mozilla/5.0",forHTTPHeaderField:"User-Agent")
        return request
    }

    static func load(_ instrument: ExternalQuoteInstrument, _ period: ExternalQuotePeriod) async throws -> ExternalQuoteSnapshot {
        let (data,response) = try await URLSession.shared.data(for:request(instrument,period))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw Failure.response }
        return try decode(data,instrument,period)
    }

    static func decode(_ data: Data, _ instrument: ExternalQuoteInstrument, _ period: ExternalQuotePeriod) throws -> ExternalQuoteSnapshot {
        let response = try JSONDecoder().decode(Envelope.self,from:data)
        guard let body = response.data, let lines = body.klines, !lines.isEmpty else { throw Failure.unavailable }
        guard body.code.caseInsensitiveCompare(instrument.code) == .orderedSame else { throw Failure.identity }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = TimeZone(identifier:"Asia/Shanghai")
        formatter.dateFormat = period == .day ? "yyyy-MM-dd" : "yyyy-MM-dd HH:mm"
        formatter.isLenient = false
        var bars: [MarketBar] = []
        var lastLabel = "", lastPrice = ""
        for line in lines {
            let fields = line.split(separator:",",omittingEmptySubsequences:false)
            guard fields.count >= 6,
                  let date = formatter.date(from:String(fields[0])),
                  let o = Double(fields[1]), let c = Double(fields[2]),
                  let h = Double(fields[3]), let l = Double(fields[4]),
                  [o,c,h,l].allSatisfy(\.isFinite),
                  let v = Int64(fields[5]) else { throw Failure.invalidBar }
            let time = Int64(date.timeIntervalSince1970)
            guard bars.last.map({$0.time < time}) ?? true else { throw Failure.invalidBar }
            bars.append(.init(time:time,open:o,high:h,low:l,close:c,preSettlement:nil,volume:v))
            lastLabel = String(fields[0]); lastPrice = String(fields[2])
        }
        let decimals = lastPrice.split(separator:".",omittingEmptySubsequences:false)
        let quantum = decimals.count == 2 ? pow(10.0,-Double(decimals[1].count)) : 1.0
        return .init(name:body.name,bars:bars,lastLabel:lastLabel,lastPrice:lastPrice,displayQuantum:quantum)
    }
}
