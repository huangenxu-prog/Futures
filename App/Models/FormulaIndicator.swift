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
        var histograms: [IndicatorHistogram] = []
        for (index,output) in outputs.enumerated() {
            let color = output.color.flatMap { ChartColor(hex:$0) }
            if output.histogram {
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
        let missing = !outputs.isEmpty && outputs.allSatisfy { output in
            !output.values.contains { $0?.isFinite == true }
        }
        return IndicatorOutput(lines:lines,histograms:histograms,
                               statusText:missing ? "指标暂无有效数值，请检查历史或公式" : nil)
    }
}
