import Foundation

/// Successful historical snapshots are keyed by the full delivery identity,
/// not only the exchange code (which may be reused by CZCE).
struct TermStructureHistory {
    struct Identity: Hashable {
        let code: String
        let month: String
    }

    private struct Window {
        let cutoff: Int64
        let bars: [MarketBar]
    }

    private var windows: [Identity: Window] = [:]

    func needsLoad(for identity: Identity, cutoff: Int64) -> Bool {
        windows[identity]?.cutoff != cutoff
    }

    mutating func store(_ bars: [MarketBar], for identity: Identity, cutoff: Int64) {
        guard !bars.isEmpty else { return }
        windows[identity] = Window(cutoff: cutoff, bars: bars)
    }

    func bars(for identity: Identity) -> [MarketBar] {
        windows[identity]?.bars ?? []
    }

    func latestDay(for identities: [Identity], onOrBefore target: Date, calendar: Calendar) -> Date? {
        identities.lazy.flatMap { bars(for: $0) }
            .map { calendar.startOfDay(for: Date(timeIntervalSince1970: Double($0.time))) }
            .filter { $0 <= target }.max()
    }
}
