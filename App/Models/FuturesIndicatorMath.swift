import Foundation

/// Existing built-in indicator entry points; native compatibility implementation
/// preserves the previously tested KDJ, ATR and SAR numerical contracts.
enum FuturesIndicatorMath {
    struct OHLC {
        let high: Double
        let low: Double
        let close: Double
    }

    static func kdj(_ bars: [OHLC], period: Int, kPeriod: Int, dPeriod: Int)
      -> (k: [Double?], d: [Double?], j: [Double?]) {
        NativeFuturesIndicatorMath.kdj(bars, period: period, kPeriod: kPeriod, dPeriod: dPeriod)
    }

    static func atr(_ bars: [OHLC], period: Int) -> [Double?] {
        NativeFuturesIndicatorMath.atr(bars, period: period)
    }

    static func sar(_ bars: [OHLC], step: Double, maximum: Double) -> [Double?] {
        NativeFuturesIndicatorMath.sar(bars, step: step, maximum: maximum)
    }
}
