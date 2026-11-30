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

/// Decoder for the existing SSE protocol, not a multi-source merge.
/// Full frames replace the window exactly. Delta frames may only update
/// its last timestamp or append a newer SDK candle.
enum KlineStreamWindow {
    static func apply<Bar>(
        existing: [Bar], full: [Bar]?, delta: Bar?, requireFull: Bool,
        timestamp: (Bar) -> Int64
    ) -> (bars: [Bar], tailOnly: Bool)? {
        if let full {
            guard delta == nil, !full.isEmpty, full.count <= KlineStartupMerge.initialCount,
                  timestamp(full[0]) > 0,
                  zip(full, full.dropFirst()).allSatisfy({ timestamp($0.0) < timestamp($0.1) }),
                  existing.last.map({ timestamp(full.last!) >= timestamp($0) }) ?? true else { return nil }
            return (full, false)
        }
        guard !requireFull, let delta, let last = existing.last else { return nil }
        let time = timestamp(delta), previous = timestamp(last)
        guard time >= previous else { return nil }
        var next = existing
        if time == previous { next[next.count-1] = delta }
        else {
            next.append(delta)
            if next.count > KlineStartupMerge.initialCount { next.removeFirst() }
        }
        return (next, true)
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
