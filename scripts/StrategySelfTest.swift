import Foundation
@main
struct StrategySelfTest {
    static func bar(_ o:Double,_ h:Double,_ l:Double,_ c:Double)->FormulaBar {
        FormulaBar(open:o,high:h,low:l,close:c,volume:1)
    }
    static func main() throws {
        let bars = [bar(100,101,99,100),bar(101,104,100,103),bar(103,110,102,109),bar(108,109,107,108)]
        let p = BacktestParameters(multiplier:10,tick:1,marginRate:0.1,feePerSide:2,slippageTicks:0,lots:1,stopRisk:50,targetR:1)
        let replay = bars.enumerated().map { i,b in FuturesBacktest.ReplayBar(time:Int64(100+i*60),open:b.open,high:b.high,low:b.low,close:b.close,volume:1) }
        let request = try FuturesBacktest.request(bars:replay,signals:[.init(long:true),.init(),.init(),.init()],p:p,startIndex:0)
        let encoded = try JSONEncoder().encode(request)
        precondition(!encoded.isEmpty)
        func output(_ name:String,_ values:[Double?])->FormulaOutput {
            .init(name:name,values:values,color:nil,width:1,histogram:false)
        }
        let signals = try FuturesBacktest.formulaSignals(outputs:[output("LONG",[0,1,1,0]),output("EXIT",[0,0,0,0])],count:bars.count)
        precondition(!signals[0].long && signals[1].long)
        let missing = try FuturesBacktest.formulaSignals(outputs:[output("LONG",[nil,nil,1,1])],count:bars.count)
        precondition(missing[0].unavailableInput == "LONG")
        precondition(missing[2].unavailableInput == nil)
        do {
            _ = try FuturesBacktest.request(bars:replay,signals:missing,p:p,startIndex:0)
            preconditionFailure("missing signal silently interpreted as false")
        } catch is FormulaFailure {}
        let missingMapped = try FuturesBacktest.mappedSignals(outputs:[output("A",[nil,nil,1,2]),output("B",[1,2,3,4])],count:bars.count,long:"",short:"",stop:"",crossA:"A",crossB:"B")
        precondition(missingMapped[1].unavailableInput != nil && missingMapped[3].unavailableInput == nil)
        let zeros = try FuturesBacktest.formulaSignals(outputs:[output("LONG",[0,0,0,0])],count:bars.count)
        precondition(zeros.allSatisfy { $0.unavailableInput == nil && !$0.long && !$0.short })
        let missingStop = try FuturesBacktest.formulaSignals(outputs:[output("LONG",[1,1,1,1]),output("STOP",[nil,nil,nil,nil])],count:bars.count)
        precondition(missingStop[0].stopPrice?.isNaN == true)
        do {
            _ = try FuturesBacktest.request(bars:replay,signals:missingStop,p:p,startIndex:0)
            preconditionFailure("missing structural stop silently replaced")
        } catch is FormulaFailure {}
        do { _ = try FuturesBacktest.formulaSignals(outputs:[output("A",[nil,1,2,3])],count:bars.count); preconditionFailure("accepted no signals") }
        catch is FormulaFailure {}
        let warmed = try FuturesBacktest.request(bars:replay,signals:[.init(long:true),.init(),.init(),.init()],p:p,startIndex:1)
        precondition(!warmed.signals[0].long && warmed.startIndex == 1)
        let json = """
        {"engine":"Backtrader","note":"fixture","initial":50000,"final":50000,"trades":[],"equity":[50000,50000,50000],"maxDrawdown":0,"rejected":0,"ambiguous":0,"marginCalls":0}
        """
        let decoded = try JSONDecoder().decode(FuturesBacktest.ReplayResponse.self,from:Data(json.utf8))
        precondition(decoded.engine == "Backtrader" && decoded.result.final == 50000)
        print("Remote Backtrader contract, signal validation, warmup and response decoding passed")
    }
}
