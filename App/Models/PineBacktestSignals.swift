import Foundation

/// Only scalar plot values on actual bar timestamps can drive backtest orders.
/// Display offsets and drawing objects are not trading signals.
enum PineBacktestSignals {
    static let maximumBars=8964
    static let warmup=500

    static func outputs(frame:PinePlotFrame,timestamps:[Int64]) throws -> [FormulaOutput] {
        guard timestamps.first.map({$0>0}) == true,
              zip(timestamps,timestamps.dropFirst()).allSatisfy({$0.0<$0.1}) else {
            throw FormulaFailure("回测时间戳无效或未严格递增")
        }
        let allowed:Set<String>=["style_line","style_linebr","style_stepline","style_steplinebr","style_histogram","style_columns","style_circles","style_cross","shape","char"]
        var outputs=[FormulaOutput]()
        let index=Dictionary(uniqueKeysWithValues:timestamps.enumerated().map{($0.element,$0.offset)})
        for entry in frame.entries where !entry.isObjectCollection && allowed.contains(entry.style) {
            var values=[Double?](repeating:nil,count:timestamps.count)
            var seen=Set<Int64>()
            for point in entry.points {
                guard let i=index[point.timestampMS] else{continue}
                guard seen.insert(point.timestampMS).inserted else{throw FormulaFailure("回测输出时间戳重复："+entry.title)}
                if let b=point.value.bool {values[i]=b ? 1:0}
                else if let n=point.value.number {values[i]=n}
                // Null is unavailable, not a proven false event.
            }
            outputs.append(.init(name:entry.title,values:values,color:nil,width:1,histogram:false))
        }
        guard Set(outputs.map(\.name)).count==outputs.count else{throw FormulaFailure("回测指标输出名称重复，请使用唯一 plot 标题")}
        return outputs
    }

    /// A sampled causal check, not a proof for every possible Pine program.
    /// Compare decisions on identical historical input before and after adding
    /// later candles. Plot-only values do not affect the decision comparison.
    static func verifyPrefix(full:[BacktestSignal],prefix:[BacktestSignal],startIndex:Int) throws {
        guard startIndex>=0,startIndex<prefix.count,prefix.count<full.count else {
            throw FormulaFailure("回测因果校验样本无效")
        }
        for i in startIndex..<prefix.count {
            let a=full[i], b=prefix[i]
            let sameDecision=a.long==b.long && a.short==b.short && a.exit==b.exit
                && a.exitLong==b.exitLong && a.exitShort==b.exitShort
                && a.unavailableInput==b.unavailableInput
            var sameStop=true
            if a.long || a.short || b.long || b.short {
                switch (a.stopPrice,b.stopPrice) {
                case (nil,nil): break
                case let (x?,y?):
                    sameStop=x.isFinite && y.isFinite && abs(x-y)<=1e-9*max(1,abs(x),abs(y))
                default: sameStop=false
                }
            }
            guard sameDecision && sameStop else {
                throw FormulaFailure("历史信号随后续K线变化，存在重绘或数据依赖风险（样本\(i+1)）")
            }
        }
    }

    /// The last input bar cannot drive a next-open entry. Check a prefix
    /// ending at the penultimate bar as well, so late historical decisions
    /// are compared before and after the final input becomes available.
    static func causalCheckpoints(count:Int,startIndex:Int) throws -> [Int] {
        guard count>=2,startIndex>=0,startIndex<count-1 else {
            throw FormulaFailure("回测因果校验样本无效")
        }
        return Set([startIndex+1,startIndex+(count-startIndex)/2,count-1]).sorted()
    }

    static func auditedSignals(request:PineRuntimeRequest,startIndex:Int,
                               assetDirectory:URL?=nil,
                               map:([FormulaOutput],Int) throws -> [BacktestSignal]) async throws -> [BacktestSignal] {
        func evaluate(_ input:PineRuntimeRequest) async throws -> [BacktestSignal] {
            try Task.checkCancellation()
            let frame=try await PineFormulaRuntime(assetDirectory:assetDirectory).evaluate(input)
            let output=try outputs(frame:frame,timestamps:input.bars.map(\.openTime))
            return try map(output,input.bars.count)
        }
        let checkpoints=try causalCheckpoints(count:request.bars.count,startIndex:startIndex)
        let full=try await evaluate(request)
        guard full.count==request.bars.count else {
            throw FormulaFailure("回测因果校验长度不一致")
        }
        for count in checkpoints {
            let input=PineRuntimeRequest(source:request.source,symbol:request.symbol,
                timeframe:request.timeframe,bars:Array(request.bars.prefix(count)),
                inputJSON:request.inputJSON,symbolInfo:request.symbolInfo)
            let prefix=try await evaluate(input)
            guard prefix.count==count else {throw FormulaFailure("回测因果校验长度不一致")}
            try verifyPrefix(full:full,prefix:prefix,startIndex:startIndex)
        }
        return full
    }

    static func defaultSignals(_ closes:[Double]) throws -> [BacktestSignal] {
        let fast=try AdditionalMovingAverage(type:.ema,period:20).nativeValues(closes.map(Optional.some))
        let slow=try AdditionalMovingAverage(type:.ema,period:50).nativeValues(closes.map(Optional.some))
        let a=FormulaOutput(name:"FAST",values:fast,color:nil,width:1,histogram:false)
        let b=FormulaOutput(name:"SLOW",values:slow,color:nil,width:1,histogram:false)
        return try FuturesBacktest.mappedSignals(outputs:[a,b],count:closes.count,long:"",short:"",stop:"",crossA:"FAST",crossB:"SLOW")
    }
}
