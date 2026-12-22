import Foundation

/// Transport models only; Vela and the official Pine addon own chart calculations.
struct VelaStudy: Codable, Equatable {
    var id:String
    var title:String
    var source:String
    var placement:String
    var inputJSON:String? = nil
    var nativeType:String? = nil
}
extension ChartDisplaySettings {
    // Use the same effective candle colors for default histogram/volume colors.
    // Explicit MACD and average color overrides always win.
    func themedMACDColor(_ role:MACDColorRole,mode:String,defaults:UserDefaults = .standard)->FormulaLineColor {
        if let custom=macdColors[role.rawValue].flatMap(FormulaLineColor.init(hex:)) { return custom }
        switch role {
        case .positive,.negative:
            let candle:ThemeAppearancePreferences.Role = role == .positive ? .candleUp : .candleDown
            return FormulaLineColor(hex:String(format:"%06X",ThemeAppearancePreferences.value(candle,mode,defaults:defaults)))!
        case .diff:
            return FormulaLineColor(hex:mode == "light" ? "303030" : mode == "wenhua" ? "F0F0F0" : role.defaultHex)!
        case .dea:
            return FormulaLineColor(hex:mode == "light" ? "F97503" : mode == "wenhua" ? "FFFF00" : role.defaultHex)!
        }
    }
    func themedAverageColor(key:String,type:MovingAverageType,period:Int,mode:String)->FormulaLineColor {
        if let custom=averageColors[key].flatMap(FormulaLineColor.init(hex:)) {return custom}
        if period == 50 && (type == .sma || type == .ema) {
            if mode == "wenhua" {return FormulaLineColor(hex:"FFFF00")!}
            if mode == "light" {return FormulaLineColor(hex:"F97503")!}
        }
        if period == 20 && (type == .wma || type == .ema) {
            if mode == "wenhua" {return FormulaLineColor(hex:"F0F0F0")!}
            if mode == "light" {return FormulaLineColor(hex:"303030")!}
        }
        return Self.averageColor(type:type,period:period)
    }
    func nativeIndicatorColor(_ key:String,mode:String,defaults:UserDefaults = .standard)->FormulaLineColor {
        if let custom=nativeIndicatorColors[key].flatMap(FormulaLineColor.init(hex:)) { return custom }
        let upKeys = ["adx.plusDiColor","roc.bullColor","vpvr.upColor","pivot.resistanceColor"]
        let downKeys = ["adx.minusDiColor","roc.bearColor","vpvr.downColor","pivot.supportColor"]
        if upKeys.contains(key) || downKeys.contains(key) {
            let role:ThemeAppearancePreferences.Role = upKeys.contains(key) ? .candleUp : .candleDown
            return FormulaLineColor(hex:String(format:"%06X",ThemeAppearancePreferences.value(role,mode,defaults:defaults)))!
        }
        return FormulaLineColor(hex:mode == "light" ? "414141" : "FDD835")!
    }
    // Detail-only selection: preview, option and external chart callers keep the
    // existing complete list. Preserve the current slot index on every cycle.
    func cycleVisibleStudies(_ pool: [VelaStudy]) -> [VelaStudy] {
        let main = pool.filter { $0.placement != "pane" && $0.nativeType != "volume" }
        let sub = pool.filter { $0.placement == "pane" }
        var visible = [VelaStudy]()
        if let chosen = main.first(where: { $0.id == cycleMainStudy }) ?? main.first {
            visible.append(chosen)
        }
        // [用户明确授权 2026-12-22] VOL remains independently enabled,
        // always in its original placement, excluded from indicator cycling.
        visible += pool.filter { $0.nativeType == "volume" }
        let count = min(cyclePaneCount == 1 ? 1 : 2, sub.count)
        var chosen = [VelaStudy]()
        for id in cyclePaneStudies {
            if let study = sub.first(where: { $0.id == id }), !chosen.contains(where: { $0.id == id }) {
                chosen.append(study)
            }
        }
        // Keep still-enabled selections and fill only vacant slots.
        for study in sub where chosen.count < count && !chosen.contains(where: { $0.id == study.id }) {
            chosen.append(study)
        }
        visible += chosen.prefix(count)
        return visible
    }
    mutating func cycleStudy(in pool: [VelaStudy], currentID: String) {
        let visible = cycleVisibleStudies(pool)
        guard let current = visible.first(where: { $0.id == currentID && $0.nativeType != "volume" }) else { return }
        let isSub = current.placement == "pane"
        let group = pool.filter { ($0.placement == "pane") == isSub && $0.nativeType != "volume" }
        guard let index = group.firstIndex(where: { $0.id == currentID }), group.count > 1 else { return }
        let otherIDs = Set(visible.filter { $0.id != currentID }.map(\.id))
        let next = (1..<group.count).map { group[(index + $0) % group.count] }
            .first { !otherIDs.contains($0.id) }
        guard let next else { return }
        if isSub {
            cyclePaneStudies = visible.filter { $0.placement == "pane" }.map { $0.id == currentID ? next.id : $0.id }
        } else {
            cycleMainStudy = next.id
        }
    }
    var velaStudies:[VelaStudy] { velaStudies(for:"dark") }
    func velaStudies(for mode:String,defaults:UserDefaults = .standard)->[VelaStudy] {
        var output=[VelaStudy]()
        func addNative(_ id:String,_ title:String,_ type:String,_ inputs:[String:Any],overlay:Bool) {
            guard let data=try? JSONSerialization.data(withJSONObject:inputs,options:[.sortedKeys]) else {return}
            output.append(.init(id:id,title:title,source:"",placement:overlay ? "overlay":"pane",
                inputJSON:String(decoding:data,as:UTF8.self),nativeType:type))
        }
        func nativeColor(_ key:String)->String {
            String(nativeIndicatorColor(key,mode:mode,defaults:defaults).pineLiteral.prefix(7))
        }
        func native(_ kind:ChartIndicatorKind,_ type:String,_ inputs:[String:Any],overlay:Bool) {
            addNative(kind.rawValue,kind.title,type,inputs,overlay:overlay)
        }
        for a in additionalAverages where a.enabled && activeAverages.contains(a.type) && toolbarAverages.contains(a.type) {
            let kind:String
            switch a.type {
            case .sma:kind="SMA"
            case .ema:kind="EMA"
            case .wma,.ema2:kind="WMA"
            case .hma:kind="HMA"
            case .dema:kind="DEMA"
            case .tema:kind="TEMA"
            case .wilder:kind="RMA (SMMA)"
            case .smoothSMA,.dma:continue // retired legacy preference values
            }
            let color=String(themedAverageColor(key:a.id.uuidString,type:a.type,period:a.period,mode:mode).pineLiteral.prefix(7))
            let key=a.id.uuidString
            let width=averageWidths[key].flatMap { $0.isFinite && (1...4).contains($0) ? $0 : nil } ?? 1.0
            let lineStyle=averageLineTypes[key] == "dash" ? "dashed" : averageLineTypes[key] == "dot" ? "dotted" : "solid"
            addNative("ma."+key,a.label,"moving-average",["maType":kind,"length":a.period,"color":color,"lineWidth":width,"lineStyle":lineStyle],overlay:true)
        }
        func macdColor(_ role:MACDColorRole)->String {
            String(themedMACDColor(role,mode:mode,defaults:defaults).pineLiteral.prefix(7))
        }
        let volumeUp=String(format:"#%06X",ThemeAppearancePreferences.value(.candleUp,mode,defaults:defaults))
        let volumeDown=String(format:"#%06X",ThemeAppearancePreferences.value(.candleDown,mode,defaults:defaults))
        for k in enabled.intersection(toolbarKinds).sorted(by:{$0.rawValue<$1.rawValue}) {
            switch k {
            case .boll:
                native(k,"bollinger-bands",["length":bollPeriod,"mult":bollMultiplier,"basisColor":"#FDD835","color":"#00BCD4"],overlay:true)
            case .macd:
                native(k,"macd",["fastLength":macdFast,"slowLength":macdSlow,"signalLength":macdSignal,
                    "color":macdColor(.diff),"signalColor":macdColor(.dea),
                    "growAboveColor":macdColor(.positive),"fallAboveColor":macdColor(.positive),
                    "growBelowColor":macdColor(.negative),"fallBelowColor":macdColor(.negative)],overlay:false)
            case .rsi:native(k,"rsi",["length":rsi,"color":"#FDD835"],overlay:false)
            case .atr:native(k,"average-true-range",["length":atrPeriod,"smoothing":"RMA","color":"#FDD835"],overlay:false)
            case .sar:native(k,"parabolic-sar",["start":sarStep,"increment":sarStep,"maximum":sarMaximum],overlay:true)
            case .volume:native(k,"volume",["upColor":volumeUp,"downColor":volumeDown],overlay:true)
            case .sma:native(k,"moving-average",["maType":"SMA","length":sma],overlay:true)
            case .emaFast:native(k,"moving-average",["maType":"EMA","length":emaFast],overlay:true)
            case .emaSlow:native(k,"moving-average",["maType":"EMA","length":emaSlow],overlay:true)
            case .wma:native(k,"moving-average",["maType":"WMA","length":wma],overlay:true)
            case .kdj,.opi:continue // retired: no corresponding Vela built-in
            case .adx:
                native(k,"average-directional-index",["diLength":adxDILength,"adxLength":adxSmoothing,"keyLevel":adxThreshold,
                    "plusDiColor":nativeColor("adx.plusDiColor"),"minusDiColor":nativeColor("adx.minusDiColor"),
                    "adxColor":nativeColor("adx.adxColor")],overlay:false)
            case .roc:
                native(k,"rate-of-change",["length":rocPeriod,"bullColor":nativeColor("roc.bullColor"),
                    "bearColor":nativeColor("roc.bearColor"),"color":nativeColor("roc.color")],overlay:false)
            case .vpvr:
                native(k,"vpvr",["rows":vpvrRows,"widthPct":vpvrWidth,"valueAreaPct":vpvrValueArea,
                    "showPoc":vpvrShowPOC,"upColor":nativeColor("vpvr.upColor"),"downColor":nativeColor("vpvr.downColor")],overlay:true)
            case .pivotPoints:
                native(k,"pivot-points",["qihuiTradingDay":true,"pivotColor":nativeColor("pivot.pivotColor"),
                    "resistanceColor":nativeColor("pivot.resistanceColor"),"supportColor":nativeColor("pivot.supportColor")],overlay:true)
            }
        }
        for f in formulas where f.pine==true && f.enabled && toolbarFormulas.contains(f.id) {
            output.append(.init(id:f.id.uuidString,title:f.name,source:f.source,placement:f.resolvedPlacement.rawValue,inputJSON:f.parameters))
        }
        return output
    }
}
