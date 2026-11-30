import Foundation
@main
struct IntradaySessionSelfTest {
    static func main() {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier:"Asia/Shanghai")!; f.dateFormat = "yyyy-MM-dd HH:mm"
        let timestamp = Int64(f.date(from:"2026-11-20 21:00")!.timeIntervalSince1970)
        precondition(IntradaySession.label(timestamp,format:"HH:mm") == "21:00")
        print("Intraday exchange-time labels passed; official average tested on server")
    }
}
