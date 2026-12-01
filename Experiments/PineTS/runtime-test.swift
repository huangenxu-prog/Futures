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
        let parameterSource="""
        //@version=6
        indicator("Parameter test")
        n=input.int(10,"周期")
        k=input.float(1.5,"倍数")
        enabled=input.bool(true,"显示")
        plot(enabled ? n*k : 0,"Parameter output")
        """
        var parameterRequest=request(parameterSource)
        let defaults=try await runtime.evaluate(parameterRequest)
        let inputs=defaults.metadata?.inputs ?? []
        try require(inputs.count==3,"Missing Pine input metadata")
        try require(inputs.map(\.name)==["周期","倍数","显示"],"Wrong Pine input names")
        try require(defaults.entry("Parameter output")?.points.last?.value.number==15,"Wrong default inputs")
        let overrides:[String:Any]=[inputs[0].id:20,inputs[1].id:2.5,inputs[2].id:true]
        parameterRequest.inputJSON=String(decoding:try JSONSerialization.data(withJSONObject:overrides),as:UTF8.self)
        let changed=try await runtime.evaluate(parameterRequest)
        try require(changed.entry("Parameter output")?.points.last?.value.number==50,"Input overrides did not apply")
        let off:[String:Any]=[inputs[0].id:20,inputs[1].id:2.5,inputs[2].id:false]
        parameterRequest.inputJSON=String(decoding:try JSONSerialization.data(withJSONObject:off),as:UTF8.self)
        let disabled=try await runtime.evaluate(parameterRequest)
        try require(disabled.entry("Parameter output")?.points.last?.value.number==0,"Boolean override did not apply")
        parameterRequest.inputJSON=nil
        let restored=try await runtime.evaluate(parameterRequest)
        try require(restored.entry("Parameter output")?.points.last?.value.number==15,"Reset to defaults failed")
        print("PINE_INPUT_PARAMETER_ROUNDTRIP_OK")
        let fixture=try String(contentsOfFile:args[2],encoding:.utf8)
        let start=Date()
        let output=try await runtime.evaluate(request(fixture))
        try require(output.entry("Band Center")?.points.filter{$0.value.number != nil}.count==1188,"Missing BRT basis")
        try require(output.entry("Trend Candles")?.style=="candle","Missing candles")
        try require(output.entry("Bullish Outer Gradient")?.options["gradient"]?.bool==true,"Missing gradient")
        try require(output.entries.first{$0.id=="__labels__"}?.points.first?.value.items?.isEmpty==false,"Missing labels")
        print("BRT Swift production runtime: \(Date().timeIntervalSince(start)*1000)ms")
        let simple=request("//@version=6\nindicator(\"Test\")\nplot(close,\"Close\")")
        let repeated=try await runtime.evaluate(simple)
        let reused=try await runtime.evaluate(simple)
        try require(repeated.entry("Close")?.points.count==1200,"Missing repeated runtime data")
        try require(reused.entry("Close")?.points.last?.value.number==bars.last?.close,"Incorrect reused runtime data")
        print("Pine production runtime and repeated execution passed")
    }
}
