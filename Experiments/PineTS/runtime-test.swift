import Foundation

@main struct NativeRuntimeTest {
    static func require(_ ok:Bool,_ message:String) throws {
        if !ok {throw PineRuntimeFailure(message:message)}
    }
    static func main() async throws {
        let args=CommandLine.arguments
        let runtime=PineFormulaRuntime(assetDirectory:URL(fileURLWithPath:args[1]))
        let bars=(0..<1200).map { i -> PineRuntimeBar in
            let c=(100+0.025*Double(i)+8*sin(Double(i)*0.23)+2*sin(Double(i)*0.61))*100
            let close=c.rounded()/100
            let open=((close+0.4*cos(Double(i)))*100).rounded()/100
            let t:Int64=1700000000000+Int64(i)*1800000
            return .init(open:open,high:close+1,low:close-1,close:close,volume:100+Double(i),openTime:t,closeTime:t+1800000)
        }
        let info=PineSymbolInfo(mintick:0.01,minmove:1,pricescale:100,pointvalue:1,mincontract:1,timezone:"Asia/Shanghai",type:"futures",currency:"CNY",prefix:"QIHUI",ticker:"TEST",description:"Synthetic test only")
        func request(_ source:String)->PineRuntimeRequest {
            .init(source:source,symbol:"QIHUI:TEST",timeframe:"30",bars:bars,symbolInfo:info)
        }
        let first=try await runtime.evaluate(request("//@version=6\nindicator(\"Test\")\nplot(close,\"Close\")\nplot(syminfo.mintick,\"Tick\")"))
        try require(first.entry("Close")?.points.count==1200,"Missing close data")
        try require(first.entry("Tick")?.points.last?.value.number==0.01,"Incorrect symbol metadata")
        let fixture=try String(contentsOfFile:args[2],encoding:.utf8)
        let start=Date()
        let output=try await runtime.evaluate(request(fixture))
        try require(output.entry("Band Center")?.points.filter{$0.value.number != nil}.count==1188,"Missing BRT basis")
        try require(output.entry("Trend Candles")?.style=="candle","Missing candles")
        try require(output.entry("Bullish Outer Gradient")?.options["gradient"]?.bool==true,"Missing gradient")
        try require(output.entries.first{$0.id=="__labels__"}?.points.first?.value.items?.isEmpty==false,"Missing labels")
        print("BRT Swift production runtime: \(Date().timeIntervalSince(start)*1000)ms")
        let scheduler=await PineIndicatorScheduler(runtime:runtime,minimumInterval:0)
        let keyA=PineIndicatorScheduler.Key(symbol:"A",period:30,formulaRevision:"1")
        let keyB=PineIndicatorScheduler.Key(symbol:"B",period:30,formulaRevision:"1")
        let simple=request("//@version=6\nindicator(\"Test\")\nplot(close,\"Close\")")
        await withCheckedContinuation { (continuation:CheckedContinuation<Void,Never>) in
            Task { @MainActor in
                scheduler.submit(key:keyA,request:simple){_ in fatalError("stale A published")}
                scheduler.invalidate()
                scheduler.submit(key:keyB,request:simple){_ in fatalError("superseded pending B published")}
                scheduler.submit(key:keyB,request:simple){result in
                    precondition((try? result.get().entry("Close")) != nil)
                    continuation.resume()
                }
            }
        }
        print("Pine production runtime and latest-only scheduler passed")
    }
}
