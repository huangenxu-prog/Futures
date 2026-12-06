import Foundation
@main
struct KLineWindowSelfTest {
    static func bar(_ t:Int64,_ close:Double=10)->MarketBar {
        .init(time:t,open:10,high:20,low:5,close:close,preSettlement:nil,volume:1)
    }
    static func main() {
        let history=[bar(1),bar(2),bar(3)]
        let first=KLineWindow.update(history,incoming:[bar(3,11),bar(4)],limit:4)
        precondition(first.map(\.time)==[1,2,3,4] && first[2].close==11)
        let next=KLineWindow.update(first,incoming:[bar(4,12),bar(100)],limit:4)
        precondition(next.map(\.time)==[2,3,4,100] && next[2].close==12)
        precondition(KLineWindow.update(next,incoming:[bar(99)],limit:4)==next)
        precondition(KLineWindow.update(next,incoming:[bar(101),bar(101)],limit:4)==next)
        var rolling:[MarketBar]=[]
        // Rolling live model must retain up to 5000 bars, not the old period cap.
        let fullHistory=(1...5000).map{bar(Int64($0))}
        let liveTail=(4802...5001).map{bar(Int64($0))}
        let capped=KLineWindow.update(fullHistory,incoming:liveTail,limit:ChartHistoryBudget.interactiveLimit)
        precondition(capped.count==5000 && capped.first?.time==2 && capped.last?.time==5001)
        for i in 0..<2000 {
            let incoming=(0..<200).map{bar(Int64(i+$0+1))}
            rolling=KLineWindow.update(rolling,incoming:incoming,limit:500)
            precondition(rolling.count<=500 && rolling.last?.time==Int64(i+200))
        }
        precondition(rolling.count==500)
        print("KLineWindow: bounded history, authoritative overlap, stale/duplicate rejection and real gaps passed")
    }
}
