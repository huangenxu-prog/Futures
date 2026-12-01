import Foundation
@main struct AdapterTest {
    static func main() async throws {
        let args=CommandLine.arguments
        let runtime=PineFormulaRuntime(assetDirectory:URL(fileURLWithPath:args[1]))
        let bars=(0..<1200).map{i -> PineRuntimeBar in
            let c=(3200+0.025*Double(i)+8*sin(Double(i)*0.23)+2*sin(Double(i)*0.61))*100
            let close=c.rounded()/100,open=((close+0.4*cos(Double(i)))*100).rounded()/100
            let t:Int64=1700000000000+Int64(i)*1800000
            return .init(open:open,high:close+1,low:close-1,close:close,volume:100+Double(i),openTime:t,closeTime:t+1800000)
        }
        let source=try String(contentsOfFile:args[2],encoding:.utf8)
        let info=PineSymbolInfo(mintick:0.01,minmove:1,pricescale:100,pointvalue:1,mincontract:1,timezone:"Asia/Shanghai",type:"futures",currency:"CNY",prefix:"QIHUI",ticker:"TEST",description:"Synthetic")
        let frame=try await runtime.evaluate(.init(source:source,symbol:"QIHUI:TEST",timeframe:"30",bars:bars,symbolInfo:info))
        let axis=Dictionary(uniqueKeysWithValues:bars.map{($0.openTime,Date(timeIntervalSince1970:Double($0.openTime)/1000))})
        let output=PineTradingChartAdapter.output(frame:frame,bars:bars,axis:axis)
        let marker=frame.entry("TP1")?.points.first{$0.value.number != nil}
        print("TP1 payload: \(String(describing:marker))")
        print("Native TradingChart counts: candles=\(output.paintedCandles.count), gradients=\(output.gradientStrips.count), badges=\(output.badges.count), text=\(Set(output.badges.map(\.text))), segments=\(output.segmentSeries.count)")
        var failures=[String]()
        func require(_ condition:Bool,_ reason:String){if !condition{failures.append(reason)}}
        require(output.paintedCandles.count==1200,"Missing native candles")
        require(output.gradientStrips.count>1000,"Missing native gradient geometry")
        require(output.badges.contains{$0.text=="𝓤𝓹" && $0.background != nil},"Missing up badge")
        require(output.badges.contains{$0.text=="𝓓𝓸𝔀𝓷" && $0.background != nil},"Missing down badge")
        require(output.badges.contains{$0.text=="×"},"Missing target markers")
        let expectedTargets = (1...5).flatMap { target in
            (frame.entry("TP" + String(target))?.points ?? []).compactMap { point -> String? in
                guard let price = point.value.number, let time = axis[point.timestampMS] else { return nil }
                return "\(time.timeIntervalSince1970)@\(price)"
            }
        }.sorted()
        let renderedTargets = output.badges.filter { $0.text == "×" }.map {
            "\($0.time.timeIntervalSince1970)@\($0.value)"
        }.sorted()
        require(renderedTargets == expectedTargets, "Target marker time or price mismatch")
        require(!output.segmentSeries.isEmpty,"Missing native dynamic line segments")
        require(!output.isEmpty,"Empty native output")
        // Device report IMG_3925: BRT data-window-only score/state polluted
        // CandleKit autoscaling at a market price around 3200.
        let nonPane=["Bayesian Trend Score","Structural Strength","Trend State","Targets Hit"]
        require(nonPane.allSatisfy { name in output.dataWindowValues.contains{$0.name==name} },"Missing data-window classification")
        require(!output.legendValues.contains{nonPane.contains($0.name)},"Non-pane values leaked into native plot scale")
        let visible=axis[bars[1100].openTime]!...axis[bars.last!.openTime]!
        let drawable=output.valueRange(in:visible)
        require((drawable?.lowerBound ?? 0)>2800 && (drawable?.upperBound ?? 0)<3600,"Visible price range contains non-price values")
        let pricePlots=output.legendValues.flatMap{$0.values}.filter{visible.contains($0.time)}.map(\.value)
        require(!pricePlots.isEmpty && pricePlots.allSatisfy{(2800...3600).contains($0)},"CandleKit price series contains non-price values")
        // The exact same drawable values must remain intact when K-line attached.
        // Even an explicitly visible oscillator cannot expand the price axis.
        let mixed=try await runtime.evaluate(.init(source:"//@version=6\nindicator(\"Mixed\", overlay=true)\nplot(close, \"Price\")\nplot(ta.rsi(close,14)-50, \"Oscillator\")",symbol:"QIHUI:TEST",timeframe:"30",bars:bars,symbolInfo:info))
        let overlay=PineTradingChartAdapter.output(frame:mixed,bars:bars,axis:axis)
        var attached=PineTradingChartAdapter.output(frame:mixed,bars:bars,axis:axis,participatesInAutoscale:false)
        require((overlay.valueRange(in:visible)?.lowerBound ?? 9999)<100,"Ordinary overlay should include oscillator in autoscale")
        require(attached.valueRange(in:visible)==nil,"K-line attached overlay must not expand scale")
        attached.participatesInAutoscale=true
        require(attached==overlay,"Attached mode must not alter actual plots or readout values")
        if !failures.isEmpty {throw PineRuntimeFailure(message:failures.joined(separator:"; "))}
        print("Native TradingChart geometry: candles=\(output.paintedCandles.count) gradients=\(output.gradientStrips.count) badges=\(output.badges.count) segments=\(output.segmentSeries.count) status=\(output.statusText ?? "none")")
    }
}
