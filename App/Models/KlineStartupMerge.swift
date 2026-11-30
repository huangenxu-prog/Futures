import Foundation

/// Reconcile an immediate VPS history snapshot with a concurrently arriving
/// SSE bar. Server data corrects old phone-cache candles; the newest live
/// exchange bar remains authoritative if it is at least as recent as the
/// server snapshot's last candle. The exchange timestamp is the identity.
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

    /// A full authoritative snapshot replaces its entire covered interval.
    /// Preserve an older prefix only when a shared timestamp proves overlap.
    /// Never keep cached timestamps inside the authoritative interval or
    /// beyond its tail; a union would retain obsolete candle boundaries.
    static func authoritative<Bar>(
        server: [Bar], existing: [Bar], limit: Int = 500,
        timestamp: (Bar) -> Int64
    ) -> [Bar] {
        guard !server.isEmpty else { return existing }
        let current = Dictionary(server.map { (timestamp($0), $0) },
                                 uniquingKeysWith: { _, newer in newer })
        guard let first = current.keys.min() else { return existing }
        let overlaps = existing.contains { current[timestamp($0)] != nil }
        var byTime = current
        if overlaps {
            for bar in existing where timestamp(bar) < first {
                byTime[timestamp(bar)] = bar
            }
        }
        return byTime.keys.sorted().suffix(max(1, limit)).compactMap { byTime[$0] }
    }

    static func combine<Bar>(
        server: [Bar],
        existing: [Bar],
        live: Bar?,
        limit: Int = 500,
        timestamp: (Bar) -> Int64
    ) -> [Bar] {
        var byTime: [Int64: Bar] = [:]
        for bar in existing {
            byTime[timestamp(bar)] = bar
        }
        for bar in server {
            byTime[timestamp(bar)] = bar
        }
        if let live,
           timestamp(live) >= (server.map(timestamp).max() ?? Int64.min) {
            byTime[timestamp(live)] = live
        }
        let times = byTime.keys.sorted().suffix(max(1, limit))
        return times.compactMap { byTime[$0] }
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
