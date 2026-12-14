import Foundation

/// Preview formulas run on the same pinned PineTS worker; no indicator
/// arithmetic in the rendering adapter. Unsupported built-ins are explicit.
enum LightweightPreviewStudies {
    struct Result: Encodable {
        let id, title, placement: String
        var times: [Int64] = []
        var projection: NativePineVisualProjection?
        var error: String?
    }

    static func evaluate(_ payload: VelaPayload, rows: [MarketBar], epoch:UUID, revision:UInt64) async -> [Result] {
        guard !rows.isEmpty else { return [] }
        let period:Int
        switch payload.timeframe {
        case "1D": period=86400
        case "1W": period=604800
        case "1M": period=2592000
        default: period=(Int(payload.timeframe) ?? 0)*60
        }
        let market=PineChartSnapshot(symbol:payload.symbol,period:period,tick:payload.tick,multiplier:payload.multiplier,bars:rows)
        let times=rows.map(\.time),timestampsMS=times.map{$0*1000}
        let values=rows.map{[$0.open,$0.high,$0.low,$0.close]}
        var result:[Result]=[]
        var jobs:[LightweightPineWorker.Study]=[]
        for study in payload.studies {
            var item=Result(id:study.id,title:study.title,placement:study.nativeType == "volume" ? "attached" : study.placement)
            if let source=study.nativeType == nil ? study.source : nativeSource(study) {
                // Generated built-ins are deterministic for a fixed OHLCV snapshot.
                // Custom Pine may depend on wall time or realtime state: no result-cache hit.
                jobs.append(.init(id:study.id,source:source,inputJSON:study.nativeType == nil ? study.inputJSON:nil,cacheable:study.nativeType != nil))
            } else {item.error="体验版暂未适配 "+study.title}
            result.append(item)
        }
        guard let first=jobs.first,!Task.isCancelled else{return result}
        do {
            // Prepare symbol metadata, timestamps and aligned OHLCV only once.
            let formula=FormulaDefinition(name:first.id,source:first.source,overlay:false,enabled:true,parameters:first.inputJSON,pine:true)
            let request=try market.request(for:formula)
            let input=LightweightPineWorker.Market(request,epoch:epoch,revision:revision)
            let outputs=try await LightweightPineWorker.shared.evaluate(input,studies:jobs)
            try Task.checkCancellation()
            for output in outputs {
                guard let i=result.firstIndex(where:{$0.id==output.id}) else{continue}
                result[i].error=output.error
                if let frame=output.frame {
                    result[i].times=times
                    result[i].projection=NativePineVisualProjection(frame:frame,timestampsMS:timestampsMS,candleValues:values)
                }
            }
        } catch is CancellationError {return []}
        catch {
            for i in result.indices where result[i].error==nil {result[i].error=error.localizedDescription}
        }
        return result
    }

    private static func nativeSource(_ study:VelaStudy)->String? {
        let args=(study.inputJSON.flatMap{ $0.data(using:.utf8) }.flatMap{ try? JSONSerialization.jsonObject(with:$0) } as? [String:Any]) ?? [:]
        func integer(_ key:String,_ fallback:Int)->Int { min(10000,max(1,args[key] as? Int ?? fallback)) }
        func number(_ key:String,_ fallback:Double)->Double {
            let v=args[key] as? Double ?? fallback
            return v.isFinite && v>0 ? min(v,1000):fallback
        }
        func color(_ key:String,_ fallback:String)->String {
            guard let c=args[key] as? String, c.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil else { return fallback }
            return c
        }
        let length=integer("length",20)
        let c=color("color","#FDD835")
        let header="//@version=6\nindicator(\"Preview\",overlay="+(study.placement=="pane" ? "false":"true")+")\n"
        switch study.nativeType {
        case "moving-average":
            let type=args["maType"] as? String ?? "SMA"
            let fn=["SMA":"sma","EMA":"ema","WMA":"wma","HMA":"hma","DEMA":"dema","TEMA":"tema","RMA (SMMA)":"rma"][type]
            guard let fn else { return nil }
            return header+"plot(ta.\(fn)(close,\(length)),title=\"MA\",color=\(c))"
        case "bollinger-bands":
            return header+"b=ta.sma(close,\(length))\nd=ta.stdev(close,\(length))*\(number("mult",2))\nplot(b,title=\"Basis\",color=\(color("basisColor","#FDD835")))\nplot(b+d,title=\"Upper\",color=\(c))\nplot(b-d,title=\"Lower\",color=\(c))"
        case "macd":
            let f=integer("fastLength",12),s=integer("slowLength",26),g=integer("signalLength",9)
            return header+"[m,s,h]=ta.macd(close,\(f),\(s),\(g))\nplot(m,title=\"DIFF\",color=\(c))\nplot(s,title=\"DEA\",color=\(color("signalColor","#FF8800")))\nplot(h,title=\"MACD\",style=plot.style_histogram,color=h>=0?\(color("growAboveColor","#FF0000")):\(color("growBelowColor","#00CC66")))"
        case "rsi": return header+"plot(ta.rsi(close,\(length)),title=\"RSI\",color=\(c))"
        case "average-true-range":return header+"plot(ta.atr(\(length)),title=\"ATR\",color=\(c))"
        case "rate-of-change":return header+"plot(ta.roc(close,\(length)),title=\"ROC\",color=\(c))"
        case "parabolic-sar": return header+"plot(ta.sar(\(number("start",0.02)),\(number("increment",0.02)),\(number("maximum",0.2))),title=\"SAR\",style=plot.style_circles,color=\(c))"
        case "volume":return header+"plot(volume,title=\"VOL\",style=plot.style_columns,color=close>=open?\(color("upColor","#FF0000")):\(color("downColor","#00CC66")))"
        default: return nil
        }
    }
}
