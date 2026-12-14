import Foundation

@main struct LightweightSessionRuntimeTest {
    static func main() async throws {
        let directory=URL(fileURLWithPath:CommandLine.arguments[1])
        let worker=LightweightPineWorker(assetDirectory:directory)
        let old=PineFormulaRuntime(assetDirectory:directory)
        let info=PineSymbolInfo(mintick:1,minmove:1,pricescale:1,pointvalue:10,mincontract:nil,
            timezone:"Asia/Shanghai",type:"futures",currency:"CNY",prefix:"SHFE",ticker:"rb",description:"rb")
        var bars=(0..<1200).map { i -> PineRuntimeBar in
            let price=100+sin(Double(i)/3)
            let time:Int64=1700000000000+Int64(i)*60000
            return .init(open:price,high:price+2,low:price-2,close:price,volume:Double(i),openTime:time,closeTime:time+60000)
        }
        let studies:[LightweightPineWorker.Study]=[
            .init(id:"ema",source:"//@version=6\nindicator(\"EMA\")\nplot(ta.ema(close,20))",inputJSON:nil,cacheable:true),
            .init(id:"roc",source:"//@version=6\nindicator(\"ROC\")\nplot(ta.roc(close,12))",inputJSON:nil,cacheable:true)
        ]
        let epoch=UUID()
        var initialBytes:[String:Int]=[:]
        for revision in 0...3 {
            if revision>0 {
                let b=bars.removeLast()
                bars.append(.init(open:b.open,high:b.high,low:b.low,close:b.open+Double(revision)/10,
                    volume:b.volume,openTime:b.openTime,closeTime:b.closeTime))
            }
            let request=PineRuntimeRequest(source:studies[0].source,symbol:"SHFE:rb",timeframe:"1",bars:bars,symbolInfo:info)
            let market=LightweightPineWorker.Market(request,epoch:epoch,revision:UInt64(revision))
            let outputs=try await worker.evaluate(market,studies:studies)
            guard outputs.count==studies.count else {throw PineRuntimeFailure(message:"Missing study")}
            for (study,output) in zip(studies,outputs) {
                let independent=try await old.evaluate(.init(source:study.source,symbol:request.symbol,timeframe:request.timeframe,bars:bars,symbolInfo:info))
                guard output.error==nil,output.frame==independent,let bytes=output.wireBytes else {
                    throw PineRuntimeFailure(message:"Parity failed: "+study.id+" "+(output.error ?? "mismatch"))
                }
                if revision==0 {
                    guard !output.wireDelta else{throw PineRuntimeFailure(message:"Initial frame must be full")}
                    initialBytes[study.id]=bytes
                } else {
                    guard output.wireDelta,bytes<(initialBytes[study.id] ?? 0) else {
                        throw PineRuntimeFailure(message:"Native wire delta not effective: "+study.id)
                    }
                }
                print("LW_JSC_WIRE id=\(study.id) revision=\(revision) delta=\(output.wireDelta) bytes=\(bytes)")
            }
            let cached=try await worker.evaluate(market,studies:studies)
            guard zip(cached,outputs).allSatisfy({$0.0.frame==$0.1.frame && $0.0.error==nil}) else {
                throw PineRuntimeFailure(message:"Cache result mismatch")
            }
        }
        let request=PineRuntimeRequest(source:studies[0].source,symbol:"SHFE:rb",timeframe:"1",bars:bars,symbolInfo:info)
        let market=LightweightPineWorker.Market(request,epoch:epoch,revision:3)
        let bad=LightweightPineWorker.Study(id:"bad",source:"invalid",inputJSON:nil,cacheable:false)
        var received:[String]=[]
        for try await output in worker.stream(market,studies:[studies[0],bad,studies[1]]) {
            received.append(output.id)
            guard (output.id=="bad") == (output.error != nil) else {
                throw PineRuntimeFailure(message:"Study error isolation failed: "+output.id)
            }
        }
        guard received==["ema","bad","roc"] else {
            throw PineRuntimeFailure(message:"Study stream ordering failed")
        }
        let switched=LightweightPineWorker.Market(request,epoch:UUID(),revision:0)
        let fresh=try await worker.evaluate(switched,studies:studies)
        guard fresh.count==studies.count,fresh.allSatisfy({$0.error==nil && !$0.wireDelta}) else {
            throw PineRuntimeFailure(message:"Wire epoch isolation failed")
        }
        print("LIGHTWEIGHT_JSC_WIRE_RECONSTRUCTION_OK")
        print("LIGHTWEIGHT_JSC_STREAM_ISOLATION_OK")
        print("LIGHTWEIGHT_JSC_MULTI_SESSION_OK")
    }
}
