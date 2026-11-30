import SwiftUI
import CandleKit

struct QihuiNativePreferences {
    static let defaults:[String:Int] = ["ma1":5,"ma2":10,"ma3":20,"vol1":5,"vol2":10,"bollN":20,"bollP":2,"macdS":12,"macdL":26,"macdM":9,"kdjN":9,"kdjM1":3,"kdjM2":3,"rsi1":6,"rsi2":12,"rsi3":24,"wr":14]
    static let colors=["#FFD34E","#4C8DFF","#B57CFF","#F18B31","#70CB3D","#8A7AFF"]
    static func values(_ raw:Data)->[String:Int] {
        let saved=(try? JSONDecoder().decode([String:Int].self,from:raw)) ?? [:]
        var result=defaults
        for (key,value) in saved where defaults[key] != nil {result[key]=min(key=="bollP" ? 10:500,max(2,value))}
        if (result["macdS"] ?? 12) >= (result["macdL"] ?? 26) {result["macdS"]=12;result["macdL"]=26}
        return result
    }
    static func candle(_ raw:Data)->[String:[String:IndicatorParameterValue]] {
        (try? JSONDecoder().decode([String:[String:IndicatorParameterValue]].self,from:raw)) ?? [:]
    }
    static func palette(_ raw:Data)->[String] {
        guard let value=try? JSONDecoder().decode([String].self,from:raw),value.count==6 else{return colors}
        return value
    }
}

struct QihuiEngineParameterView:View {
    let engine:QihuiChartEngine
    @Binding var nativeData:Data
    @Binding var candleData:Data
    @Binding var paletteData:Data
    private var native:[String:Int] {QihuiNativePreferences.values(nativeData)}
    private var candle:[String:[String:IndicatorParameterValue]] {QihuiNativePreferences.candle(candleData)}
    private var palette:[String] {QihuiNativePreferences.palette(paletteData)}
    private func nativeRow(_ title:String,_ key:String)->some View {
        Stepper(value:Binding(get:{native[key] ?? 14},set:{value in
            var p=native;p[key]=value
            if key=="macdS",value >= (p["macdL"] ?? 26){return}
            if key=="macdL",value <= (p["macdS"] ?? 12){return}
            nativeData=(try? JSONEncoder().encode(p)) ?? Data()
        }),in:2...(key=="bollP" ? 10:500)){Text(title+"  "+String(native[key] ?? 14))}
    }
    private func put(_ entry:IndicatorCatalogEntry,_ p:IndicatorParameter,_ value:IndicatorParameterValue) {
        var param=p;param.setValue(value)
        var all=candle;all[entry.identifier,default:[:]][p.key]=param.value
        candleData=(try? JSONEncoder().encode(all)) ?? Data()
    }
    @ViewBuilder private func parameter(_ entry:IndicatorCatalogEntry,_ p:IndicatorParameter)->some View {
        switch p.kind {
        case .integer(let range,let step):
            Stepper(value:Binding(get:{p.value.intValue ?? range.lowerBound},set:{put(entry,p,.integer($0))}),in:range,step:step){Text(p.name+"  "+String(p.value.intValue ?? range.lowerBound))}
        case .number(let range,let step):
            Stepper(value:Binding(get:{p.value.doubleValue ?? range.lowerBound},set:{put(entry,p,.number($0))}),in:range,step:step){Text(p.name+"  "+String(format:"%.3g",p.value.doubleValue ?? range.lowerBound))}
        case .boolean:
            Toggle(p.name,isOn:Binding(get:{p.value.boolValue ?? false},set:{put(entry,p,.boolean($0))}))
        case .choice(let options):
            Picker(p.name,selection:Binding(get:{p.value.stringValue ?? options.first ?? ""},set:{put(entry,p,.choice($0))})){
                ForEach(options,id:\.self){Text($0).tag($0)}
            }
        }
    }
    var body:some View {
        Form {
            if engine == .nativeKLine {
                Section("MA"){nativeRow("MA 1","ma1");nativeRow("MA 2","ma2");nativeRow("MA 3","ma3")}
                Section("VOL"){nativeRow("均量 1","vol1");nativeRow("均量 2","vol2")}
                Section("BOLL"){nativeRow("周期","bollN");nativeRow("倍数","bollP")}
                Section("MACD"){nativeRow("快线","macdS");nativeRow("慢线","macdL");nativeRow("信号","macdM")}
                Section("KDJ"){nativeRow("周期","kdjN");nativeRow("K","kdjM1");nativeRow("D","kdjM2")}
                Section("RSI"){nativeRow("RSI 1","rsi1");nativeRow("RSI 2","rsi2");nativeRow("RSI 3","rsi3")}
                Section("WR"){nativeRow("周期","wr")}
            } else {
                ForEach(IndicatorCatalog.full.entries){ entry in
                    let configured=entry.makeIndicator(parameters:candle[entry.identifier] ?? [:])
                    if !configured.parameters.isEmpty {
                        Section(entry.displayName){ForEach(configured.parameters){p in parameter(entry,p)}}
                    }
                }
            }
            Section("指标线颜色") {
                ForEach(palette.indices,id:\.self){i in
                    ColorPicker("颜色 "+String(i+1),selection:Binding(get:{QihuiNativeChartSurface.color(palette[i])},set:{color in
                        var colors=palette;colors[i]=KLineChartCandidate.cssColor(color,dark:true)
                        paletteData=(try? JSONEncoder().encode(colors)) ?? Data()
                    }),supportsOpacity:false)
                }
            }
        }.navigationTitle(engine.rawValue)
    }
}
