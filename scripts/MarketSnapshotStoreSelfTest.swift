import Foundation

@main
struct MarketSnapshotStoreSelfTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("snapshots.sqlite").path
        func bar(_ time: Int64, _ close: Double) -> MarketBar {
            MarketBar(time: time, open: close, high: close, low: close, close: close,
                      preSettlement: 1, volume: 5, openInterest: 10, closeInterest: 11)
        }
        let first = [bar(10, 1), bar(20, 2)]
        let corrected = [bar(10, 1), bar(20, 3)]
        do {
            let store = try MarketSnapshotStore(path: path, limit: 2)
            let empty = try store.read(symbol: "CZCE.SR701", period: 900)
            precondition(empty == nil)
            try store.save(first, symbol: "CZCE.SR701", period: 900)
            try store.save(corrected, symbol: "CZCE.SR701", period: 900)
            try store.save([bar(10, 99)], symbol: "CZCE.SR701", period: 900)
            try store.save([bar(20, 99), bar(10, 99)], symbol: "CZCE.SR701", period: 900)
            let saved = try store.read(symbol: "CZCE.SR701", period: 900)
            precondition(saved == corrected)
            try store.save(first, symbol: "CZCE_SR701", period: 900)
            let distinct = try store.read(symbol: "CZCE_SR701", period: 900)
            precondition(distinct == first)
            let wrongPeriod = try store.read(symbol: "CZCE.SR701", period: 300)
            precondition(wrongPeriod == nil)
        }
        do {
            let reopened = try MarketSnapshotStore(path: path, limit: 2)
            let restored = try reopened.read(symbol: "CZCE.SR701", period: 900)
            precondition(restored == corrected)
            try reopened.save(first, symbol: "DCE.m2701", period: 300)
            let evicted = try reopened.read(symbol: "CZCE.SR701", period: 900)
            let kept = try reopened.read(symbol: "DCE.m2701", period: 300)
            precondition(evicted == nil && kept == first)
        }
        print("GRDB snapshot persistence, exact keys, corrections, restart and bounded retention OK")
    }
}
