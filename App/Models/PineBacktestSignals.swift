import Foundation

/// Only scalar plot values on actual bar timestamps can drive backtest orders.
/// Display offsets and drawing objects are not trading signals.
enum PineBacktestSignals {
    static let maximumBars=8964
    static let warmup=500

    static func outputs(frame:PinePlotFrame,timestamps:[Int64]) throws -> [FormulaOutput] {
        guard Set(timestamps).count==timestamps.count else{throw FormulaFailure("回测时间戳重复")}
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

    static func defaultSignals(_ closes:[Double]) throws -> [BacktestSignal] {
        let fast=try AdditionalMovingAverage(type:.ema,period:20).nativeValues(closes.map(Optional.some))
        let slow=try AdditionalMovingAverage(type:.ema,period:50).nativeValues(closes.map(Optional.some))
        let a=FormulaOutput(name:"FAST",values:fast,color:nil,width:1,histogram:false)
        let b=FormulaOutput(name:"SLOW",values:slow,color:nil,width:1,histogram:false)
        return try FuturesBacktest.mappedSignals(outputs:[a,b],count:closes.count,long:"",short:"",stop:"",crossA:"FAST",crossB:"SLOW")
    }
}
