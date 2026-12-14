import Foundation

/// Apple JavaScriptCore benchmark of the actual production worker classes.
/// Run each configuration in a fresh process. No rendering or network claims.
@main struct LightweightSessionBenchmark {
    static func main() async throws {
        let args=CommandLine.arguments
        guard args.count==6, let count=Int(args[4]), let rounds=Int(args[5]),
              count>=1200,count<=8964,rounds>=2 else {
            throw PineRuntimeFailure(message:"usage: bench assets BRT.pine old|single|dual bars rounds")
        }
        let mode=args[3]
        guard ["old","single","dual"].contains(mode) else {throw PineRuntimeFailure(message:"invalid mode")}
        let assets=URL(fileURLWithPath:args[1])
        let brt=try String(contentsOfFile:args[2],encoding:.utf8)
        let definitions:[LightweightPineWorker.Study]=[
            .init(id:"EMA",source:"//@version=6\nindicator(\"EMA\")\nplot(ta.ema(close,20))",inputJSON:nil,cacheable:true),
            .init(id:"MACD",source:"//@version=6\nindicator(\"MACD\")\n[m,s,h]=ta.macd(close,12,26,9)\nplot(m)\nplot(s)\nplot(h)",inputJSON:nil,cacheable:true),
            .init(id:"ROC",source:"//@version=6\nindicator(\"ROC\")\nplot(ta.roc(close,12))",inputJSON:nil,cacheable:true),
            .init(id:"BRT",source:brt,inputJSON:nil,cacheable:false)
        ]
        let info=PineSymbolInfo(mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:nil,
            timezone:"Asia/Shanghai",type:"futures",currency:"CNY",prefix:"SHFE",ticker:"rb",description:"rb")
        var bars=(0..<count).map { i -> PineRuntimeBar in
            let price=100+sin(Double(i)/3)
            let time:Int64=1700000000000+Int64(i)*60000
            return .init(open:price,high:price+2,low:price-2,close:price,volume:Double(i),openTime:time,closeTime:time+60000)
        }
        let old=mode=="old" ? PineFormulaRuntime(assetDirectory:assets):nil
        let single=mode != "old" ? LightweightPineWorker(assetDirectory:assets):nil
        let second=mode=="dual" ? LightweightPineWorker(assetDirectory:assets):nil
        let epoch=UUID()
        var elapsed:[Double]=[],first:[Double]=[]
        func ms(_ start:Double)->Double {(ProcessInfo.processInfo.systemUptime-start)*1000}
        func percentile(_ values:[Double],_ p:Double)->Double {
            let ordered=values.sorted()
            return ordered[max(0,min(ordered.count-1,Int(ceil(Double(ordered.count)*p))-1))]
        }
        for revision in 0...rounds {
            if revision>0 {
                let b=bars.removeLast()
                bars.append(.init(open:b.open,high:b.high,low:b.low,close:b.open+Double(revision%19)/10,
                    volume:b.volume+Double(revision),openTime:b.openTime,closeTime:b.closeTime))
            }
            let start=ProcessInfo.processInfo.systemUptime
            let request=PineRuntimeRequest(source:definitions[0].source,symbol:"SHFE:rb",timeframe:"1",bars:bars,symbolInfo:info)
            let market=LightweightPineWorker.Market(request,epoch:epoch,revision:UInt64(revision))
            var firstTime:Double?
            if let old {
                for study in definitions {
                    let frame=try await old.evaluate(.init(source:study.source,symbol:request.symbol,timeframe:request.timeframe,bars:bars,inputJSON:study.inputJSON,symbolInfo:info))
                    guard !frame.entries.isEmpty else{throw PineRuntimeFailure(message:"empty old "+study.id)}
                    // Old adapter returned the entire batch, not individual studies.
                }
                firstTime=ms(start)
            } else if let single {
                if let second {
                    async let slow=second.evaluate(market,studies:[definitions[3]])
                    for try await value in single.stream(market,studies:Array(definitions.prefix(3))) {
                        guard value.error==nil,let frame=value.frame,!frame.entries.isEmpty else {
                            throw PineRuntimeFailure(message:value.error ?? "empty fast study")
                        }
                        if firstTime==nil {firstTime=ms(start)}
                    }
                    let outputs=try await slow
                    guard outputs.count==1,outputs[0].error==nil,let frame=outputs[0].frame,!frame.entries.isEmpty else {
                        throw PineRuntimeFailure(message:outputs.first?.error ?? "empty slow study")
                    }
                } else {
                    var completed=0
                    for try await value in single.stream(market,studies:definitions) {
                        guard value.error==nil,let frame=value.frame,!frame.entries.isEmpty else {
                            throw PineRuntimeFailure(message:value.error ?? "empty study")
                        }
                        if firstTime==nil {firstTime=ms(start)}
                        completed+=1
                    }
                    guard completed==definitions.count else{throw PineRuntimeFailure(message:"incomplete batch")}
                }
            }
            let total=ms(start), initial=firstTime ?? total
            print("LW_BENCH_SAMPLE mode=\(mode) bars=\(count) revision=\(revision) first_ms=\(initial) total_ms=\(total)")
            if revision>0 {elapsed.append(total);first.append(initial)}
        }
        print("LW_BENCH_SUMMARY mode=\(mode) bars=\(count) samples=\(rounds) first_p50_ms=\(percentile(first,0.5)) first_p95_ms=\(percentile(first,0.95)) total_p50_ms=\(percentile(elapsed,0.5)) total_p95_ms=\(percentile(elapsed,0.95))")
    }
}
