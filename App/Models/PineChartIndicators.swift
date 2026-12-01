import Foundation
import Combine
import TradingChart

@MainActor
final class PineChartIndicators: ObservableObject {
    struct Rendered {
        let formula: FormulaDefinition
        let indicator: PinePrecomputedTradingIndicator
    }
    @Published private(set) var rendered: [Rendered] = []
    @Published private(set) var error: String?
    private var pending: Task<Void,Never>?
    private var latest: (PineChartSnapshot,[FormulaDefinition],[Int64:Int64]?)?
    private var generation = UUID()
    private var identity: [String] = []
    private var workers: [UUID:PineFormulaRuntime] = [:]

    func invalidate() {
        generation=UUID(); pending?.cancel();pending=nil;latest=nil;identity=[]
        workers.removeAll()
        if !rendered.isEmpty {rendered=[]}
        if error != nil {error=nil}
    }
    func update(_ snapshot:PineChartSnapshot, settings:ChartDisplaySettings, axis:[Int64:Int64]?=nil) {
        let active=settings.formulas.filter { $0.pine == true && $0.enabled && settings.toolbarFormulas.contains($0.id) }
        guard !active.isEmpty else { if !identity.isEmpty { invalidate() }; return }
        let key=[snapshot.symbol,String(snapshot.period),String(describing:snapshot.tick),String(describing:snapshot.multiplier)] +
            active.flatMap { [$0.id.uuidString,$0.compilationIdentity,$0.name,$0.resolvedPlacement.rawValue] }
        if key != identity { invalidate();identity=key }
        latest=(snapshot,active,axis)
        guard pending == nil else {return}
        let token=generation
        pending=Task { @MainActor [weak self] in
            guard let self else {return}
            while token==generation,let (market,formulas,axis)=latest {
                latest=nil
                var values=[Rendered](), errors=[String]()
                for formula in formulas {
                    guard token==generation else {return}
                    let runtime=workers[formula.id] ?? PineFormulaRuntime()
                    workers[formula.id]=runtime
                    do {
                        let indicator=try await Task.detached(priority:.utility) {
                            let request=try market.request(for:formula)
                            let frame=try await runtime.evaluate(request)
                            let times=Dictionary(uniqueKeysWithValues:request.bars.compactMap { bar -> (Int64,Date)? in
                                let real=bar.openTime/1000
                                if let axis {
                                    guard let coordinate=axis[real] else {return nil}
                                    return (bar.openTime,Date(timeIntervalSince1970:Double(coordinate)))
                                }
                                return (bar.openTime,Date(timeIntervalSince1970:Double(real)))
                            })
                            let output=PineTradingChartAdapter.output(frame:frame,bars:request.bars,axis:times,participatesInAutoscale:formula.resolvedPlacement.participatesInAutoscale)
                            return PinePrecomputedTradingIndicator(id:"pine."+formula.id.uuidString,displayName:formula.name,placement:formula.resolvedPlacement.isOverlay ? .overlay:.pane,output:output)
                        }.value
                        values.append(.init(formula:formula,indicator:indicator))
                        if let message=indicator.output.statusText {errors.append(formula.name+"："+message)}
                    } catch { errors.append(formula.name+"："+error.localizedDescription) }
                }
                guard token==generation else {return}
                rendered=values
                error=errors.isEmpty ? nil:errors.joined(separator:"；")
                do { try await Task.sleep(nanoseconds:500_000_000) } catch {return}
            }
            if token==generation {pending=nil}
        }
    }
}
