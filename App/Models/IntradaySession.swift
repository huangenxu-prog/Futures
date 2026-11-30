import Foundation

/// Shanghai exchange-time display formatting only.
enum IntradaySession {
    private static var calendar:Calendar {
        var c = Calendar(identifier:.gregorian)
        c.timeZone = TimeZone(identifier:"Asia/Shanghai")!
        return c
    }
    static func label(_ time:Int64,format:String)->String {
        let f = DateFormatter(); f.timeZone = calendar.timeZone; f.dateFormat = format
        return f.string(from:Date(timeIntervalSince1970:Double(time)))
    }
}
