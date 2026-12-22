import Foundation

@main
struct VelaStudySelfTest {
    static func main() throws {
        var settings=ChartDisplaySettings()
        settings.activeAverages=[]
        settings.enabled=[.atr,.sar,.macd]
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
        let oldData=Data(#"{"enabled":["macd","intraday"],"toolbarKinds":["macd","intraday"],"macdFast":10}"#.utf8)
        let upgraded=try JSONDecoder().decode(ChartDisplaySettings.self,from:oldData)
        precondition(upgraded.paneResizeEnabled)
        var locked = upgraded
        locked.paneResizeEnabled = false
        let lockedRoundTrip = try JSONDecoder().decode(ChartDisplaySettings.self,from:JSONEncoder().encode(locked))
        precondition(!lockedRoundTrip.paneResizeEnabled)
        precondition(upgraded.enabled==[.macd] && upgraded.toolbarKinds==[.macd] && upgraded.macdFast==10)
        precondition(upgraded.macdColors.isEmpty && upgraded.macdPineColor(.diff)=="color.white")
        var colors=upgraded
        colors.macdColors=["diff":"12AB34","dea":"ABCDEF","positive":"BBAA11","negative":"1122CC"]
        let colorRoundTrip=try JSONDecoder().decode(ChartDisplaySettings.self,from:JSONEncoder().encode(colors))
        precondition(colorRoundTrip.macdColors==colors.macdColors)
        let suite="qihui.vela.theme.test."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite)}
        func inputs(_ s:VelaStudy)->[String:Any] {
            (try! JSONSerialization.jsonObject(with:Data(s.inputJSON!.utf8))) as! [String:Any]
        }
        let themePairs=[("dark","FF5B5B","23C6C8"),("light","EA5458","0F9363"),("wenhua","FF0000","00FCFC")]
        for (mode,up,down) in themePairs {
            var themed=upgraded
            themed.enabled=[.macd,.volume];themed.toolbarKinds=themed.enabled
            let studies=themed.velaStudies(for:mode,defaults:defaults)
            let macd=studies.first{$0.id=="macd"}!,vol=studies.first{$0.id=="volume"}!
            precondition(macd.nativeType=="macd" && macd.source.isEmpty)
            precondition(inputs(macd)["growAboveColor"] as? String == "#"+up)
            precondition(inputs(macd)["growBelowColor"] as? String == "#"+down)
            precondition(vol.nativeType=="volume" && vol.placement=="overlay")
            precondition(inputs(vol)["upColor"] as? String == "#"+up)
        }
        let macd=inputs(colorRoundTrip.velaStudies.first{$0.id=="macd"}!)
        precondition(macd["color"] as? String == "#12AB34" && macd["signalColor"] as? String == "#ABCDEF")
        precondition(macd["fastLength"] as? Int == 10)
        precondition(macd["growAboveColor"] as? String == "#BBAA11" && macd["growBelowColor"] as? String == "#1122CC")
        colors.macdColors["diff"]="invalid"
        precondition(colors.macdPineColor(.diff)=="color.white")
        precondition(ChartIndicatorKind(rawValue:"intraday")==nil)
        precondition(!ChartDisplaySettings.subKinds.map(\.rawValue).contains("intraday"))
        // Selected indicators rotate independently of the user's enabled pool.
        let cyclePool = [
            VelaStudy(id:"brt",title:"BRT",source:"",placement:"overlay"),
            VelaStudy(id:"st",title:"ST",source:"",placement:"overlay"),
            VelaStudy(id:"macd",title:"MACD",source:"",placement:"pane"),
            VelaStudy(id:"sqz",title:"SQZMOM",source:"",placement:"pane"),
            VelaStudy(id:"tsi",title:"TSI",source:"",placement:"pane")
        ]
        var cycle = upgraded
        precondition(cycle.cycleVisibleStudies(cyclePool).map(\.id) == ["brt","macd","sqz"])
        cycle.cycleStudy(in:cyclePool,currentID:"brt")
        precondition(cycle.cycleVisibleStudies(cyclePool).map(\.id) == ["st","macd","sqz"])
        cycle.cycleStudy(in:cyclePool,currentID:"macd")
        precondition(cycle.cycleVisibleStudies(cyclePool).map(\.id) == ["st","tsi","sqz"])
        cycle.cycleStudy(in:cyclePool,currentID:"sqz")
        precondition(cycle.cycleVisibleStudies(cyclePool).map(\.id) == ["st","tsi","macd"])
        // Only two enabled substudies: cycling either is a no-op, not a duplicate.
        let onlyTwo = cyclePool.filter{$0.id != "sqz"}
        let twoBefore = cycle.cycleVisibleStudies(onlyTwo)
        cycle.cycleStudy(in:onlyTwo,currentID:"tsi")
        precondition(cycle.cycleVisibleStudies(onlyTwo)==twoBefore)
        cycle.cycleStudy(in:onlyTwo,currentID:"macd")
        precondition(cycle.cycleVisibleStudies(onlyTwo)==twoBefore)
        cycle.cyclePaneCount=1
        precondition(cycle.cycleVisibleStudies(cyclePool).map(\.id) == ["st","tsi"])
        cycle.cycleStudy(in:cyclePool,currentID:"tsi")
        precondition(cycle.cycleVisibleStudies(cyclePool).map(\.id) == ["st","macd"])
        let savedCycle=try JSONDecoder().decode(ChartDisplaySettings.self,from:JSONEncoder().encode(cycle))
        precondition(savedCycle.cycleVisibleStudies(cyclePool)==cycle.cycleVisibleStudies(cyclePool))
        precondition(savedCycle.enabled==upgraded.enabled)
        precondition(savedCycle.cycleVisibleStudies(cyclePool.filter{$0.id != "macd"}).map(\.id)==["st","sqz"])
        let vol = VelaStudy(id:"volume",title:"VOL",source:"",placement:"overlay",nativeType:"volume")
        let withVolume = cyclePool + [vol]
        cycle.cycleMainStudy="brt"
        cycle.cycleStudy(in:withVolume,currentID:"brt")
        precondition(cycle.cycleVisibleStudies(withVolume).map(\.id)==["st","volume","macd"])
        cycle.cycleStudy(in:withVolume,currentID:"st")
        precondition(cycle.cycleVisibleStudies(withVolume).map(\.id)==["brt","volume","macd"])
        cycle.cycleStudy(in:withVolume,currentID:"volume")
        precondition(cycle.cycleVisibleStudies(withVolume).map(\.id)==["brt","volume","macd"])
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
        let types=["pivotPoints":"pivot-points","vpvr":"vpvr","adx":"average-directional-index","roc":"rate-of-change"]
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
        precondition(!ChartIndicatorKind.available.contains(.opi) && !ChartIndicatorKind.available.contains(.kdj))
        var averages=migrated
        averages.enabled=[];averages.toolbarKinds=[]
        averages.activeAverages=[.ema];averages.toolbarAverages=[.ema]
        let lines=averages.velaStudies.filter{$0.id.hasPrefix("ma.")}
        precondition(!lines.isEmpty && lines.allSatisfy{$0.nativeType=="moving-average" && $0.source.isEmpty && inputs($0)["maType"] as? String == "EMA"})
        let row=averages.additionalAverages.first{$0.type == .ema}!
        averages.averageColors[row.id.uuidString]="F1C400"
        precondition(inputs(averages.velaStudies.first{$0.id=="ma."+row.id.uuidString}!)["color"] as? String == "#F1C400")
        let key=row.id.uuidString
        precondition(inputs(averages.velaStudies.first{$0.id=="ma."+key}!)["lineWidth"] as? Double == 1)
        averages.averageWidths[key]=2.5
        averages.averageLineTypes[key]="dash"
        let styled=inputs(averages.velaStudies.first{$0.id=="ma."+key}!)
        precondition(styled["lineWidth"] as? Double == 2.5 && styled["lineStyle"] as? String == "dashed")
        var retiredBuiltins=settings
        retiredBuiltins.enabled.formUnion([.kdj,.opi])
        retiredBuiltins.toolbarKinds.formUnion([.kdj,.opi])
        retiredBuiltins.additionalAverages.append(.init(type:.dma,period:20))
        retiredBuiltins.activeAverages.insert(.dma);retiredBuiltins.toolbarAverages.insert(.dma)
        let clean=retiredBuiltins.withoutLegacyFormulas()
        precondition(!clean.enabled.contains(.kdj) && !clean.toolbarKinds.contains(.opi))
        precondition(!clean.additionalAverages.contains{$0.type == .dma})
        precondition(clean.formulas==[pine])
        precondition(FormulaLineColor(hex:"FF0000")?.pineLiteral=="#FF0000FF")
        // Export the actual app-generated source, never a duplicate fixture.
        if CommandLine.arguments.count==2 {
            var probe=ChartDisplaySettings()
            probe.enabled=[.macd,.boll,.rsi,.atr,.sar,.volume,.pivotPoints,.vpvr,.adx,.roc]
            probe.toolbarKinds=probe.enabled
            probe.activeAverages=[.sma,.ema,.wma,.hma]
            probe.toolbarAverages=probe.activeAverages
            probe.additionalAverages=[.init(type:.sma,period:20),.init(type:.ema,period:20),
                .init(type:.wma,period:20),.init(type:.hma,period:20)]
            let ema=probe.additionalAverages[1].id.uuidString
            probe.averageColors[ema]="F1C400";probe.averageWidths[ema]=2.5;probe.averageLineTypes[ema]="dash"
            precondition(probe.velaStudies.allSatisfy{$0.nativeType != nil && $0.source.isEmpty})
            try JSONEncoder().encode(probe.velaStudies).write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
        }
        print("Vela study source, native placement and Pine-only preference migration passed")
    }
}
