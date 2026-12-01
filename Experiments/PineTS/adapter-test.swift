import Foundation
@main struct AdapterTest {
    static func main() async throws {
        let args=CommandLine.arguments
        let runtime=PineFormulaRuntime(assetDirectory:URL(fileURLWithPath:args[1]))
        let bars=(0..<1200).map{i -> PineRuntimeBar in
            let c=(100+0.025*Double(i)+8*sin(Double(i)*0.23)+2*sin(Double(i)*0.61))*100
            let close=c.rounded()/100,open=((close+0.4*cos(Double(i)))*100).rounded()/100
            let t:Int64=1700000000000+Int64(i)*1800000
            return .init(open:open,high:close+1,low:close-1,close:close,volume:100+Double(i),openTime:t,closeTime:t+1800000)
        }
        let source=try String(contentsOfFile:args[2],encoding:.utf8)
        let info=PineSymbolInfo(mintick:0.01,minmove:1,pricescale:100,pointvalue:1,mincontract:1,timezone:"Asia/Shanghai",type:"futures",currency:"CNY",prefix:"QIHUI",ticker:"TEST",description:"Synthetic")
        let frame=try await runtime.evaluate(.init(source:source,symbol:"QIHUI:TEST",timeframe:"30",bars:bars,symbolInfo:info))
        let axis=Dictionary(uniqueKeysWithValues:bars.map{($0.openTime,Date(timeIntervalSince1970:Double($0.openTime)/1000))})
        let output=PineTradingChartAdapter.output(frame:frame,bars:bars,axis:axis)
        precondition(output.paintedCandles.count==1200,"Missing native candles")
        precondition(output.gradientStrips.count>1000,"Missing native gradient geometry")
        precondition(output.badges.contains{$0.text=="𝓤𝓹" && $0.background != nil},"Missing up badge")
        precondition(output.badges.contains{$0.text=="𝓓𝓸𝔀𝓷" && $0.background != nil},"Missing down badge")
        precondition(output.badges.contains{$0.text=="×"},"Missing target markers")
        precondition(!output.segmentSeries.isEmpty,"Missing native dynamic line segments")
        precondition(!output.isEmpty)
        print("Native TradingChart geometry: candles=\(output.paintedCandles.count) gradients=\(output.gradientStrips.count) badges=\(output.badges.count) segments=\(output.segmentSeries.count) status=\(output.statusText ?? "none")")
    }
}
