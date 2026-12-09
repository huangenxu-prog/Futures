import Foundation

/// Request constants and response identity checks; no startup merge remains.
enum KlineStartupMerge {
    static let initialCount = 1000
    static let secondaryCount = 200
    static let historyPageCount = 300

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

/// Apple's native memory-pressure-aware cache. Only completed bars from a
/// validated authoritative full frame are retained. No disk or quote synthesis.
@MainActor
final class CompletedKlineCache {
    static let shared = CompletedKlineCache()
    private final class Entry {
        let bars: [MarketBar]
        let storedAt: TimeInterval
        init(_ bars: [MarketBar], _ storedAt: TimeInterval) { self.bars = bars; self.storedAt = storedAt }
    }
    private let cache = NSCache<NSString, Entry>()
    init() {
        cache.countLimit = 48
        cache.totalCostLimit = 48000
    }
    func store(key: String, authoritative bars: [MarketBar], now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard !key.isEmpty, bars.count > 1,
              KlineStartupMerge.validHTTPWindow(bars, count: KlineStartupMerge.initialCount) else { return }
        let completed = Array(bars.dropLast())
        cache.setObject(Entry(completed, now), forKey: key as NSString, cost: completed.count)
    }
    func preview(key: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> [MarketBar]? {
        guard let entry = cache.object(forKey: key as NSString) else { return nil }
        guard now >= entry.storedAt, now - entry.storedAt <= 900 else {
            cache.removeObject(forKey: key as NSString); return nil
        }
        return entry.bars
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
    // One discretionary chart budget for every timeframe. Do not use a
    // calendar-day cutoff: exchange holidays and illiquid contracts differ.
    static func remaining(period: Int, loaded: Int) -> Int {
        remainingInteractive(loaded: loaded)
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
