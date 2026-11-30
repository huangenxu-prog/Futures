import Foundation

/// Display formatting and the existing explicitly approximate mean-price line.
enum IntradaySession {
    private static var calendar:Calendar {
        var c = Calendar(identifier:.gregorian)
        c.timeZone = TimeZone(identifier:"Asia/Shanghai")!
        return c
    }
    /// Kline close * volume is an approximation, not exchange turnover VWAP.
    static func averages(_ bars:[MarketBar])->[Double?] {
        var turnover = 0.0, volume = 0.0
        return bars.map { bar in
            if bar.volume > 0,bar.close.isFinite {
                turnover += bar.close*Double(bar.volume); volume += Double(bar.volume)
            }
            return volume > 0 ? turnover/volume : nil
        }
    }
    static func label(_ time:Int64,format:String)->String {
        let f = DateFormatter(); f.timeZone = calendar.timeZone; f.dateFormat = format
        return f.string(from:Date(timeIntervalSince1970:Double(time)))
    }
}
