import Foundation

@main
struct KlineCorrectionSelfTest {
    static func main() {
        let interval = ChartInterval(seconds: 60)
        func bar(_ n: Int, close: Double? = nil) -> Candle {
            let p = Double(n)
            return Candle(time: Date(timeIntervalSince1970: p * 60), open: p, high: max(p,close ?? p), low: min(p,close ?? p), close: close ?? p)
        }
        let old = ChartSeries(candles: (1...4).map { bar($0) }, interval: interval)
        var desired = ChartSeries(candles: (2...5).map { bar($0) }, interval: interval)
        desired.prepend(old)
        var native = old
        precondition(native.upsert(bar(5), maxCount: nil) == .appended)
        precondition(native == desired)
        var corrected = ChartSeries(candles: [bar(2),bar(3),bar(4,close: 42),bar(5)], interval: interval)
        corrected.prepend(old)
        precondition(corrected != native)
        precondition(corrected.candles?.map(\.close) == [1,2,3,42,5])
        var sameTime = ChartSeries(candles: [bar(2),bar(3),bar(4,close: 42)], interval: interval)
        sameTime.prepend(old)
        var tail = old
        precondition(tail.upsert(bar(4,close: 42),maxCount:nil) == .updatedLast)
        precondition(tail == sameTime)
        print("Native TradingChart full-window replacement and history prepend OK")
    }
}
