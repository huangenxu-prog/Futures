import Foundation
@main
struct FormulaEngineSelfTest {
    static func near(_ a: Double?,_ b: Double) {
        precondition(a != nil && abs(a!-b) < max(1e-8,abs(b)*1e-12),
                     "Expected \(b), got \(String(describing:a))")
    }
    static func rejected(_ source:String) throws {
        do { _ = try FormulaProgram(luaSource:source); preconditionFailure("accepted: "+source) }
        catch is FormulaFailure {}
    }
    static func main() throws {
        let bars = (1...1200).map { i -> FormulaBar in
            let x = Double(i)
            return FormulaBar(open:x,high:x+1,low:x-1,close:x,volume:x*10,
                              openInterest:200+x,closeInterest:205+x)
        }
        let dual = try FormulaProgram(luaSource:"plot('LINE1',EMA(EMA(C,20),50),'yellow',3) plot('LINE2',EMA(C,50),'green',3)")
        let result = try dual.evaluate(bars)
        precondition(result.map(\.name) == ["LINE1","LINE2"])
        precondition(result[0].values[67] == nil && result[1].values[48] == nil)
        near(result[0].values[68],35); near(result[1].values[49],25.5)
        precondition(result[0].color == "F5A623" && result[0].width == 3)
        precondition(dual.signalChoices.map(\.id) == ["LINE1","LINE2"])
        let prefix = try dual.evaluate(Array(bars.prefix(300)))
        precondition(prefix[0].values == Array(result[0].values.prefix(300)))
        var changed = bars
        changed[1199] = FormulaBar(open:1,high:2,low:0,close:2,volume:1)
        let revised = try dual.evaluate(changed)
        precondition(revised[0].values.dropLast().elementsEqual(result[0].values.dropLast()))
        let fields = try FormulaProgram(luaSource:"plot('oi',OI_CHANGE,'auto',2,'histogram') plot('p',HL2,'auto',1,'dash') plot('r',REF(C,2),'auto',1,'dot')").evaluate(bars)
        precondition(fields[0].histogram && fields[0].values.allSatisfy { $0 == 5 })
        precondition(fields[1].dash == [5,3] && fields[2].dash == [1,3])
        precondition(fields[2].values[1] == nil); near(fields[2].values[2],1)
        var line = CompositionLine()
        line.name = "趋势线"; line.source = .weightedClose
        line.layers = [CompositionLayer(function:.hma,period:4),CompositionLayer(function:.ema,period:3)]
        line.color = .blue
        var second = CompositionLine()
        second.name = "平滑"; second.source = .custom; second.custom = "(O+C)/2"
        second.layers = [CompositionLayer(function:.sma,period:3,weight:1)]
        second.histogram = true
        let composition = FormulaComposition(lines:[line,second])
        var definition = FormulaDefinition()
        definition.composition = composition
        definition.source = try composition.validatedSource()
        let compiled = try definition.program()
        let output = try compiled.evaluate(bars)
        precondition(output.map(\.name) == ["趋势线","平滑"])
        precondition(output[0].values[5] == nil); near(output[0].values[6],6)
        near(output[1].values[0],1); near(output[1].values[1],1+1.0/3)
        precondition(output[1].histogram && output[0].color == "4C8DFF")
        let restored = try JSONDecoder().decode(FormulaDefinition.self,from:JSONEncoder().encode(definition))
        precondition(restored == definition)
        for type in MovingAverageType.allCases {
            var average = AdditionalMovingAverage(type:type,period:4)
            average.smoothingWeight = 2; average.dynamicAlpha = 0.5
            let program = try FormulaProgram(luaSource:"plot('A',"+average.expression()+",'auto',1)")
            let values = try program.evaluate(bars)[0].values
            precondition(values.count == bars.count && values.last!?.isFinite == true)
            if type == .ema || type == .sma || type == .wma {
                precondition(values[2] == nil && values[3] != nil)
            }
            let decoded = try JSONDecoder().decode(AdditionalMovingAverage.self,from:JSONEncoder().encode(average))
            precondition(decoded == average)
        }
        for bad in ["C;X:C","C),COLORRED","C,H","((C)",""] {
            var invalid = second; invalid.custom = bad
            do { _ = try FormulaComposition(lines:[invalid]).validatedSource(); preconditionFailure("invalid expression") }
            catch is FormulaFailure {}
        }
        for bad in ["C","2趋势","快 线","A;B","AND","快线:","😀"] {
            var invalid = line; invalid.name = bad
            do { _ = try FormulaComposition(lines:[invalid]).validatedSource(); preconditionFailure("invalid name") }
            catch is FormulaFailure {}
        }
        do { _ = try FormulaComposition(lines:[line,line]).validatedSource(); preconditionFailure("duplicate name") }
        catch is FormulaFailure {}
        for source in ["A:EMA(C,20);","plot('a',QH_EMA(C,2),'auto',1)","while true do end",
                       "os.execute('id')","require('io')","plot('a',REF(C,-1),'auto',1)",
                       "plot('a',C,'auto',1) plot('a',C,'auto',1)"] { try rejected(source) }
        let conditional = try FormulaProgram(luaSource:"if N==0 then plot('a',C,'auto',1) else plot('b',C,'auto',1) end")
        do { _ = try conditional.evaluate(bars); preconditionFailure("unstable plot schema") }
        catch is FormulaFailure {}
        let missing = [1.0,2,nil,4,5,6].map { FormulaBar(open:1,high:1,low:1,close:1,volume:$0) }
        let gap = try FormulaProgram(luaSource:"plot('a',EMA(V,3),'auto',1)").evaluate(missing)[0]
        precondition(gap.values == [nil,nil,nil,nil,nil,5])
        print("Single Lua engine: official EMA, chart metadata, composition, all averages, causality, sandbox and schema passed")
    }
}
