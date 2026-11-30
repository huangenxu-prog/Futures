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
        let signals = try FuturesBacktest.formulaSignals("local a,b={},{} for i=1,N do a[i]=C[i]>O[i] and 1 or 0 b[i]=C[i]<O[i] and 1 or 0 end plot('LONG',a,'auto',1) plot('EXIT',b,'auto',1)",bars:bars)
        precondition(!signals[0].long && signals[1].long)
        let missing = try FuturesBacktest.formulaSignals("plot('LONG',MA(C,3),'auto',1)",bars:bars)
        precondition(missing[0].unavailableInput == "LONG")
        precondition(missing[2].unavailableInput == nil)
        do {
            _ = try FuturesBacktest.request(bars:replay,signals:missing,p:p,startIndex:0)
            preconditionFailure("missing signal silently interpreted as false")
        } catch is FormulaFailure {}
        let missingMapped = try FuturesBacktest.mappedSignals("plot('A',MA(C,3),'auto',1) plot('B',C,'auto',1)",bars:bars,long:"",short:"",stop:"",crossA:"A",crossB:"B")
        precondition(missingMapped[1].unavailableInput != nil && missingMapped[3].unavailableInput == nil)
        let zeros = try FuturesBacktest.formulaSignals("plot('LONG',SERIES(0),'auto',1)",bars:bars)
        precondition(zeros.allSatisfy { $0.unavailableInput == nil && !$0.long && !$0.short })
        let missingStop = try FuturesBacktest.formulaSignals("plot('LONG',SERIES(1),'auto',1) plot('STOP',{},'auto',1)",bars:bars)
        precondition(missingStop[0].stopPrice?.isNaN == true)
        do {
            _ = try FuturesBacktest.request(bars:replay,signals:missingStop,p:p,startIndex:0)
            preconditionFailure("missing structural stop silently replaced")
        } catch is FormulaFailure {}
        let line = try FormulaProgram(luaSource:"plot('A',EMA(C,2),'auto',1)")
        _ = line
        do { _ = try FuturesBacktest.formulaSignals("plot('A',EMA(C,2),'auto',1)",bars:bars); preconditionFailure("accepted no signals") }
        catch is FormulaFailure {}
        let prices:[Double] = [10,12,15,13,11,9,7,9,11,13,16,14,12,10,8,10,12,14,17,15,13,11,9,11,13,15]
        let fixture = prices.map { bar($0,$0+0.4,$0-0.4,$0) }
        let structure = ChanStructure.analyze(fixture)
        precondition(structure.fractals.count >= 4)
        precondition(structure.fractals.allSatisfy{$0.confirmedAt > $0.index})
        precondition(zip(structure.pivots,structure.pivots.dropFirst()).allSatisfy{$0.kind != $1.kind && $1.mergedIndex-$0.mergedIndex >= 4})
        let full = HuntSignals.calculate(fixture)
        for i in 1...fixture.count {
            let prefix = HuntSignals.calculate(Array(fixture.prefix(i)))
            precondition(prefix == Array(full.prefix(i)))
        }
        let timed = fixture.enumerated().map { i,b in
            MultiPeriodHunt.Timed(time:1_790_000_000 + Int64(i)*300,bar:b)
        }
        // A future-only higher timeframe must never authorize an entry.
        let future = fixture.enumerated().map { i,b in
            MultiPeriodHunt.Timed(time:1_900_000_000 + Int64(i)*1800,bar:b)
        }
        let filtered = MultiPeriodHunt.calculate(five:timed,thirty:future,hour:future)
        precondition(filtered.covered == 0 && filtered.signals.allSatisfy{$0 == nil})
        let retest = [bar(100,102,95,101),bar(101,105,100,104),bar(103,103,97,101),bar(102,106,101,105),bar(105,107,102,106)]
        let seed = HuntSignals.Signal(side:1,level:100,extreme:95)
        let raw: [HuntSignals.Signal?] = [seed,nil,nil,nil,nil]
        let confirmed = HuntConfirmation.calculate(retest,candidates:raw)
        precondition(confirmed.signals[0] == nil && confirmed.signals[2] == nil && confirmed.signals[3] == seed)
        precondition(HuntConfirmation.calculate(Array(retest.prefix(1)),candidates:[seed]).latestStatus == "猎杀多 · 等确认")
        precondition(HuntConfirmation.calculate(Array(retest.prefix(4)),candidates:Array(raw.prefix(4))).latestStatus == "确认多（候选）")
        precondition(confirmed.latestStatus == "等")
        let direction = HuntSignals.analyze(fixture)
        precondition(direction.signals == full && direction.trend.count == fixture.count)
        for i in 1...retest.count {
            let prefix = HuntConfirmation.calculate(Array(retest.prefix(i)),candidates:Array(raw.prefix(i)))
            precondition(prefix.signals == Array(confirmed.signals.prefix(i)))
        }
        var broken = retest
        broken[2] = bar(103,104,94,101)
        let invalid = HuntConfirmation.calculate(broken,candidates:raw)
        precondition(invalid.invalidated == 1 && invalid.confirmed == 0)
        let warmed = try FuturesBacktest.request(bars:replay,signals:[.init(long:true),.init(),.init(),.init()],p:p,startIndex:1)
        precondition(!warmed.signals[0].long && warmed.startIndex == 1)
        let json = """
        {"engine":"Backtrader","note":"fixture","initial":50000,"final":50000,"trades":[],"equity":[50000,50000,50000],"maxDrawdown":0,"rejected":0,"ambiguous":0,"marginCalls":0}
        """
        let decoded = try JSONDecoder().decode(FuturesBacktest.ReplayResponse.self,from:Data(json.utf8))
        precondition(decoded.engine == "Backtrader" && decoded.result.final == 50000)
        print("Remote Backtrader contract, signal validation, causal retest and timeframe alignment passed")
    }
}
