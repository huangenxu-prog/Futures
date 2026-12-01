import Foundation

/// Request constants and response identity checks; no startup merge remains.
enum KlineStartupMerge {
    static let initialCount = 200
    static let historyPageCount = 300

    // Reject explicit response identity mismatches before publishing or caching.
    // Older snapshot gateways may omit period; history pages require it.
    static func matchesResponse(symbol: String, period: Int?, requestedSymbol: String,
                                requestedPeriod: Int, requirePeriod: Bool) -> Bool {
        guard symbol == requestedSymbol else { return false }
        guard let period else { return !requirePeriod }
        return period == requestedPeriod
    }

}

/// Authoritative SDK frames: full windows, or the gateway's explicit same-timestamp tail replacement.
enum KlineStreamWindow {
    static func validate<Bar>(_ full: [Bar], previous: [Bar], timestamp: (Bar) -> Int64) -> Bool {
        guard !full.isEmpty, full.count <= KlineStartupMerge.initialCount,
              timestamp(full[0]) > 0,
              zip(full, full.dropFirst()).allSatisfy({ timestamp($0.0) < timestamp($0.1) }) else { return false }
        return previous.last.map { timestamp(full.last!) >= timestamp($0) } ?? true
    }

    // Legacy gateway emits `bar` only when the preceding window is unchanged.
    // Never create a window from a delta, append a guessed candle, or change
    // its identity. A new timestamp requires an authoritative full frame.
    static func resolve<Bar>(full: [Bar]?, tail: Bar?, previous: [Bar], timestamp: (Bar) -> Int64) -> [Bar]? {
        if let full, tail == nil {
            return validate(full, previous: previous, timestamp: timestamp) ? full : nil
        }
        guard full == nil, let tail, let last=previous.last,
              timestamp(tail)>0, timestamp(tail)==timestamp(last),
              validate(previous,previous:[],timestamp:timestamp) else{return nil}
        return Array(previous.dropLast())+[tail]
    }
}

/// Display a genuine quote independently of the authoritative candle stream.
enum MarketLastDisplay {
    static func value(quote:Double?, candle:Double?)->Double? {
        if let quote,quote.isFinite,quote>0{return quote}
        if let candle,candle.isFinite{return candle}
        return nil
    }
}

/// Limits discretionary chart paging, not the backtest endpoint or indicator warm-up.
enum ChartHistoryBudget {
    // Provisional interactive loading budget; not an archive or formula limit.
    static let interactiveLimit = 5000
    static func remainingInteractive(loaded: Int) -> Int {
        max(0, interactiveLimit - max(0, loaded))
    }
    static func limit(period: Int) -> (days: Int, bars: Int) {
        switch period {
        case 60: return (7,1500)
        case 180: return (7,800)
        case 300: return (15,800)
        case 600: return (15,500)
        case 900,1800: return (30,500)
        case 3600: return (60,500)
        case 7200: return (90,300)
        case 86400: return (365,300)
        case 604800: return (1826,300)
        case 2592000: return (36525,300)
        default: return (30,500)
        }
    }
    static func cutoff(period: Int, now: Int64) -> Int64 {
        now - Int64(limit(period: period).days) * 86400
    }
    static func remaining(period: Int, loaded: Int) -> Int {
        max(0, limit(period: period).bars - loaded)
    }
}

/// The SDK's incoming window is authoritative for its overlapping timestamps.
/// Explicit historical pages may extend the window, but live streaming must
/// not accumulate an unbounded archive. No prices or timestamps are invented.
enum KLineWindow {
    static func update(_ previous:[MarketBar], incoming:[MarketBar], limit:Int)->[MarketBar] {
        guard !incoming.isEmpty, zip(incoming,incoming.dropFirst()).allSatisfy({$0.0.time<$0.1.time}),
              previous.last.map({incoming.last!.time >= $0.time}) ?? true else {return previous}
        let combined=Array(previous.prefix{$0.time<incoming[0].time})+incoming
        return Array(combined.suffix(max(limit,incoming.count)))
    }
}
