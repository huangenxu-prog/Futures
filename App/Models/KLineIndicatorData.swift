import Foundation

struct FormulaLineColor {
    let red,green,blue,opacity:Double
    init?(hex:String) {
        var h=hex.trimmingCharacters(in:.whitespacesAndNewlines)
        if h.hasPrefix("#"){h.removeFirst()}
        if h.count==3{h=h.map{String(repeating:String($0),count:2)}.joined()}
        if h.count==6{h += "FF"}
        guard h.count==8,let n=UInt32(h,radix:16) else{return nil}
        red=Double((n>>24)&255)/255;green=Double((n>>16)&255)/255
        blue=Double((n>>8)&255)/255;opacity=Double(n&255)/255
    }
    var css:String {String(format:"rgba(%d,%d,%d,%.4f)",locale:Locale(identifier:"en_US_POSIX"),Int((red*255).rounded()),Int((green*255).rounded()),Int((blue*255).rounded()),opacity)}
}
struct FormulaLineStyle {
    var color:FormulaLineColor?
    var width:Double
    var dash:[Double]
}
enum KLineIndicatorData {
    struct Point:Encodable,Equatable,Sendable {let time:Int64;let value:Double;let color:String?}
    struct Figure:Encodable,Equatable,Sendable {
        let name:String;let kind:String;let color:String;let width:Double;let dash:[Double];let baseline:Double;let points:[Point]
    }
    struct Indicator:Encodable,Equatable,Sendable {
        let id:String;let name:String;let overlay:Bool;let minimum:Double?;let maximum:Double?;let figures:[Figure]
    }
    struct Native:Encodable,Equatable,Sendable {let name:String;let overlay:Bool;let params:[Double]}
    struct Result:Sendable {var indicators:[Indicator]=[];var errors:[String]=[]}
    static func formulaBars(_ bars:[MarketBar])->[FormulaBar] {
        bars.map{.init(open:$0.open,high:$0.high,low:$0.low,close:$0.close,volume:Double($0.volume),openInterest:$0.openInterest,closeInterest:$0.closeInterest)}
    }
    static func native(_ s:ChartDisplaySettings)->[Native] {
        var r:[Native]=[]
        for k in ChartIndicatorKind.available where s.enabled.contains(k) && s.toolbarKinds.contains(k) {
            switch k {
            case .boll:r.append(.init(name:"BOLL",overlay:true,params:[Double(s.bollPeriod),s.bollMultiplier]))
            case .volume:r.append(.init(name:"VOL",overlay:false,params:[Double(s.volumeMA)]))
            case .macd:r.append(.init(name:"MACD",overlay:false,params:[Double(s.macdFast),Double(s.macdSlow),Double(s.macdSignal)]))
            case .rsi:r.append(.init(name:"RSI",overlay:false,params:[Double(s.rsi)]))
            default:break
            }
        }
        return r
    }
    static func calculate(_ bars:[MarketBar],settings:ChartDisplaySettings,colors:[String],up:String,down:String,neutral:String)->Result {
        var r=Result()
        let data=formulaBars(bars)
        let ohlc=bars.map{FuturesIndicatorMath.OHLC(high:$0.high,low:$0.low,close:$0.close)}
        func points(_ values:[Double?],color:((Double)->String?)?=nil)->[Point] {
            zip(bars,values).compactMap{bar,value in
                guard let value,value.isFinite else{return nil}
                return .init(time:bar.time,value:value,color:color?(value))
            }
        }
        func line(_ name:String,_ values:[Double?],_ color:String,_ width:Double=1.5,_ dash:[Double]=[])->Figure {
            .init(name:name,kind:"line",color:color,width:width,dash:dash,baseline:0,points:points(values))
        }
        func add(_ id:String,_ name:String,_ overlay:Bool,_ figures:[Figure]) {
            r.indicators.append(.init(id:id,name:name,overlay:overlay,minimum:nil,maximum:nil,figures:figures))
        }
        func average(_ a:AdditionalMovingAverage,key:String) {
            do {
                let source="plot('A',"+(try a.expression())+",'auto',1)"
                let program=try FormulaProgram(luaSource:source)
                guard let o=try program.evaluate(data).first else{return}
                let s=settings.averageStyle(key:key,type:a.type,period:a.type == .dma ? 20:a.period)
                add("average:"+key,a.label,true,[line(a.label,o.values,s.color?.css ?? "#aaaaaa",s.width,s.dash)])
            }catch{r.errors.append(a.label+"："+error.localizedDescription)}
        }
        for k in ChartIndicatorKind.available where settings.enabled.contains(k) && settings.toolbarKinds.contains(k) {
            switch k {
            case .sma:average(.init(type:.sma,period:settings.sma),key:k.rawValue)
            case .emaFast:average(.init(type:.ema,period:settings.emaFast),key:k.rawValue)
            case .emaSlow:average(.init(type:.ema,period:settings.emaSlow),key:k.rawValue)
            case .wma:average(.init(type:.wma,period:settings.wma),key:k.rawValue)
            case .kdj:
                let x=FuturesIndicatorMath.kdj(ohlc,period:settings.kdjPeriod,kPeriod:settings.kdjK,dPeriod:settings.kdjD)
                add("kdj","KDJ",false,[line("K",x.k,"#F18B31"),line("D",x.d,"#4C8DFF"),line("J",x.j,"#B57CFF")])
            case .atr:add("atr","ATR",false,[line("ATR",FuturesIndicatorMath.atr(ohlc,period:settings.atrPeriod),"#F18B31")])
            case .sar:
                let values=FuturesIndicatorMath.sar(ohlc,step:settings.sarStep,maximum:settings.sarMaximum)
                let pts=zip(bars,values).compactMap{bar,value -> Point? in
                    guard let value,value.isFinite else{return nil}
                    return .init(time:bar.time,value:value,color:value<=bar.low ? "#FF5B5B":"#23C6C8")
                }
                add("sar","SAR",true,[.init(name:"SAR",kind:"circle",color:"#B57CFF",width:3,dash:[],baseline:0,points:pts)])
            case .opi:add("opi","OPI",false,[line("OPI",bars.map{$0.closeInterest.flatMap{$0>=0 ? $0:nil}},"#F18B31")])
            default:break
            }
        }
        for a in settings.additionalAverages where a.enabled && settings.toolbarAverages.contains(a.type) && settings.activeAverages.contains(a.type) {
            average(a,key:a.id.uuidString)
        }
        for f in settings.formulas where f.pine != true && f.enabled && settings.toolbarFormulas.contains(f.id) {
            do {
                let outputs=try f.program().evaluate(data)
                let figures=outputs.enumerated().map{i,o -> Figure in
                    let explicit=o.color.flatMap{FormulaLineColor(hex:$0)?.css}
                    let color=explicit ?? (colors.isEmpty ? "#aaaaaa":colors[i%colors.count])
                    let pts=points(o.values,color:o.histogram ? {v in explicit ?? (v>0 ? up:v<0 ? down:neutral)}:nil)
                    return .init(name:o.name,kind:o.histogram ? "bar":"line",color:color,width:o.width,dash:o.dash,baseline:0,points:pts)
                }
                if !outputs.isEmpty && figures.allSatisfy({$0.points.isEmpty}){r.errors.append(f.name+"：指标暂无有效数值")}
                add("formula:"+f.id.uuidString,f.name,f.overlay,figures)
            }catch{r.errors.append(f.name+"："+error.localizedDescription)}
        }
        return r
    }
}
