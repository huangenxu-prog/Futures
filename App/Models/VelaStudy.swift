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
        let upKeys = ["supertrend.upColor","adx.plusDiColor","roc.bullColor","vpvr.upColor","pivot.resistanceColor"]
        let downKeys = ["supertrend.downColor","adx.minusDiColor","roc.bearColor","vpvr.downColor","pivot.supportColor"]
        if upKeys.contains(key) || downKeys.contains(key) {
            let role:ThemeAppearancePreferences.Role = upKeys.contains(key) ? .candleUp : .candleDown
            return FormulaLineColor(hex:String(format:"%06X",ThemeAppearancePreferences.value(role,mode,defaults:defaults)))!
        }
        return FormulaLineColor(hex:mode == "light" ? "414141" : "FDD835")!
    }
    var velaStudies:[VelaStudy] { velaStudies(for:"dark") }
    func velaStudies(for mode:String,defaults:UserDefaults = .standard)->[VelaStudy] {
        var output=[VelaStudy]()
        func add(_ id:String,_ title:String,_ body:String,overlay:Bool) {
            output.append(.init(id:id,title:title,source:"//@version=6\nindicator(\""+title+"\",overlay="+String(overlay)+")\n"+body,placement:overlay ? "overlay":"pane"))
        }
        func nativeColor(_ key:String)->String {
            String(nativeIndicatorColor(key,mode:mode,defaults:defaults).pineLiteral.prefix(7))
        }
        func native(_ kind:ChartIndicatorKind,_ type:String,_ inputs:[String:Any],overlay:Bool) {
            guard let data=try? JSONSerialization.data(withJSONObject:inputs,options:[.sortedKeys]) else {return}
            output.append(.init(id:kind.rawValue,title:kind.title,source:"",placement:overlay ? "overlay":"pane",
                inputJSON:String(decoding:data,as:UTF8.self),nativeType:type))
        }
        for a in additionalAverages where a.enabled && activeAverages.contains(a.type) && toolbarAverages.contains(a.type) {
            let n=a.period
            // The editor persists appearance by row UUID. Algorithm keys are
            // only for duplicate detection, not for reading user appearance.
            let style=averageStyle(key:a.id.uuidString,type:a.type,period:a.type == .dma ? 20:n)
            let color=themedAverageColor(key:a.id.uuidString,type:a.type,period:a.type == .dma ? 20:n,mode:mode).pineLiteral
            let lineStyle=style.dash==[5,3] ? "dashed":style.dash==[1,3] ? "dotted":"solid"
            // The pinned Vela Pine addon consumes plot.linestyle_* and numeric linewidth.
            let width=String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),style.width)
            let expr:String
            var prelude=""
            switch a.type {
            case .sma:expr="ta.sma(close,\(n))"
            case .ema:expr="ta.ema(close,\(n))"
            case .wma,.ema2:expr="ta.wma(close,\(n))"
            case .hma:expr="ta.wma(2*ta.wma(close,\(max(1,n/2)))-ta.wma(close,\(n)),\(max(1,Int(Double(n).squareRoot()))))"
            case .dema,.tema:
                prelude="e1=ta.ema(close,\(n))\ne2=ta.ema(e1,\(n))\ne3=ta.ema(e2,\(n))\n"
                expr=a.type == .dema ? "2*e1-e2":"3*e1-3*e2+e3"
            case .smoothSMA,.dma:
                let alpha=a.type == .dma ? a.dynamicAlpha:Double(a.smoothingWeight)/Double(n)
                prelude="var float v=na\nv:=na(v[1]) ? close : v[1]+\(alpha)*(close-v[1])\n"
                expr="v"
            case .wilder:expr="ta.rma(close,\(n))"
            }
            add("ma."+a.id.uuidString,a.label,prelude+"plot("+expr+",color="+color+",linewidth="+width+",linestyle=plot.linestyle_"+lineStyle+")",overlay:true)
        }
        func themedMACD(_ role:MACDColorRole)->String {
            if mode == "dark" && (role == .diff || role == .dea) {return macdPineColor(role)}
            return themedMACDColor(role,mode:mode,defaults:defaults).pineLiteral
        }
        let volumeUp=FormulaLineColor(hex:String(format:"%06X",ThemeAppearancePreferences.value(.candleUp,mode,defaults:defaults)))!.pineLiteral
        let volumeDown=FormulaLineColor(hex:String(format:"%06X",ThemeAppearancePreferences.value(.candleDown,mode,defaults:defaults)))!.pineLiteral
        for k in enabled.intersection(toolbarKinds).sorted(by:{$0.rawValue<$1.rawValue}) {
            switch k {
            case .boll: add(k.rawValue,"BOLL","b=ta.sma(close,\(bollPeriod))\nd=ta.stdev(close,\(bollPeriod))*\(bollMultiplier)\nplot(b,color=color.yellow)\nplot(b+d,color=color.white)\nplot(b-d,color=color.aqua)",overlay:true)
            case .macd: add(k.rawValue,"MACD","[d,e,h]=ta.macd(close,\(macdFast),\(macdSlow),\(macdSignal))\nplot(d,\"DIFF\",color=\(themedMACD(.diff)))\nplot(e,\"DEA\",color=\(themedMACD(.dea)))\nplot(2*h,\"MACD柱\",color=h>=0?\(themedMACD(.positive)):\(themedMACD(.negative)),style=plot.style_histogram)",overlay:false)
            case .rsi:add(k.rawValue,"RSI","plot(ta.rsi(close,\(rsi)),color=color.yellow)",overlay:false)
            case .atr:add(k.rawValue,"ATR","plot(ta.atr(\(atrPeriod)),color=color.yellow)",overlay:false)
            case .sar:add(k.rawValue,"SAR","plot(ta.sar(\(sarStep),\(sarStep),\(sarMaximum)),style=plot.style_circles,color=color.yellow)",overlay:true)
            case .kdj:add(k.rawValue,"KDJ","h=ta.highest(high,\(kdjPeriod))\nl=ta.lowest(low,\(kdjPeriod))\nr=bar_index<\(kdjPeriod-1)?na:(h==l?50:100*(close-l)/(h-l))\nvar float k=na\nvar float d=na\nk:=na(r)?na:nz(k[1],50)+(r-nz(k[1],50))/\(kdjK)\nd:=na(k)?na:nz(d[1],50)+(k-nz(d[1],50))/\(kdjD)\nplot(k,\"K\",color=color.white)\nplot(d,\"D\",color=color.yellow)\nplot(3*k-2*d,\"J\",color=color.purple)",overlay:false)
            case .volume:add(k.rawValue,"VOL","plot(volume,style=plot.style_columns,color=close>=open?\(volumeUp):\(volumeDown))\nplot(ta.sma(volume,\(volumeMA)),color=color.yellow)",overlay:false)
            case .sma:add(k.rawValue,k.title,"plot(ta.sma(close,\(sma)))",overlay:true)
            case .emaFast:add(k.rawValue,k.title,"plot(ta.ema(close,\(emaFast)))",overlay:true)
            case .emaSlow:add(k.rawValue,k.title,"plot(ta.ema(close,\(emaSlow)))",overlay:true)
            case .wma:add(k.rawValue,k.title,"plot(ta.wma(close,\(wma)))",overlay:true)
            case .opi:
                output.append(.init(id:k.rawValue,title:"OPI",source:"",placement:"pane",nativeType:"qihui.opi"))
            case .superTrend:
                native(k,"supertrend",["atrLength":superTrendPeriod,"mult":superTrendFactor,
                    "upColor":nativeColor("supertrend.upColor"),"downColor":nativeColor("supertrend.downColor")],overlay:true)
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
                // Native Vela's UTC calendar buckets and Pine's fixed-day fallback
                // are not Chinese futures trading sessions. Use real SDK daily
                // bars through the existing native indicator data port instead.
                native(k,"qihui.pivot",["pivotColor":nativeColor("pivot.pivotColor"),
                    "resistanceColor":nativeColor("pivot.resistanceColor"),"supportColor":nativeColor("pivot.supportColor")],overlay:true)
            }
        }
        for f in formulas where f.pine==true && f.enabled && toolbarFormulas.contains(f.id) {
            output.append(.init(id:f.id.uuidString,title:f.name,source:f.source,placement:f.resolvedPlacement.rawValue,inputJSON:f.parameters))
        }
        return output
    }
}
