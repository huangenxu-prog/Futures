import Foundation

@main
struct ExternalQuoteSelfTest {
    static func main() throws {
        let gold = ExternalQuoteInstrument.items.first { $0.id == "101.GC00Y" }!
        let palm = ExternalQuoteInstrument.items.first { $0.id == "110.MPM27K" }!
        precondition(ExternalQuoteInstrument.items.count == 14)
        precondition(Set(ExternalQuoteInstrument.items.map(\.id)).count == 14)
        for instrument in ExternalQuoteInstrument.items {
            for period in ExternalQuotePeriod.allCases {
                let request=ExternalQuoteData.request(instrument,period)
                let parts=URLComponents(url:request.url!,resolvingAgainstBaseURL:false)!
                let query=Dictionary(uniqueKeysWithValues:parts.queryItems!.map{($0.name,$0.value!)})
                precondition(parts.host=="push2his.eastmoney.com" && query["secid"]==instrument.id)
                precondition(query["klt"]==String(period.rawValue) && query["lmt"]=="500")
            }
        }
        func data(_ code:String,_ name:String,_ lines:[String]) throws -> Data {
            try JSONSerialization.data(withJSONObject:["data":["code":code,"name":name,"klines":lines]])
        }
        // Owner's actual server response rows, with expected response identity
        // fields filled as fixtures (the probe printed name/rows, not data.code).
        let g=try ExternalQuoteData.decode(data(gold.code,"COMEX黄金",[
            "2026-12-18 01:00,3697.7,3699.5,3700.1,3693.8,1554,0.0,0.17,0.05,1.9,0.00,0,265251,0",
            "2026-12-18 01:15,3699.5,3707.8,3709.4,3698.7,2176,0.0,0.29,0.22,8.3,0.00,0,265251,0"
        ]),gold,.fifteen)
        precondition(g.bars.count==2 && g.bars[1].time-g.bars[0].time==900)
        precondition(g.bars[1].open==3699.5 && g.bars[1].close==3707.8 && g.bars[1].high==3709.4 && g.bars[1].low==3698.7)
        precondition(g.bars[1].volume==2176 && g.lastLabel=="2026-12-18 01:15")
        precondition(g.lastPrice=="3707.8" && g.displayQuantum==0.1)
        let p=try ExternalQuoteData.decode(data(palm.code,"棕榈油2705",[
            "2026-12-17,4570.00,4688.00,4693.00,4565.00,19633,0.0,2.81,3.01,137.00,0.00,0,76098,4554",
            "2026-12-18,4660.00,4655.00,4686.00,4651.00,7571,0.0,0.75,-0.73,-34.00,0.00,0,63067,7571"
        ]),palm,.day)
        precondition(p.bars.count==2 && p.bars[1].time-p.bars[0].time==86400)
        precondition(p.lastPrice=="4655.00" && p.bars[1].close==4655.0)
        do {
            _=try ExternalQuoteData.decode(data(palm.code,"棕榈油2705",["2026-12-18,1,2,2,1,1"]),gold,.day)
            fatalError("wrong contract accepted")
        } catch ExternalQuoteData.Failure.identity {}
        do {
            _=try ExternalQuoteData.decode(data(gold.code,"COMEX黄金",[]),gold,.day)
            fatalError("empty response accepted")
        } catch ExternalQuoteData.Failure.unavailable {}
        let brt = try String(contentsOfFile: "Experiments/FuturesWeb/brt.pine", encoding: .utf8)
        let macd = try String(contentsOfFile: "Experiments/FuturesWeb/macd.pine", encoding: .utf8)
        precondition(Array(ExternalQuoteStudies.brt.utf8) == Array(brt.utf8))
        precondition(Array(ExternalQuoteStudies.macd.utf8) == Array(macd.utf8))
        print("EXTERNAL_QUOTE_WIRE_AND_PINE_SOURCE_OK")
    }
}
