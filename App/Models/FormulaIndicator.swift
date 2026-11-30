import Foundation
import TradingChart
import OSLog

struct QihuiFormulaIndicator: ChartIndicator {
    let definition: FormulaDefinition
    let program: FormulaProgram
    var id: String { "formula:\(definition.id):\(definition.overlay):\(definition.compilationIdentity)" }
    var displayName: String { definition.name }
    var placement: IndicatorPlacement { definition.overlay ? .overlay : .pane }

    func calculate(_ input: IndicatorInput) -> IndicatorOutput {
        let bars = input.candles.map {
            FormulaBar(open:$0.open,high:$0.high,low:$0.low,close:$0.close,volume:$0.volume,
                       openInterest:$0.openInterest,closeInterest:$0.closeInterest)
        }
        let outputs: [FormulaOutput]
        do {
            outputs = try program.evaluate(bars)
        } catch is CancellationError {
            return IndicatorOutput(statusText: "计算已取消")
        } catch {
            Logger(subsystem: "Qihui", category: "Formula").error("Indicator \(definition.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return IndicatorOutput(statusText: "计算失败：\(error.localizedDescription)")
        }
        var lines: [IndicatorLine] = []
        var legendValues: [IndicatorLine] = []
        var histograms: [IndicatorHistogram] = []
        var sticks: [IndicatorStick] = []
        var signals: [IndicatorSignal] = []
        var segmentSeries: [IndicatorSegmentSeries] = []
        for (index,output) in outputs.enumerated() {
            let color = output.color.flatMap { ChartColor(hex:$0) }
            if output.legendOnly {
                let values = zip(input.candles, output.values).compactMap { bar, value -> IndicatorValue? in
                    guard let value, value.isFinite else { return nil }
                    return IndicatorValue(time: bar.time, value: value)
                }
                legendValues.append(IndicatorLine(id:"output.\(index)",name:output.name,values:values,
                    style:IndicatorLineStyle(color:color,width:output.width,dash:output.dash),paletteSlot:index))
            } else if let drawing = output.drawing {
                switch drawing {
                case .stick(let starts,let width,let hollow):
                    for i in bars.indices {
                        guard let start = starts[i], let end = output.values[i] else { continue }
                        sticks.append(IndicatorStick(time:input.candles[i].time,start:start,end:end,
                                                    width:width,hollow:hollow,color:color))
                    }
                case .segments(let segments):
                    let plotted = segments.map { segment in
                        IndicatorSegment(start:IndicatorValue(time:input.candles[segment.startIndex].time,value:segment.startValue),
                                         end:IndicatorValue(time:input.candles[segment.endIndex].time,value:segment.endValue))
                    }
                    segmentSeries.append(IndicatorSegmentSeries(segments:plotted,
                        style:IndicatorLineStyle(color:color,width:output.width,dash:output.dash)))
                case .signal(let label):
                    for (bar,value) in zip(input.candles,output.values) {
                        guard let value else { continue }
                        signals.append(IndicatorSignal(time:bar.time,value:value,text:label,color:color,fontSize:output.fontSize ?? 11))
                    }
                }
            } else if output.histogram {
                var sticks: [HistogramBar] = []
                for (bar,value) in zip(input.candles,output.values) {
                    guard let value, value.isFinite else { continue }
                    sticks.append(HistogramBar(time:bar.time,value:value,
                        tone:value > 0 ? .positive : value < 0 ? .negative : .neutral,color:color))
                }
                histograms.append(IndicatorHistogram(id:"output.\(index)",name:output.name,bars:sticks))
            } else {
                var values: [IndicatorValue] = []
                for (bar,value) in zip(input.candles,output.values) {
                    if let value, value.isFinite { values.append(IndicatorValue(time:bar.time,value:value)) }
                }
                lines.append(IndicatorLine(id:"output.\(index)",name:output.name,values:values,
                    style:IndicatorLineStyle(color:color,width:output.width,dash:output.dash),paletteSlot:index))
            }
        }
        // A drawing-only formula can legitimately have no signal. Only
        // numeric series with no defined value receive a missing-data status.
        let numeric = outputs.filter { $0.drawing == nil }
        let missing = !numeric.isEmpty && numeric.allSatisfy { output in
            !output.values.contains { $0?.isFinite == true }
        }
        return IndicatorOutput(lines:lines,histograms:histograms,
                               sticks:sticks.enumerated().sorted { a,b in a.element.time == b.element.time ? a.offset < b.offset : a.element.time < b.element.time }.map(\.element),
                               signals:signals.sorted { $0.time < $1.time },
                               segmentSeries:segmentSeries,statusText:missing ? "指标暂无有效数值，请检查历史或公式" : nil,legendValues:legendValues)
    }
}
