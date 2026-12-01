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
        var legacy=FormulaDefinition()
        legacy.name="Old Lua";legacy.enabled=true;legacy.source="not a runnable Pine indicator"
        var pine=FormulaDefinition()
        pine.name="Pine";pine.pine=true;pine.enabled=true
        pine.source="//@version=6\nindicator(\"Pine\")\nplot(close)"
        settings.formulas=[legacy,pine];settings.toolbarFormulas=[legacy.id,pine.id]
        let migrated=settings.withoutLegacyFormulas()
        precondition(migrated.formulas==[pine] && migrated.toolbarFormulas==[pine.id])
        precondition(migrated.enabled==settings.enabled && migrated.toolbarKinds==settings.toolbarKinds)
        precondition(migrated.additionalAverages==settings.additionalAverages)
        let encodedPreferences=try JSONEncoder().encode(settings)
        let decoded=try JSONDecoder().decode(ChartDisplaySettings.self,from:encodedPreferences)
        precondition(decoded.withoutLegacyFormulas()==migrated)
        // Older records have no explicit placement; preserve their overlay flag.
        precondition(pine.resolvedPlacement == .overlay)
        var placement=pine
        for mode in FormulaDisplayPlacement.allCases {
            placement.selectPlacement(mode)
            let saved=try JSONEncoder().encode(placement)
            let restored=try JSONDecoder().decode(FormulaDefinition.self,from:saved)
            precondition(restored.resolvedPlacement==mode && restored.overlay==mode.isOverlay)
            precondition(restored.resolvedPlacement.participatesInAutoscale == (mode != .attached))
        }
        let result=KLineIndicatorData.calculate(bars,settings:settings,colors:["#aaaaaa"],up:"#ff0000",down:"#00ff00",neutral:"#ffffff")
        precondition(result.errors.isEmpty,result.errors.joined(separator:"; "))
        precondition(!result.indicators.contains{$0.id.hasPrefix("formula:")})
        // Pine plots belong only to the asynchronous native Pine runtime.
        // Legacy built-in numerical coverage remains in this test.
        var averages=migrated
        averages.enabled=[.emaSlow];averages.toolbarKinds=[.emaSlow]
        averages.emaSlow=50
        let values=KLineIndicatorData.calculate(bars,settings:averages,colors:["#aaaaaa"],up:"#ff0000",down:"#00ff00",neutral:"#ffffff")
        let ema=values.indicators.first{$0.id=="average:"+ChartIndicatorKind.emaSlow.rawValue}!.figures[0]
        precondition(ema.points.first?.time==bars[49].time && abs(ema.points.first!.value-25.5)<1e-8)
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
        print("Native built-in output, Pine-only formula migration, exchange timestamps, warm-up, OI and settings passed")
    }
}
