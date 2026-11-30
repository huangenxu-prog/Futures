import SwiftUI
import CandleKit

enum QihuiCandlePreferences {
    static let toolbarKey="qihui.candlekit.toolbar.v1"
    static let defaultToolbar="volume,ma,bollinger,vwap,macd,rsi"
    static let colorsKey="qihui.candlekit.indicator-colors.v1"
    static let parameterKey="qihui.native-chart.candle.parameters.v1"
    static let paletteKey="qihui.native-chart.candle.palette.v1"
    static let colors=["#FFD34E","#4C8DFF","#B57CFF","#F18B31","#70CB3D","#8A7AFF"]
    static func parameters(_ raw:Data)->[String:[String:IndicatorParameterValue]] {
        (try? JSONDecoder().decode([String:[String:IndicatorParameterValue]].self,from:raw)) ?? [:]
    }
    static func indicatorColors(_ raw:Data)->[String:[String]] {
        (try? JSONDecoder().decode([String:[String]].self,from:raw)) ?? [:]
    }
    static func palette(_ raw:Data)->[String] {
        guard let p=try? JSONDecoder().decode([String].self,from:raw),p.count==6 else{return colors}
        return p
    }
    static func isMain(_ entry:IndicatorCatalogEntry)->Bool {
        if case .price=entry.makeDefault().pane{return true}
        return false
    }
    static func title(_ entry:IndicatorCatalogEntry)->String {
        ["ma":"MA","bollinger":"BOLL","atr":"ATR","rsi":"RSI","macd":"MACD","stochastic":"STOCH","obv":"OBV","vwap":"VWAP","donchian":"DONCHIAN","keltner":"KC","supertrend":"SuperTrend","psar":"SAR","ichimoku":"ICHIMOKU","pivots":"PIVOT","adx":"ADX / DMI","cci":"CCI","mfi":"MFI","williamsR":"WR","roc":"ROC","cmf":"CMF"][entry.identifier] ?? entry.displayName
    }
    static func parameterTitle(_ key:String,_ fallback:String)->String {
        ["period":"周期","fast":"快线","slow":"慢线","signal":"信号","multiplier":"倍数","method":"算法","mode":"模式","step":"步长","maximum":"最大值"][key] ?? fallback
    }
}
struct QihuiCandleParameterView:View {
    let identifier:String
    @AppStorage(QihuiCandlePreferences.parameterKey) private var candleData=Data()
    @AppStorage(QihuiCandlePreferences.colorsKey) private var colorData=Data()
    @AppStorage(QihuiCandlePreferences.paletteKey) private var paletteData=Data()
    private var palette:[String] {QihuiCandlePreferences.indicatorColors(colorData)[identifier] ?? QihuiCandlePreferences.palette(paletteData)}
    private func put(_ entry:IndicatorCatalogEntry,_ p:IndicatorParameter,_ value:IndicatorParameterValue) {
        var param=p;param.setValue(value)
        var all=QihuiCandlePreferences.parameters(candleData);all[entry.identifier,default:[:]][p.key]=param.value
        candleData=(try? JSONEncoder().encode(all)) ?? Data()
    }
    @ViewBuilder private func parameter(_ entry:IndicatorCatalogEntry,_ p:IndicatorParameter)->some View {
        switch p.kind {
        case .integer(let range,let step):
            Stepper(value:Binding(get:{p.value.intValue ?? range.lowerBound},set:{put(entry,p,.integer($0))}),in:range,step:step){Text(QihuiCandlePreferences.parameterTitle(p.key,p.name)+"  "+String(p.value.intValue ?? range.lowerBound))}
        case .number(let range,let step):
            Stepper(value:Binding(get:{p.value.doubleValue ?? range.lowerBound},set:{put(entry,p,.number($0))}),in:range,step:step){Text(QihuiCandlePreferences.parameterTitle(p.key,p.name)+"  "+String(format:"%.3g",p.value.doubleValue ?? range.lowerBound))}
        case .boolean:
            Toggle(QihuiCandlePreferences.parameterTitle(p.key,p.name),isOn:Binding(get:{p.value.boolValue ?? false},set:{put(entry,p,.boolean($0))}))
        case .choice(let options):
            Picker(QihuiCandlePreferences.parameterTitle(p.key,p.name),selection:Binding(get:{p.value.stringValue ?? options.first ?? ""},set:{put(entry,p,.choice($0))})){
                ForEach(options,id:\.self){Text($0).tag($0)}
            }
        }
    }
    var body:some View {
        Form {
            if let entry=IndicatorCatalog.full.entry(for:identifier) {
                let configured=entry.makeIndicator(parameters:QihuiCandlePreferences.parameters(candleData)[identifier] ?? [:])
                Section("参数"){ForEach(configured.parameters){p in parameter(entry,p)}}
                Section("指标线颜色"){
                    ForEach(palette.indices,id:\.self){i in
                        ColorPicker("颜色 "+String(i+1),selection:Binding(get:{QihuiNativeChartSurface.color(palette[i])},set:{color in
                            var colors=palette;colors[i]=KLineChartCandidate.cssColor(color,dark:true)
                            var all=QihuiCandlePreferences.indicatorColors(colorData);all[identifier]=colors
                            colorData=(try? JSONEncoder().encode(all)) ?? Data()
                        }),supportsOpacity:false)
                    }
                }
            } else {Text("成交量采用 CandleKit 原生配色及显示方式。")}
        }.navigationTitle(identifier=="volume" ? "VOL":IndicatorCatalog.full.entry(for:identifier).map(QihuiCandlePreferences.title) ?? identifier)
    }
}
