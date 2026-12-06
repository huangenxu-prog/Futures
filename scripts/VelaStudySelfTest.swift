import Foundation

@main
struct VelaStudySelfTest {
    static func main() throws {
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
        // Simulate an upgrade from a version with the retired intraday kind.
        let oldData=Data(#"{"enabled":["macd","intraday"],"toolbarKinds":["opi","macd","intraday"],"macdFast":10}"#.utf8)
        let upgraded=try JSONDecoder().decode(ChartDisplaySettings.self,from:oldData)
        precondition(upgraded.enabled==[.macd] && upgraded.toolbarKinds==[.opi,.macd] && upgraded.macdFast==10)
        precondition(upgraded.macdColors.isEmpty && upgraded.macdPineColor(.diff)=="color.white")
        var colors=upgraded
        colors.macdColors=["diff":"12AB34","dea":"ABCDEF","positive":"BBAA11","negative":"1122CC"]
        let colorRoundTrip=try JSONDecoder().decode(ChartDisplaySettings.self,from:JSONEncoder().encode(colors))
        precondition(colorRoundTrip.macdColors==colors.macdColors)
        let suite="qihui.vela.theme.test."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite)}
        let themePairs=[("dark","FF5B5B","23C6C8"),("light","EA5458","0F9363"),("wenhua","FF0000","00FCFC")]
        for (mode,up,down) in themePairs {
            var themed=upgraded
            themed.enabled=[.macd,.volume];themed.toolbarKinds=themed.enabled
            let studies=themed.velaStudies(for:mode,defaults:defaults)
            precondition(studies.first{$0.id=="macd"}!.source.contains("h>=0?#"+up+"FF:#"+down+"FF"))
            precondition(studies.first{$0.id=="volume"}!.source.contains("close>=open?#"+up+"FF:#"+down+"FF"))
        }
        ThemeAppearancePreferences.set(0xABCDEF,role:.candleDown,mode:"wenhua",defaults:defaults)
        precondition(upgraded.velaStudies(for:"wenhua",defaults:defaults).first{$0.id=="macd"}!.source.contains("#ABCDEFFF"))
        precondition(colorRoundTrip.velaStudies(for:"wenhua",defaults:defaults).first{$0.id=="macd"}!.source.contains("h>=0?#BBAA11FF:#1122CCFF"))
        precondition(upgraded.themedMACDColor(.diff,mode:"light").pineLiteral=="#303030FF")
        precondition(upgraded.themedMACDColor(.dea,mode:"light").pineLiteral=="#F97503FF")
        let macd=colorRoundTrip.velaStudies.first{$0.id=="macd"}!.source
        precondition(macd.contains("color=#12AB34FF") && macd.contains("color=#ABCDEFFF"))
        precondition(macd.contains("h>=0?#BBAA11FF:#1122CCFF") && macd.contains("ta.macd(close,10,26,9)"))
        colors.macdColors["diff"]="invalid"
        precondition(colors.macdPineColor(.diff)=="color.white")
        precondition(ChartIndicatorKind(rawValue:"intraday")==nil)
        precondition(!ChartDisplaySettings.subKinds.map(\.rawValue).contains("intraday"))
        let cleanedData=try JSONEncoder().encode(upgraded)
        precondition(!String(decoding:cleanedData,as:UTF8.self).contains("intraday"))
        // New native indicators are opt-in and never replace existing formulas.
        let newKinds:Set<ChartIndicatorKind>=[.pivotPoints,.vpvr,.adx,.roc]
        precondition(upgraded.enabled.isDisjoint(with:newKinds))
        precondition(upgraded.toolbarKinds.isDisjoint(with:newKinds))
        precondition(ChartDisplaySettings().enabled.isDisjoint(with:newKinds))
        var nativeSettings=upgraded
        nativeSettings.enabled=newKinds;nativeSettings.toolbarKinds=newKinds
        nativeSettings.activeAverages=[];nativeSettings.toolbarAverages=[]
        nativeSettings.vpvrRows=32;nativeSettings.rocPeriod=9
        nativeSettings.nativeIndicatorColors=["adx.adxColor":"12AB34"]
        let nativeRoundTrip=try JSONDecoder().decode(ChartDisplaySettings.self,from:JSONEncoder().encode(nativeSettings))
        precondition(nativeRoundTrip.vpvrRows==32 && nativeRoundTrip.rocPeriod==9)
        let additions=nativeRoundTrip.velaStudies
        let types=["pivotPoints":"qihui.pivot","vpvr":"vpvr","adx":"average-directional-index","roc":"rate-of-change"]
        for (id,type) in types {
            let study=additions.first{$0.id==id}!
            precondition(study.nativeType==type && study.source.isEmpty)
            precondition(study.placement==(["adx","roc"].contains(id) ? "pane":"overlay"))
            precondition(study.inputJSON != nil)
        }
        // Retire only the built-in enum key. A user's identically named Pine
        // formula keeps its UUID, source, parameters, placement and visibility.
        var custom=FormulaDefinition()
        custom.name="SuperTrend";custom.pine=true;custom.enabled=true
        custom.source="//@version=6\nindicator(\"SuperTrend\",overlay=true)\n[st,dir]=ta.supertrend(3,10)\nplot(st)"
        custom.selectPlacement(.overlay)
        var former=nativeSettings
        former.formulas=[custom];former.toolbarFormulas=[custom.id]
        var saved=try JSONSerialization.jsonObject(with:JSONEncoder().encode(former)) as! [String:Any]
        saved["enabled"]=(saved["enabled"] as! [String])+["superTrend"]
        saved["toolbarKinds"]=(saved["toolbarKinds"] as! [String])+["superTrend"]
        saved["superTrendPeriod"]=17;saved["superTrendFactor"]=2.5
        saved["nativeIndicatorColors"]=["supertrend.upColor":"12AB34","adx.adxColor":"ABCDEF"]
        let retired=try JSONDecoder().decode(ChartDisplaySettings.self,from:JSONSerialization.data(withJSONObject:saved))
        precondition(ChartIndicatorKind(rawValue:"superTrend")==nil)
        precondition(retired.enabled==former.enabled && retired.toolbarKinds==former.toolbarKinds)
        precondition(retired.formulas==[custom] && retired.toolbarFormulas==[custom.id])
        precondition(retired.nativeIndicatorColors==["adx.adxColor":"ABCDEF"])
        let preserved=retired.velaStudies.first{$0.id==custom.id.uuidString}
        precondition(preserved?.source==custom.source && preserved?.nativeType==nil)
        precondition(!retired.velaStudies.contains{$0.nativeType=="supertrend"})
        let resaved=try JSONDecoder().decode(ChartDisplaySettings.self,from:JSONEncoder().encode(retired))
        precondition(resaved.formulas==[custom] && resaved.toolbarFormulas==[custom.id])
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
        let studies=migrated.velaStudies
        precondition(studies.contains{$0.id==pine.id.uuidString && $0.source==pine.source})
        precondition(!studies.contains{$0.id==legacy.id.uuidString})
        precondition(studies.contains{$0.id=="macd" && $0.placement=="pane"})
        precondition(studies.contains{$0.id=="sar" && $0.placement=="overlay"})
        precondition(studies.contains{$0.id=="opi" && $0.placement=="pane" && $0.nativeType=="qihui.opi" && $0.source.isEmpty})
        var averages=migrated
        averages.enabled=[];averages.toolbarKinds=[]
        averages.activeAverages=[.ema];averages.toolbarAverages=[.ema]
        let lines=averages.velaStudies.filter{$0.id.hasPrefix("ma.")}
        precondition(!lines.isEmpty && lines.allSatisfy{$0.source.contains("ta.ema(") && $0.source.contains("color=#") && !$0.source.contains("rgba(")})
        let row=averages.additionalAverages.first{$0.type == .ema}!
        let key=row.id.uuidString
        averages.averageColors[key]="F1C400"
        averages.averageWidths[key]=2.5
        averages.averageLineTypes[key]="dash"
        let styled=averages.velaStudies.first{$0.id=="ma."+key}!
        precondition(styled.source.contains("color=#F1C400FF"))
        precondition(styled.source.contains("linewidth=2.50"))
        precondition(styled.source.contains("linestyle=plot.linestyle_dashed"))
        averages.averageLineTypes[key]="dot"
        precondition(averages.velaStudies.first{$0.id=="ma."+key}!.source.contains("linestyle=plot.linestyle_dotted"))
        averages.averageLineTypes[key]="solid"
        precondition(averages.velaStudies.first{$0.id=="ma."+key}!.source.contains("linestyle=plot.linestyle_solid"))
        let kdj=studies.first{$0.id=="kdj"}!.source
        precondition(kdj.contains("bar_index<8?na") && kdj.contains("d:=na(k)?na:"))
        precondition(FormulaLineColor(hex:"FF0000")?.pineLiteral=="#FF0000FF")
        // Export the actual app-generated source, never a duplicate fixture.
        if CommandLine.arguments.count==2 {
            var probe=ChartDisplaySettings()
            probe.enabled=[.macd,.boll,.kdj,.rsi,.atr,.sar,.volume,.pivotPoints,.vpvr,.adx,.roc]
            probe.toolbarKinds=probe.enabled
            probe.activeAverages=[.sma,.ema,.wma,.hma]
            probe.toolbarAverages=probe.activeAverages
            probe.additionalAverages=[.init(type:.sma,period:20),.init(type:.ema,period:20),
                .init(type:.wma,period:20),.init(type:.hma,period:20)]
            let ema=probe.additionalAverages[1].id.uuidString
            probe.averageColors[ema]="F1C400";probe.averageWidths[ema]=2.5;probe.averageLineTypes[ema]="dash"
            try JSONEncoder().encode(probe.velaStudies).write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
        }
        print("Vela study source, native placement and Pine-only preference migration passed")
    }
}
