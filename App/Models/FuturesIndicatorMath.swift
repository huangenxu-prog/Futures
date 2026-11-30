import Foundation
import CTALib

/// Numerical indicators use the official on-device TA-Lib core.
enum FuturesIndicatorMath {
    struct OHLC {
        let high: Double
        let low: Double
        let close: Double
    }

    // KDJ is a Chinese indicator composition: TA-Lib extrema and EMA
    // supply the numerical kernels; the K/D seed and J definition are
    // the indicator's business semantics, not a second numerical engine.
    static func kdj(_ bars: [OHLC], period: Int, kPeriod: Int, dPeriod: Int)
      -> (k: [Double?], d: [Double?], j: [Double?]) {
        let empty = [Double?](repeating: nil, count: bars.count)
        guard (1...20_000).contains(period), (1...10_000).contains(kPeriod),
              (1...10_000).contains(dPeriod), bars.count >= period,
              bars.allSatisfy({ $0.high.isFinite && $0.low.isFinite && $0.close.isFinite }) else {
            return (empty,empty,empty)
        }
        let highs = TALibMath.calculate(bars.map { Optional($0.high) }, period: period, function: .maximum)
        let lows = TALibMath.calculate(bars.map { Optional($0.low) }, period: period, function: .minimum)
        let rsv: [Double?] = bars.indices.dropFirst(period - 1).map { i in
            guard let high = highs[i], let low = lows[i] else { return nil }
            return high > low ? 100 * (bars[i].close - low) / (high - low) : 50
        }
        let kTail = Array(TALibMath.calculate([50] + rsv, period: 2*kPeriod-1, function: .ema).dropFirst())
        let dTail = Array(TALibMath.calculate([50] + kTail, period: 2*dPeriod-1, function: .ema).dropFirst())
        let prefix = [Double?](repeating: nil, count: period-1)
        let k = prefix + kTail, d = prefix + dTail
        let j: [Double?] = zip(k,d).map { a,b in
            guard let a, let b else { return nil }
            return 3*a-2*b
        }
        return (k,d,j)
    }

    // Use the standard TA-Lib warm-up and trend/reversal definitions.
    // No alternate old ATR or SAR implementation remains.
    static func atr(_ bars: [OHLC], period: Int) -> [Double?] {
        guard (1...20_000).contains(period) else { return Array(repeating:nil,count:bars.count) }
        return calculate(bars) { h,l,c,last,begin,count,out in
            TA_ATR(0,last,h,l,c,Int32(period),begin,count,out)
        }
    }

    static func sar(_ bars: [OHLC], step: Double, maximum: Double) -> [Double?] {
        guard step.isFinite, maximum.isFinite, step > 0, maximum >= step else {
            return Array(repeating:nil,count:bars.count)
        }
        return calculate(bars) { h,l,_,last,begin,count,out in
            TA_SAR(0,last,h,l,step,maximum,begin,count,out)
        }
    }

    private typealias Kernel = (UnsafePointer<Double>?, UnsafePointer<Double>?, UnsafePointer<Double>?,
                                Int32, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>,
                                UnsafeMutablePointer<Double>?) -> TA_RetCode

    private static func calculate(_ bars: [OHLC], kernel: Kernel) -> [Double?] {
        var aligned = [Double?](repeating: nil, count: bars.count)
        guard TALibMath.initialized, !bars.isEmpty, bars.count <= 20_000,
              bars.allSatisfy({ $0.high.isFinite && $0.low.isFinite && $0.close.isFinite }) else { return aligned }
        let high = bars.map(\.high), low = bars.map(\.low), close = bars.map(\.close)
        var output = [Double](repeating:0,count:bars.count)
        var begin: Int32 = 0, count: Int32 = 0
        let last = Int32(bars.count-1)
        let status = high.withUnsafeBufferPointer { h in
            low.withUnsafeBufferPointer { l in
                close.withUnsafeBufferPointer { c in
                    output.withUnsafeMutableBufferPointer { out in
                        kernel(h.baseAddress,l.baseAddress,c.baseAddress,last,&begin,&count,out.baseAddress)
                    }
                }
            }
        }
        guard status == TA_SUCCESS, begin >= 0, count >= 0,
              Int(begin)+Int(count) <= bars.count else { return aligned }
        for i in 0..<Int(count) where output[i].isFinite {
            aligned[Int(begin)+i] = output[i]
        }
        return aligned
    }
}
