import Foundation
#if canImport(TradingChartCore)
import TradingChartCore
#endif

/// Converts a completed Pine frame into native price-coordinate drawing output.
/// JS never runs in ChartIndicator.calculate. Time mapping is injected by the host
/// to respect TradingChart's gap-free axis; the original bar index is retained.
enum PineTradingChartAdapter {
    static func output(frame:PinePlotFrame,bars:[PineRuntimeBar],axis:[Int64:Date],participatesInAutoscale:Bool=true) -> IndicatorOutput {
        var out=IndicatorOutput()
        out.participatesInAutoscale=participatesInAutoscale
        let index=Dictionary(uniqueKeysWithValues:bars.enumerated().map{($0.element.openTime,$0.offset)})
        let entries=Dictionary(uniqueKeysWithValues:frame.entries.map{($0.id,$0)})
        let fallback=ChartColor(hex:"#2962FF")!
        func color(_ value:String?)->ChartColor?{value.flatMap{ChartColor(hex:$0)}}
        func target(_ point:PinePlotFrame.Point,_ entry:PinePlotFrame.Entry)->(PineRuntimeBar,Date)?{
            guard let i=index[point.timestampMS],let offset=Int(exactly:point.options["offset"]?.number ?? entry.options["offset"]?.number ?? 0),abs(Double(offset))<=Double(bars.count) else{return nil}
            let j=i+offset
            guard bars.indices.contains(j),let t=axis[bars[j].openTime] else{return nil}
            return (bars[j],t)
        }
        func points(_ entry:PinePlotFrame.Entry)->[IndicatorValue]{
            entry.points.compactMap{p in
                guard let value=p.value.number,let (_,time)=target(p,entry) else{return nil}
                return IndicatorValue(time:time,value:value)
            }.sorted{$0.time<$1.time}
        }
        func font(_ size:String?)->Double {
            switch size {case "tiny":return 8;case "small":return 10;case "large":return 15;case "huge":return 19;default:return 12}
        }
        func marker(_ shape:String?)->String {
            switch shape?.replacingOccurrences(of:"shape_",with:""){case "xcross":return "×";case "cross":return "+";case "triangleup":return "▲";case "triangledown":return "▼";case "arrowup":return "↑";case "arrowdown":return "↓";case "diamond":return "◆";case "square":return "■";case "flag":return "⚑";default:return "●"}
        }
        var unsupported=Set<String>()
        for entry in frame.entries {
            let display=entry.options["display"]?.text
            if entry.id=="__labels__" {
                // PineTS exports the final object collection as an array.
                for obj in entry.points.first?.value.items ?? [] {
                    guard obj["_deleted"]?.bool != true,let x=obj["x"]?.number,let y=obj["y"]?.number,
                          let text=obj["text"]?.text, !text.isEmpty else{continue}
                    let timestamp:Int64?
                    if obj["xloc"]?.text=="bt" {timestamp=Int64(exactly:x)}
                    else if let i=Int(exactly:x),bars.indices.contains(i){timestamp=bars[i].openTime}
                    else{timestamp=nil}
                    guard let timestamp,let t=axis[timestamp] else{continue}
                    guard obj["yloc"]?.text==nil || obj["yloc"]?.text=="pr" else{unsupported.insert("label yloc");continue}
                    let style=obj["style"]?.text
                    let pointer=style=="style_label_up" ? "up":style=="style_label_down" ? "down":"none"
                    out.badges.append(.init(time:t,value:y,text:text,foreground:color(obj["textcolor"]?.text) ?? fallback,background:style=="style_none" ? nil:color(obj["color"]?.text),fontSize:font(obj["size"]?.text),pointer:pointer))
                }
                continue
            }
            if entry.isObjectCollection {
                if entry.points.contains(where:{!($0.value.items ?? []).isEmpty}){unsupported.insert(entry.id)}
                continue
            }
            if display=="none" || display=="display_none" {continue}
            if let display, display != "all" && !display.contains("pane") {
                out.dataWindowValues.append(.init(id:entry.id,name:entry.title,values:points(entry),style:.init(color:color(entry.options["color"]?.text))))
                continue
            }
            let style=entry.style
            let width=min(8,max(0.5,entry.options["linewidth"]?.number ?? 1))
            let dash:[Double]
            switch entry.options["linestyle"]?.text {case "linestyle_dashed","dashed":dash=[5,3];case "linestyle_dotted","dotted":dash=[1,3];default:dash=[]}
            if style=="fill" {
                let targets=entry.fillTargets
                guard targets.count==2,let a=entries[targets[0]],let b=entries[targets[1]] else{unsupported.insert("fill targets");continue}
                let am=Dictionary(a.points.map{($0.timestampMS,$0.value.number)},uniquingKeysWith:{_,v in v})
                let bm=Dictionary(b.points.map{($0.timestampMS,$0.value.number)},uniquingKeysWith:{_,v in v})
                var previous:(Date,Double,Double)?
                for q in entry.points {
                    guard let (_,time)=target(q,entry),let av=am[q.timestampMS] ?? nil,let bv=bm[q.timestampMS] ?? nil else{previous=nil;continue}
                    let upper=max(av,bv),lower=min(av,bv)
                    let grad=entry.options["gradient"]?.bool==true
                    let top=grad ? color(q.options["top_color"]?.text):color(q.color)
                    let bottom=grad ? color(q.options["bottom_color"]?.text):top
                    guard let top,let bottom else{previous=nil;continue}
                    if let prev=previous,prev.0<time {
                        let gt=q.options["top_value"]?.number ?? upper
                        let gb=q.options["bottom_value"]?.number ?? lower
                        out.gradientStrips.append(.init(start:prev.0,end:time,upperStart:prev.1,upperEnd:upper,lowerStart:prev.2,lowerEnd:lower,gradientTop:gt,gradientBottom:gb,topColor:top,bottomColor:bottom))
                    }
                    previous=(time,upper,lower)
                }
            } else if style=="candle" || style=="barcolor" {
                for q in entry.points {
                    guard let (bar,time)=target(q,entry),let col=color(q.color) else{continue}
                    let o,h,l,c:Double
                    if style=="candle" {
                        guard let v=q.value.items,v.count==4,let a=v[0].number,let b=v[1].number,let d=v[2].number,let e=v[3].number else{continue}
                        (o,h,l,c)=(a,b,d,e)
                    } else {(o,h,l,c)=(bar.open,bar.high,bar.low,bar.close)}
                    out.paintedCandles.append(.init(time:time,open:o,high:h,low:l,close:c,body:col,wick:color(q.options["wickcolor"]?.text) ?? col,border:color(q.options["bordercolor"]?.text) ?? col))
                }
            } else if style=="shape" || style=="char" || style=="style_circles" || style=="style_cross" {
                for q in entry.points {
                    guard let (bar,time)=target(q,entry),let col=color(q.color) else{continue}
                    let location=(q.location ?? entry.options["location"]?.text)?.lowercased()
                    let value:Double
                    if location=="absolute" || style.hasPrefix("style_"){guard let n=q.value.number else{continue};value=n}
                    else if q.isSignal {
                        if location=="abovebar"{value=bar.high+(bar.high-bar.low)*0.12}
                        else if location=="belowbar"{value=bar.low-(bar.high-bar.low)*0.12}
                        else {unsupported.insert("marker location");continue}
                    }else{continue}
                    let shape=(q.options["shape"]?.text ?? entry.options["shape"]?.text)?.replacingOccurrences(of:"shape_",with:"")
                    // PineTS exports an empty string for a shape without custom text.
                    let customText=[q.text,q.glyph].compactMap{$0}.first{!$0.isEmpty}
                    let text=customText ?? (style=="style_cross" ? "+":marker(shape))
                    out.badges.append(.init(time:time,value:value,text:text,foreground:color(q.options["textcolor"]?.text) ?? col,background:customText != nil && shape?.hasPrefix("label")==true ? col:nil,fontSize:style.hasPrefix("style_") ? max(5,width*2):font(q.options["size"]?.text ?? entry.options["size"]?.text),pointer:shape=="labelup" ? "up":shape=="labeldown" ? "down":"none"))
                }
            } else if style=="style_histogram" || style=="style_columns" {
                let values=entry.points.compactMap{q -> HistogramBar? in
                    guard let (_,time)=target(q,entry),let v=q.value.number,let col=color(q.color) else{return nil}
                    return .init(time:time,value:v,tone:v>0 ? .positive:v<0 ? .negative:.neutral,color:col)
                }.sorted{$0.time<$1.time}
                out.histograms.append(.init(id:entry.id,name:entry.title,bars:values,baseline:entry.options["histbase"]?.number ?? 0))
            } else if style=="hline" {
                if let value=entry.points.first?.value.number {out.levels.append(.init(id:entry.id,value:value,color:color(entry.options["color"]?.text),dash:dash))}
            } else if ["style_line","style_linebr","style_stepline","style_steplinebr"].contains(style) {
                var previous:IndicatorValue?
                var groups:[ChartColor:[IndicatorSegment]]=[:]
                for q in entry.points {
                    guard let (_,time)=target(q,entry),let value=q.value.number,let col=color(q.color) else{previous=nil;continue}
                    let now=IndicatorValue(time:time,value:value)
                    if let last=previous,last.time<time {
                        if style.hasPrefix("style_stepline"){
                            // Step geometry rendered as horizontal segment plus a vertical stick.
                            let step=IndicatorValue(time:time,value:last.value)
                            groups[col,default:[]].append(.init(start:last,end:step))
                            out.sticks.append(.init(time:time,start:last.value,end:value,width:1,hollow:false,color:col))
                        }else{groups[col,default:[]].append(.init(start:last,end:now))}
                    }
                    previous=now
                }
                for (col,segments) in groups {
                    out.segmentSeries.append(.init(segments:segments,style:.init(color:col,width:width,dash:dash)))
                }
                out.legendValues.append(.init(id:entry.id,name:entry.title,values:points(entry),style:.init(color:color(entry.options["color"]?.text))))
            } else {unsupported.insert(style)}
        }
        out.gradientStrips.sort{$0.start<$1.start}
        out.paintedCandles.sort{$0.time<$1.time}
        out.badges.sort{$0.time<$1.time}
        out.sticks.sort{$0.time<$1.time}
        if !unsupported.isEmpty{out.statusText="尚未支持的绘图："+unsupported.sorted().joined(separator:"、")}
        return out
    }
}

/// Native chart can safely recalculate this value on its main actor: the heavy
/// work and geometry construction already completed on a separate worker.
struct PinePrecomputedTradingIndicator: ChartIndicator {
    let id,displayName:String
    let placement:IndicatorPlacement
    let output:IndicatorOutput
    func calculate(_ input:IndicatorInput)->IndicatorOutput{output}
}
