import Foundation

/// Request constants and response identity checks; no startup merge remains.
enum KlineStartupMerge {
    static let initialCount = 200

    // Common wire-level validation, independent of the initial chart budget.
    // Zero/negative prices are not rejected solely by their sign.
    static func validBar(_ bar: MarketBar) -> Bool {
        bar.time > 0 && bar.volume >= 0 &&
        [bar.open, bar.high, bar.low, bar.close].allSatisfy(\.isFinite) &&
        bar.high >= max(bar.open, bar.close, bar.low) &&
        bar.low <= min(bar.open, bar.close)
    }

    static func validHTTPWindow(_ bars: [MarketBar], count: Int, before: Int64? = nil,
                                allowEmpty: Bool = false) -> Bool {
        guard count > 0, bars.count <= count,
              allowEmpty || !bars.isEmpty,
              bars.allSatisfy({ validBar($0) }),
              zip(bars, bars.dropFirst()).allSatisfy({ $0.0.time < $0.1.time }) else { return false }
        return before.map { boundary in bars.last.map { $0.time < boundary } ?? true } ?? true
    }

    // Reject explicit response identity mismatches before publishing or caching.
    // Older snapshot gateways may omit period; history pages require it.
    static func matchesResponse(symbol: String, period: Int?, requestedSymbol: String,
                                requestedPeriod: Int, requirePeriod: Bool) -> Bool {
        guard symbol == requestedSymbol else { return false }
        guard let period else { return !requirePeriod }
        return period == requestedPeriod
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
