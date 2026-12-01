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
    var velaStudies:[VelaStudy] {
        var output=[VelaStudy]()
        func add(_ id:String,_ title:String,_ body:String,overlay:Bool) {
            output.append(.init(id:id,title:title,source:"//@version=6\nindicator(\""+title+"\",overlay="+String(overlay)+")\n"+body,placement:overlay ? "overlay":"pane"))
        }
        for a in additionalAverages where a.enabled && activeAverages.contains(a.type) && toolbarAverages.contains(a.type) {
            let n=a.period, style=averageStyle(key:a.key,type:a.type,period:n)
            let color=style.color?.pineLiteral ?? "#aaaaaa"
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
            add("ma."+a.id.uuidString,a.label,prelude+"plot("+expr+",color="+color+",linewidth="+String(max(1,Int(style.width.rounded())))+")",overlay:true)
        }
        for k in enabled.intersection(toolbarKinds).sorted(by:{$0.rawValue<$1.rawValue}) {
            switch k {
            case .boll: add(k.rawValue,"BOLL","b=ta.sma(close,\(bollPeriod))\nd=ta.stdev(close,\(bollPeriod))*\(bollMultiplier)\nplot(b,color=color.yellow)\nplot(b+d,color=color.white)\nplot(b-d,color=color.aqua)",overlay:true)
            case .macd: add(k.rawValue,"MACD","[d,e,h]=ta.macd(close,\(macdFast),\(macdSlow),\(macdSignal))\nplot(d,\"DIFF\",color=color.white)\nplot(e,\"DEA\",color=color.yellow)\nplot(2*h,\"MACD柱\",color=h>=0?color.red:color.green,style=plot.style_histogram)",overlay:false)
            case .rsi:add(k.rawValue,"RSI","plot(ta.rsi(close,\(rsi)),color=color.yellow)",overlay:false)
            case .atr:add(k.rawValue,"ATR","plot(ta.atr(\(atrPeriod)),color=color.yellow)",overlay:false)
            case .sar:add(k.rawValue,"SAR","plot(ta.sar(\(sarStep),\(sarStep),\(sarMaximum)),style=plot.style_circles,color=color.yellow)",overlay:true)
            case .kdj:add(k.rawValue,"KDJ","h=ta.highest(high,\(kdjPeriod))\nl=ta.lowest(low,\(kdjPeriod))\nr=h==l?50:100*(close-l)/(h-l)\nvar float k=50\nvar float d=50\nk:=na(r)?k[1]:nz(k[1],50)+(r-nz(k[1],50))/\(kdjK)\nd:=nz(d[1],50)+(k-nz(d[1],50))/\(kdjD)\nplot(k,\"K\",color=color.white)\nplot(d,\"D\",color=color.yellow)\nplot(3*k-2*d,\"J\",color=color.purple)",overlay:false)
            case .volume:add(k.rawValue,"VOL","plot(volume,style=plot.style_columns,color=close>=open?color.red:color.green)\nplot(ta.sma(volume,\(volumeMA)),color=color.yellow)",overlay:false)
            case .sma:add(k.rawValue,k.title,"plot(ta.sma(close,\(sma)))",overlay:true)
            case .emaFast:add(k.rawValue,k.title,"plot(ta.ema(close,\(emaFast)))",overlay:true)
            case .emaSlow:add(k.rawValue,k.title,"plot(ta.ema(close,\(emaSlow)))",overlay:true)
            case .wma:add(k.rawValue,k.title,"plot(ta.wma(close,\(wma)))",overlay:true)
            case .opi:
                output.append(.init(id:k.rawValue,title:"OPI",source:"",placement:"pane",nativeType:"qihui.opi"))
            case .intraday:break
            }
        }
        for f in formulas where f.pine==true && f.enabled && toolbarFormulas.contains(f.id) {
            output.append(.init(id:f.id.uuidString,title:f.name,source:f.source,placement:f.resolvedPlacement.rawValue,inputJSON:f.parameters))
        }
        return output
    }
}
