import Foundation
@main
struct IntradaySessionSelfTest {
    static func main() {
        let f = DateFormatter(); f.timeZone = TimeZone(identifier:"Asia/Shanghai")!; f.dateFormat = "yyyy-MM-dd HH:mm"
        func timestamp(_ s:String)->Int64 { Int64(f.date(from:s)!.timeIntervalSince1970) }
        func bar(_ s:String,_ close:Double,_ volume:Int64)->MarketBar {
            MarketBar(time:timestamp(s),open:close,high:close,low:close,close:close,preSettlement:nil,volume:volume)
        }
        let night = bar("2026-11-20 21:00",100,2)
        let early = bar("2026-11-21 00:01",110,3)
        let monday = bar("2026-11-23 09:00",120,5)
        precondition(IntradaySession.averages([night,early,monday]) == [100,106,113])
        precondition(IntradaySession.averages([bar("2026-11-23 21:00",130,0)]) == [nil])
        print("Intraday display approximation passed; trading day tested in server SDK tests")
    }
}
