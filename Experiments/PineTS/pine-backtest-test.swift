import Foundation
@main struct PineBacktestTest {
    static func main() async throws {
        let runtime=PineFormulaRuntime(assetDirectory:URL(fileURLWithPath:CommandLine.arguments[1]))
        let bars=(0..<700).map{i -> PineRuntimeBar in
            let t=1700000000000+Int64(i)*60000
            let c=100+10*sin(Double(i)*0.1)
            return .init(open:c,high:c+1,low:c-1,close:c,volume:10,openTime:t,closeTime:t+60000)
        }
        let info=PineSymbolInfo(mintick:0.01,minmove:1,pricescale:100,pointvalue:1,mincontract:1,timezone:"Asia/Shanghai",type:"futures",currency:"CNY",prefix:"TEST",ticker:"SYN",description:"Fixture")
        let source="""
        //@version=6
        indicator("Signal test")
        plot(close > close[1] ? 1 : 0,"LONG")
        plot(close < close[1] ? 1 : 0,"SHORT")
        plot(close-2,"STOP")
        """
        let frame=try await runtime.evaluate(.init(source:source,symbol:"TEST:SYN",timeframe:"1",bars:bars,symbolInfo:info))
        let outputs=try PineBacktestSignals.outputs(frame:frame,timestamps:bars.map(\.openTime))
        for invalid in [[Int64](),[0,1],[2,1],[1,1]] {
            do {
                _=try PineBacktestSignals.outputs(frame:frame,timestamps:invalid)
                preconditionFailure("Invalid timestamp sequence accepted")
            } catch is FormulaFailure {}
        }
        let checkpoints=try PineBacktestSignals.causalCheckpoints(count:700,startIndex:500)
        precondition(checkpoints == [501,600,699])
        let shortCheckpoints=try PineBacktestSignals.causalCheckpoints(count:2,startIndex:0)
        precondition(shortCheckpoints == [1])
        let signals=try FuturesBacktest.formulaSignals(outputs:outputs,count:bars.count)
        for i in 1..<bars.count {
            precondition(signals[i].long == (bars[i].close>bars[i-1].close))
            precondition(signals[i].short == (bars[i].close<bars[i-1].close))
            precondition(abs(signals[i].stopPrice!-(bars[i].close-2))<1e-9)
        }
        let audited=try await PineBacktestSignals.auditedSignals(
            request:.init(source:source,symbol:"TEST:SYN",timeframe:"1",bars:bars,symbolInfo:info),
            startIndex:500,assetDirectory:URL(fileURLWithPath:CommandLine.arguments[1])) {
                try FuturesBacktest.formulaSignals(outputs:$0,count:$1)
            }
        precondition(audited.count==bars.count)
        var changed=Array(audited.prefix(501))
        changed[500].long.toggle()
        do {
            try PineBacktestSignals.verifyPrefix(full:audited,prefix:changed,startIndex:500)
            preconditionFailure("Repainting decision accepted")
        } catch is FormulaFailure {}
        var stopChanged=Array(audited.prefix(501))
        if stopChanged[500].long || stopChanged[500].short {
            stopChanged[500].stopPrice=99999
            do {
                try PineBacktestSignals.verifyPrefix(full:audited,prefix:stopChanged,startIndex:500)
                preconditionFailure("Repainting stop accepted")
            } catch is FormulaFailure {}
        }
        // The late signal lies beyond both old checkpoints (501 and 600).
        var late=Array(audited.prefix(699))
        late[698].short.toggle()
        do {
            try PineBacktestSignals.verifyPrefix(full:audited,prefix:late,startIndex:500)
            preconditionFailure("Late repainting decision accepted")
        } catch is FormulaFailure {}
        let oldOutputs=try FormulaProgram(luaSource:"local f=EMA(C,20) local s=EMA(C,50) plot('LONG',CROSS(f,s),'auto',1) plot('SHORT',CROSS(s,f),'auto',1)").evaluate(bars.map{.init(open:$0.open,high:$0.high,low:$0.low,close:$0.close,volume:$0.volume)})
        let legacy=try FuturesBacktest.formulaSignals(outputs:oldOutputs,count:bars.count)
        let native=try PineBacktestSignals.defaultSignals(bars.map(\.close))
        for i in bars.indices {
            precondition(legacy[i].long==native[i].long && legacy[i].short==native[i].short)
            precondition((legacy[i].unavailableInput==nil)==(native[i].unavailableInput==nil))
        }
        print("Pine backtest real timestamp signal mapping and native default EMA rule parity passed")
    }
}
