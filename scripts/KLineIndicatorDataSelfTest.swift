import Foundation

@main
struct KLineIndicatorDataSelfTest {
    static func main() throws {
        // Deliberately include a non-trading gap; the bridge must preserve
        // exact exchange timestamps and leave warm-up values absent.
        let bars=(1...120).map { i -> MarketBar in
            let x=Double(i)
            return MarketBar(time:1_790_000_000+Int64(i)*300+(i>60 ? 7200:0),
                open:x,high:x+1,low:x-1,close:x,preSettlement:nil,
                volume:Int64(i*10),openInterest:200+x,closeInterest:205+x)
        }
        var settings=ChartDisplaySettings()
        settings.activeAverages=[]
        settings.enabled=[.kdj,.atr,.sar,.opi,.macd]
        settings.toolbarKinds=settings.enabled
        var f=FormulaDefinition()
        f.name="Dual EMA"
        f.source="plot('LINE1',EMA(EMA(C,20),50),'yellow',3) plot('LINE2',EMA(C,50),'green',3) plot('OI',OI_CHANGE,'auto',2,'histogram')"
        f.enabled=true
        settings.formulas=[f];settings.toolbarFormulas=[f.id]
        let result=KLineIndicatorData.calculate(bars,settings:settings,colors:["#aaaaaa"],up:"#ff0000",down:"#00ff00",neutral:"#ffffff")
        precondition(result.errors.isEmpty,result.errors.joined(separator:"; "))
        let formula=result.indicators.first { $0.id=="formula:"+f.id.uuidString }!
        let a=formula.figures[0],b=formula.figures[1],oi=formula.figures[2]
        precondition(a.name=="LINE1" && a.width==3 && a.points.first?.time==bars[68].time)
        precondition(abs(a.points.first!.value-35)<1e-8)
        precondition(b.name=="LINE2" && b.points.first?.time==bars[49].time && abs(b.points.first!.value-25.5)<1e-8)
        precondition(oi.kind=="bar" && oi.points.count==bars.count && oi.points.allSatisfy{$0.value==5})
        precondition(result.indicators.first{$0.id=="opi"}!.figures[0].points.last!.value==325)
        precondition(result.indicators.first{$0.id=="sar"}!.figures[0].kind=="circle")
        for indicator in result.indicators {
            for figure in indicator.figures {
                let times=Set(bars.map(\.time))
                precondition(figure.points.allSatisfy{times.contains($0.time) && $0.value.isFinite})
            }
        }
        let native=KLineIndicatorData.native(settings)
        precondition(native.map(\.name)==["MACD"])
        precondition(native[0].params==[12,26,9])
        let encoded=try JSONEncoder().encode(result.indicators)
        precondition(!encoded.isEmpty)
        print("KLineChart independent Lua/TA-Lib output, exchange timestamps, styles, warm-up, OI and native settings passed")
    }
}
